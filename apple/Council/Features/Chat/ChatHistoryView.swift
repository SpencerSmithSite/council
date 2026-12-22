import CouncilCore
import SwiftUI

/// Past conversations, most recently active first. Mirrors
/// `ChatHistoryScreen` in lib/src/screens/chat_history_screen.dart.
///
/// Choosing one doesn't open a copy of it here: it is handed to the Ask tab
/// (`WindowRouter.continueConversation`), which switches to it and carries on
/// the thread. Two live views of one thread, each appending to it, is a way
/// to lose messages, which is why Flutter hands the choice back too.
///
/// Swipe (or the context menu) deletes, after Flutter's question. The list
/// follows the history store's change stream, so a thread the Ask tab is
/// writing to moves to the top while this is on screen, as on the Mac and
/// iPad, where both are visible at once.
struct ChatHistoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowRouter.self) private var router: WindowRouter?

    /// Nil until the first load finishes.
    @State private var conversations: [Conversation]?
    @State private var loadError: String?

    var body: some View {
        content
            .quietNavigationTitle("Chat History")
            .councilScreenBackground()
            .quietMeasure()
            .task(id: model.chatHistory != nil) {
                guard let store = model.chatHistory else { return }
                await load()
                for await _ in store.changes() {
                    await load()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if model.chatHistory == nil {
            switch model.state {
            case .preparing:
                ProgressView()
                    .quietPageHeader(pageHeader)
            default:
                ContentUnavailableView("Chat History Unavailable", systemImage: "exclamationmark.triangle",
                                       description: Text("Your conversations couldn’t be opened."))
                    .quietPageHeader(pageHeader)
            }
        } else if let loadError {
            ContentUnavailableView("Chat History Unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text(loadError))
                .quietPageHeader(pageHeader)
        } else if let conversations {
            if conversations.isEmpty {
                QuietEmptyState(
                    "No conversations yet",
                    message: Text("Questions you ask, in Ask or about a passage while reading, are kept here so you can pick them back up.")) {
                    Button("Ask a Question") { router?.newConversation() }
                        .buttonStyle(.quietChip)
                }
                .quietPageHeader(pageHeader)
            } else {
                List {
                    pageHeader.listRow()
                    // By when they were last added to, as Mail and Notes
                    // group: today's thread is found by its day before its
                    // title.
                    ForEach(ConversationPeriod.grouping(conversations, now: .now)) { group in
                        Section {
                            ForEach(group.conversations) { conversation in
                                row(conversation)
                            }
                        } header: {
                            QuietLabel(group.period.title)
                                .quietListHeader()
                        }
                    }
                }
                .refreshable { await load() }
            }
        } else {
            ProgressView()
                .quietPageHeader(pageHeader)
        }
    }

    private func row(_ conversation: Conversation) -> some View {
        Button {
            router?.continueConversation(conversation.id)
        } label: {
            ConversationRow(conversation: conversation)
        }
        // A row, not a push button (the Mac's default in a list).
        .buttonStyle(.plain)
        .deleteWithConfirmation(title: "Delete this conversation?",
                                message: "The whole thread will be removed.") {
            try await delete(conversation)
        }
        .quietListRow()
    }

    /// The Mac's page header: how many threads there are, and a way to
    /// start another.
    private var pageHeader: QuietPageHeader<some View> {
        QuietPageHeader("Chat History", subtitle: subtitle) {
            if conversations?.isEmpty == false {
                Button("New Conversation", systemImage: "square.and.pencil") {
                    router?.newConversation()
                }
                .buttonStyle(.quietChip)
            }
        }
    }

    private var subtitle: Text? {
        guard let count = conversations?.count, count > 0 else { return nil }
        return Text(count == 1 ? "1 conversation" : "\(count) conversations")
    }

    private func load() async {
        guard let store = model.chatHistory else { return }
        do {
            let loaded = try await store.conversations()
            conversations = loaded
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Off the list once it is gone from the database, and not before: a row
    /// that left while its thread stayed would say it was deleted. The store's
    /// change stream then reloads the list, which agrees.
    private func delete(_ conversation: Conversation) async throws {
        guard let store = model.chatHistory else { return }
        try await store.deleteConversation(id: conversation.id)
        withAnimation { conversations?.removeAll { $0.id == conversation.id } }
    }
}

/// A thread: its title, the passage it is about, the newest message, and when
/// and how long (Flutter's `_tile`). A thread begun from a selected passage is
/// a different kind of thing from a question asked cold, and its icon says so.
private struct ConversationRow: View {
    let conversation: Conversation
    @Environment(\.councilPalette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: QuietSpace.m) {
            Image(systemName: conversation.passage == nil ? "bubble.left" : "text.quote")
                .foregroundStyle(palette.accent)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: QuietSpace.xs) {
                HStack(alignment: .firstTextBaseline, spacing: QuietSpace.s) {
                    Text(conversation.title)
                        .font(.quietRowTitle)
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Spacer(minLength: QuietSpace.s)
                    Text(caption)
                        .font(.quietMeta)
                        .monospacedDigit()
                        .foregroundStyle(palette.secondaryLabel)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if let reference {
                    Text(reference)
                        .font(.quietSecondary)
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }
                if !preview.isEmpty {
                    Text(preview)
                        .font(.quietSecondary)
                        .foregroundStyle(palette.secondaryLabel)
                        .lineSpacing(2)
                        .lineLimit(2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    /// The pinned passage's caption ("Romans 8:28 · The Holy Bible"),
    /// leaving out the reference when the title already is it: a thread
    /// about a passage is named after it.
    private var reference: String? {
        guard let passage = conversation.passage else { return nil }
        if passage.reference == conversation.title {
            // Named after its reference already: add only the work, if the
            // reference doesn't name it.
            let source = passage.sourceTitle ?? ""
            return source.isEmpty || passage.reference.hasPrefix(source) ? nil : source
        }
        return passage.caption.isEmpty ? nil : passage.caption
    }

    /// The newest message as plain text on one line's worth of spaces
    /// (Flutter collapses whitespace runs the same way). Its inline Markdown
    /// is read rather than shown: Flutter's list shows an answer's `**` as
    /// typed.
    private var preview: String {
        let raw = conversation.preview ?? ""
        let plain = (try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                           failurePolicy: .returnPartiallyParsedIfPossible)))
            .map { String($0.characters) } ?? raw
        return plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "Yesterday · 4 messages".
    private var caption: String {
        let count = conversation.messageCount
        return "\(RelativeDate.format(conversation.updatedAt)) · \(count) \(count == 1 ? "message" : "messages")"
    }
}

/// When a thread was last added to, for the list's sections.
enum ConversationPeriod: Int, CaseIterable, Identifiable {
    case today, yesterday, thisWeek, thisMonth, earlier

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .thisWeek: "Previous 7 days"
        case .thisMonth: "Previous 30 days"
        case .earlier: "Earlier"
        }
    }

    static func of(_ date: Date, now: Date, calendar: Calendar = .current) -> ConversationPeriod {
        if calendar.isDate(date, inSameDayAs: now) { return .today }
        if calendar.isDateInYesterday(date) { return .yesterday }
        let startOfToday = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: startOfToday).day ?? 0
        if days < 7 { return .thisWeek }
        if days < 30 { return .thisMonth }
        return .earlier
    }

    struct Group: Identifiable {
        let period: ConversationPeriod
        let conversations: [Conversation]
        var id: ConversationPeriod { period }
    }

    /// `conversations` (newest first) in their periods, keeping their order
    /// and leaving out the empty periods.
    static func grouping(_ conversations: [Conversation], now: Date) -> [Group] {
        let byPeriod = Dictionary(grouping: conversations) { of($0.updatedAt, now: now) }
        return allCases.compactMap { period in
            guard let members = byPeriod[period], !members.isEmpty else { return nil }
            return Group(period: period, conversations: members)
        }
    }
}

#Preview {
    NavigationStack { ChatHistoryView() }
        .environment(AppModel())
}
