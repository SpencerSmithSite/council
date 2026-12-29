import CouncilCore
import Foundation
import Observation
import os

/// One Ask tab's conversation: the transcript on screen, the thread it is
/// stored as, the pinned passage, and the answer in flight.
///
/// The state and send flow of `ChatScreenState` in
/// lib/src/screens/chat_screen.dart, kept apart from `ChatView` so the view is
/// only layout. The order of `send` is Flutter's `_sendMessage` /
/// `_streamAnswer` step for step; the streaming itself is CouncilCore's
/// `Generation`, which is where the Dart screen's three stream bugs were
/// fixed (see its doc comment).
///
/// Every method takes the `AppModel` it works against instead of holding
/// one, because the view creates this as `@State`, before the environment is
/// readable.
///
/// ## The epoch
///
/// Starting a new thread or opening an older one while an answer is on its
/// way replaces the transcript under it. Each of those bumps `epoch`; a send
/// remembers the epoch it started in and, once it has changed, stops touching
/// the screen. What it produces is still stored, against the conversation the
/// question was asked in (Flutter's `_persistMessage(thread, …)`), so an
/// answer abandoned mid-stream is there when the reader goes back. Flutter
/// guarded only the streamed answer this way; here the "nothing found" and
/// "backend unavailable" replies are guarded too, since they also arrive
/// after awaits during which the reader may have moved on.
@Observable @MainActor
final class ChatSession {
    /// A message as the transcript shows it (Flutter's `ChatMessage`).
    struct Message: Identifiable, Equatable {
        let id = UUID()
        var text: String
        let isUser: Bool
        var citations: [Citation]
        /// Written by a language model rather than by the app; carries the
        /// reliability caveat when it is the first such message in the thread.
        let generated: Bool

        init(text: String, isUser: Bool, citations: [Citation] = [], generated: Bool = false) {
            self.text = text
            self.isUser = isUser
            self.citations = citations
            self.generated = generated
        }

        init(stored: StoredMessage) {
            self.init(text: stored.text, isUser: stored.isUser, citations: stored.citations,
                      generated: stored.generated)
        }
    }

    private(set) var messages: [Message] = []
    /// The stored thread being written to. Nil until the first question: the
    /// thread is created then, so glancing at Ask and leaving doesn't litter
    /// the history.
    private(set) var conversation: Conversation?
    /// The passage this thread is about: from the reader's Ask, or restored
    /// with a conversation from the history.
    private(set) var passage: PinnedPassage?
    /// A question is being answered: Send is Stop, and another can't be sent.
    private(set) var isLoading = false

    /// The author or work answers are kept inside, or nil for the whole
    /// library: chosen with the glass control above the composer, or from
    /// the shelf's "Ask Within…". Kept across new conversations, as a filter
    /// is; the control says it is on, and its ✕ takes it off.
    var scope: LibraryScope?

    /// Collections that would have helped with the latest question and
    /// aren't installed, best first. Shown above the composer rather than in
    /// the answer, so it reads as a note about the library, not as something
    /// the sources say.
    private(set) var gaps: [PackSuggestion] = []
    /// The question the gaps are about, so it can be answered again once the
    /// missing collection arrives. Telling someone their answer was thin and
    /// then making them retype the question is most of a feature.
    private(set) var gapQuestion: String?
    /// Stop was pressed and the answer is winding down.
    private(set) var isStopping = false

    /// Moves when the transcript should go to its end whatever the reader was
    /// looking at: a question sent, a thread opened (Flutter's
    /// `_scrollToBottom(force: true)`).
    private(set) var jumpToEnd = 0
    /// Moves with each piece of a streaming answer and each reply the app
    /// adds; the view follows only if the reader is still at the end.
    private(set) var grew = 0

    /// The answer bubble being streamed into, if any.
    private(set) var streamingMessageID: Message.ID?

    /// A question held back until the reader allows sending it to a cloud
    /// AI they haven't been asked about yet (`CloudConsent`). `ChatView`
    /// asks; allowed, the question is sent again, and refused, it goes back
    /// into the composer.
    var pendingConsent: PendingConsent?

    struct PendingConsent: Identifiable {
        let id = UUID()
        let question: String
        let request: CloudConsent.Request
    }

    /// Something on screen couldn't be written to the history, so the reader
    /// is told rather than finding it missing later. Cleared with the thread.
    var notSaved: Bool { threadNotMade || canSaveAgain }
    /// What couldn't be written is still here to try again with.
    var canSaveAgain: Bool { conversation.map { stuckThreads.contains($0.id) } ?? false }
    /// The thread itself couldn't be started, so its first question isn't kept.
    private var threadNotMade = false
    private var stuckThreads: Set<Int> = []
    /// What is still to be written to the history, oldest first. A message
    /// waits here behind one that failed, so a thread is always kept in the
    /// order it was said.
    @ObservationIgnored private var unstored: [(message: Message, thread: Conversation)] = []
    @ObservationIgnored private var storing = false
    /// A thread chosen from the history couldn't be read. `ChatView` says so.
    var openFailed = false

    private var generation: Generation?
    private var epoch = 0
    /// Bumped by each request to show another thread, so one that takes longer
    /// to load can't land on top of one asked for after it.
    private var navigation = 0

    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "Chat")

    /// Which message carries the "a model wrote this" caveat: the first in
    /// the thread a model actually wrote. Derived rather than tracked, so it
    /// lands in the same place when the thread is reopened weeks later
    /// (Flutter's `_disclaimerIndex`).
    var caveatMessageID: Message.ID? {
        messages.first { !$0.isUser && $0.generated }?.id
    }

    // MARK: - Sending

    /// Asks `question`: Flutter's `_sendMessage`, then `_streamAnswer`.
    func send(_ question: String, app: AppModel) async {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isLoading else { return }

        // Nothing goes to someone else's AI until the reader has said yes to
        // that service (App Review 5.1.2(i)). Asked before the question
        // joins the transcript, so a refusal leaves no trace of it.
        if let request = CloudConsent.request(for: app.inference.backend), !CloudConsent.isAllowed(request) {
            pendingConsent = PendingConsent(question: text, request: request)
            return
        }

        // Read once, up front: a settings change mid-answer applies to the
        // next question, not to this one halfway through.
        let backend = app.inference.backend
        let history = app.chatHistory
        let pinned = passage
        let within = scope
        let epoch = epoch

        messages.append(Message(text: text, isUser: true))
        isLoading = true
        isStopping = false
        jumpToEnd += 1
        defer {
            if self.epoch == epoch {
                isLoading = false
                isStopping = false
            }
        }

        // Worked out before retrieval runs, from the question rather than its
        // results: the point is to describe sources that are *absent*, which
        // by definition can't appear in what was retrieved (Flutter's
        // `_sendMessage`).
        gaps = app.packLibrary.coverageGaps(for: text, tags: QueryShaping.extractTags(text))
        gapQuestion = gaps.isEmpty ? nil : text

        let thread = await ensureConversation(firstQuestion: text, pinned: pinned, history: history, epoch: epoch)
        await store(Message(text: text, isUser: true), in: thread, history: history)

        do {
            guard let retrieval = app.retrieval else {
                throw InferenceError("The library is still being prepared. Ask again in a moment.")
            }
            // The pinned passage is already first; a question naming the
            // same chapter would otherwise cite it twice.
            let found = try await retrieval.searchForRAG(text, limit: 6, within: within)
                .filter { $0.id != pinned?.contentUnitId }

            // A quotation in the question is looked up as Search would look
            // it up, so "is this quote real?" gets Search's answer, and the
            // passage that holds it is answered from (`AskQuoteCheck`).
            var lookup: [ContentUnitRow]?
            var known: [String] = []
            if AskQuoteCheck.lookupQuery(text) != nil {
                lookup = try await AskQuoteCheck.lookup(text, in: retrieval, within: within)
                known = await Self.authors(in: app.library, catalogue: app.packLibrary.catalogue)
            }
            let quote = await Self.planQuote(question: text, retrieved: found, lookup: lookup, pinned: pinned,
                                             known: known, within: within?.name)
            let retrieved = quote.retrieved

            // The pinned passage leads, ahead of anything retrieval found
            // (`ChatPrompt`). Each is labelled Exact or Close when it holds
            // the question's quotation, and the first carries the verdict.
            let citations = Citation.labelled(ChatPrompt.citations(retrieved: retrieved, pinned: pinned),
                                              matches: quote.matches, verdict: quote.verdict)
            guard !citations.isEmpty else {
                await reply(Self.noResults(for: text, within: within, from: retrieval), in: thread,
                            history: history, epoch: epoch)
                return
            }

            // A passage that a Bible named hasn't got is said not to be
            // there, though the rest of the question is answered.
            let lacking = ChatText.passagesLacking(try await retrieval.passagesLacking(text, within: within))
            // Stop pressed while the library was searched: nothing has been
            // asked of a model yet, so there is nothing to keep.
            guard !isStopping, self.epoch == epoch else { return }

            // Search-only mode: the retrieved passages are the answer.
            if backend.id == .none {
                let answer = ChatText.searchOnly(passageCount: citations.count)
                await reply(lacking.isEmpty ? answer : "\(lacking)\n\n\(answer)", citations: citations,
                            in: thread, history: history, epoch: epoch)
                return
            }

            let status = await backend.checkStatus()
            guard status.available else {
                await reply(status.detail ?? ChatText.backendUnavailable, in: thread, history: history, epoch: epoch)
                return
            }
            if !lacking.isEmpty, !isStopping, self.epoch == epoch {
                await reply(lacking, in: thread, history: history, epoch: epoch)
            }
            // Or while the model was looked for.
            guard !isStopping, self.epoch == epoch else { return }

            guard let prompt = ChatPrompt(question: text, retrieved: retrieved, pinned: pinned,
                                          contextBudgetChars: backend.contextBudgetChars) else {
                await reply(Self.noResults(for: text, within: within, from: retrieval), in: thread,
                            history: history, epoch: epoch)
                return
            }
            await stream(prompt, citations: citations, from: backend, in: thread, history: history, epoch: epoch)
        } catch is CancellationError {
            return
        } catch {
            await reply(ChatText.describe(error), in: thread, history: history, epoch: epoch)
        }
    }

    /// Streams the answer into a bubble of its own, then stores it once, as
    /// `Generation.Outcome` says (Flutter's `_streamAnswer`).
    private func stream(_ prompt: ChatPrompt, citations: [Citation], from backend: any InferenceBackend,
                        in thread: Conversation?, history: ChatHistoryStore?, epoch: Int) async {
        let index = messages.count
        let bubble = Message(text: "", isUser: false, citations: citations, generated: true)
        messages.append(bubble)
        streamingMessageID = bubble.id
        grew += 1
        defer { if streamingMessageID == bubble.id { streamingMessageID = nil } }

        // The reasoning filter on every backend: the downloaded model leaves
        // Qwen 3's `<think>` blocks in its output for the screen to remove,
        // and on the backends that already filter (Ollama) a second pass
        // finds nothing to take out.
        let generation = Generation(ReasoningFilter.strip(backend.generate(prompt: prompt.prompt,
                                                                           system: prompt.system)))
        self.generation = generation

        /// Whether the bubble this answer is written into is still on screen.
        func stillOurs() -> Bool { self.epoch == epoch && index < messages.count }

        for await text in generation.updates where stillOurs() {
            messages[index].text = text
            grew += 1
        }
        let outcome = await generation.outcome
        if self.generation === generation { self.generation = nil }

        let answer = outcome.answerText
        if stillOurs() {
            if let answer {
                messages[index].text = answer
            } else {
                // Failed or stopped before a word arrived: no empty bubble
                // carrying citations above the notice.
                messages.remove(at: index)
            }
            grew += 1
        }
        // Once, now that it is final, rather than a write per piece.
        if outcome.persistsAnswer, let answer {
            await store(Message(text: answer, isUser: false, citations: citations, generated: true),
                        in: thread, history: history)
        }
        if let notice = outcome.notice {
            await reply(notice, in: thread, history: history, epoch: epoch)
        }
    }

    /// `AskQuoteCheck.plan`, off the main actor: forty chapters compared word
    /// by word.
    @concurrent
    nonisolated private static func planQuote(question: String, retrieved: [ContentUnitRow],
                                              lookup: [ContentUnitRow]?, pinned: PinnedPassage?,
                                              known: [String], within: String?) async -> AskQuotePlan {
        AskQuoteCheck.plan(question: question, retrieved: retrieved, lookup: lookup, pinned: pinned,
                           known: known, within: within)
    }

    /// Every author on the shelf and in every collection, installed or not,
    /// so a quotation pinned on one of them ("… — Luther") can be checked
    /// against who the library says wrote it: a line is most often pinned on
    /// someone the reader doesn't have.
    private static func authors(in library: Library?, catalogue: PackCatalogue?) async -> [String] {
        let shelf = (try? await library?.shelf()) ?? []
        var seen = Set<String>()
        let installed = shelf.compactMap { source -> String? in
            guard let author = source.author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty,
                  seen.insert(author).inserted else { return nil }
            return author
        }
        return installed + (catalogue?.authors ?? []).filter { seen.insert($0).inserted }
    }

    /// What to say when nothing was found, naming the author or work looked
    /// in when the answer was kept inside one.
    private static func noResults(for question: String, within: LibraryScope?,
                                  from retrieval: Retrieval) async -> String {
        if let absent = try? await retrieval.passageNotFound(question, within: within) {
            return ChatText.passageNotFound(absent.passages, in: absent.bibles)
        }
        if let within { return ChatText.noResults(within: within.name) }
        let authors = (try? await retrieval.authorsAnswering(question)) ?? []
        let bibles = (try? await retrieval.biblesAnswering(question)) ?? []
        return authors.isEmpty && bibles.isEmpty
            ? ChatText.noResults : ChatText.noResults(by: authors, in: bibles)
    }

    /// Ends the answer in flight now, keeping what has arrived. While the
    /// library is still being searched, the question is abandoned before a
    /// model is asked.
    func stop() {
        guard isLoading, !isStopping else { return }
        isStopping = true
        generation?.stop()
    }

    // MARK: - Threads

    /// A fresh thread, keeping the old one in the history (Flutter's
    /// `startNewConversation`). Whatever is streaming belongs to the thread
    /// being left, so it is stopped first; the epoch keeps anything still on
    /// its way off the new transcript.
    func startNewConversation(app: AppModel) async {
        await discardIfEmpty(clear(), history: app.chatHistory)
    }

    /// Leaves the thread on screen for an empty one, and returns it.
    @discardableResult
    private func clear() -> Conversation? {
        let previous = conversation
        navigation += 1
        reset()
        conversation = nil
        passage = nil
        return previous
    }

    /// Removes `thread` from the history if nothing was ever asked in it.
    /// Only tidying, so a failure is logged and nothing more.
    private func discardIfEmpty(_ thread: Conversation?, history: ChatHistoryStore?) async {
        guard let thread, let history else { return }
        do {
            try await history.deleteIfEmpty(id: thread.id)
        } catch {
            Self.logger.error("Couldn't discard an empty conversation: \(String(describing: error), privacy: .public)")
        }
    }

    /// Clears the screen if its thread has been deleted from the history:
    /// asking on in it would store nothing.
    func leaveIfDeleted(app: AppModel) async {
        guard let id = conversation?.id, let history = app.chatHistory else { return }
        do {
            guard try await history.conversation(id: id) == nil, conversation?.id == id else { return }
            clear()
        } catch {
            // Only a read that succeeded and found nothing says it has gone.
        }
    }

    /// Pins `passage` in a new thread: the reader's Ask. Flutter pushes a
    /// fresh chat screen for it; here the Ask tab starts a new thread, which
    /// leaves the one on screen in the history.
    func pin(_ passage: PinnedPassage, app: AppModel) async {
        // Pinned before anything is waited for, so it can't arrive in a
        // thread opened meanwhile.
        let previous = clear()
        self.passage = passage
        await discardIfEmpty(previous, history: app.chatHistory)
    }

    /// Pins `passage` in the thread on screen before its first question:
    /// Ask's "Pin Romans 3:28", offered while a typed question names a
    /// passage of Scripture. Unlike the reader's Ask it starts no new thread,
    /// so the question being typed stays where it is.
    func pinBeforeAsking(_ passage: PinnedPassage) {
        guard messages.isEmpty else { return }
        self.passage = passage
    }

    /// Unpins the passage, so later questions in this sitting are asked
    /// without it. A thread already started about it keeps it in the
    /// history, and shows it again when reopened.
    func unpin() {
        passage = nil
    }

    /// Shows a stored thread to continue it (Flutter's `openConversation`).
    /// Opening the thread already on screen changes nothing, rather than
    /// stopping its answer and reloading it.
    func open(conversationID id: Int, app: AppModel) async {
        self.navigation += 1
        let navigation = self.navigation
        guard id != conversation?.id, let history = app.chatHistory else { return }
        do {
            // Whatever of it couldn't be written before is read back with it.
            await storeWaiting(in: history)
            guard let found = try await history.conversation(id: id) else { return }
            let stored = try await history.messages(conversationId: id)
            guard self.navigation == navigation else { return }
            let previous = conversation
            reset()
            conversation = found
            passage = found.passage
            messages = stored.map(Message.init(stored:))
            jumpToEnd += 1
            await discardIfEmpty(previous, history: history)
            // It may have been deleted while it was being read.
            await leaveIfDeleted(app: app)
        } catch {
            if self.navigation == navigation { openFailed = true }
            Self.logger.error("Couldn't open conversation \(id): \(String(describing: error), privacy: .public)")
        }
    }

    /// Stops what is in flight and clears the transcript for another one.
    private func reset() {
        generation?.stop()
        generation = nil
        streamingMessageID = nil
        epoch += 1
        messages = []
        isLoading = false
        isStopping = false
        gaps = []
        gapQuestion = nil
        threadNotMade = false
    }

    /// The missing collection has been installed: drop the notice and ask
    /// the question that prompted it again, now that the library holds what
    /// it lacked.
    func answerAgainAfterInstall(app: AppModel) async {
        let question = gapQuestion
        gaps = []
        gapQuestion = nil
        if let question { await send(question, app: app) }
    }

    // MARK: - Storing

    /// The thread to write to, created if this is its first question
    /// (Flutter's `_ensureConversation`). Named after the pinned passage's
    /// reference when there is one, so threads about different verses can be
    /// told apart in the list; otherwise after the question.
    ///
    /// Nil when there is no user database: the question is still answered,
    /// just not kept.
    private func ensureConversation(firstQuestion: String, pinned: PinnedPassage?, history: ChatHistoryStore?,
                                    epoch: Int) async -> Conversation? {
        if let conversation { return conversation }
        guard let history else { return nil }
        do {
            let title = pinned.map(\.reference).flatMap { $0.isEmpty ? nil : $0 } ?? ChatHistoryStore.untitled
            let created = try await history.createConversation(title: title, passage: pinned)
            if pinned == nil {
                try await history.retitleIfUnnamed(conversationId: created.id, title: firstQuestion)
            }
            // The title as stored, for the navigation subtitle.
            let current = try await history.conversation(id: created.id) ?? created
            if self.epoch == epoch { conversation = current }
            return current
        } catch {
            Self.logger.error("Couldn't start a conversation: \(String(describing: error), privacy: .public)")
            if self.epoch == epoch { threadNotMade = true }
            return nil
        }
    }

    /// A reply the app writes itself (not generated): on screen if the reader
    /// is still in that thread, and stored in it either way.
    private func reply(_ text: String, citations: [Citation] = [], in thread: Conversation?,
                       history: ChatHistoryStore?, epoch: Int) async {
        let message = Message(text: text, isUser: false, citations: citations)
        if self.epoch == epoch {
            messages.append(message)
            grew += 1
        }
        await store(message, in: thread, history: history)
    }

    /// Stores `message` against `thread`, named explicitly rather than read
    /// from state (Flutter's `_persistMessage`).
    private func store(_ message: Message, in thread: Conversation?, history: ChatHistoryStore?) async {
        guard let thread, let history, !message.text.isEmpty else { return }
        unstored.append((message, thread))
        await storeWaiting(in: history)
    }

    /// Tries again to write what couldn't be ("Try Again" beside the notice).
    func saveAgain(app: AppModel) async {
        guard let history = app.chatHistory else { return }
        await storeWaiting(in: history)
    }

    /// Writes what is waiting, each thread up to the first that fails.
    private func storeWaiting(in history: ChatHistoryStore) async {
        // The one under way takes whatever has joined since.
        guard !storing else { return }
        storing = true
        defer { storing = false }
        var failed: Set<Int> = []
        while let next = unstored.first(where: { !failed.contains($0.thread.id) }) {
            let (message, id) = (next.message, next.thread.id)
            do {
                try await history.addMessage(conversationId: id, isUser: message.isUser, text: message.text,
                                             citations: message.citations, generated: message.generated)
                unstored.removeAll { $0.message.id == message.id }
            } catch is ChatHistoryStore.ConversationGone {
                // The reader deleted the thread while it was being answered.
                unstored.removeAll { $0.thread.id == id }
            } catch {
                failed.insert(id)
                Self.logger.error("Couldn't store a message: \(String(describing: error), privacy: .public)")
            }
        }
        stuckThreads = failed
    }
}
