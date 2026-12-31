import 'dart:async';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:provider/provider.dart';

import '../services/packs/pack_catalogue.dart';
import '../services/packs/pack_manifest.dart';
import '../services/packs/pack_provider.dart';
import 'browse_screen.dart';
import '../services/chat_history_service.dart';
import '../services/database_service.dart';
import '../services/scripture_reference.dart';
import '../services/search/ask_quote_check.dart';
import '../services/search/library_scope.dart';
import '../services/settings_provider.dart';
import '../services/inference/chat_prompt.dart';
import '../services/inference/citation_check.dart';
import '../services/inference/cloud_consent.dart';
import '../services/inference/inference_backend.dart';
import '../services/inference/inference_provider.dart';
import 'content_detail_screen.dart';
import '../theme/floating_insets.dart';
import '../theme/floating_controls.dart';
import '../theme/app_theme.dart';
import '../theme/quiet_widgets.dart';
import '../widgets/cloud_consent_dialog.dart';
import '../widgets/library_scope_picker.dart';
import '../widgets/quote_check_widgets.dart';
import '../widgets/tail_follower.dart';

export '../services/inference/chat_prompt.dart' show Citation;

class ChatScreen extends StatefulWidget {
  /// Pushed as its own route — from a passage, or from the history list —
  /// rather than living in the Ask tab, so it needs a bar with a way back.
  final bool standalone;

  /// A passage the reader selected and wants to ask about. The conversation is
  /// anchored to it: it leads the prompt, and it is stored with the thread so
  /// reopening it later still shows what "this" was.
  final PinnedPassage? passage;

  /// An existing conversation to reopen. When null the screen starts a fresh
  /// thread; past ones are reached through the history list.
  final int? conversationId;

  const ChatScreen({
    super.key,
    this.standalone = false,
    this.passage,
    this.conversationId,
  });

  @override
  State<ChatScreen> createState() => ChatScreenState();
}

/// An answer being streamed, and the two handles needed to end one early.
///
/// Stop used to set a flag the streaming loop checked between chunks, which
/// works only while chunks are still arriving — and the case that most needs
/// stopping is the one where none are. A backend that accepts the request and
/// then goes quiet left the flag set and the loop parked on a token that was
/// never coming, which locked the screen: Stop greys itself out the instant it
/// is pressed, the loading flag is cleared only once this stream ends, and the
/// composer stays disabled behind it. There was no way out but to kill the app.
///
/// So both handles are kept. The subscription cancels the request itself, and
/// the completer releases whoever is waiting on the answer rather than leaving
/// them waiting on a stream that has been abandoned.
class _Generation {
  _Generation(this.subscription, this.finished);

  final StreamSubscription<String> subscription;

  /// Completes when the answer is over: true when it was stopped.
  final Completer<bool> finished;

  /// Cancel the request, and release whoever is waiting on it.
  Future<void> stop() async {
    if (!finished.isCompleted) finished.complete(true);
    await subscription.cancel();
  }
}

class ChatScreenState extends State<ChatScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<ChatMessage> _messages = [];

  final ChatHistoryService _history = ChatHistoryService();

  /// The thread being written to. Created on the first message rather than on
  /// open, so glancing at Ask and leaving does not litter the history.
  Conversation? _conversation;

  /// The passage this thread is about — from the widget, or restored from a
  /// conversation that was opened from the history list.
  PinnedPassage? _passage;

  bool _restoring = true;

  /// Collections that would have helped with the most recent question but are
  /// not installed. Shown above the composer rather than inside the answer, so
  /// it reads as a note about the library rather than part of what the sources
  /// say.
  List<PackSuggestion> _gaps = const [];

  /// The question the current gap relates to, so it can be re-answered.
  String? _gapQuestion;

  /// The author or work answers are kept inside, or null for the whole
  /// library. Chosen with the chip above the composer, or from a shelf row's
  /// "Ask within". Kept across new conversations, as a filter is: the chip
  /// says it is on, and one tap takes it off.
  LibraryScope? _scope;

  /// Keep answers inside [scope] (null: the whole library).
  void keepWithin(LibraryScope? scope) => setState(() => _scope = scope);
  bool _isLoading = false;

  /// Set by the stop button, for its label. The stopping itself goes through
  /// [_generation] and [_question]: a flag alone cannot stop a stream that has
  /// gone silent.
  bool _cancelled = false;

  /// Which question the screen is waiting on. Asking one takes the next
  /// number, and stopping before the answer has begun, or changing thread,
  /// retires the one in hand.
  ///
  /// Finding the passages for a question takes several steps before any of it
  /// reaches a model. A question retired during them has to notice at the next
  /// step: it must not be sent after the reader pressed Stop, and nothing about
  /// it belongs in whichever thread is on screen by then.
  int _question = 0;

  /// The answer in flight, if there is one.
  _Generation? _generation;

  /// Bumped whenever the transcript is replaced wholesale — a new thread
  /// started, or an older one reopened from the history.
  ///
  /// An answer in flight writes to a position in [_messages], and both of those
  /// actions can happen while one is still streaming; neither is blocked while
  /// it is. Without a way to notice, the write lands on an index that no longer
  /// exists. The compose button on the main screen has no loading guard at all,
  /// so tapping it mid-answer threw a RangeError, which the catch below then
  /// dutifully formatted and *persisted* into the brand-new thread as the
  /// assistant's opening words.
  int _epoch = 0;

  /// Built once; see ChatPrompt.systemPrompt.
  late final String _systemPrompt = ChatPrompt.systemPrompt;

  late final DatabaseService _databaseService;

  @override
  void initState() {
    super.initState();
    // The database is opened once at startup and shared via Provider —
    // constructing a second service here would re-run the asset copy and open
    // a duplicate handle.
    _databaseService = context.read<DatabaseService>();
    _passage = widget.passage;
    _messageController.addListener(_readDraftReference);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => context.read<InferenceProvider>().refreshStatus(),
    );
    _restore();
  }

  @override
  void dispose() {
    // Otherwise a generation outlives the screen that asked for it: the old
    // loop noticed an unmounted screen only when the next token arrived, so
    // leaving mid-answer left a cloud request streaming into nothing.
    final generation = _generation;
    _generation = null;
    if (generation != null) unawaited(generation.stop());
    _messageController.removeListener(_readDraftReference);
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Drive [stream] into [onChunk], with the subscription held somewhere the
  /// stop button can reach it. See [_Generation].
  ///
  /// True when it was stopped rather than finished. Kept with the answer
  /// instead of read from [_cancelled], which by then may be about the next
  /// question.
  Future<bool> _stream(
    Stream<String> stream,
    void Function(String chunk) onChunk,
  ) {
    final finished = Completer<bool>();
    // Every completion is guarded, because stop() may already have completed
    // this future by the time a late error or done event arrives.
    final subscription = stream.listen(
      onChunk,
      onError: (Object error, StackTrace stack) {
        if (!finished.isCompleted) finished.completeError(error, stack);
      },
      onDone: () {
        if (!finished.isCompleted) finished.complete(false);
      },
      cancelOnError: true,
    );
    final generation = _Generation(subscription, finished);
    _generation = generation;
    return finished.future.whenComplete(() {
      if (_generation == generation) _generation = null;
      subscription.cancel();
    });
  }

  /// Stop the answer in flight — now, rather than whenever the next token
  /// happens to arrive.
  Future<void> _stopGenerating() async {
    if (mounted) setState(() => _cancelled = true);
    final generation = _generation;
    if (generation == null) {
      // Still looking for passages, so there is no request to cancel yet.
      // Retiring the question is what keeps it from being sent.
      _retireQuestion();
      return;
    }
    await generation.stop();
  }

  /// Stop waiting on the question in hand, and give the composer back.
  void _retireQuestion() {
    _question++;
    if (mounted && _isLoading) setState(() => _isLoading = false);
  }

  /// The first Bible reference in the question being typed, offered for
  /// pinning ([_PinReferenceChip]) before the thread starts.
  ScriptureReference? _draftReference;

  /// Whether there was anything in the composer when it last changed.
  bool _drafting = false;

  void _readDraftReference() {
    // A question has been started: load what answering it needs while it is
    // typed. It is not loaded until then, and sending waits for it.
    final drafting = _messageController.text.isNotEmpty;
    if (drafting && !_drafting) unawaited(_databaseService.semantic?.load());
    _drafting = drafting;

    final found = ScriptureReference.findAll(_messageController.text);
    final reference = found.isEmpty ? null : found.first;
    if (reference != _draftReference) {
      setState(() => _draftReference = reference);
    }
  }

  /// Pins [reference]'s verses, as the reader's Ask pins a selection: the
  /// answer is then about that text first. The question stays in the
  /// composer, unsent.
  Future<void> _pinReference(ScriptureReference reference) async {
    void say(String message) =>
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 2),
        ));
    final ScripturePassage? passage;
    try {
      passage = await _databaseService
          .passageToPin(reference, _messageController.text, within: _scope);
    } catch (e) {
      debugPrint('[chat] could not look up ${reference.display}: $e');
      if (mounted) say("Couldn't look up ${reference.display}. Try again.");
      return;
    }
    if (!mounted) return;
    final found = passage;
    if (found == null) {
      say("Couldn't find ${reference.display}.");
      return;
    }
    setState(() {
      _passage = PinnedPassage(
        contentUnitId: found.unitId,
        quote: found.quote(),
        reference: reference.display,
        sourceTitle: found.sourceTitle,
      );
    });
  }

  /// Put back the thread this screen was asked to show, if any.
  ///
  /// Only an explicitly named conversation is restored — one chosen from the
  /// history list. Opening the app lands on an empty Ask tab rather than on
  /// whatever was being discussed last week: the blank composer is the
  /// invitation to ask, and a reader who wants the old thread back knows to go
  /// looking for it. Nothing is lost either way, since every thread is kept in
  /// the history.
  Future<void> _restore() async {
    Conversation? conversation;
    if (widget.conversationId != null) {
      conversation = await _history.conversation(widget.conversationId!);
    }

    if (conversation == null) {
      if (mounted) setState(() => _restoring = false);
      return;
    }

    final stored = await _history.messages(conversation.id);
    if (!mounted) return;
    setState(() {
      _conversation = conversation;
      _passage ??= conversation?.passage;
      _messages
        ..clear()
        ..addAll(stored.map(ChatMessage.fromStored));
      _restoring = false;
    });
    _tail.reattach();
    _scrollToBottom(force: true);
  }

  /// Begin a new thread, keeping the old one in the history.
  ///
  /// Public because the main screen's compose button drives it.
  Future<void> startNewConversation() async {
    // Whatever is streaming belongs to the thread being left. Stopping it here
    // rather than letting it write on is what keeps its next token from landing
    // in the new thread — or, before the epoch existed, throwing on an index the
    // cleared transcript no longer has.
    await _stopGenerating();
    if (!mounted) return;
    _retireQuestion();
    final previous = _conversation;
    setState(() {
      _epoch++;
      _messages.clear();
      _conversation = null;
      _passage = widget.passage;
      _gaps = const [];
      _gapQuestion = null;
    });
    if (previous != null) await _history.deleteIfEmpty(previous.id);
  }

  /// Leave the thread on screen if it has been deleted from the history.
  ///
  /// Called on the way back from the history list, where the reader may have
  /// deleted the very thread that is open here. Going on with it would show
  /// them something they asked to be rid of.
  Future<void> leaveIfDeleted() async {
    final open = _conversation;
    if (open == null || await _history.conversation(open.id) != null) return;
    if (mounted && _conversation?.id == open.id) await startNewConversation();
  }

  /// Show an existing thread in this screen. Used by the history list, which
  /// hands its selection back to the Ask tab rather than opening a second copy
  /// of the same conversation somewhere else.
  Future<void> openConversation(int id) async {
    final conversation = await _history.conversation(id);
    if (conversation == null) return;
    await _stopGenerating();
    _retireQuestion();
    final stored = await _history.messages(id);
    if (!mounted) return;
    // Again, for a question asked in the old thread while this one was read,
    // which may have an answer on its way by now.
    if (_generation != null) await _stopGenerating();
    if (!mounted) return;
    _retireQuestion();
    setState(() {
      _epoch++;
      _conversation = conversation;
      _passage = conversation.passage;
      _messages
        ..clear()
        ..addAll(stored.map(ChatMessage.fromStored));
      _gaps = const [];
      _gapQuestion = null;
      _restoring = false;
    });
    _tail.reattach();
    _scrollToBottom(force: true);
  }

  /// Stores [question] in the thread it belongs to, and returns that thread:
  /// the open one, or a new one if this is its first message.
  Future<Conversation> _storeQuestion(int asked, String question) async {
    Future<bool> stored(Conversation thread) async =>
        await _history.addMessage(
          conversationId: thread.id,
          isUser: true,
          text: question,
        ) !=
        null;

    final existing = _conversation;
    if (existing != null && await stored(existing)) return existing;

    // No thread yet, or it has been deleted since it was opened.
    final created = await _createConversation(asked, question);
    if (!await stored(created)) {
      throw StateError('conversation ${created.id} went as it was created');
    }
    return created;
  }

  Future<Conversation> _createConversation(
      int asked, String firstQuestion) async {

    final created = await _history.createConversation(
      passage: _passage,
      // Named after the passage when there is one, so a list of threads about
      // different verses can be told apart before any of them is opened.
      title: _passage != null && _passage!.reference.isNotEmpty
          ? _passage!.reference
          : 'New conversation',
    );
    // Not if the reader has moved to another thread meanwhile: that one is
    // what the screen is showing now.
    if (mounted && _question == asked) setState(() => _conversation = created);
    if (created.passage == null) {
      await _history.retitleIfUnnamed(created.id, firstQuestion);
    }
    return created;
  }

  Future<void> _sendMessage({String? question}) async {
    final text = question ?? _messageController.text.trim();
    if (text.isEmpty || _isLoading) return;
    // Read once: a scope changed while this is answered applies to the next.
    final within = _scope;

    final backend = context.read<InferenceProvider>().backend;
    final packs = context.read<PackProvider>();

    // Nothing goes to someone else's AI until the reader has said yes to
    // that service (cloud_consent.dart). Asked before the question joins the
    // transcript; refused, the question stays in the composer, unsent.
    final consent = cloudConsentRequestFor(backend);
    if (consent != null && !await isCloudConsentGiven(consent)) {
      if (!mounted) return;
      final allowed = await askCloudConsent(context, consent);
      if (!mounted) return;
      if (!allowed) {
        if (_messageController.text.trim().isEmpty) {
          _messageController.text = text;
        }
        return;
      }
      await giveCloudConsent(consent);
    }
    // The consent check may have waited; the screen or another question may
    // have moved on meanwhile.
    if (!mounted || _isLoading) return;

    setState(() {
      _messages.add(ChatMessage(
        text: text,
        isUser: true,
        timestamp: DateTime.now(),
      ));
      _isLoading = true;
      _cancelled = false;
    });
    final asked = ++_question;
    final asking = _messages.last;

    /// Whether the reader is still waiting on this question, in this thread.
    /// Checked after every wait below; see [_question].
    bool waiting() => mounted && _question == asked;

    // Only what was sent. A question asked again after a collection arrived
    // didn't come from the composer, where the next one may be half written.
    if (question == null) _messageController.clear();
    // Forced, and it also re-arms following: asking a question is a statement
    // that you want to see the answer.
    _tail.reattach();
    _scrollToBottom(force: true);

    // Worked out before retrieval runs, from the question rather than from
    // its results: the whole point is to describe sources that are *absent*,
    // which by definition cannot appear in what was retrieved. The provider
    // was read before the first await, so nothing here touches a context
    // that may have been disposed in the meantime.
    _gaps = packs.coverageGapsFor(
          text,
          _databaseService.extractTags(text),
        );
    // Kept so the question can be asked again once the missing collection
    // arrives. Telling someone their answer was incomplete and then making
    // them retype the question is most of a feature.
    _gapQuestion = _gaps.isEmpty ? null : text;

    final Conversation conversation;
    try {
      conversation = await _storeQuestion(asked, text);
    } catch (e) {
      debugPrint('[chat] could not store a question: $e');
      if (!mounted || !waiting()) return;
      // Back to the composer rather than lost: nothing was sent.
      setState(() {
        _messages.remove(asking);
        _isLoading = false;
        _gaps = const [];
        _gapQuestion = null;
      });
      if (_messageController.text.trim().isEmpty) {
        _messageController.text = text;
      }
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Your question could not be saved, so it was not asked. '
            'Try again.'),
      ));
      return;
    }
    if (!waiting()) return;

    try {
      final pinned = _passage;
      final found = [
        for (final row in await _databaseService.searchForRAG(text,
            limit: 6, within: within))
          // The pinned passage is already first; a question naming the same
          // chapter would otherwise cite it twice.
          if (row['id'] != pinned?.contentUnitId) row,
      ];
      if (!waiting()) return;

      // A quotation in the question is looked up as Search would look it up,
      // so "is this quote real?" gets Search's answer, and the passage that
      // holds it is answered from (AskQuoteCheck).
      final lookup =
          await AskQuoteCheck.lookup(_databaseService, text, within: within);
      // The shelf's authors and every collection's, installed or not: a line
      // is most often pinned on someone the reader doesn't have.
      final known = AskQuoteCheck.lookupQuery(text) == null
          ? const <String>[]
          : <String>{
              for (final s in await _databaseService.scopeSources())
                if ((s['author'] as String?)?.trim().isNotEmpty ?? false)
                  (s['author'] as String).trim(),
              ...packs.catalogue.authors,
            }.toList();
      // Off the main isolate: forty chapters compared word by word.
      final quote = await compute(_planQuote, (
        question: text,
        retrieved: [for (final r in found) Map<String, dynamic>.of(r)],
        lookup: lookup == null
            ? null
            : [for (final r in lookup) Map<String, dynamic>.of(r)],
        pinned: pinned == null
            ? null
            : (id: pinned.contentUnitId, content: pinned.quote),
        known: known,
        within: within?.name,
      ));
      if (!waiting()) return;

      // The selected passage leads, ahead of anything retrieval found. See
      // ChatPrompt.passagesFor.
      final passages = ChatPrompt.passagesFor(quote.retrieved, pinned: pinned);

      final absent = passages.isEmpty
          ? await _databaseService.passageNotFound(text, within: within)
          : null;
      if (!waiting()) return;
      if (absent != null) {
        _addAssistantMessage(conversation,
            ChatPrompt.passageNotFound(absent.passages, absent.bibles));
        return;
      }

      if (passages.isEmpty) {
        final named = within == null
            ? await _databaseService.authorsAnswering(text)
            : const <String>[];
        final bibles = within == null
            ? await _databaseService.biblesAnswering(text)
            : const <String>[];
        if (!waiting()) return;
        _addAssistantMessage(
          conversation,
          within != null
              // Said plainly, so a thin author reads as thin rather than as
              // the library having nothing: the way out is one tap away.
              ? "I couldn't find anything in ${within.name} for that. Try "
                  'different wording, or ask the whole library.'
              : named.isNotEmpty || bibles.isNotEmpty
                  ? ChatPrompt.noResultsFrom(named, bibles)
                  : "I couldn't find anything in the library for that. Try "
                      'different wording, or browse by tradition.',
        );
        return;
      }

      // A passage that a Bible named hasn't got is said not to be there, though
      // the rest of the question is answered.
      final lacking = ChatPrompt.passagesLacking(
          await _databaseService.passagesLacking(text, within: within));
      if (!waiting()) return;

      // Each labelled Exact or Close when it holds the question's quotation,
      // and the verdict on it carried by the first.
      final sources = Citation.labelled(
          ChatPrompt.citationsFor(passages), quote.matches, quote.verdict);

      // Search-only mode: the retrieved passages *are* the answer.
      if (backend is RetrievalOnlyBackend) {
        _addAssistantMessage(
          conversation,
          '${lacking.isEmpty ? '' : '$lacking\n\n'}'
          'Search-only mode is on, so no answer is generated. '
          'These ${sources.length} passages matched your question:',
          citations: sources,
        );
        return;
      }

      final status = await backend.checkStatus();
      if (!waiting()) return;
      if (!status.available) {
        _addAssistantMessage(
            conversation, status.detail ?? 'That backend is unavailable.');
        return;
      }

      if (lacking.isNotEmpty) _addAssistantMessage(conversation, lacking);
      await _streamAnswer(backend, conversation, text, passages, sources);
    } catch (e) {
      if (waiting()) _addAssistantMessage(conversation, _friendlyError(e));
    } finally {
      if (waiting()) setState(() => _isLoading = false);
    }
  }

  /// Turn a raw exception into something a reader can act on. A dropped
  /// connection almost always means the model was still loading when the
  /// request went out (the retry inside the backend has already been exhausted
  /// by this point), so say that rather than surfacing a socket error.
  String _friendlyError(Object e) {
    final s = e.toString().toLowerCase();
    const connectionSignals = [
      'connection abort',
      'connection reset',
      'connection closed',
      'connection terminated',
      'software caused',
      'socketexception',
      'connection refused',
    ];
    if (connectionSignals.any(s.contains)) {
      return "The model didn't respond in time — it may still be loading. "
          'Give it a moment and ask again.';
    }
    return 'Error: $e';
  }

  /// Build the RAG prompt and stream the answer into a placeholder message.
  Future<void> _streamAnswer(
    InferenceBackend backend,
    Conversation thread,
    String question,
    List<Map<String, dynamic>> passages,
    List<Citation> sources,
  ) async {
    // The passages share the backend's context budget, and the passage the
    // reader selected (if any) is named before the question. See ChatPrompt.
    final prompt = ChatPrompt.promptFor(
      question: question,
      passages: passages,
      citations: sources,
      anchor: _passage,
      contextBudgetChars: backend.contextBudgetChars,
    );

    // The transcript this answer belongs to, and where in it the answer goes.
    // Both are only meaningful while the epoch holds; see [_epoch].
    final epoch = _epoch;
    final index = _messages.length;
    final started = DateTime.now();
    setState(() {
      _messages.add(ChatMessage(
        text: '',
        isUser: false,
        timestamp: started,
        citations: sources,
        generated: true,
      ));
    });

    /// Whether the bubble this answer is being written into is still there.
    bool stillOurs() => mounted && _epoch == epoch && index < _messages.length;

    ChatMessage bubble(String text) => ChatMessage(
          text: text,
          isUser: false,
          timestamp: started,
          citations: sources,
          generated: true,
        );

    final buffer = StringBuffer();
    final bool stopped;
    try {
      stopped = await _stream(
        backend.generate(prompt: prompt, system: _systemPrompt),
        (chunk) {
          buffer.write(chunk);
          if (!stillOurs()) return;
          setState(() => _messages[index] = bubble(buffer.toString()));
          _scrollToBottom(animate: false);
        },
      );
    } catch (_) {
      // The placeholder goes in before the first token arrives, so an answer
      // that fails before saying anything left an empty bubble — carrying the
      // citation tiles, since those are known up front — sitting above the error
      // the caller appends next. And because _persist skips empty text, the
      // thread reopened from history showed something different from the screen.
      if (buffer.isEmpty && stillOurs()) {
        setState(() => _messages.removeAt(index));
      }
      // An answer that fails partway keeps what it said on screen, so it is
      // stored too, ahead of the error the caller stores next. It used not to
      // be: the screen showed the partial answer and then the error, while the
      // thread reopened from history showed only the error. Stored against
      // the thread it was asked in, as a finished answer is.
      if (buffer.isNotEmpty) {
        await _persistMessage(thread, bubble(buffer.toString()));
      }
      rethrow;
    }

    if (buffer.isEmpty && stopped) {
      // Stopped before a single token arrived. Nothing to keep, and nothing to
      // tell the reader that they do not already know.
      if (stillOurs()) setState(() => _messages.removeAt(index));
      return;
    }

    final answer = bubble(buffer.isEmpty
        // An empty bubble reads as an answer still on its way. A stream can end
        // without a token — a provider that returns nothing, a model that emits
        // only reasoning the filter then strips — and the reader is owed a
        // sentence about it either way.
        ? 'The model returned an empty answer. Ask again, or choose a '
            'different backend in Settings.'
        : stopped
            ? '${buffer.toString()}\n\n_(stopped)_'
            : buffer.toString());
    if (stillOurs()) setState(() => _messages[index] = answer);

    // Written once, at the end, rather than on every chunk: a token-by-token
    // update would put thousands of writes behind a single answer. Stored
    // against the thread it was asked in rather than whatever is on screen by
    // now, so an answer abandoned by starting a new conversation is still in the
    // old one when the reader goes back to it. A stopped answer is stored too —
    // the reader stopped it because they had read enough, not because they
    // wanted it thrown away.
    await _persistMessage(thread, answer);
  }

  /// The app's own reply, on screen and in [thread], the one it answers in.
  void _addAssistantMessage(Conversation thread, String text,
      {List<Citation>? citations}) {
    final message = ChatMessage(
      text: text,
      isUser: false,
      timestamp: DateTime.now(),
      citations: citations,
    );
    setState(() => _messages.add(message));
    _scrollToBottom();
    unawaited(_persistMessage(thread, message));
  }

  /// Which message carries the "a model wrote this" caveat: the first one in
  /// the thread that a model actually wrote.
  ///
  /// Derived from the transcript rather than tracked in a flag, so it lands in
  /// the same place when a conversation is reopened from the history weeks
  /// later as it did when the answer first arrived.
  int get _disclaimerIndex =>
      _messages.indexWhere((m) => !m.isUser && m.generated);

  /// Store [message] against [thread], named explicitly rather than read from
  /// state — an answer that was streaming when the reader started a new
  /// conversation belongs to the thread they asked it in, not to the one that
  /// happens to be on screen by the time the last token lands.
  Future<void> _persistMessage(Conversation thread, ChatMessage message) async {
    if (message.text.isEmpty) return;
    try {
      // Null when the reader deleted the thread meanwhile: nothing to say.
      await _history.addMessage(
        conversationId: thread.id,
        isUser: message.isUser,
        text: message.text,
        generated: message.generated,
        citations: [for (final c in message.citations ?? const []) c.toJson()],
      );
    } catch (e) {
      // The answer stays on screen, with the failure said beside it: one that
      // looked kept would be gone when the thread is next opened.
      debugPrint('[chat] could not store a reply: $e');
      if (!mounted || _conversation?.id != thread.id) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text("This answer couldn't be saved to your history."),
        action: SnackBarAction(
          label: 'Try again',
          onPressed: () => unawaited(_persistMessage(thread, message)),
        ),
      ));
    }
  }

  /// Whether new content should pull the view along with it, and the rule for
  /// deciding. See [TailFollower] — the logic is subtle enough to be worth
  /// testing on its own.
  final TailFollower _tail = TailFollower();

  bool get _followTail => _tail.following;

  bool _onScrollNotification(ScrollNotification notification) {
    if (_tail.handle(notification)) setState(() {});
    return false;
  }

  /// Bring the view to the newest content.
  ///
  /// [force] is for the moments the reader caused directly — sending a message,
  /// opening a thread — where going to the end is the answer whatever they were
  /// looking at before. Streaming does not force: it follows only if they are
  /// already at the end.
  ///
  /// Streaming also jumps rather than animates. Chunks arrive far faster than a
  /// 300 ms curve can finish, so animating meant every chunk interrupting the
  /// last one; jumping tracks the growing text smoothly instead of stuttering.
  void _scrollToBottom({bool force = false, bool animate = true}) {
    if (!force && !_followTail) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (animate) {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // Full-bleed content, with the top inset clearing the floating menu and
    // settings bubbles the chrome hovers over it. A standalone screen has a
    // real app bar instead, so it needs none of that.
    final topInset =
        widget.standalone ? 12.0 : MediaQuery.of(context).padding.top + 56;

    return Scaffold(
      backgroundColor: widget.standalone ? null : Colors.transparent,
      appBar: widget.standalone
          ? AppBar(
              title: Text(
                _passage?.reference.isNotEmpty == true
                    ? _passage!.reference
                    : _conversation?.title ?? 'Ask',
                overflow: TextOverflow.ellipsis,
              ),
            )
          : null,
      // The composer floats over the transcript rather than standing on it, so
      // the last answer passes behind it instead of being cut off at it.
      extendBody: true,
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Both of these belong to the composer rather than to the transcript:
          // they are about the question being asked, not about what has already
          // been said, and they travel with the bar when the keyboard lifts it.
          if (_gaps.isNotEmpty && !_isLoading)
            // Flexible, and scrolling inside: at the largest font size on the
            // narrowest phone this notice is taller than the display on its
            // own, and a Column that cannot give way answers that by pushing
            // the composer off the bottom of the screen — which leaves the
            // reader being told their library is thin with no way to ask
            // anything else. The notice yields; the composer never does.
            Flexible(
              child: SingleChildScrollView(
                child: _CoverageNotice(
                  gaps: _gaps,
                  onInstalled: () {
                    final question = _gapQuestion;
                    setState(() {
                      _gaps = const [];
                      _gapQuestion = null;
                    });
                    if (question != null) _sendMessage(question: question);
                  },
                ),
              ),
            ),

          if (_isLoading)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  // Expanded rather than a Spacer after a free-sized Text:
                  // at the largest font size the label and the button together
                  // are wider than a 320 px phone, and it was the label that
                  // won — pushing Stop off the edge, which is the one control
                  // here that has to stay reachable.
                  Expanded(
                    child: Text(
                      _cancelled ? 'Stopping…' : 'Thinking…',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: _cancelled ? null : _stopGenerating,
                    child: const Text('Stop'),
                  ),
                ],
              ),
            ),

          if (_passage == null &&
              _messages.isEmpty &&
              !_isLoading &&
              _draftReference != null)
            _PinReferenceChip(
              reference: _draftReference!,
              onPin: () => _pinReference(_draftReference!),
            ),
          LibraryScopeBar(
            scope: _scope,
            onChanged: keepWithin,
          ),
          FloatingComposer(
            controller: _messageController,
            hintText: _passage != null
                ? 'Ask about this passage…'
                : _scope != null
                    ? 'Ask within ${_scope!.name}…'
                    : 'Ask a theological question…',
            enabled: !_isLoading,
            trailingIcon: AppIcons.send,
            onSubmit: () => _sendMessage(),
          ),
        ],
      ),
      body: Builder(
        // Inside the body, so the MediaQuery carrying the composer's height is
        // the one in scope. See [floatingBottomInset].
        builder: (context) => Column(
          children: [
            if (_passage != null)
              _PassageBanner(passage: _passage!, within: _scope?.name),
            Expanded(
              child: _restoring
                  ? const SizedBox.shrink()
                  : _messages.isEmpty
                      ? _buildEmptyState(context)
                      : Stack(
                          children: [
                            NotificationListener<ScrollNotification>(
                              onNotification: _onScrollNotification,
                              child: ListView.builder(
                                controller: _scrollController,
                                // Dragging the transcript puts the keyboard away. On
                                // iOS there is otherwise no gesture that does, and a
                                // multi-line composer's return key inserts rather than
                                // dismisses — so the keyboard could sit there taking
                                // half the screen with nothing to tap.
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                // Held to the Quiet measure on a wide window, so an
                                // answer reads at a book's line length.
                                padding: EdgeInsets.fromLTRB(
                                  16 +
                                      quietExtraInset(
                                          MediaQuery.sizeOf(context).width),
                                  topInset,
                                  16 +
                                      quietExtraInset(
                                          MediaQuery.sizeOf(context).width),
                                  floatingBottomInset(context),
                                ),
                                itemCount: _messages.length,
                                itemBuilder: (context, index) {
                                  return _MessageBubble(
                                    message: _messages[index],
                                    // Said once per thread, under the first answer a
                                    // model actually wrote. On every answer it becomes
                                    // furniture people stop reading; never is worse.
                                    showsDisclaimer: index == _disclaimerIndex,
                                    streaming: _isLoading &&
                                        index == _messages.length - 1,
                                  );
                                },
                              ),
                            ),
                            // Only while there is something to miss. Scrolling
                            // back by hand through an answer that is still
                            // growing is the one thing that got harder when the
                            // transcript stopped dragging the reader along.
                            if (!_followTail && _isLoading)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: floatingBottomInset(context) + 8,
                                child: Center(
                                  child: _JumpToLatestButton(
                                    onTap: () {
                                      setState(_tail.reattach);
                                      _scrollToBottom(force: true);
                                    },
                                  ),
                                ),
                              ),
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }

  /// The opening screen. With a passage selected the prompts are about *it*,
  /// because a reader who has just tapped three verses and pressed the sparkle
  /// has a question about those verses, not about the Nicene Creed.
  /// [context] must come from inside the scaffold body: the prompts are centred
  /// in the space the composer leaves, not in the whole screen, or they sit
  /// behind it.
  Widget _buildEmptyState(BuildContext context) {
    final anchored = _passage != null;
    final scope = _scope;
    final suggestions = anchored
        ? const [
            'What does this passage mean?',
            'What is the historical context?',
            'How have different traditions read this?',
            'Where else does Scripture say this?',
          ]
        // Kept inside one author or work, the general questions would ask
        // Calvin what Augustine said.
        : scope != null
            ? _suggestionsWithin(scope)
            : const [
                'What is the Trinity?',
                'Compare views on baptism',
                'What did Augustine say about grace?',
                'Explain the Nicene Creed',
              ];

    final theme = Theme.of(context);
    // The question is the page's title, set in the display serif as Home's
    // greeting is, and then the prompts, with nothing in between: no
    // illustration and no explanation.
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, 0, 24, floatingBottomInset(context)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                anchored
                    ? 'Ask about this passage'
                    : 'What would you like to ask?',
                style: theme.textTheme.headlineMedium
                    ?.copyWith(color: theme.colorScheme.onSurface),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 28),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final suggestion in suggestions)
                    _SuggestionChip(suggestion, onTap: _submitSuggestion),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static List<String> _suggestionsWithin(LibraryScope scope) =>
      scope.kind == LibraryScopeKind.author
          ? [
              'What does ${scope.name} teach about grace?',
              'How does ${scope.name} describe faith?',
              'What does ${scope.name} say about prayer?',
              'What does ${scope.name} say about Scripture?',
            ]
          : const [
              'What is this work about?',
              'What does it teach about grace?',
              'How does it describe faith?',
              'What does it say about prayer?',
            ];

  /// Whether the reader allows sending questions to [request]'s service.
  void _submitSuggestion(String text) {
    _messageController.text = text;
    _sendMessage();
  }
}

/// "Pin Romans 3:28": offered over the composer while the question being
/// typed names a passage of Scripture and nothing is pinned yet.
class _PinReferenceChip extends StatelessWidget {
  final ScriptureReference reference;
  final VoidCallback onPin;

  const _PinReferenceChip({required this.reference, required this.onPin});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: theme.colorScheme.surface,
        shape: StadiumBorder(
          side: BorderSide(color: theme.dividerColor, width: 0.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPin,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.push_pin_outlined,
                    size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Text(
                  'Pin ${reference.display}',
                  style: theme.textTheme.labelLarge
                      ?.copyWith(color: theme.colorScheme.primary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The passage a conversation is about, kept in view above it.
///
/// Pinned rather than folded into the first message, because the reader will
/// ask several questions in a row and the text has to still be there for the
/// third one. Collapsed to three lines: it is a reminder of what is being
/// discussed, not the reading surface.
class _PassageBanner extends StatelessWidget {
  final PinnedPassage passage;

  /// The author or work answers are kept to beside it, when one is chosen.
  final String? within;

  const _PassageBanner({required this.passage, this.within});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: QuietQuoted(
        compact: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      if (passage.reference.isNotEmpty) passage.reference,
                      if ((passage.sourceTitle ?? '').isNotEmpty)
                        passage.sourceTitle!,
                    ].join(' · '),
                    style: text.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                InkWell(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          ContentDetailScreen(contentId: passage.contentUnitId),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('Open',
                        style:
                            text.labelSmall?.copyWith(color: scheme.primary)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              passage.quote,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall?.copyWith(height: 1.4),
            ),
            // Two choices the reader made at different times, so what they
            // come to together is said.
            if (within != null) ...[
              const SizedBox(height: 6),
              Text(
                'Answers use this passage and $within.',
                style:
                    text.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One cited passage, showing which tradition it speaks for and whether its
/// text can be traced to a published source.
///
/// Replaces a row of bare title chips. Those were honest about *what* was
/// quoted and silent about everything that makes a quotation checkable — which
/// tradition it represents, who wrote it, and whether anyone can go and read
/// the original.
class _CitationTile extends StatelessWidget {
  final int index;
  final Citation citation;

  const _CitationTile({required this.index, required this.citation});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ContentDetailScreen(contentId: citation.contentId),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 22,
              child: Text('[$index]',
                  style: text.labelSmall?.copyWith(color: scheme.primary)),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(citation.source,
                            style: text.bodySmall
                                ?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      // How much weight it bears as the source of the line
                      // the question quoted.
                      if (citation.match != null) ...[
                        const SizedBox(width: 8),
                        QuoteMatchLabel(citation.match!),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (citation.askedAbout)
                        _Badge(
                          label: 'Asked about',
                          background: scheme.surfaceContainerHighest,
                          foreground: scheme.onSurfaceVariant,
                        ),
                      if (citation.tradition != null &&
                          citation.tradition!.isNotEmpty)
                        _Badge(
                          label: citation.tradition!,
                          background: scheme.secondaryContainer,
                          foreground: scheme.onSecondaryContainer,
                        ),
                      if (citation.author != null &&
                          citation.author!.isNotEmpty)
                        Text(citation.author!,
                            style: text.labelSmall
                                ?.copyWith(color: scheme.onSurfaceVariant)),
                      if (!citation.isTraceable)
                        // Said plainly rather than hidden. A reader comparing
                        // traditions is entitled to know which quotations they
                        // can go and check and which they cannot.
                        _Badge(
                          label: 'origin not recorded',
                          background: scheme.errorContainer,
                          foreground: scheme.onErrorContainer,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 16, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}

/// "Is this quote real?" above an answer whose question quoted a line: the
/// verdict Search would give, the source's own words, and a tap to open them.
class _AskVerdictCard extends StatelessWidget {
  final AskQuoteVerdict verdict;
  final List<Citation> citations;

  const _AskVerdictCard({required this.verdict, required this.citations});

  @override
  Widget build(BuildContext context) {
    final index = verdict.citation;
    final holder = verdict.found && index != null && index < citations.length
        ? citations[index]
        : null;
    return QuoteVerdictCard(
      verdict: verdict.verdict,
      words: holder == null ? null : verdict.words,
      author: holder?.author,
      sourceTitle: holder?.source,
      within: verdict.within,
      onOpen: holder == null
          ? null
          : () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      ContentDetailScreen(contentId: holder.contentId),
                ),
              ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;

  const _Badge({
    required this.label,
    required this.background,
    required this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(color: foreground, fontSize: 10),
      ),
    );
  }
}

/// Tells the reader that the answer they just received was drawn from a
/// fraction of the available sources — and closes the gap in place.
///
/// This exists because splitting the corpus made a new failure reachable: the
/// app can only search text it holds, so a library without the fathers answers
/// a question about the Eucharist from confessions alone — fluent, cited, and
/// drawn from under a tenth of what has been written on it.
///
/// It downloads here rather than linking to Browse. Sending someone to
/// another screen to fix a problem they did not know they had, and expecting
/// them to come back and retype the question, is most of a feature: the answer
/// is the point, and it should arrive on its own once the collection lands.
class _CoverageNotice extends StatefulWidget {
  final List<PackSuggestion> gaps;

  /// Called once the missing collection is installed, so the question that
  /// prompted the notice can be answered again.
  final VoidCallback onInstalled;

  const _CoverageNotice({required this.gaps, required this.onInstalled});

  @override
  State<_CoverageNotice> createState() => _CoverageNoticeState();
}

class _CoverageNoticeState extends State<_CoverageNotice> {
  bool _busy = false;
  String? _error;

  PackSuggestion get _gap => widget.gaps.first;

  /// The collection to install, if the catalogue has been fetched.
  ///
  /// It may not have been. The notice is built from a catalogue bundled with
  /// the app precisely so it works offline, while the manifest is a separate
  /// network call — so the gap can always be described even when the fix
  /// cannot yet be offered.
  Collection? _collection(PackProvider packs) {
    final manifest = packs.manifest;
    if (manifest == null) return null;
    for (final collection in manifest.collections) {
      if (collection.id == _gap.packId) return collection;
    }
    return null;
  }

  Future<void> _install() async {
    final packs = context.read<PackProvider>();
    setState(() {
      _busy = true;
      _error = null;
    });

    // Fetch the catalogue if this is the first time it has been needed.
    if (packs.manifest == null) await packs.refresh();
    if (!mounted) return;

    final collection = _collection(packs);
    if (collection == null) {
      setState(() {
        _busy = false;
        _error = 'That collection could not be reached.';
      });
      return;
    }

    final failure = await packs.install(collection);
    if (!mounted) return;

    if (failure != null) {
      setState(() {
        _busy = false;
        _error = failure;
      });
      return;
    }
    widget.onInstalled();
  }

  @override
  Widget build(BuildContext context) {
    final packs = context.watch<PackProvider>();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    final collection = _collection(packs);
    final size = collection == null ? null : packs.bytesToInstall(collection);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline,
                  size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_gap.explanation, style: text.bodySmall),
                    const SizedBox(height: 2),
                    Text(
                      'This answer draws only on what you have installed.',
                      style: text.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 4),
                      Text(_error!,
                          style: text.bodySmall?.copyWith(color: scheme.error)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (_busy) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: packs.progressOf(_gap.packId) > 0
                  ? packs.progressOf(_gap.packId)
                  : null,
            ),
            const SizedBox(height: 6),
            Text(
              'Downloading — your question will be answered again '
              'automatically.',
              style: text.labelSmall,
            ),
          ] else
            // Wrap, not Row: the install label carries both a collection name
            // and a byte count, and long names on a narrow phone push the pair
            // past the notice's width. Wrapping to a second line is the only
            // option that neither truncates the size nor hides the button.
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const BrowseScreen()),
                    ),
                    child: const Text('Browse library'),
                  ),
                  FilledButton.tonal(
                    onPressed: _install,
                    // The size is shown on the button because this is an
                    // unsolicited suggestion to spend someone's data.
                    child: Text(
                      size == null
                          ? 'Add ${packs.nameOf(_gap.packId)}'
                          : 'Add ${packs.nameOf(_gap.packId)} · '
                              '${formatBytes(size)}',
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SuggestionChip extends StatelessWidget {
  final String text;
  final Function(String)? onTap;

  const _SuggestionChip(this.text, {this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // A quiet pill: the page's cell colour, a hairline, the question in the
    // ordinary ink. Material's chip is heavier than anything else on the page.
    return Material(
      color: theme.colorScheme.surface,
      shape: StadiumBorder(
        side: BorderSide(color: theme.dividerColor, width: 0.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap == null ? null : () => onTap!(text),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Text(
            text,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onSurface),
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final ChatMessage message;

  /// Whether this message carries the once-per-thread reliability caveat.
  final bool showsDisclaimer;

  /// Still arriving: the last answer while a model is writing it.
  final bool streaming;

  const _MessageBubble({
    required this.message,
    this.showsDisclaimer = false,
    this.streaming = false,
  });

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final verdict = isUser ? null : message.citations?.firstOrNull?.quoteCheck;

    // The reader's question sits in a soft control-coloured bubble at the
    // right; the answer is not a bubble at all but text on the page, set in
    // the reading face, because it is something to read rather than a reply
    // in a chat.
    final reading = theme.textTheme.bodyLarge?.copyWith(
      fontFamily: kReadingFontFamily,
      fontSize: 17,
      height: 1.6,
      color: scheme.onSurface,
    );
    final bubble = Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.symmetric(vertical: isUser ? 10 : 6),
        padding: isUser
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 11)
            : const EdgeInsets.symmetric(vertical: 4),
        constraints: BoxConstraints(
          maxWidth: isUser
              ? MediaQuery.of(context).size.width * 0.8
              : double.infinity,
        ),
        decoration: isUser
            ? BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(20),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The library's answer to a quoted line leads the model's: it is
            // what the reader asked, and it is checked, not written.
            if (verdict != null) ...[
              _AskVerdictCard(verdict: verdict, citations: message.citations!),
              const SizedBox(height: 16),
            ],
            if (isUser)
              Text(message.text,
                  style: theme.textTheme.bodyLarge
                      ?.copyWith(color: scheme.onSurface))
            else
              MarkdownBody(
                data: message.text,
                styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
                  p: reading,
                  listBullet: reading,
                  blockquote: reading?.copyWith(fontStyle: FontStyle.italic),
                  pPadding: const EdgeInsets.only(bottom: 4),
                ),
              ),
            if (!isUser && !streaming)
              _UnsupportedCitationsNotice(message: message),
            if (context.watch<SettingsProvider>().showCitations &&
                message.citations != null &&
                message.citations!.isNotEmpty) ...[
              const SizedBox(height: 16),
              const QuietLabel('Sources', padding: EdgeInsets.only(bottom: 4)),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: message.citations!
                    .asMap()
                    .entries
                    .map((entry) => _CitationTile(
                          index: entry.key + 1,
                          citation: entry.value,
                        ))
                    .toList(),
              ),
            ],
          ],
        ),
      ),
    );

    if (!showsDisclaimer) return bubble;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [bubble, const _ModelCaveat()],
    );
  }
}

/// Said under an answer that cites a source number it was never given, as in
/// "[7]" over six sources (see [CitationCheck]).
///
/// Shown whether or not the source list is, and in the caution amber rather
/// than the error colour: the answer may still be useful, but the reader
/// should know which statements nothing in the library backs. Waits for the
/// answer to finish, so it doesn't flicker in and out while one arrives.
class _UnsupportedCitationsNotice extends StatelessWidget {
  final ChatMessage message;

  const _UnsupportedCitationsNotice({required this.message});

  @override
  Widget build(BuildContext context) {
    final count = message.citations?.length ?? 0;
    final notice = message.generated
        ? CitationCheck.notice(
            CitationCheck.outOfRange(message.text, count), count)
        : null;
    if (notice == null) return const SizedBox.shrink();
    final caution = cautionColor(Theme.of(context).brightness);

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.warning_amber_rounded, size: 15, color: caution),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              notice,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: caution, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

/// Said once per conversation, under the first answer a model wrote.
///
/// The app's whole claim is that an answer can be checked, and the citations
/// under every answer are what make that possible — so this points at them
/// rather than being a generic disclaimer. Stated once and quietly: a warning
/// repeated under every answer stops being read, which leaves the app both
/// noisier and no more honest.
class _ModelCaveat extends StatelessWidget {
  const _ModelCaveat();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8, right: 24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 13, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Answers are written by a language model and can be wrong or '
              'misattributed. Check them against the sources cited.',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.35,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class ChatMessage {
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final List<Citation>? citations;

  /// Written by a language model, rather than composed by the app.
  final bool generated;

  ChatMessage({
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.citations,
    this.generated = false,
  });

  factory ChatMessage.fromStored(StoredMessage stored) => ChatMessage(
        text: stored.text,
        isUser: stored.isUser,
        timestamp: stored.createdAt,
        generated: stored.generated,
        citations: stored.citations.isEmpty
            ? null
            : stored.citations.map(Citation.fromJson).toList(),
      );
}

/// A way back to the end of a streaming answer.
///
/// Exists because following was made conditional: once the reader scrolls up to
/// read the start of a long answer, nothing brings them back, and on a phone
/// that is a lot of dragging past text that is still growing. Shown only while
/// an answer is arriving and only when they have actually scrolled away — a
/// permanent button would be clutter, since the transcript follows on its own
/// the rest of the time.
class _JumpToLatestButton extends StatelessWidget {
  final VoidCallback onTap;

  const _JumpToLatestButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      shape: StadiumBorder(
        side: BorderSide(color: scheme.primary.withValues(alpha: 0.45)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.arrow_downward, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                'Jump to latest',
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(color: scheme.onSecondaryContainer),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [AskQuoteCheck.plan] for one question. Top level, for [compute].
AskQuotePlan _planQuote(
        ({
          String question,
          List<Map<String, dynamic>> retrieved,
          List<Map<String, dynamic>>? lookup,
          ({int id, String content})? pinned,
          List<String> known,
          String? within,
        }) input) =>
    AskQuoteCheck.plan(
      question: input.question,
      retrieved: input.retrieved,
      lookup: input.lookup,
      pinned: input.pinned,
      known: input.known,
      within: input.within,
    );
