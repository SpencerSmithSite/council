import CouncilCore
import SwiftUI

/// The Search tab: full-text search over everything installed, grouped by
/// work, each result opening the reader at the words it found.
///
/// Mirrors the search half of the Flutter Read tab (`_search` and `_Results`
/// in lib/src/screens/read_screen.dart): the same query, `search(text,
/// limit: 40)`, FTS5 with the LIKE fallback. What's shown differs. Flutter
/// lists the forty units flat, each with its first 160 characters, and opens
/// the passage on its own; here the units are grouped under their work (in
/// the order of each work's best match), each shows the verse or paragraph
/// that matched with the matched words in bold (`SearchSnippet`), and a tap
/// opens the whole work in the reader scrolled to the first match, with the
/// matches marked (`ReadingRoute.source(find:)`).
///
/// With nothing typed it offers the recent searches, as the system's own
/// search screens do.
///
/// Each result that holds what was typed word for word is labelled Exact,
/// one that nearly does Close, one that holds most of it In part
/// (`QuoteCheck`). A quotation in quote marks, or
/// a long line found as typed, gets a verdict in a glass banner under the
/// scope control (`QuoteVerdictBanner`): word for word, nearly, only in
/// part, or not in the library, with the source's own words and whose they
/// are, as Flutter's `_QuoteVerdictCard` does.
///
/// A query that is a Bible reference ("Romans 3:28", "Ps 23") gets the
/// passage in a glass banner above the results (`ScriptureBanner`), and
/// Return opens the chapter with the verses marked and scrolled to, as the
/// Flutter Read tab does (`ScriptureReference`, shared/golden/references).
///
/// A glass control at the top (`LibraryScopeControl`) keeps the search
/// inside one author or work; the scope is `RootView`'s too, so the shelf's
/// "Search Within…" can set it.
///
/// The query belongs to `RootView`, so the shelf's "Search Passages for …"
/// can fill it in. The field is pinned open under the title on iPhone and
/// iPad: by default a large title over a list folds the field away until the
/// list is pulled down, which on a screen whose whole purpose is the field
/// left nothing to type into. (The iOS 26 search tab that turns into a field
/// in the tab bar would be better still; see apple/PLAN.md, Phase 4.)
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette

    @Binding var query: String
    /// The author or work searched within, or nil for the whole library.
    @Binding var scope: LibraryScope?
    /// The results and the query they answer, kept together so "no results"
    /// is only shown for the query that actually found nothing, not for one
    /// still being searched.
    @State private var results: SearchResults?
    @State private var errorMessage: String?
    @State private var recents: [String] = []
    /// Every author on the shelf and in the collections, so a quotation
    /// pinned on one of them ("… — Luther") can be checked against who the
    /// library says wrote it.
    @State private var authors: [String] = []
    /// The query whose quotation verdict the reader closed.
    @State private var dismissedVerdict: String?
    /// The passage the query *is*, when it is a Bible reference ("Romans
    /// 3:28"): offered in a glass banner over the results, and opened by
    /// Return.
    @State private var scripture: ScriptureFound?
    /// The passage Return opened, pushed on this tab's stack.
    @State private var jump: ScripturePassage?
    /// The text last searched for on purpose (Return, or a recent search
    /// chosen), which is searched however short it is.
    @State private var submitted: String?

    @Environment(WindowRouter.self) private var router: WindowRouter?

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether what's typed is too short to search until the reader asks:
    /// one or two letters read the whole library for forty passages that
    /// happen to hold them (`QueryShaping.searchesAsTyped`).
    private var waitsForReturn: Bool {
        submitted != trimmedQuery && !QueryShaping.searchesAsTyped(trimmedQuery)
    }

    var body: some View {
        content
            .quietNavigationTitle("Search")
            .councilScreenBackground(grouped: true)
            .quietMeasure()
            #if os(iOS)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Words, phrases, names")
            #else
            .searchable(text: $query, prompt: "Words, phrases, names")
            #endif
            .safeAreaBar(edge: .top) { topBar }
            .onSubmit(of: .search) {
                submitted = trimmedQuery
                remember(trimmedQuery)
                openScripture(trimmedQuery)
            }
            .navigationDestination(item: $jump) { passage in
                SourceReaderView(sourceID: passage.sourceID, title: passage.sourceTitle,
                                 initialUnitID: passage.unitID, find: SearchHits(reference: passage.reference))
            }
            .task(id: model.retrieval != nil) { await loadAuthors() }
            // Restarts, cancelling the search in flight, whenever the query
            // or the scope changes, retrieval becomes available or Return
            // asks for a search that was waiting for it.
            .task(id: SearchKey(query: trimmedQuery, scope: scope?.id, ready: model.retrieval != nil,
                                waits: waitsForReturn)) {
                await search(trimmedQuery, within: scope)
            }
            // The shelf records the searches it hands over, so re-read when
            // the list comes back into view.
            .onChange(of: trimmedQuery.isEmpty, initial: true) { _, empty in
                if empty { recents = model.recentSearches.all() }
            }
            // A search that found something and was then left (a result
            // opened, another tab chosen) is one worth offering again. Not a
            // tap gesture on the rows: on a List row's link it takes the tap
            // and the link never opens.
            .onDisappear {
                if let results, results.query == trimmedQuery, !results.groups.isEmpty {
                    remember(results.query)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .preparing:
            ContentUnavailableView {
                Label("Preparing the Library", systemImage: "books.vertical")
            } description: {
                Text("Setting up the library for the first time.")
            } actions: {
                ProgressView()
            }
            .quietPageHeader(pageHeader)
        case .failed(let message):
            ContentUnavailableView("Library Unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
                .quietPageHeader(pageHeader)
        case .ready:
            if trimmedQuery.isEmpty {
                if let scope {
                    QuietEmptyState(verbatim: "Search within \(scope.name)",
                                    message: Text(scopeDescription(scope))) {
                        EmptyView()
                    }
                    .quietPageHeader(pageHeader)
                } else if recents.isEmpty {
                    QuietEmptyState("Search the library",
                                    message: Text("Find passages by word, phrase, author or work.")) {
                        suggestions
                    }
                    .quietPageHeader(pageHeader)
                } else {
                    recentList
                }
            } else if waitsForReturn {
                // Before any results or error: those are for other text.
                QuietEmptyState("Not searched yet",
                                message: Text("Words of three letters or more are searched as you type.")) {
                    Button("Search for “\(trimmedQuery)”") {
                        submitted = trimmedQuery
                        remember(trimmedQuery)
                    }
                }
                .quietPageHeader(pageHeader)
            } else if let errorMessage {
                // Said as a sentence, as Flutter does: a query that failed is
                // not a query that found nothing.
                ContentUnavailableView("Search Failed", systemImage: "exclamationmark.triangle",
                                       description: Text(errorMessage))
                    .quietPageHeader(pageHeader)
            } else if let results, !results.groups.isEmpty {
                resultList(results)
            } else if let results, results.matches(trimmedQuery, scope) {
                noResults
                    .quietPageHeader(pageHeader)
            } else {
                ProgressView()
                    .quietPageHeader(pageHeader)
            }
        }
    }

    /// The Mac's page header: what the page is for, or what was found.
    private var pageHeader: QuietPageHeader<EmptyView> {
        QuietPageHeader("Search", subtitle: subtitle)
    }

    private var subtitle: Text {
        if let results, results.matches(trimmedQuery, scope), !trimmedQuery.isEmpty, !results.groups.isEmpty {
            let passages = results.groups.reduce(0) { $0 + $1.results.count }
            let works = results.groups.count
            return Text("\(passages == 1 ? "1 passage" : "\(passages) passages") in \(works == 1 ? "1 work" : "\(works) works")")
        }
        if let scope { return Text(scopeDescription(scope)) }
        return Text("Every word of everything in your library.")
    }

    /// "Every word of the 12 works by John Calvin." / "…of Institutes of the
    /// Christian Religion."
    private func scopeDescription(_ scope: LibraryScope) -> String {
        switch scope.kind {
        case .author:
            scope.workCount == 1 ? "Every word of the one work by \(scope.name)."
                : "Every word of the \(scope.workCount) works by \(scope.name)."
        case .work:
            "Every word of \(scope.name)."
        }
    }

    /// A few ways in for a reader who hasn't searched yet: a word, a phrase,
    /// a name and a teaching, each one tap from a result.
    ///
    /// The chips wrap onto a second line rather than squeeze: in one row on
    /// an iPhone each was narrowed until "Augustine" broke as "Augus-tine".
    private var suggestions: some View {
        ChipFlow(spacing: QuietSpace.s) {
            ForEach(Self.suggestedSearches, id: \.self) { suggestion in
                Button(suggestion) {
                    query = suggestion
                    remember(suggestion)
                }
                .buttonStyle(.quietChip)
                .lineLimit(1)
                .fixedSize()
            }
        }
        .padding(.top, QuietSpace.xs)
    }

    private static let suggestedSearches = ["grace", "the Word was God", "Augustine", "baptism"]

    /// Flutter's empty `_Results`: the search only reaches what is installed,
    /// so finding nothing may mean the library is missing the text rather
    /// than that no text says it, and the way to add more is offered.
    @ViewBuilder
    private var noResults: some View {
        if let verdict = results?.verdict {
            // A quotation asked about and found nowhere: said as the answer
            // it is, not as an empty search.
            QuietEmptyState(verbatim: verdict.headline(within: scope?.name),
                            message: Text(verdict.explanation(within: scope?.name))) {
                if scope != nil {
                    Button("Search the Whole Library") { self.scope = nil }
                } else {
                    NavigationLink("Browse Collections") { BrowseView() }
                }
            }
        } else if let scope {
            // Finding nothing inside one author says nothing about the rest
            // of the library, so the way on is to look there.
            QuietEmptyState("Nothing found",
                            message: Text("Nothing in \(scope.name) matches “\(trimmedQuery)”.")) {
                Button("Search the Whole Library") { self.scope = nil }
            }
        } else {
            QuietEmptyState("Nothing found",
                            message: Text("Nothing in what you have installed matches “\(trimmedQuery)”.")) {
                NavigationLink("Browse Collections") { BrowseView() }
            }
        }
    }

    // MARK: - Results

    private func resultList(_ results: SearchResults) -> some View {
        List {
            pageHeader.listRow()
            ForEach(results.groups) { group in
                Section {
                    ForEach(group.results) { result in
                        NavigationLink(value: ReadingRoute.source(id: group.sourceID, title: group.title,
                                                                  unitID: result.id, find: results.hits)) {
                            SearchResultRow(result: result)
                        }
                        .contextMenu { scopeMenu(for: group) }
                        .quietListRow()
                    }
                } header: {
                    SearchGroupHeader(group: group)
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    /// A result's "Search Within": its work, or everything by its author.
    @ViewBuilder
    private func scopeMenu(for group: SearchGroup) -> some View {
        if scope?.kind != .work {
            Button("Search Within This Work", systemImage: "book.closed") {
                scope = LibraryScope(kind: .work, name: group.title, author: group.author,
                                     sourceIds: [group.sourceID])
            }
        }
        if let author = group.author, !author.isEmpty, scope?.kind != .author || scope?.name != author {
            Button("Search Within \(author)", systemImage: "person") {
                Task {
                    guard let shelf = try? await model.library?.shelf(),
                          let found = LibraryScope.author(author, in: shelf) else { return }
                    scope = found
                }
            }
        }
    }

    private var recentList: some View {
        List {
            pageHeader.listRow()
            Section {
                ForEach(recents, id: \.self) { recent in
                    Button {
                        submitted = recent
                        query = recent
                    } label: {
                        RecentSearchRow(text: recent)
                    }
                    // A row, not a push button (the Mac's default in a list).
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            removeRecent(recent)
                        }
                    }
                    .contextMenu {
                        Button("Remove from Recent Searches", systemImage: "trash", role: .destructive) {
                            removeRecent(recent)
                        }
                    }
                    .quietListRow()
                }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    QuietLabel("Recent searches")
                    Spacer()
                    Button("Clear") {
                        model.recentSearches.clear()
                        recents = []
                    }
                    .buttonStyle(.plain)
                    .font(.quietSecondary)
                    .foregroundStyle(palette.accent)
                    .textCase(nil)
                }
                .quietListHeader()
            }
        }
    }

    private func removeRecent(_ recent: String) {
        model.recentSearches.remove(recent)
        recents = model.recentSearches.all()
    }

    private func remember(_ query: String) {
        guard !query.isEmpty else { return }
        model.recentSearches.record(query)
        recents = model.recentSearches.all()
    }

    // MARK: - Floating bar

    /// The scope control and, for a quotation, the verdict on it: both float
    /// in Liquid Glass over the results, on the layer of controls, as the
    /// passage pinned above Ask does.
    private var topBar: some View {
        VStack(alignment: .leading, spacing: QuietSpace.s) {
            LibraryScopeControl(scope: $scope)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let scripture, scripture.matches(trimmedQuery, scope) {
                ScriptureBanner(passage: scripture.passage) {
                    router?.ask(about: scripture.passage.pinned)
                }
                .transition(.blurReplace)
            }
            if let results, results.matches(trimmedQuery, scope), let verdict = results.verdict,
               dismissedVerdict != results.query, !results.groups.isEmpty {
                QuoteVerdictBanner(verdict: verdict, found: results.verdictRow, within: scope?.name,
                                   find: results.hits) {
                    withAnimation(.smooth) { dismissedVerdict = results.query }
                }
                .transition(.blurReplace)
            }
        }
        .animation(.smooth, value: results?.verdict)
        .animation(.smooth, value: scripture)
        .padding(.horizontal)
        .padding(.vertical, QuietSpace.xs + 2)
        .frame(maxWidth: quietMeasureWidth)
    }

    /// The shelf's authors and every collection's, installed or not: a line
    /// is most often pinned on someone the reader doesn't have.
    private func loadAuthors() async {
        guard let shelf = try? await model.library?.shelf() else { return }
        var seen = Set<String>()
        let installed = shelf.compactMap { source -> String? in
            guard let author = source.author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty,
                  seen.insert(author).inserted else { return nil }
            return author
        }
        authors = installed + (model.packLibrary.catalogue?.authors ?? []).filter { seen.insert($0).inserted }
    }

    private func search(_ text: String, within: LibraryScope?) async {
        guard !text.isEmpty, let retrieval = model.retrieval else {
            results = nil
            errorMessage = nil
            scripture = nil
            return
        }
        let waits = waitsForReturn
        if waits {
            // Nothing will replace the last text's answer, so drop it now.
            results = nil
            errorMessage = nil
        }
        // A short pause so typing a word runs one search, not one per letter;
        // the sleep throws when the next keystroke cancels this task.
        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }

        let passage = await scripturePassage(text, within: within, retrieval: retrieval)
        guard !Task.isCancelled else { return }
        scripture = passage.map { ScriptureFound(query: text, scope: within?.id, passage: $0) }
        // "Jn 3" is still looked up above: a reference costs next to nothing.
        if waits { return }

        do {
            // The Read tab's limit in the Flutter app.
            let search = try await retrieval.lexicalSearch(text, limit: 40, within: within)
            let built = await SearchResults.build(query: text, scope: within?.id, search: search, authors: authors)
            guard !Task.isCancelled else { return }
            results = built
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "Something went wrong searching for that. Try different wording."
        }
    }
}

extension SearchView {
    /// The KJV passage `text` names when the whole of it is a Bible
    /// reference, unless the search is kept to works that leave it out.
    fileprivate func scripturePassage(_ text: String, within: LibraryScope?,
                                      retrieval: Retrieval) async -> ScripturePassage? {
        guard let reference = ScriptureReference.parse(text),
              let passage = try? await retrieval.scripturePassage(reference) else { return nil }
        if let within, !within.sourceIds.contains(passage.sourceID) { return nil }
        return passage
    }

    /// Return on a Bible reference: straight to its chapter, at the verse.
    fileprivate func openScripture(_ text: String) {
        if let scripture, scripture.matches(text, scope) {
            jump = scripture.passage
            return
        }
        guard let retrieval = model.retrieval, ScriptureReference.parse(text) != nil else { return }
        let within = scope
        Task {
            guard let passage = await scripturePassage(text, within: within, retrieval: retrieval),
                  text == trimmedQuery else { return }
            jump = passage
        }
    }
}

/// The passage a Bible reference typed into Search names, and the query it
/// answers.
private struct ScriptureFound: Equatable {
    let query: String
    let scope: String?
    let passage: ScripturePassage

    func matches(_ query: String, _ scope: LibraryScope?) -> Bool {
        self.query == query && self.scope == scope?.id
    }
}

extension ScripturePassage {
    /// Pinned in Ask: the verses cited, or the whole chapter.
    var pinned: PinnedPassage {
        PinnedPassage(contentUnitId: unitID, quote: quote(), reference: reference.display, sourceTitle: sourceTitle)
    }
}

private struct SearchKey: Hashable {
    let query: String
    let scope: String?
    let ready: Bool
    let waits: Bool
}

// MARK: - Model

/// One search's answer, arranged for the screen.
private struct SearchResults: Sendable {
    let query: String
    /// The `LibraryScope.id` searched within, if any.
    let scope: String?
    let hits: SearchHits
    let groups: [SearchGroup]
    /// What the search says about the query as a quotation, when it says
    /// anything (`QuoteCheck.offersVerdict`).
    let verdict: QuoteVerdict?
    /// The passage that holds the quotation, which leads the results.
    let verdictRow: QuoteVerdictFound?

    /// Groups the rows under their work, in the order each work first
    /// appears (so the work with the best match leads), keeping the search's
    /// own order inside each, and cuts each row's snippet.
    ///
    /// Off the main actor: forty chapters segmented and scanned is real work.
    /// Short enough to fit the row's four lines on an iPhone. A hit near
    /// the end of a long paragraph pins the window to the paragraph's end,
    /// and with the default length the row's line limit then cut the hit
    /// itself off ("incar…").
    nonisolated static let snippetLength = 150

    @concurrent
    nonisolated static func build(query: String, scope: String?, search: LexicalSearch,
                                  authors: [String] = []) async -> SearchResults {
        let hits = SearchHits(query: query, search: search)

        // How closely each row holds what was typed (`QuoteCheck`), for its
        // Exact or Close label and, as a quotation, for the verdict.
        var rows = search.rows
        let quotes = QuoteCheck.quotations(query)
        var matches = quotes.isEmpty ? [] : rows.map { QuoteCheck.matchAny(quotes, $0.content) }
        var verdict: QuoteVerdict?
        var verdictRow: QuoteVerdictFound?
        if !quotes.isEmpty {
            let judged = QuoteCheck.judge(query, contents: rows.map(\.content), matches: matches,
                                          years: rows.map(\.dateComposed), works: rows.map(\.sourceId),
                                          known: authors)
            if QuoteCheck.offersVerdict(query, judged.kind) {
                verdict = judged
                // The passage the verdict is about leads, so the banner and
                // the first result agree.
                if let lead = judged.index {
                    rows.insert(rows.remove(at: lead), at: 0)
                    matches.insert(matches.remove(at: lead), at: 0)
                    let row = rows[0]
                    verdictRow = QuoteVerdictFound(
                        unitID: row.id, sourceID: row.sourceId ?? -1, sourceTitle: row.sourceTitle ?? "Untitled",
                        title: row.title, author: row.sourceAuthor,
                        words: QuoteCheck.sourceWords(row.content, judged.match))
                }
            }
        }

        var order: [Int] = []
        var groups: [Int: SearchGroup] = [:]
        for (index, row) in rows.enumerated() {
            let match = matches.isEmpty ? nil : matches[index]
            // A row that holds the quotation shows the words it matched, not
            // the first of the search's words in it.
            var rowHits = hits.ranges(in: row.content)
            if let match, match.kind != .none {
                let from = rowHits.filter { $0.lowerBound >= match.range.lowerBound }
                rowHits = (from.first?.lowerBound ?? .max) < match.range.upperBound ? from : [match.range]
            }
            // The search joins `sources`, so every row has one; -1 keeps a
            // row the schema let through without one rather than dropping it.
            let sourceID = row.sourceId ?? -1
            // FTS searches titles too, so a section can be found by its
            // title alone; the title's marks are then the only ones.
            let result = SearchResult(
                id: row.id, title: row.title ?? "Untitled",
                titleHits: hits.ranges(in: row.title ?? ""),
                snippet: SearchSnippet(content: row.content, passage: SegmentedPassage(row.content),
                                       hits: rowHits, maxLength: snippetLength),
                match: match?.kind ?? .none)
            if groups[sourceID] == nil {
                order.append(sourceID)
                groups[sourceID] = SearchGroup(sourceID: sourceID, title: row.sourceTitle ?? "Untitled",
                                               author: row.sourceAuthor, tradition: row.tradition, results: [])
            }
            groups[sourceID]?.results.append(result)
        }
        return SearchResults(query: query, scope: scope, hits: hits, groups: order.compactMap { groups[$0] },
                             verdict: verdict, verdictRow: verdictRow)
    }

    /// Whether these are the results for `query` within `scope`, rather than
    /// for what was on screen before it changed.
    func matches(_ query: String, _ scope: LibraryScope?) -> Bool {
        self.query == query && self.scope == scope?.id
    }
}

private struct SearchGroup: Sendable, Identifiable {
    let sourceID: Int
    let title: String
    let author: String?
    let tradition: String?
    var results: [SearchResult]

    var id: Int { sourceID }
}

private struct SearchResult: Sendable, Identifiable {
    let id: Int
    let title: String
    /// The search's words in `title`, as UTF-16 ranges.
    let titleHits: [Range<Int>]
    let snippet: SearchSnippet
    /// How closely the passage holds what was typed: labelled Exact or Close.
    let match: QuoteMatchKind
}

// MARK: - Rows

/// A recent search: the words, set as they were typed, with the clock
/// that says what kind of row this is and the arrow that says it runs again.
private struct RecentSearchRow: View {
    let text: String
    @Environment(\.councilPalette) private var palette

    var body: some View {
        HStack(spacing: QuietSpace.m) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(palette.secondaryLabel)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(palette.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.left")
                .font(.quietMeta)
                .foregroundStyle(palette.secondaryLabel)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
    }
}

/// A work in the results: its title in the display serif, as a shelf is
/// named in the Library, with its author and tradition beneath.
private struct SearchGroupHeader: View {
    let group: SearchGroup
    @Environment(\.councilPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.xxs) {
            Text(group.title)
                .font(.quietSectionTitle)
                .foregroundStyle(palette.text)
            if let detail {
                Text(detail)
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
            }
        }
        .textCase(nil)
        .padding(.top, QuietSpace.s)
        .quietListHeader()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// "Author · Tradition", whichever are known and not just the title again.
    private var detail: String? {
        let parts = [group.author, group.tradition].compactMap { part -> String? in
            guard let part, !part.isEmpty, part != group.title else { return nil }
            return part
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private struct SearchResultRow: View {
    let result: SearchResult
    @Environment(\.councilPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.xs) {
            // Words found in the title carry the reader's find mark rather
            // than bold, which a title already is. A section found by its
            // title alone shows its opening below, nothing in it marked.
            HStack(alignment: .firstTextBaseline, spacing: QuietSpace.s) {
                Text(FindMarks.attributed(result.title, marks: result.titleHits, dark: colorScheme == .dark))
                    .font(.quietRowTitle)
                    .foregroundStyle(palette.text)
                if result.match != .none {
                    Spacer(minLength: 0)
                    MatchLabel(kind: result.match)
                }
            }
            Text(snippet)
                .font(.quietSecondary)
                .lineSpacing(2)
                .lineLimit(4)
        }
    }

    /// The matching verse: its number in the accent, the text in the
    /// secondary colour, and the matched words in bold in the text colour so
    /// they stand out the way a find does.
    private var snippet: AttributedString {
        let snippet = result.snippet
        var out = AttributedString()
        if let number = snippet.number {
            var marker = AttributedString("\(number) ")
            marker.foregroundColor = palette.accent
            marker.font = Font.quietSecondary.weight(.bold)
            out += marker
        }
        if snippet.leadingEllipsis { out += plain("…") }

        let units = Array(snippet.text.utf16)
        var cursor = 0
        for hit in snippet.hits where hit.lowerBound >= cursor && hit.upperBound <= units.count {
            out += plain(String(decoding: units[cursor..<hit.lowerBound], as: UTF16.self))
            var word = AttributedString(String(decoding: units[hit], as: UTF16.self))
            word.foregroundColor = palette.text
            word.font = Font.quietSecondary.weight(.semibold)
            out += word
            cursor = hit.upperBound
        }
        out += plain(String(decoding: units[cursor...], as: UTF16.self))
        if snippet.trailingEllipsis { out += plain("…") }
        return out
    }

    private func plain(_ text: String) -> AttributedString {
        var run = AttributedString(text)
        run.foregroundColor = palette.secondaryLabel
        return run
    }
}

/// A Bible reference typed into Search, answered: the reference, its words
/// and where they're from, floating in Liquid Glass over the results under
/// the scope control, as the quotation verdict does. Open goes to the
/// chapter with the verses marked; Ask pins them in the Ask tab.
private struct ScriptureBanner: View {
    let passage: ScripturePassage
    let ask: () -> Void

    @Environment(\.councilPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.xs + 2) {
            HStack(alignment: .firstTextBaseline, spacing: QuietSpace.s) {
                Image(systemName: "book.closed")
                    .foregroundStyle(palette.accent)
                    .imageScale(.medium)
                    .accessibilityHidden(true)
                Text(passage.reference.display)
                    .font(.quietRowTitle)
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Ask", systemImage: "bubble.left.and.text.bubble.right", action: ask)
                    .labelStyle(.titleOnly)
                    .font(.quietMeta.weight(.semibold))
                    .buttonStyle(.borderless)
                    .help("Ask about \(passage.reference.display)")
                NavigationLink("Open", value: ReadingRoute.source(id: passage.sourceID, title: passage.sourceTitle,
                                                                  unitID: passage.unitID,
                                                                  find: SearchHits(reference: passage.reference)))
                    .font(.quietMeta.weight(.semibold))
                    .buttonStyle(.borderless)
            }
            VStack(alignment: .leading, spacing: QuietSpace.xxs) {
                Text(passage.quote(maxLength: 280))
                    .font(.quietSecondary)
                    .foregroundStyle(palette.text)
                    .lineLimit(4)
                Text(passage.sourceTitle)
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .quietQuotationMark(.banner)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassEffect(Glass.regular.tint(palette.accent.opacity(0.08)), in: .quietCard)
        .accessibilityElement(children: .contain)
    }
}

/// The passage that holds a quotation, as `QuoteVerdictBanner` shows it.
private struct QuoteVerdictFound: Sendable, Hashable {
    let unitID: Int
    let sourceID: Int
    let sourceTitle: String
    let title: String?
    let author: String?
    /// The passage's own words where it matched, which may differ from what
    /// was typed.
    let words: String
}

/// "Exact", "Close" or "In part" beside a result or an Ask citation: how
/// much weight it can bear as the source of what was typed, in the verdict's
/// own terms (word for word, nearly, only in part). Nothing for a passage
/// that only shares words. Part of the row (the content layer), so a tinted
/// capsule, not glass. Ask's citations wear it too (`ChatView`).
struct MatchLabel: View {
    let kind: QuoteMatchKind
    @Environment(\.councilPalette) private var palette

    var body: some View {
        if let word {
            let exact = kind == .exact
            let tint = exact ? palette.accent : palette.secondaryLabel
            Text(word)
                .font(.quietMeta.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, QuietSpace.s)
                .padding(.vertical, 2)
                .background(tint.opacity(exact ? 0.12 : kind == .near ? 0.08 : 0.05), in: .capsule)
                .fixedSize()
                .accessibilityLabel(accessibilityText)
        }
    }

    private var word: String? {
        switch kind {
        case .exact: "Exact"
        case .near: "Close"
        case .partial: "In part"
        case .none: nil
        }
    }

    private var accessibilityText: String {
        switch kind {
        case .exact: "Exact match"
        case .near: "Close match"
        default: "Matches in part"
        }
    }
}

/// The answer to "is this quote real?", floating in Liquid Glass over the
/// results under the scope control: how closely the library holds the line,
/// the words as the source has them, and whose they are. Flutter's
/// `_QuoteVerdictCard` says the same at the top of its list.
///
/// Closable, as the passage pinned above Ask is, for a reader who has their
/// answer and wants the results.
private struct QuoteVerdictBanner: View {

    let verdict: QuoteVerdict
    let found: QuoteVerdictFound?
    let within: String?
    let find: SearchHits
    let dismiss: () -> Void

    @Environment(\.councilPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: QuietSpace.xs + 2) {
            HStack(alignment: .firstTextBaseline, spacing: QuietSpace.s) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                    .imageScale(.medium)
                    .accessibilityHidden(true)
                Text(verdict.headline(within: within))
                    .font(.quietRowTitle)
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let found {
                    NavigationLink("Open", value: ReadingRoute.source(id: found.sourceID, title: found.sourceTitle,
                                                                      unitID: found.unitID, find: find))
                        .font(.quietMeta.weight(.semibold))
                        .buttonStyle(.borderless)
                }
                Button("Close", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .font(.quietMeta.weight(.semibold))
                    .buttonStyle(.borderless)
                    .foregroundStyle(palette.secondaryLabel)
                    .help("Close the quotation check")
            }

            if let found, verdict.kind != .none {
                VStack(alignment: .leading, spacing: QuietSpace.xxs) {
                    Text(found.words)
                        .font(.quietSecondary)
                        .foregroundStyle(palette.text)
                        .lineLimit(3)
                    Text(sourceLine(found))
                        .font(.quietMeta)
                        .foregroundStyle(palette.secondaryLabel)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .quietQuotationMark(.banner)
                if let note = verdict.attributionNote(found.author) {
                    Text(note)
                        .font(.quietMeta.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                if verdict.kind != .exact {
                    Text(verdict.explanation(within: within))
                        .font(.quietMeta)
                        .foregroundStyle(palette.secondaryLabel)
                }
            } else {
                Text(verdict.explanation(within: within))
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        // Floats over the results with the scope control, so Liquid Glass,
        // as the bars around it are; tinted faintly with the accent when the
        // line was found, so the answer reads at a glance.
        .glassEffect(found != nil && verdict.kind <= .near ? Glass.regular.tint(palette.accent.opacity(0.08))
                         : Glass.regular, in: .quietCard)
        .accessibilityElement(children: .contain)
    }

    /// "Augustine of Hippo · The Confessions · Book I · also in 2 other works"
    private func sourceLine(_ found: QuoteVerdictFound) -> String {
        var parts = [found.author, found.sourceTitle, found.title].compactMap { part -> String? in
            guard let part = part?.trimmingCharacters(in: .whitespacesAndNewlines), !part.isEmpty else { return nil }
            return part
        }
        if let also = verdict.alsoNote { parts.append(also.lowercasedFirst) }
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
        verdict.kind <= .near ? palette.accent : palette.secondaryLabel
    }
}

private extension String {
    /// "Also in 2 other works." as the end of a line: "also in 2 other works".
    var lowercasedFirst: String {
        var text = self
        if text.hasSuffix(".") { text.removeLast() }
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}

/// Chips laid out like words in a centred paragraph: as many to a line as
/// fit at their natural width, each line centred, the next line below.
private struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(for: subviews, width: proposal.width ?? .infinity)
        let width = lines.map(\.width).max() ?? 0
        let height = lines.map(\.height).reduce(0, +) + spacing * CGFloat(max(lines.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(for: subviews, width: bounds.width) {
            var x = bounds.minX + (bounds.width - line.width) / 2
            for index in line.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + spacing
        }
    }

    private struct Line {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func lines(for subviews: Subviews, width: CGFloat) -> [Line] {
        var lines: [Line] = []
        var line = Line()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = line.indices.isEmpty ? size.width : line.width + spacing + size.width
            if !line.indices.isEmpty, needed > width {
                lines.append(line)
                line = Line()
            }
            line.width = line.indices.isEmpty ? size.width : line.width + spacing + size.width
            line.height = max(line.height, size.height)
            line.indices.append(index)
        }
        if !line.indices.isEmpty { lines.append(line) }
        return lines
    }
}

#Preview {
    @Previewable @State var query = "grace"
    @Previewable @State var scope: LibraryScope?
    NavigationStack { SearchView(query: $query, scope: $scope) }
        .environment(AppModel())
}

// MARK: - Scope

/// What Search or Ask is kept inside, and the way to change it: a Liquid
/// Glass capsule reading "Whole Library", or "Within John Calvin" beside a
/// glass ✕ that goes back to the whole library. The two shapes share a
/// `GlassEffectContainer`, so the ✕ flows out of the capsule when a scope is
/// chosen and back into it when it is cleared.
///
/// It floats over the content (a search's results, a conversation) in a
/// `safeAreaBar`, which is where glass belongs: on the layer of controls,
/// not on the page. Flutter's `LibraryScopeChip` is the same control.
struct LibraryScopeControl: View {
    @Binding var scope: LibraryScope?

    @Environment(\.councilPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass
    @State private var choosing = false

    var body: some View {
        GlassEffectContainer(spacing: QuietSpace.s) {
            HStack(spacing: QuietSpace.xs) {
                Button {
                    choosing = true
                } label: {
                    HStack(spacing: QuietSpace.xs + 2) {
                        Image(systemName: symbol)
                            .imageScale(.small)
                        Text(title)
                            .lineLimit(1)
                        if scope == nil {
                            Image(systemName: "chevron.down")
                                .font(.quietMeta.weight(.semibold))
                                .imageScale(.small)
                        }
                    }
                    .font(scope == nil ? Font.quietSecondary : Font.quietSecondary.weight(.semibold))
                    .foregroundStyle(scope == nil ? palette.secondaryLabel : palette.accent)
                    .padding(.horizontal, QuietSpace.m + 2)
                    .frame(minHeight: 34)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .glassEffectID("scope", in: glass)
                .accessibilityLabel(scope.map { "Within \($0.name)" } ?? "Whole Library")
                .accessibilityHint("Chooses an author or work to search and ask within.")

                if scope != nil {
                    Button("Search the Whole Library", systemImage: "xmark") {
                        withAnimation(reduceMotion ? nil : .smooth) { scope = nil }
                    }
                    .labelStyle(.iconOnly)
                    .font(.quietMeta.weight(.semibold))
                    .foregroundStyle(palette.secondaryLabel)
                    .frame(width: 34, height: 34)
                    .contentShape(.circle)
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .glassEffectID("clear", in: glass)
                    .help("Search the whole library")
                }
            }
        }
        .sheet(isPresented: $choosing) {
            LibraryScopePicker(selection: Binding(
                get: { scope },
                set: { new in withAnimation(reduceMotion ? nil : .smooth) { scope = new } }))
            .councilSheet()
        }
    }

    private var title: String {
        guard let scope else { return "Whole Library" }
        return "Within \(scope.name)"
    }

    private var symbol: String {
        switch scope?.kind {
        case nil: "line.3.horizontal.decrease"
        case .author: "person"
        case .work: "book.closed"
        }
    }
}

extension View {
    /// `LibraryScopeControl` floating at the top of the page, lined up with
    /// the measure's leading edge.
    func libraryScopeBar(_ scope: Binding<LibraryScope?>) -> some View {
        safeAreaBar(edge: .top) {
            LibraryScopeControl(scope: scope)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.vertical, QuietSpace.xs + 2)
                .frame(maxWidth: quietMeasureWidth)
        }
    }
}

/// Chooses an author or work to search and ask within: the whole library
/// first, then every author with their number of works, then every work,
/// filtered by what is typed. A sheet, so on iPhone and iPad it is the
/// system's glass sheet at half height, pulled up for the full list.
struct LibraryScopePicker: View {
    @Binding var selection: LibraryScope?

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""
    @State private var authors: [LibraryScope]?
    @State private var works: [LibraryScope] = []
    @State private var failed = false

    /// What the works are listed for: the library opening, or changing.
    private struct LibraryKey: Equatable {
        let content: Int
        let ready: Bool
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Search and Ask Within")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $filter, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Authors and works")
                #else
                .searchable(text: $filter, prompt: "Authors and works")
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                }
                .councilScreenBackground(grouped: true)
        }
        .task(id: LibraryKey(content: model.contentRevision, ready: model.library != nil)) { await load() }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 520, idealHeight: 620)
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if failed {
            ContentUnavailableView("Library Unavailable", systemImage: "exclamationmark.triangle",
                                   description: Text("The library couldn't be read just now."))
        } else if let authors {
            let shownAuthors = authors.filter { $0.matches(filter) }
            let shownWorks = works.filter { $0.matches(filter) }
            List {
                if filter.isEmpty {
                    Section {
                        row(nil, title: "Whole Library", detail: "Everything you have installed",
                            symbol: "books.vertical")
                    }
                }
                if !shownAuthors.isEmpty {
                    Section {
                        ForEach(shownAuthors) { author in
                            row(author, title: author.name,
                                detail: author.workCount == 1 ? "1 work" : "\(author.workCount) works",
                                symbol: "person")
                        }
                    } header: {
                        QuietLabel("Authors")
                    }
                }
                if !shownWorks.isEmpty {
                    Section {
                        ForEach(shownWorks) { work in
                            row(work, title: work.name, detail: work.author, symbol: "book.closed", isWork: true)
                        }
                    } header: {
                        QuietLabel("Works")
                    }
                }
            }
            .overlay {
                if !filter.isEmpty, shownAuthors.isEmpty, shownWorks.isEmpty {
                    ContentUnavailableView.search(text: filter)
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ scope: LibraryScope?, title: String, detail: String?, symbol: String,
                     isWork: Bool = false) -> some View {
        let chosen = scope?.id == selection?.id
        return Button {
            selection = scope
            dismiss()
        } label: {
            HStack(spacing: QuietSpace.m) {
                Image(systemName: symbol)
                    .foregroundStyle(palette.secondaryLabel)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: QuietSpace.xxs) {
                    Text(title)
                        .font(isWork ? Font.quietRowTitle : Font.body)
                        .foregroundStyle(palette.text)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.quietMeta)
                            .foregroundStyle(palette.secondaryLabel)
                    }
                }
                Spacer(minLength: 0)
                if chosen {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .quietListRow()
    }

    private func load() async {
        guard let library = model.library else { return }
        do {
            let shelf = try await library.shelf()
            authors = LibraryScope.authors(in: shelf)
            works = LibraryScope.works(in: shelf)
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
