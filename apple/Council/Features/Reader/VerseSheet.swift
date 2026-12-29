import CouncilCore
import SwiftUI

/// About this verse: its words, the verses related to it, and what the
/// library says about it: the commentaries that treat it, then the creeds, the
/// Fathers and the other works that cite it (`ScriptureIndex`). The native
/// counterpart of lib/src/widgets/verse_sheet.dart.
///
/// A work opens inside the sheet, in a stack of its own, so Back returns to
/// the verse and closing the sheet returns to the Bible page where it was
/// left. The bars and the buttons are the system's Liquid Glass, and so is the
/// sheet itself wherever the system draws it so (`councilGlassPage`); the list
/// between them is Quiet's.
struct VerseSheet: View {
    let study: PassageSelection.StudyVerse

    private enum Phase {
        case loading
        case loaded([RelatedVerse], [WorkMentions])
        case failed
    }

    /// How many works a group shows before "Show All": enough to see what is
    /// there without John 3:16's hundred burying the group below.
    private static let shown = 4

    @Environment(AppModel.self) private var model
    @Environment(WindowRouter.self) private var router: WindowRouter?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.councilPalette) private var palette
    @State private var phase: Phase = .loading
    @State private var opened: Set<MentionGroup> = []
    @State private var allRelated = false
    /// The works whose other places are unfolded, by source id.
    @State private var unfolded: Set<Int> = []
    @State private var path = NavigationPath()
    /// Requests made from inside the sheet (a work's Ask). They are the
    /// window's to carry out, but behind this sheet: it closes first.
    @State private var requests = WindowRouter()
    #if os(iOS)
    @State private var detent: PresentationDetent = .medium
    #endif

    var body: some View {
        NavigationStack(path: $path) {
            list
                .navigationTitle(study.verse.display)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { closeItem }
                #endif
                .councilGlassPage(isFullHeight: isFullHeight)
                .readingDestinations()
        }
        #if os(macOS)
        // On the stack rather than its first page, so that it is there in a
        // work opened from the sheet too.
        .toolbar { closeItem }
        #endif
        .environment(requests)
        .environment(\.isLookUp, true)
        .onChange(of: requests.pendingAsk) { _, request in
            guard let request else { return }
            requests.pendingAsk = nil
            dismiss()
            router?.pendingAsk = request
        }
        // Again when a pack changes: its works may have joined the library.
        .task(id: model.contentRevision) { await load() }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 600)
        #else
        .presentationDetents([.medium, .large], selection: $detent)
        // A work is for reading: give it the whole height.
        .onChange(of: path.isEmpty) { _, empty in
            if !empty { detent = .large }
        }
        #endif
    }

    private var isFullHeight: Bool {
        #if os(iOS)
        detent == .large
        #else
        false
        #endif
    }

    private var closeItem: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                #if os(macOS)
                .buttonStyle(.glass)
                #endif
        }
    }

    private func load() async {
        do {
            let found = try await model.study(study.verse, numbers: study.bible.numbers, bible: study.bible.id)
            // A pack change has started a newer look-up; this one is stale.
            guard !Task.isCancelled else { return }
            phase = .loaded(found.related, found.works)
        } catch is CancellationError {
            return
        } catch {
            phase = .failed
        }
    }

    private var list: some View {
        List {
            VStack(alignment: .leading, spacing: QuietSpace.xs) {
                Text(study.words)
                    .font(.councilReading())
                    .foregroundStyle(palette.text)
                    .lineSpacing(4)
                // The works below cite it by this number.
                if study.bible.numbers.toKingJames(study.verse).isEmpty {
                    Text("Not in the King James Version")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryLabel)
                } else if let kingJames = study.bible.numbers.kingJamesDisplay(study.verse) {
                    Text("\(kingJames) in the King James Version")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryLabel)
                }
            }
            .padding(.vertical, QuietSpace.xs)
            .quietListRow()

            switch phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            case .failed:
                quiet("Council couldn’t look this verse up.")
            case .loaded(let related, let works):
                relatedVerses(related)
                if works.isEmpty {
                    quiet("Nothing in the works you have downloaded comments on this verse or cites it. More collections are in Library.")
                }
                ForEach(MentionGroup.allCases) { group in
                    section(group, works: works.filter { $0.group == group })
                }
            }
        }
    }

    private func quiet(_ message: LocalizedStringKey) -> some View {
        Text(message)
            .font(.quietSecondary)
            .foregroundStyle(palette.secondaryLabel)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    @ViewBuilder
    private func relatedVerses(_ verses: [RelatedVerse]) -> some View {
        if !verses.isEmpty {
            let all = allRelated || verses.count <= Self.shown + 1
            Section {
                ForEach(all ? verses : Array(verses.prefix(Self.shown))) { verse in
                    NavigationLink(value: ReadingRoute.source(id: study.bible.id, title: study.bible.title,
                                                              unitID: verse.unitID,
                                                              find: SearchHits(reference: verse.reference))) {
                        VStack(alignment: .leading, spacing: QuietSpace.xs) {
                            Text(verse.reference.display)
                                .font(.quietRowTitle)
                                .foregroundStyle(palette.text)
                            Text(verse.words)
                                .font(.councilReading(size: 15, relativeTo: .subheadline))
                                .foregroundStyle(palette.text)
                                .lineLimit(3)
                        }
                        .padding(.vertical, QuietSpace.xxs)
                    }
                    .quietListRow()
                }
                if !all {
                    showAll(verses.count) { allRelated = true }
                }
            } header: {
                QuietLabel("Related verses")
                    .quietListHeader()
            } footer: {
                // The licence asks for the credit wherever they are shown.
                Text("Related verses from OpenBible.info (CC BY)")
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
                    .quietListHeader()
            }
        }
    }

    private func showAll(_ count: Int, open: @escaping () -> Void) -> some View {
        Button("Show All \(count)") {
            withAnimation(.smooth) { open() }
        }
        .buttonStyle(.plain)
        .font(.quietSecondary.weight(.medium))
        .foregroundStyle(palette.accent)
        .quietListRow()
    }

    @ViewBuilder
    private func section(_ group: MentionGroup, works: [WorkMentions]) -> some View {
        if !works.isEmpty {
            // One more than the limit is shown rather than hidden behind a
            // button as tall as it is.
            let all = opened.contains(group) || works.count <= Self.shown + 1
            Section {
                ForEach(all ? works : Array(works.prefix(Self.shown))) { work in
                    WorkRow(work: work)
                    if work.sections.count > 1 {
                        morePlaces(work)
                    }
                }
                if !all {
                    showAll(works.count) { opened.insert(group) }
                }
            } header: {
                QuietLabel(verbatim: group.heading)
                    .quietListHeader()
            }
        }
    }

    /// The work's other sections on the verse, folded away. Rows of the list
    /// rather than a `DisclosureGroup`: on the Mac a click on the group's
    /// words did nothing, only one on its small arrow, and the rows inside it
    /// stood wider than the cards around them.
    @ViewBuilder
    private func morePlaces(_ work: WorkMentions) -> some View {
        let others = work.sections.filter { $0.unitID != work.best.unitID }
        let isOpen = unfolded.contains(work.sourceID)
        Button {
            withAnimation(.smooth) {
                if unfolded.remove(work.sourceID) == nil { unfolded.insert(work.sourceID) }
            }
        } label: {
            HStack {
                Text(others.count == 1 ? "1 more place" : "\(others.count) more places")
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.quietMeta.weight(.semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .font(.quietSecondary)
            .foregroundStyle(palette.accent)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
        .accessibilityHint(work.title)
        .quietListRow()

        if isOpen {
            ForEach(others) { section in
                NavigationLink(value: work.route(to: section)) {
                    Text(section.unitTitle ?? work.title)
                        .font(.quietSecondary)
                        .foregroundStyle(palette.text)
                        .lineLimit(2)
                }
                .quietListRow()
            }
        }
    }
}

extension WorkMentions {
    fileprivate func route(to section: VerseMention) -> ReadingRoute {
        .source(id: sourceID, title: title, unitID: section.unitID, offset: section.at)
    }
}

/// A work, the section nearest the verse, and its words there.
private struct WorkRow: View {
    @Environment(\.councilPalette) private var palette
    let work: WorkMentions

    var body: some View {
        NavigationLink(value: work.route(to: work.best)) {
            VStack(alignment: .leading, spacing: QuietSpace.xs) {
                Text(work.title)
                    .font(.quietRowTitle)
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                if !place.isEmpty {
                    Text(place)
                        .font(.quietMeta)
                        .foregroundStyle(palette.secondaryLabel)
                        .lineLimit(1)
                }
                Text(work.excerpt)
                    .font(.councilReading(size: 15, relativeTo: .subheadline))
                    .foregroundStyle(palette.text)
                    .lineLimit(3)
                    .padding(.top, QuietSpace.xxs)
            }
            .padding(.vertical, QuietSpace.xxs)
        }
        .quietListRow()
    }

    /// "John Calvin · Romans 3:21-31".
    private var place: String {
        [work.author, work.best.unitTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The verses a proof text cites, over the page it was tapped on: the
/// reference, the words, and the Bible they are from. Closing it returns to
/// the page where it was left. Read in Context opens the chapter inside the
/// sheet, as a work opens in `VerseSheet`. The native counterpart of
/// lib/src/widgets/proof_text_sheet.dart.
struct ProofTextSheet: View {
    let proof: PassageSelection.OpenProof

    private enum Phase {
        case loading
        case loaded(ProofPassage)
        case failed
    }

    @Environment(AppModel.self) private var model
    @Environment(WindowRouter.self) private var router: WindowRouter?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.councilPalette) private var palette
    @State private var phase: Phase = .loading
    @State private var path = NavigationPath()
    /// As in `VerseSheet`: the window's to carry out, once this has closed.
    @State private var requests = WindowRouter()
    #if os(iOS)
    @State private var detent: PresentationDetent = .medium
    #endif

    var body: some View {
        NavigationStack(path: $path) {
            list
                .navigationTitle(proof.text.label)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { closeItem }
                #endif
                .councilGlassPage(isFullHeight: isFullHeight)
                .readingDestinations()
        }
        #if os(macOS)
        .toolbar { closeItem }
        #endif
        .environment(requests)
        .environment(\.isLookUp, true)
        .onChange(of: requests.pendingAsk) { _, request in
            guard let request else { return }
            requests.pendingAsk = nil
            dismiss()
            router?.pendingAsk = request
        }
        // Again when a pack changes: it may bring the Bible that has the book.
        .task(id: model.contentRevision) { await load() }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 420)
        #else
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: path.isEmpty) { _, empty in
            if !empty { detent = .large }
        }
        #endif
    }

    private var isFullHeight: Bool {
        #if os(iOS)
        detent == .large
        #else
        false
        #endif
    }

    private var closeItem: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                #if os(macOS)
                .buttonStyle(.glass)
                #endif
        }
    }

    private func load() async {
        guard let library = model.library else {
            phase = .failed
            return
        }
        do {
            let passage = try await library.proofPassage(proof.text, style: proof.style)
            guard !Task.isCancelled else { return }
            phase = .loaded(passage)
        } catch {
            if !Task.isCancelled { phase = .failed }
        }
    }

    private var list: some View {
        List {
            switch phase {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            case .failed:
                note("Council couldn’t look this verse up.")
            case .loaded(let passage):
                if let bible = passage.bible {
                    words(passage, bible: bible)
                    context(passage, bible: bible)
                } else {
                    note(ProofPassage.noBible(for: proof.text))
                }
            }
        }
    }

    @ViewBuilder
    private func words(_ passage: ProofPassage, bible: ProofPassage.Bible) -> some View {
        Section {
            if passage.hasWords {
                ForEach(passage.chapters) { chapter in
                    VStack(alignment: .leading, spacing: QuietSpace.s) {
                        if passage.chapters.count > 1 {
                            QuietLabel(verbatim: chapter.title)
                        }
                        ForEach(chapter.runs, id: \.self) { run in
                            Text(numbered(run, isAlone: isOneVerse(passage)))
                                .font(.councilReading())
                                .foregroundStyle(palette.text)
                                .lineSpacing(4)
                                .accessibilityLabel(spoken(run, isAlone: isOneVerse(passage)))
                        }
                    }
                    .padding(.vertical, QuietSpace.xs)
                    .quietListRow()
                }
            } else {
                note("\(bible.title) has no \(proof.text.display). The number may be a misprint in this work.")
            }
        } header: {
            if proof.text.display != proof.text.label {
                Text("\(proof.text.display) in the King James Version")
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
                    .quietListHeader()
            }
        } footer: {
            if passage.hasWords {
                Text(bible.title)
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
                    .quietListHeader()
            }
        }
    }

    /// The verses marked in their chapter.
    @ViewBuilder
    private func context(_ passage: ProofPassage, bible: ProofPassage.Bible) -> some View {
        if let chapter = passage.chapters.first {
            NavigationLink(value: ReadingRoute.source(
                id: bible.id, title: bible.title, unitID: chapter.unitID,
                find: passage.hasWords ? proof.text.references.first.flatMap { SearchHits(reference: $0) } : nil)) {
                Label("Read in Context", systemImage: "book.pages")
                    .foregroundStyle(palette.text)
            }
            .quietListRow()
        }
    }

    private func note(_ message: String) -> some View {
        Text(message)
            .font(.quietSecondary)
            .foregroundStyle(palette.secondaryLabel)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    private func isOneVerse(_ passage: ProofPassage) -> Bool {
        passage.chapters.flatMap(\.runs).joined().count == 1
    }

    /// A run of verses, each after its number where there is more than one to
    /// tell apart.
    private func numbered(_ run: [ProofVerse], isAlone: Bool) -> AttributedString {
        var out = AttributedString()
        for verse in run {
            if !out.characters.isEmpty { out += AttributedString(" ") }
            if !isAlone {
                var number = AttributedString("\(verse.number)\u{202F}")
                number.font = Font.quietMeta.bold()
                number.foregroundColor = palette.accent
                out += number
            }
            out += AttributedString(verse.text)
        }
        return out
    }

    private func spoken(_ run: [ProofVerse], isAlone: Bool) -> String {
        run.map { isAlone ? $0.text : "verse \($0.number). \($0.text)" }.joined(separator: " ")
    }
}
