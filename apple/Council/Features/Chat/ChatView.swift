import CouncilCore
import SwiftUI

/// The Ask tab: a question, answered from the library with its sources.
///
/// Mirrors `ChatScreen` in lib/src/screens/chat_screen.dart, laid out as
/// apple/PLAN.md (Phase 5) has it, from standard parts:
///
/// - **The transcript** is a scroll view of messages: the reader's questions
///   as tinted bubbles, answers on a card with their sources underneath.
///   Answers are Markdown (`MarkdownText`), their `[1]` markers links to the
///   passage cited.
/// - **The composer** is a glass bar at the bottom (`safeAreaBar`, so the
///   transcript scrolls under it with the system's edge effect): a
///   multi-line field and a button that is Send, or Stop while an answer
///   streams. Glass is applied here by hand because no standard component is
///   a message composer; it is the same material Messages' composer uses.
/// - **Following**: while an answer streams the transcript keeps its end in
///   view, until the reader scrolls up to read; then a "Jump to Latest"
///   button offers the way back, as Flutter's `TailFollower` and
///   `_JumpToLatestButton` do. Sending a question or opening a thread always
///   goes to the end.
/// - **A pinned passage** (the reader's Ask) is a banner above the
///   transcript, with Open and a dismiss button. It leads the prompt, names
///   the thread, and changes the suggestions.
///
/// The send flow and its storage are `ChatSession`'s. Requests from other
/// screens (ask about a passage, continue a thread from Chat History) arrive
/// through `request`, which `RootView` fills from `WindowRouter.pendingAsk`.
/// `path` is the tab's own stack, onto which citations push their passage.
/// The session and the unsent draft are `RootView`'s too, so the
/// conversation outlives the view: the Mac's sidebar builds a section's view
/// afresh each time it is chosen.
struct ChatView: View {
    @Binding var request: AskRequest?
    @Binding var path: NavigationPath
    let session: ChatSession
    @Binding var draft: String

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    /// SwiftUI doesn't honour Reduce Motion by itself: with it on, the
    /// transcript jumps to its end rather than scrolling there, and Jump to
    /// Latest fades rather than growing.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @FocusState private var composerFocused: Bool

    @State private var position = ScrollPosition(edge: .bottom)
    /// Whether new text pulls the view along. Off once the reader scrolls
    /// away from the end, back on when they return to it (or send).
    @State private var following = true
    /// A passage the reader asked to pin that couldn't be found.
    @State private var unpinnable: ScriptureReference?
    /// And one that couldn't be looked up.
    @State private var unread: ScriptureReference?
    @State private var userScrolling = false
    /// The transcript's scroll offset, kept so the view can be held where it
    /// is when an answer's sources unfold at its end (see `transcript`).
    @State private var scrollOffset: CGFloat = 0

    var body: some View {
        content
            .navigationTitle("Ask")
            .navigationSubtitle(session.conversation?.title ?? "")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #else
            // On the opening screen the question set in the display serif is
            // the page's heading, as every section's is on the Mac, so the
            // bar gives up its title; in a conversation it keeps "Ask" and
            // the thread's name, which nothing on the page says.
            .toolbar(removing: session.messages.isEmpty ? .title : nil)
            #endif
            .councilScreenBackground(grouped: true)
            .safeAreaBar(edge: .top) {
                if let passage = session.passage {
                    PassageBanner(passage: passage, within: session.scope?.name) {
                        withAnimation { session.unpin() }
                    }
                }
            }
            .safeAreaBar(edge: .bottom) { composerBar }
            .alert(consentTitle, isPresented: consentShown, presenting: session.pendingConsent) { pending in
                Button("Allow") { allowSending(pending) }
                Button("Don't Allow", role: .cancel) { refuseSending(pending) }
            } message: { pending in
                Text(Self.consentMessage(pending.request))
            }
            .toolbar {
                #if os(macOS)
                // At the trailing end, where a Mac window keeps its actions:
                // as `.primaryAction` it sat at the leading edge beside the
                // sidebar button (macOS puts primary actions there), and the
                // space holds it at the end with or without the title.
                ToolbarSpacer(.flexible, placement: .automatic)
                #endif
                ToolbarItem(placement: Self.actionPlacement) {
                    Button("New Conversation", systemImage: "square.and.pencil") {
                        Task { await session.startNewConversation(app: model) }
                        draft = ""
                    }
                    .disabled(session.messages.isEmpty && session.passage == nil)
                }
            }
            // The backend may have changed while the tab was away (Apple
            // Intelligence switched on, Ollama started), as Flutter refreshes
            // the status when the screen opens.
            .task { await model.inference.refreshStatus() }
            // A question has been begun: load what answering it needs while
            // it is typed. It isn't loaded until then, and sending waits for it.
            .onChange(of: draft.isEmpty) { _, isEmpty in
                guard !isEmpty, let retrieval = model.retrieval else { return }
                Task { await retrieval.semanticEngine() }
            }
            // The thread on screen may be deleted from the history, here or
            // in another window.
            .task(id: model.chatHistory != nil) {
                guard let history = model.chatHistory else { return }
                let changes = history.changes()
                await session.leaveIfDeleted(app: model)
                for await _ in changes { await session.leaveIfDeleted(app: model) }
            }
            .alert("Couldn’t Find \(unpinnable?.display ?? "")", isPresented: Binding(
                get: { unpinnable != nil }, set: { if !$0 { unpinnable = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Try another passage, or another Bible.")
            }
            .alert("Couldn’t Look Up \(unread?.display ?? "")", isPresented: Binding(
                get: { unread != nil }, set: { if !$0 { unread = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Try again in a moment.")
            }
            .alert("This Conversation Couldn’t Be Opened", isPresented: Bindable(session).openFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("It is still in your history. Try again in a moment.")
            }
            .onChange(of: request, initial: true) { _, new in
                guard let new else { return }
                request = nil
                Task { await handle(new) }
            }
    }

    /// The trailing end of the toolbar on the Mac; the primary action's
    /// place, at the trailing end too, on iPhone and iPad.
    private static var actionPlacement: ToolbarItemPlacement {
        #if os(macOS)
        .automatic
        #else
        .primaryAction
        #endif
    }

    // MARK: - Transcript

    @ViewBuilder
    private var content: some View {
        if session.messages.isEmpty {
            emptyState
        } else {
            transcript
        }
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(session.messages) { message in
                    MessageRow(message: message, showsCaveat: message.id == session.caveatMessageID,
                               isStreaming: message.id == session.streamingMessageID, openPassage: openPassage)
                }
                if session.isLoading, session.messages.last?.isUser == true {
                    // Before the answer's own bubble exists: the library is
                    // being searched and the backend checked.
                    ProgressRow(label: session.isStopping ? "Stopping…" : "Searching the library…")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        // Dragging the transcript puts the keyboard away: a multi-line
        // composer's Return inserts a line rather than dismissing.
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, phase in
            userScrolling = phase == .interacting || phase == .decelerating
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            // At the end, give or take a line, measured above the composer.
            geometry.visibleRect.maxY - geometry.contentInsets.bottom >= geometry.contentSize.height - 32
        } action: { _, atEnd in
            // Only the reader's own scrolling decides; content growing under
            // a reader who is following must not switch following off.
            if userScrolling { following = atEnd }
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
            scrollOffset = offset
        }
        // An answer just finished, and its sources are about to unfold below
        // it. A position pinned to the bottom edge would ride down with them
        // and push the end of the answer off the top; holding the offset
        // keeps the words the reader was following where they are.
        .onChange(of: session.streamingMessageID) { old, new in
            if old != nil, new == nil { position.scrollTo(y: scrollOffset) }
        }
        .onChange(of: session.grew) {
            guard following else { return }
            // Jumps rather than animates: pieces arrive faster than an
            // animation finishes, and each would interrupt the last.
            position.scrollTo(edge: .bottom)
        }
        .onChange(of: session.jumpToEnd) {
            following = true
            scrollToEnd()
        }
    }

    /// The opening screen. With a passage pinned the suggestions are about
    /// it: a reader who has just selected three verses and pressed Ask has a
    /// question about those verses, not about the Nicene Creed.
    private var emptyState: some View {
        let anchored = session.passage != nil
        let suggestions = anchored
            ? ["What does this passage mean?", "What is the historical context?",
               "How have different traditions read this?", "Where else does Scripture say this?"]
            : session.scope.map(Self.suggestions(within:))
            ?? ["What is the Trinity?", "Compare views on baptism", "What did Augustine say about grace?",
                "Explain the Nicene Creed"]
        // The question is the page's title, in the display serif as Home's
        // greeting is, and then the prompts, with nothing in between: no
        // symbol and no explanation. Whether the backend can answer is said
        // in the reply when a question is sent (`ChatSession.send`).
        // Flutter's `_buildEmptyState`.
        let unavailable = QuietEmptyState(anchored ? "Ask about this passage" : "What would you like to ask?") {
            VStack(spacing: 10) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button(suggestion) { send(suggestion) }
                        .buttonStyle(.quietChip)
                }
            }
            .padding(.top, 12)
            .disabled(session.isLoading)
        }
        // Scrolls only when it must: at the largest text sizes the prompts
        // are taller than the space the composer leaves.
        return ViewThatFits(in: .vertical) {
            unavailable
            ScrollView { unavailable }
        }
    }

    /// Questions to start from while answers are kept inside one author or
    /// work: the general ones would ask Calvin what Augustine said.
    static func suggestions(within scope: LibraryScope) -> [String] {
        switch scope.kind {
        case .author:
            ["What does \(scope.name) teach about grace?", "How does \(scope.name) describe faith?",
             "What does \(scope.name) say about prayer?", "What does \(scope.name) say about Scripture?"]
        case .work:
            ["What is this work about?", "What does it teach about grace?",
             "How does it describe faith?", "What does it say about prayer?"]
        }
    }

    // MARK: - Composer

    private var composerBar: some View {
        VStack(spacing: 8) {
            if !following, session.isLoading, !session.messages.isEmpty {
                Button("Jump to Latest", systemImage: "arrow.down") {
                    following = true
                    scrollToEnd()
                }
                .buttonStyle(.glass)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9)))
            }
            if session.notSaved {
                HStack(alignment: .firstTextBaseline) {
                    Label("Part of this conversation couldn’t be saved, so it won’t all be in your history. Copy anything you want to keep.",
                          systemImage: "exclamationmark.circle")
                        .font(.quietMeta)
                        .foregroundStyle(palette.error)
                    if session.canSaveAgain {
                        Spacer(minLength: 8)
                        Button("Try Again") { Task { await session.saveAgain(app: model) } }
                            .buttonStyle(.borderless)
                    }
                }
                    .padding(.horizontal)
                    .frame(maxWidth: 760, alignment: .leading)
            }
            if let gap = session.gaps.first, !session.isLoading {
                // Scrolls inside a capped height: at the largest text size on
                // the narrowest phone the notice is taller than the screen on
                // its own, and the composer must never be pushed off it.
                ScrollView {
                    CoverageNotice(gap: gap) {
                        Task { await session.answerAgainAfterInstall(app: model) }
                    }
                    .id(gap.packID)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 260)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal)
                .frame(maxWidth: 760)
            }
            if model.inference.sendsDataOffDevice {
                Label("Questions and the passages found for them are sent to \(model.inference.backend.displayName).",
                      systemImage: "icloud.and.arrow.up")
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            // A passage of Scripture named in the question, offered for
            // pinning before the first question is sent, as the reader's Ask
            // pins a selection.
            if let reference = pinnableReference {
                Button {
                    pin(reference)
                } label: {
                    Label("Pin \(reference.display)", systemImage: "pin")
                }
                .buttonStyle(.glass)
                .help("Ask about \(reference.display) first")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .frame(maxWidth: 760)
                .transition(.blurReplace)
            }
            // What the answers are kept inside, just above where the question
            // is typed: the place a reader looks before sending.
            LibraryScopeControl(scope: Bindable(session).scope)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .frame(maxWidth: 760)
            GlassEffectContainer(spacing: 8) {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(composerPrompt, text: $draft, axis: .vertical)
                        .lineLimit(1...6)
                        .textFieldStyle(.plain)
                        .focused($composerFocused)
                        .onSubmit { send(draft) }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .frame(minHeight: 44)
                        .glassEffect(.regular.interactive(), in: .quietPanel)
                    sendOrStop
                }
            }
            .padding(.horizontal)
            .frame(maxWidth: 760)
        }
        .padding(.bottom, 8)
        .animation(.default, value: following)
        .animation(.smooth, value: pinnableReference)
    }

    /// The first Bible reference in the question being typed, while nothing
    /// is pinned and the thread hasn't started.
    private var pinnableReference: ScriptureReference? {
        guard session.passage == nil, session.messages.isEmpty, !session.isLoading else { return nil }
        return ScriptureReference.findAll(draft).first
    }

    /// Pins `reference`'s verses (the whole chapter for a chapter) from the
    /// Bible the question names, or else the KJV. The question stays in the
    /// composer, unsent.
    private func pin(_ reference: ScriptureReference) {
        let question = draft
        let within = session.scope
        Task {
            guard let retrieval = model.retrieval else { return }
            let passage: ScripturePassage?
            do {
                passage = try await retrieval.passageToPin(reference, from: question, within: within)
            } catch {
                unread = reference
                return
            }
            guard let found = passage else {
                unpinnable = reference
                return
            }
            withAnimation(.smooth) {
                session.pinBeforeAsking(PinnedPassage(contentUnitId: found.unitID, quote: found.quote(),
                                                      reference: reference.display,
                                                      sourceTitle: found.sourceTitle))
            }
            composerFocused = true
        }
    }

    private var composerPrompt: String {
        if session.passage != nil { return "Ask about this passage" }
        if let scope = session.scope { return "Ask within \(scope.name)" }
        return "Ask a question"
    }

    @ViewBuilder
    private var sendOrStop: some View {
        if session.isLoading {
            Button("Stop", systemImage: "stop.fill") { session.stop() }
                .labelStyle(.iconOnly)
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .controlSize(composerButtonSize)
                .disabled(session.isStopping)
                .keyboardShortcut(.cancelAction)
        } else {
            Button("Send", systemImage: "arrow.up") { send(draft) }
                .labelStyle(.iconOnly)
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .controlSize(composerButtonSize)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    /// A Mac's large control is small next to a two-line composer; its
    /// extra large one matches the field, as the iPhone's large one does.
    private var composerButtonSize: ControlSize {
        #if os(macOS)
        .extraLarge
        #else
        .large
        #endif
    }

    // MARK: - Actions

    private func send(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !session.isLoading else { return }
        draft = ""
        Task { await session.send(text, app: model) }
    }

    // MARK: - Asking before a cloud AI (CloudConsent)

    private var consentShown: Binding<Bool> {
        Binding {
            session.pendingConsent != nil
        } set: { shown in
            if !shown { session.pendingConsent = nil }
        }
    }

    private var consentTitle: Text {
        guard let request = session.pendingConsent?.request else { return Text(verbatim: "") }
        return Text("Send your questions to \(request.service)?")
    }

    /// Names who receives what, and on whose account, as Guideline 5.1.2(i)
    /// asks: the company, not only the product.
    static func consentMessage(_ request: CloudConsent.Request) -> String {
        if request.service == request.company {
            return String(localized: """
                Each question you ask, with the passages Council finds for it, will be sent to \
                \(request.company), the service you set up, so it can write the answer. Its own privacy policy \
                covers what it receives. Council collects nothing itself.

                You can choose another way to answer in Settings, under AI Backend.
                """)
        }
        return String(localized: """
            Each question you ask, with the passages Council finds for it, will be sent to \(request.company), \
            the maker of \(request.service), on your API key, so it can write the answer. \(request.company)'s \
            privacy policy covers what it receives. Council collects nothing itself.

            You can choose another way to answer in Settings, under AI Backend.
            """)
    }

    private func allowSending(_ pending: ChatSession.PendingConsent) {
        session.pendingConsent = nil
        CloudConsent.allow(pending.request)
        send(pending.question)
    }

    /// The question goes back into the composer, unsent, so nothing typed is
    /// lost.
    private func refuseSending(_ pending: ChatSession.PendingConsent) {
        session.pendingConsent = nil
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = pending.question }
    }

    private func openPassage(_ id: Int) {
        path.append(ReadingRoute.passage(id: id))
    }

    /// To the transcript's end: scrolled there, or with Reduce Motion on, a
    /// jump, as a long thread would otherwise slide past at speed.
    private func scrollToEnd() {
        if reduceMotion {
            position.scrollTo(edge: .bottom)
        } else {
            withAnimation { position.scrollTo(edge: .bottom) }
        }
    }

    private func handle(_ request: AskRequest) async {
        switch request.kind {
        case .passage(let passage):
            draft = ""
            await session.pin(passage, app: model)
            composerFocused = true
        case .conversation(let id):
            await session.open(conversationID: id, app: model)
        case .newConversation:
            draft = ""
            await session.startNewConversation(app: model)
            composerFocused = true
        case .within(let scope):
            withAnimation { session.scope = scope }
            composerFocused = true
        }
    }
}

// MARK: - Messages

extension View {
    /// Lets the reader take a message's text away: selectable text on the
    /// Mac, where selecting a passage with the pointer is expected; a Copy
    /// context menu on iPhone and iPad, where selectable text takes the tap
    /// from the `[n]` links inside an answer.
    @ViewBuilder
    fileprivate func copyable(_ text: String) -> some View {
        #if os(macOS)
        textSelection(.enabled)
        #else
        contextMenu {
            Button("Copy", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = text
            }
        }
        #endif
    }
}

/// One message: a question as a soft bubble, an answer as reading text on
/// the page with its sources, and under the first answer a model wrote, the caveat (Flutter's
/// `_MessageBubble` and `_ModelCaveat`).
private struct MessageRow: View {
    let message: ChatSession.Message
    let showsCaveat: Bool
    /// The answer is still arriving: its sources are summed up in one line
    /// until it's done, so that following the stream keeps the newest words
    /// in view rather than the list of sources below them.
    let isStreaming: Bool
    let openPassage: (Int) -> Void

    @Environment(\.councilPalette) private var palette

    /// Settings' Show Citations. Off hides the sources under every answer,
    /// streaming or done, as Flutter's `_MessageBubble` drops its "Sources:"
    /// block; the `[n]` markers stay in the text, as they do in Flutter, and
    /// still open their passage.
    @AppStorage(AppSettings.showCitationsKey) private var showCitations = AppSettings.defaultShowCitations

    var body: some View {
        if message.isUser {
            HStack {
                Spacer(minLength: 48)
                // The reader's question in a soft control-coloured bubble; the
                // answer below is not a bubble but text on the page.
                Text(message.text)
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(palette.surface2, in: .quietCard)
                    .copyable(message.text)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                answer
                if showsCaveat { ModelCaveat() }
            }
        }
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The library's answer to a quoted line leads the model's: it is
            // what the reader asked, and it is checked, not written.
            if let verdict = message.citations.first?.quoteCheck {
                AskQuoteVerdictCard(verdict: verdict, citations: message.citations, open: openPassage)
                    .padding(.bottom, 4)
            }
            if message.text.isEmpty {
                ProgressRow(label: "Thinking…")
            } else {
                // Set in the reading face: an answer is something to read,
                // not a reply in a chat.
                MarkdownText(markdown: message.text, citationCount: message.citations.count)
                    .font(.councilReading())
                    .lineSpacing(5)
                    .copyable(message.text)
                    // The `[n]` markers, made links by MarkdownText.
                    .environment(\.openURL, OpenURLAction { url in
                        guard let number = CitationMarkers.sourceNumber(url) else { return .systemAction }
                        guard message.citations.indices.contains(number - 1) else { return .discarded }
                        openPassage(message.citations[number - 1].contentId)
                        return .handled
                    })
                if !isStreaming, let notice = unsupportedCitationsNotice {
                    UnsupportedCitationsNotice(text: notice)
                }
            }
            if !showCitations {
                // Nothing under the answer.
            } else if isStreaming, !message.citations.isEmpty {
                Divider().overlay(palette.separator)
                Label(message.citations.count == 1 ? "Drawing on 1 source" : "Drawing on \(message.citations.count) sources",
                      systemImage: "books.vertical")
                    .font(.quietMeta.weight(.semibold))
                    .foregroundStyle(palette.secondaryLabel)
            } else if !message.citations.isEmpty {
                QuietLabel("Sources")
                    .padding(.top, 8)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(message.citations.enumerated()), id: \.offset) { index, citation in
                        CitationRow(number: index + 1, citation: citation) {
                            openPassage(citation.contentId)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Said when the answer cites a source number it was never given, as in
    /// "[7]" over six sources (`CitationCheck`). Those markers aren't linked
    /// (`CitationMarkers` links only real sources), and this says why.
    private var unsupportedCitationsNotice: String? {
        guard message.generated else { return nil }
        let count = message.citations.count
        return CitationCheck.notice(CitationCheck.outOfRange(message.text, sourceCount: count),
                                    sourceCount: count)
    }
}

/// Under an answer that cites sources it was never given (Flutter's
/// `_UnsupportedCitationsNotice`). Shown whether or not the source list is,
/// and in the caution amber rather than the error colour: the answer may
/// still be useful, but the reader should know which statements nothing in
/// the library backs. Waits for the answer to finish, so it doesn't flicker
/// in and out while one arrives.
private struct UnsupportedCitationsNotice: View {
    let text: String
    @Environment(\.councilPalette) private var palette

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.quietMeta)
            .foregroundStyle(palette.caution)
            .padding(.top, 4)
    }
}

/// One cited passage: which work, who wrote it, which tradition it speaks
/// for, and whether its text can be traced to a published source (Flutter's
/// `_CitationTile`). Opens the passage.
private struct CitationRow: View {
    let number: Int
    let citation: Citation
    let open: () -> Void

    @Environment(\.councilPalette) private var palette

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("[\(number)]")
                    .font(.councilStyle(.footnote).monospacedDigit())
                    .foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(citation.source)
                            .font(.quietSecondary.weight(.semibold))
                            .foregroundStyle(palette.text)
                            .multilineTextAlignment(.leading)
                        // How much weight it bears as the source of the line
                        // the question quoted.
                        if let match = citation.match {
                            MatchLabel(kind: match)
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { details }
                        VStack(alignment: .leading, spacing: 4) { details }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.quietMeta.weight(.semibold))
                    .foregroundStyle(palette.secondaryLabel)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the passage")
        // Beside the conversation rather than over it, on the Mac and iPad.
        .openInNewWindowMenu(.passage(id: citation.contentId))
    }

    @ViewBuilder
    private var details: some View {
        if citation.askedAbout {
            Badge("Asked about", background: palette.secondaryLabel.opacity(0.08), foreground: palette.secondaryLabel)
        }
        if let tradition = citation.tradition, !tradition.isEmpty {
            Badge(tradition, background: palette.accentContainer, foreground: palette.onAccentContainer)
        }
        if let author = citation.author, !author.isEmpty {
            Text(author)
                .font(.quietMeta)
                .foregroundStyle(palette.secondaryLabel)
        }
        if citation.isTraceable {
            Label("Origin recorded", systemImage: "checkmark.seal")
                .labelStyle(.iconOnly)
                .font(.quietMeta)
                .foregroundStyle(palette.secondaryLabel)
        } else {
            // Said plainly rather than hidden: a reader comparing traditions
            // is entitled to know which quotations they can go and check.
            Badge("Origin not recorded", background: palette.errorContainer, foreground: palette.onErrorContainer)
        }
    }
}

/// "Is this quote real?" above an answer whose question quoted a line: the
/// verdict Search would give, the words as the source has them and whose
/// they are, and Open (Flutter's `_AskVerdictCard`).
///
/// Part of the answer, on the page with it, so a Quiet card rather than
/// glass: Liquid Glass is for the controls floating over the transcript (the
/// composer, the pinned passage), and Search's verdict is glass because it
/// floats with the scope control. Tinted faintly with the accent when the
/// line was found, so the answer reads at a glance.
private struct AskQuoteVerdictCard: View {
    let verdict: AskQuoteVerdict
    let citations: [Citation]
    let open: (Int) -> Void

    @Environment(\.councilPalette) private var palette

    /// The citation that holds the line, when one does closely enough to
    /// show its words.
    private var holder: Citation? {
        guard verdict.found, let index = verdict.citation, citations.indices.contains(index) else { return nil }
        return citations[index]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.xs + 2) {
            HStack(alignment: .firstTextBaseline, spacing: QuietSpace.s) {
                QuietLabel("Is this quote real?")
                Spacer(minLength: 0)
                if let holder {
                    Button("Open") { open(holder.contentId) }
                        .font(.quietMeta.weight(.semibold))
                        .buttonStyle(.borderless)
                        .accessibilityHint("Opens the passage that holds these words")
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: QuietSpace.s) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                    .imageScale(.medium)
                    .accessibilityHidden(true)
                Text(verdict.headline)
                    .font(.quietSectionTitle)
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
            }
            if let holder, let words = verdict.words {
                VStack(alignment: .leading, spacing: QuietSpace.xxs) {
                    Text(words)
                        .font(.councilReading(size: 15, relativeTo: .subheadline))
                        .foregroundStyle(palette.text)
                        .lineLimit(4)
                    Text(sourceLine(holder))
                        .font(.quietMeta.weight(.semibold))
                        .foregroundStyle(palette.secondaryLabel)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .quietQuotationMark(.banner)
                .padding(.top, QuietSpace.xs)
                if let note = verdict.verdict.attributionNote(holder.author) {
                    Text(note)
                        .font(.quietMeta.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                if verdict.kind != .exact {
                    Text(verdict.explanation)
                        .font(.quietMeta)
                        .foregroundStyle(palette.secondaryLabel)
                }
            } else {
                Text(verdict.explanation)
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(QuietSpace.l)
        .background {
            RoundedRectangle.quietCard
                .fill(palette.chatCard)
                .overlay {
                    RoundedRectangle.quietCard.fill(palette.accent.opacity(holder != nil && verdict.kind <= .near
                                                                               ? 0.06 : 0))
                }
                .overlay { RoundedRectangle.quietCard.strokeBorder(palette.separator, lineWidth: 0.5) }
        }
        .accessibilityElement(children: .contain)
    }

    /// "Augustine of Hippo · The Confessions · also in 1 other work"
    private func sourceLine(_ holder: Citation) -> String {
        var parts = [holder.author, holder.source].compactMap { part -> String? in
            guard let part = part?.trimmingCharacters(in: .whitespacesAndNewlines), !part.isEmpty else { return nil }
            return part
        }
        if var also = verdict.verdict.alsoNote {
            if also.hasSuffix(".") { also.removeLast() }
            parts.append(also.prefix(1).lowercased() + also.dropFirst())
        }
        return parts.joined(separator: " · ")
    }

    private var symbol: String {
        switch verdict.kind {
        case .exact: "checkmark.seal.fill"
        case .near: "checkmark.seal"
        case .partial: "seal"
        case .none: "questionmark.circle"
        }
    }

    private var tint: Color {
        holder != nil && verdict.kind <= .near ? palette.accent : palette.secondaryLabel
    }
}

private struct Badge: View {
    let text: String
    let background: Color
    let foreground: Color

    init(_ text: String, background: Color, foreground: Color) {
        self.text = text
        self.background = background
        self.foreground = foreground
    }

    var body: some View {
        Text(text)
            .font(.councilStyle(.caption2).weight(.medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(background, in: .capsule)
    }
}

/// Said once per thread, under the first answer a model wrote. It points at
/// the citations rather than being a generic disclaimer, and is said once
/// because a warning repeated under every answer stops being read.
private struct ModelCaveat: View {
    @Environment(\.councilPalette) private var palette

    var body: some View {
        Label("Answers are written by a language model and can be wrong or misattributed. Check them against the sources cited.",
              systemImage: "info.circle")
            .font(.quietMeta)
            .foregroundStyle(palette.secondaryLabel)
            .padding(.horizontal, 4)
    }
}

private struct ProgressRow: View {
    let label: String
    @Environment(\.councilPalette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(label)
                .font(.quietSecondary)
                .foregroundStyle(palette.secondaryLabel)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The passage a thread is about, kept in view above it: the reader will ask
/// several questions in a row and the text has to still be there for the
/// third (Flutter's `_PassageBanner`). Three lines of it, since it is a
/// reminder rather than the reading surface; Open shows it all.
///
/// On the palette's surface, not glass: it is body text.
private struct PassageBanner: View {
    let passage: PinnedPassage
    /// The author or work answers are kept to beside it, when one is chosen.
    let within: String?
    let dismiss: () -> Void

    @Environment(\.councilPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(caption)
                    .font(.quietMeta.weight(.semibold))
                    .foregroundStyle(palette.secondaryLabel)
                    .lineLimit(1)
                Spacer(minLength: 0)
                NavigationLink("Open", value: ReadingRoute.passage(id: passage.contentUnitId))
                    .font(.quietMeta.weight(.semibold))
                    .buttonStyle(.borderless)
                Button("Unpin Passage", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .font(.quietMeta.weight(.semibold))
                    .buttonStyle(.borderless)
                    .foregroundStyle(palette.secondaryLabel)
            }
            Text(passage.quote)
                .font(.quietSecondary)
                .foregroundStyle(palette.text)
                .lineLimit(3)
            // Two choices the reader made at different times, so what they
            // come to together is said.
            if let within {
                Text("Answers use this passage and \(within).")
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .quietQuotationMark(.banner)
        .padding(12)
        // Pinned over the top of the conversation as it scrolls beneath, so
        // Liquid Glass, as the bars around it are.
        .glassEffect(.regular, in: .quietCard)
        .padding(.horizontal)
        .padding(.vertical, 6)
        .frame(maxWidth: 760)
    }

    private var caption: String {
        passage.caption.isEmpty ? "Pinned passage" : passage.caption
    }
}

extension CouncilPalette {
    /// The card an answer and the pinned passage sit on. The palette's
    /// surface, except in Default on the Mac, where the system's control
    /// background is all but the window's own colour in dark mode and the
    /// card vanished; there it is the system's own quaternary fill.
    var chatCard: Color {
        #if os(macOS)
        isSystem ? Color(nsColor: .quaternarySystemFill) : surface
        #else
        surface
        #endif
    }
}

extension PinnedPassage {
    /// "Romans 8:28 · The Holy Bible", leaving out what's missing, and the
    /// work when the reference already names it (a prose work's sections are
    /// titled after it: "Tomus ad Antiochenos — 2").
    var caption: String {
        let source = sourceTitle ?? ""
        let showsSource = !source.isEmpty && !reference.hasPrefix(source)
        return [reference, showsSource ? source : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

#Preview {
    @Previewable @State var request: AskRequest?
    @Previewable @State var path = NavigationPath()
    @Previewable @State var session = ChatSession()
    @Previewable @State var draft = ""
    NavigationStack(path: $path) {
        ChatView(request: $request, path: $path, session: session, draft: $draft)
            .readingDestinations()
    }
    .environment(AppModel())
}
