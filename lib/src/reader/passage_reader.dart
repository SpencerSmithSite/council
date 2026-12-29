import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../screens/chat_screen.dart';
import '../screens/note_editor_screen.dart';
import '../services/annotation_service.dart';
import '../services/chat_history_service.dart';
import '../services/proof_texts.dart';
import '../theme/app_theme.dart';
import '../theme/highlight_colours.dart';
import '../widgets/proof_text_sheet.dart';
import 'annotation_anchors.dart';
import 'passage_action_bar.dart';
import 'passage_segments.dart';

/// A passage that can be marked up.
///
/// Tapping a verse selects it; tapping more extends the selection; a toolbar
/// rises from the bottom offering everything that can be done with what has
/// been picked. This replaces the platform's own text selection, which sounds
/// like a loss and is not: dragging a handle across three verses on a phone is
/// fiddly and imprecise, and the units a reader actually wants — this verse,
/// these three verses — are exactly the ones the corpus already knows about.
///
/// Highlights are loaded on open and re-read after every change, so two
/// screens showing the same passage cannot drift apart.
class PassageReader extends StatefulWidget {
  final int contentUnitId;
  final String content;
  final String? unitTitle;
  final String? sourceTitle;

  /// The base style for the passage's text. The verse numbers and the
  /// highlight washes are derived from it.
  final TextStyle? style;

  /// How far above the bottom of the screen the toolbar floats. Raised by
  /// screens that keep something of their own down there — the reader's pager —
  /// so the toolbar sits above it rather than on top of it.
  final double toolbarBottomInset;

  /// How the work cites Scripture: its citations are then in the accent, and a
  /// tap on one opens the verse. Null where they aren't to be tapped.
  final ProofTextStyle? proofTexts;

  /// The words read-aloud is saying, as offsets into [content], marked in the
  /// accent and kept on screen as they move.
  final int? speakingStart;
  final int? speakingEnd;

  /// Verses to mark and scroll to when the passage opens: the ones a
  /// reference typed into Search named ("Romans 3:28"). `last` null marks to
  /// the end. The marks go once the reader starts selecting.
  final ({int first, int? last})? markedVerses;

  /// Opens the verse sheet on a verse, by its number and words. Null where
  /// the passage isn't a chapter of a Bible the index numbers.
  final Future<void> Function(int verse, String words)? onStudyVerse;

  const PassageReader({
    super.key,
    required this.contentUnitId,
    required this.content,
    this.unitTitle,
    this.sourceTitle,
    this.style,
    this.toolbarBottomInset = 24,
    this.proofTexts,
    this.speakingStart,
    this.speakingEnd,
    this.markedVerses,
    this.onStudyVerse,
  });

  @override
  State<PassageReader> createState() => _PassageReaderState();
}

class _PassageReaderState extends State<PassageReader> {
  final _annotations = AnnotationService();

  late SegmentedPassage _passage;
  List<TapGestureRecognizer> _recognizers = const [];
  List<Highlight> _highlights = const [];
  int _highlightLoads = 0;
  final Set<int> _selected = {};

  /// The Scripture cited here, and a recognizer for each.
  List<ProofText> _proofs = const [];
  List<TapGestureRecognizer> _proofRecognizers = const [];

  OverlayEntry? _toolbar;

  /// False while a route of our own is up in front of the reader. The toolbar
  /// is an overlay entry, which sits above every route the navigator pushes,
  /// so it has to stand down rather than cover what it opened.
  bool _toolbarVisible = true;

  /// False while anything else is up in front of the page the passage is on,
  /// such as the screen's own Contents. The toolbar would cover that too.
  bool _onTop = true;

  /// The text, to find where the words being read aloud are laid out.
  final _textKey = GlobalKey();

  /// Where the words being read aloud start and end in the laid-out text,
  /// found while building the spans.
  TextSelection? _speakingDisplay;

  /// Whether [PassageReader.markedVerses] are still shown: until the reader
  /// first selects, when they have done their job.
  bool _marksShown = true;

  /// Where the marked verses start and end in the laid-out text.
  TextSelection? _markedDisplay;

  @override
  void initState() {
    super.initState();
    _parse();
    _loadHighlights();
    if (widget.markedVerses != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealMarked());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (onTop == _onTop) return;
    _onTop = onTop;
    // The overlay is above this in the tree, so not while the tree is built.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _toolbar?.markNeedsBuild());
  }

  @override
  void didUpdateWidget(PassageReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.speakingStart != widget.speakingStart &&
        widget.speakingStart != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealSpeaking());
    }
    if (oldWidget.content != widget.content ||
        oldWidget.contentUnitId != widget.contentUnitId) {
      // A new section: nothing from the old one may survive, least of all a
      // selection whose indices now point at different words.
      _clearSelection();
      _parse();
      _loadHighlights();
    } else if (oldWidget.proofTexts != widget.proofTexts) {
      _findProofs();
    }
  }

  @override
  void dispose() {
    _removeToolbar();
    for (final recognizer in _proofRecognizers) {
      recognizer.dispose();
    }
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  void _parse() {
    _passage = segmentPassage(widget.content);
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    // One recognizer per segment, made once. Rebuilding them on every frame
    // would mean disposing a recognizer that may be mid-gesture.
    _recognizers = [
      for (final segment in _passage.segments)
        TapGestureRecognizer()..onTap = () => _toggle(segment.index),
    ];
    _findProofs();
  }

  void _findProofs() {
    for (final recognizer in _proofRecognizers) {
      recognizer.dispose();
    }
    final style = widget.proofTexts;
    _proofs =
        style == null ? const [] : ProofTexts.find(widget.content, style);
    _proofRecognizers = [
      for (final proof in _proofs)
        TapGestureRecognizer()..onTap = () => _openProof(proof),
    ];
  }

  /// Opens the verse. While something is selected a tap goes on selecting, as
  /// it does on the words around: the toolbar is up, and the reader is
  /// choosing a passage rather than looking one up.
  void _openProof(ProofText proof) {
    if (_selected.isNotEmpty) {
      for (final segment in _passage.segments) {
        if (segment.overlaps(proof.start, proof.end)) {
          return _toggle(segment.index);
        }
      }
    }
    showProofTextSheet(context, proof: proof, style: widget.proofTexts!);
  }

  /// Selects the piece under a long press. A tap does it anywhere else; this is
  /// for a paragraph that is all citations, like the proofs under an article.
  void _selectAt(Offset position) {
    final paragraph = _textKey.currentContext?.findRenderObject();
    if (paragraph is! RenderParagraph) return;
    final at = paragraph
        .getPositionForOffset(paragraph.globalToLocal(position))
        .offset;
    var laidOut = 0;
    for (final segment in _passage.segments) {
      if (segment.index > 0) {
        laidOut += _passage.kind == SegmentKind.verse ? 1 : 2;
      }
      if (segment.number != null) {
        laidOut += '${segment.number}\u2009'.length;
      }
      laidOut += segment.text.length;
      if (at <= laidOut) {
        if (!_selected.contains(segment.index)) _toggle(segment.index);
        return;
      }
    }
  }

  /// The citations in [segment], as (from, to) in its text, with the place of
  /// each in [_proofs]. One that a sentence's end runs through ("Rom. |
  /// XII. 3") is in both pieces.
  List<(int, int, int)> _proofsIn(PassageSegment segment, int textStart) => [
        for (final (i, proof) in _proofs.indexed)
          if (proof.start < segment.end && proof.end > textStart)
            (
              (proof.start - textStart).clamp(0, segment.text.length),
              (proof.end - textStart).clamp(0, segment.text.length),
              i,
            ),
      ];

  /// [segment] with its citations in the accent. Each opens its verse and is
  /// read out in full ("Romans 3:28" for "Rom. iii. 28"); the words between
  /// select the segment, as everywhere. [said] holds the citations read out so
  /// far on the page: one in two pieces, or two segments, is read out once.
  TextSpan _withProofs(PassageSegment segment, List<(int, int, int)> proofs,
      {required TextStyle style,
      required int from,
      required int to,
      required Paint spoken,
      required Color accent,
      required Set<int> said}) {
    final text = segment.text;
    // Everywhere the style or the tap changes.
    final cuts = {
      0,
      text.length,
      for (final (start, end, _) in proofs) ...[start, end],
      if (from >= 0 && to > from) ...[from, to],
    }.toList()
      ..sort();
    // Where a screen reader is on, the commas between citations aren't stops.
    final reader = MediaQuery.accessibleNavigationOf(context);
    final pieces = <InlineSpan>[];
    for (var n = 0; n + 1 < cuts.length; n++) {
      final (start, end) = (cuts[n], cuts[n + 1]);
      final words = text.substring(start, end);
      var shown = from >= 0 && start >= from && end <= to
          ? style.copyWith(background: spoken)
          : style;
      final index = proofs
          .where((p) => start >= p.$1 && end <= p.$2)
          .map((p) => p.$3)
          .firstOrNull;
      if (index != null) {
        shown = shown.copyWith(color: accent);
        final isFirst = said.add(index);
        pieces.add(TextSpan(
          text: words,
          style: shown,
          recognizer: reader && !isFirst ? null : _proofRecognizers[index],
          semanticsLabel: isFirst ? _proofs[index].label : '',
        ));
        continue;
      }
      final silent = !_hasWords.hasMatch(words);
      pieces.add(TextSpan(
        text: words,
        style: shown,
        recognizer:
            reader && silent ? null : _recognizers[segment.index],
        semanticsLabel: start == 0 && segment.number != null
            ? '${_passage.noun(1)} ${segment.number}. $words'
            : silent
                ? ''
                : null,
      ));
    }
    return TextSpan(children: pieces);
  }

  static final _hasWords = RegExp(r'[\p{L}\p{N}]', unicode: true);

  Future<void> _loadHighlights() async {
    // The newest read wins: one begun before a mark was made or cleared must
    // not put the page back as it was.
    final load = ++_highlightLoads;
    final unit = widget.contentUnitId;
    try {
      final highlights = await anchoredHighlights(
        _annotations,
        contentUnitId: unit,
        passage: _passage,
        content: widget.content,
      );
      if (mounted && load == _highlightLoads) {
        setState(() => _highlights = highlights);
      }
    } catch (e) {
      // The passage is still there to read; its marks are still stored.
      debugPrint('Highlights of $unit could not be read: $e');
      if (!mounted || load != _highlightLoads) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content: Text("Your highlights here couldn't be shown. They are still "
            'saved.'),
      ));
    }
  }

  /// Where the page shows [highlight], or null when its quote is no longer in
  /// the passage. Such a mark is left alone by what is done to the words its
  /// old offsets fall on.
  (int, int)? _placeOf(Highlight highlight) =>
      switch (
          PassageAnchors(_passage, widget.content).locateHighlight(highlight)) {
        AnchorInPlace() => (highlight.charStart, highlight.charEnd),
        AnchorMoved(:final start, :final end) => (start, end),
        AnchorLost() => null,
      };

  // ------------------------------------------------------------------ selection

  void _toggle(int index) {
    setState(() {
      _marksShown = false;
      if (!_selected.remove(index)) _selected.add(index);
    });
    if (_selected.isEmpty) {
      _removeToolbar();
    } else {
      _showToolbar();
    }
  }

  void _clearSelection() {
    _removeToolbar();
    if (_selected.isEmpty) return;
    if (mounted) {
      setState(_selected.clear);
    } else {
      _selected.clear();
    }
  }

  List<PassageSegment> get _selectedSegments {
    final indices = _selected.toList()..sort();
    return [for (final index in indices) _passage.segments[index]];
  }

  /// The span the selection covers, from the first selected piece to the last.
  ///
  /// A gap in the middle is swallowed deliberately: a highlight is a mark on
  /// the page, and a reader who picks verses 4 and 6 and colours them expects
  /// a continuous stripe rather than two. The quotation, unlike the mark, does
  /// show the gap.
  (int, int) get _selectedRange {
    final segments = _selectedSegments;
    return (segments.first.start, segments.last.end);
  }

  String get _reference => referenceFor(widget.unitTitle, _selectedSegments);

  String get _quote => quoteFor(_passage, _selected);

  bool get _selectionIsHighlighted {
    if (_selected.isEmpty) return false;
    final (start, end) = _selectedRange;
    return _highlights.any((h) => h.overlaps(start, end));
  }

  // -------------------------------------------------------------------- toolbar

  void _showToolbar() {
    if (_toolbar != null) {
      _toolbar!.markNeedsBuild();
      return;
    }
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;

    _toolbar = OverlayEntry(
      builder: (overlayContext) => Positioned(
        left: 0,
        right: 0,
        bottom: MediaQuery.of(overlayContext).padding.bottom +
            widget.toolbarBottomInset,
        child: Center(
          child: _toolbarVisible && _onTop
              // Seven actions are wider than a small phone: shrink them a
              // little rather than lose the last one off its edge.
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: PassageActionBar(
                      count: _selected.length,
                      noun: _passage.noun(_selected.length),
                      onDismiss: _clearSelection,
                      onCopy: _copy,
                      onShare: _share,
                      onNote: _note,
                      onAsk: _ask,
                      onHighlight: _pickHighlight,
                      onStudy: _studyVerse == null ? null : _study,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
    overlay.insert(_toolbar!);
  }

  void _removeToolbar() {
    _toolbar?.remove();
    _toolbar = null;
    _toolbarVisible = true;
  }

  void _setToolbarVisible(bool visible) {
    if (_toolbarVisible == visible) return;
    _toolbarVisible = visible;
    _toolbar?.markNeedsBuild();
  }

  // -------------------------------------------------------------------- actions

  /// The one verse selected, when the verse sheet can open on it.
  PassageSegment? get _studyVerse {
    if (widget.onStudyVerse == null || _selected.length != 1) return null;
    if (_passage.kind != SegmentKind.verse) return null;
    final segment = _selectedSegments.single;
    return segment.number == null ? null : segment;
  }

  /// Opens the verse sheet. The selection ends, as it does with every other
  /// action: the toolbar sits above every route, and the sheet leads to others.
  Future<void> _study() async {
    final verse = _studyVerse;
    if (verse == null) return;
    _clearSelection();
    await widget.onStudyVerse!(verse.number!, verse.text);
  }

  /// The passage as it should leave the app: the words, then where they came
  /// from. A quotation without its reference is the thing this whole app
  /// exists to stop happening.
  String get _shareableText {
    final attribution = [
      if (_reference.isNotEmpty) _reference,
      if ((widget.sourceTitle ?? '').isNotEmpty) widget.sourceTitle!,
    ].join(' · ');
    return attribution.isEmpty ? _quote : '$_quote\n\n— $attribution';
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _shareableText));
    if (!mounted) return;
    _announce('Copied');
    _clearSelection();
  }

  Future<void> _share() async {
    final text = _shareableText;
    final subject = _reference.isEmpty ? 'From Council' : _reference;

    // iPad and macOS anchor the share sheet to the control that opened it;
    // without an origin rect the sheet cannot be presented at all there.
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;

    _clearSelection();
    try {
      await SharePlus.instance.share(
        ShareParams(text: text, subject: subject, sharePositionOrigin: origin),
      );
    } catch (e) {
      if (mounted) _announce('Could not open the share sheet.');
    }
  }

  /// Opens the palette, with the toolbar out of the way for as long as it is
  /// up, and applies whatever came back.
  Future<void> _pickHighlight() async {
    _setToolbarVisible(false);
    final choice = await showHighlightSheet(
      context,
      count: _selected.length,
      noun: _passage.noun(_selected.length),
      hasHighlight: _selectionIsHighlighted,
    );
    if (!mounted) return;

    if (choice == null) {
      // Dismissed: the selection is still there, so the toolbar comes back.
      _setToolbarVisible(true);
      return;
    }

    // Either action ends the selection, which takes the toolbar with it.
    if (choice.isErase) {
      await _removeHighlight();
    } else {
      await _highlight(choice.colour!);
    }
  }

  /// Runs [change], or says [failure] and leaves the selection up to try
  /// again with. Null means it failed.
  Future<T?> _change<T extends Object>(
      Future<T> Function() change, String failure) async {
    try {
      return await change();
    } catch (e) {
      debugPrint('$failure $e');
      if (mounted) {
        _setToolbarVisible(true);
        _announce(failure);
      }
      return null;
    }
  }

  Future<void> _highlight(HighlightColour colour) async {
    final (start, end) = _selectedRange;
    final made = await _change(
      () => _annotations.addHighlight(
        contentUnitId: widget.contentUnitId,
        charStart: start,
        charEnd: end,
        colour: colour.id,
        quote: _quote,
        sourceTitle: widget.sourceTitle,
        unitTitle: widget.unitTitle,
        reference: _reference,
        placeOf: _placeOf,
      ),
      'The highlight couldn’t be saved.',
    );
    if (made == null || !mounted) return;
    _clearSelection();
    await _loadHighlights();
  }

  Future<void> _removeHighlight() async {
    final (start, end) = _selectedRange;
    final cleared = await _change(
      () => _annotations.removeHighlightsIn(
        contentUnitId: widget.contentUnitId,
        charStart: start,
        charEnd: end,
        placeOf: _placeOf,
      ),
      'The highlight couldn’t be removed.',
    );
    if (cleared == null || !mounted) return;
    _clearSelection();
    await _loadHighlights();
  }

  Future<void> _note() async {
    final (start, end) = _selectedRange;
    final note = await _change(
      () => _annotations.createNote(
        contentUnitId: widget.contentUnitId,
        charStart: start,
        charEnd: end,
        quote: _quote,
        sourceTitle: widget.sourceTitle,
        unitTitle: widget.unitTitle,
        reference: _reference,
      ),
      'The note couldn’t be saved.',
    );
    if (note == null || !mounted) return;
    _clearSelection();

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NoteEditorScreen(note: note, autofocus: true),
      ),
    );
  }

  Future<void> _ask() async {
    final passage = PinnedPassage(
      contentUnitId: widget.contentUnitId,
      quote: _quote,
      reference: _reference,
      sourceTitle: widget.sourceTitle,
    );
    _clearSelection();
    if (!mounted) return;

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(standalone: true, passage: passage),
      ),
    );
  }

  void _announce(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  // ------------------------------------------------------------------ rendering

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Literata whatever style the caller passes: scripture is read at length,
    // and a face drawn for long reading on screens is the point of it.
    final base =
        (widget.style ?? theme.textTheme.bodyLarge ?? const TextStyle())
            .copyWith(fontFamily: kReadingFontFamily);

    if (_passage.isEmpty) return const SizedBox.shrink();

    final wash = selectionWash(context);
    final separator = _passage.kind == SegmentKind.verse ? ' ' : '\n\n';

    final speakingStart = widget.speakingStart;
    final speakingEnd = widget.speakingEnd;
    final speakingPaint = Paint()
      ..color = theme.colorScheme.primary
          .withValues(alpha: theme.brightness == Brightness.dark ? 0.3 : 0.18);
    _speakingDisplay = null;
    // Code units laid out so far, to find the spoken words in the text.
    var laidOut = 0;

    final marked = _marksShown ? widget.markedVerses : null;
    final markColour = theme.colorScheme.primary
        .withValues(alpha: theme.brightness == Brightness.dark ? 0.24 : 0.12);
    _markedDisplay = null;
    var markStart = -1;

    final said = <int>{};
    final spans = <InlineSpan>[];
    for (final segment in _passage.segments) {
      if (segment.index > 0) {
        spans.add(TextSpan(text: separator, style: base));
        laidOut += separator.length;
      }

      final selected = _selected.contains(segment.index);
      final highlight = _highlightOn(segment);
      final number = segment.number;
      final isMarked = marked != null &&
          number != null &&
          number >= marked.first &&
          (marked.last == null || number <= marked.last!);
      if (isMarked && markStart < 0) markStart = laidOut;
      final background = selected
          ? wash
          : isMarked
              ? markColour
              : highlight == null
                  ? null
                  : HighlightColour.fromId(highlight.colour)
                      .resolve(theme.brightness);

      final style = background == null
          ? base
          : base.copyWith(background: Paint()..color = background);

      if (segment.number != null) {
        laidOut += '${segment.number}\u2009'.length;
        spans.add(TextSpan(
          text: '${segment.number} ',
          style: style.copyWith(
            fontSize: (base.fontSize ?? 16) * 0.72,
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.primary,
          ),
          recognizer: _recognizers[segment.index],
        ));
      }

      final semantics = segment.number == null
          ? null
          : '${_passage.noun(1)} ${segment.number}. ${segment.text}';
      // The words being read aloud, if they're in this segment: its text sits
      // at the end of its range, so offsets into the content map onto it.
      final textStart = segment.end - segment.text.length;
      final from = speakingStart == null
          ? -1
          : (speakingStart - textStart).clamp(0, segment.text.length);
      final to = speakingEnd == null
          ? -1
          : (speakingEnd - textStart).clamp(0, segment.text.length);
      if (from >= 0 && to > from) {
        _speakingDisplay = TextSelection(
            baseOffset: laidOut + from, extentOffset: laidOut + to);
      }
      final proofs = _proofsIn(segment, textStart);
      if (proofs.isNotEmpty) {
        spans.add(_withProofs(segment, proofs,
            style: style,
            from: from,
            to: to,
            spoken: speakingPaint,
            accent: theme.colorScheme.primary,
            said: said));
      } else if (from >= 0 && to > from) {
        final spoken = style.copyWith(background: speakingPaint);
        // Three runs of one segment. A tap is handled by the run it lands
        // on, so each carries the segment's recognizer; a verse's label goes
        // on the first, so a screen reader still says it once.
        final recognizer = _recognizers[segment.index];
        spans.add(TextSpan(children: [
          TextSpan(
            text: segment.text.substring(0, from),
            style: style,
            recognizer: recognizer,
            semanticsLabel: semantics,
          ),
          TextSpan(
            text: segment.text.substring(from, to),
            style: spoken,
            recognizer: recognizer,
            semanticsLabel: semantics == null ? null : '',
          ),
          TextSpan(
            text: segment.text.substring(to),
            style: style,
            recognizer: recognizer,
            semanticsLabel: semantics == null ? null : '',
          ),
        ]));
      } else {
        spans.add(TextSpan(
          text: segment.text,
          style: style,
          recognizer: _recognizers[segment.index],
          // Read out as one unit so a screen reader announces a verse at a
          // time rather than a wall of prose.
          semanticsLabel: semantics,
        ));
      }
      laidOut += segment.text.length;
      if (isMarked) {
        _markedDisplay =
            TextSelection(baseOffset: markStart, extentOffset: laidOut);
      }
    }

    final text = Text.rich(
      TextSpan(children: spans),
      key: _textKey,
      style: base,
    );
    if (_proofs.isEmpty) return text;
    return GestureDetector(
      // TalkBack's double-tap and hold is a long press at the spot it is on,
      // so it reaches this without another action on the whole page.
      excludeFromSemantics: true,
      onLongPressStart: (press) => _selectAt(press.globalPosition),
      child: text,
    );
  }

  /// Scrolls the marked verses to near the top of the page, where a reader
  /// who asked for "Romans 3:28" starts reading.
  void _revealMarked() {
    final selection = _markedDisplay;
    final paragraph = _textKey.currentContext?.findRenderObject();
    if (!mounted || selection == null || paragraph is! RenderParagraph) return;
    final boxes = paragraph.getBoxesForSelection(selection);
    if (boxes.isEmpty) return;
    final rect = boxes.first.toRect();
    final viewport = RenderAbstractViewport.maybeOf(paragraph);
    final scrollable = Scrollable.maybeOf(context);
    if (viewport == null || scrollable == null) return;
    final position = scrollable.position;
    final target = viewport
        .getOffsetToReveal(paragraph, 0.2, rect: rect)
        .offset
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    position.animateTo(
      target,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeInOut,
    );
  }

  /// Scrolls the words being read aloud into view, if they've left it.
  void _revealSpeaking() {
    final selection = _speakingDisplay;
    final paragraph = _textKey.currentContext?.findRenderObject();
    if (!mounted || selection == null || paragraph is! RenderParagraph) return;
    final boxes = paragraph.getBoxesForSelection(selection);
    if (boxes.isEmpty) return;
    var rect = boxes.first.toRect();
    for (final box in boxes.skip(1)) {
      rect = rect.expandToInclude(box.toRect());
    }
    // Room above and below, so the line isn't read at the very edge or
    // under the player floating at the foot of the page.
    paragraph.showOnScreen(
      rect: rect.inflate(96),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );
  }

  /// The highlight covering [segment], if any. The last match wins, so a mark
  /// made later paints over one made earlier.
  Highlight? _highlightOn(PassageSegment segment) {
    Highlight? found;
    for (final highlight in _highlights) {
      if (segment.overlaps(highlight.charStart, highlight.charEnd)) {
        found = highlight;
      }
    }
    return found;
  }
}
