import CouncilCore
import SwiftUI

/// One note: the quotation it was taken from, which can't be edited, and the
/// reader's own words, which save as they're typed. Mirrors
/// `NoteEditorScreen` in lib/src/screens/note_editor_screen.dart.
///
/// Pushed from the Notes list, and presented in a sheet (inside its own
/// `NavigationStack`) by the reader straight after "Note" creates one. It
/// works the same in both: it closes itself with `dismiss`, which pops the
/// push or dismisses the sheet. In the sheet, "Open Passage" only works if
/// that stack applies `.readingDestinations()`.
///
/// There is no Save button, as in Flutter and every notes app. The body is
/// written a moment after typing pauses, again when the screen goes away, and
/// when the app goes to the background, so neither a back gesture nor the app
/// being killed afterwards can lose what was typed. What is stored is the
/// trimmed text; the field itself is never rewritten under the cursor. If it
/// can't be written, the editor says so and keeps trying: with no Save
/// button, a failure that only went to a log would look like a saved note.
/// Words still unsaved as the screen goes are kept apart and saved at the next
/// launch, or put back when the note is next opened. All of that is
/// `NoteEditing`, in the core; this is how it looks.
///
/// A note that was created by opening this screen and never written in is
/// deleted again when the screen goes away (Flutter's `_commit`), or "Note"
/// followed by a change of mind would leave a bare quotation in the Notes
/// list for good.
struct NoteEditorView: View {
    let noteID: Int
    /// Put the cursor in the body on appear: true when the note was just
    /// created from a selection and is still empty.
    var autofocus = false

    @Environment(AppModel.self) private var model
    @Environment(\.councilPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The note and what becomes of what is typed.
    @State private var editing = NoteEditing()
    @State private var deleteFailed = false
    @State private var confirmingDelete = false
    /// Set while the passage is pushed over the editor, so the disappearance
    /// that causes saves but doesn't treat the note as abandoned.
    @State private var openingPassage = false
    @FocusState private var bodyFocused: Bool

    var body: some View {
        content
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .councilScreenBackground()
            // Plain on the Mac, for the reason the reader's is: pushed onto
            // Notes' stack, whose root has a search field, a customisable
            // toolbar is the one that crashed AppKit's toolbar layout.
            #if os(macOS)
            .toolbar { toolbarContent }
            #else
            .toolbar(id: "note-editor") { toolbarContent }
            #endif
            .confirmationDialog("Delete this note?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task { await deleteNote() }
                }
            } message: {
                Text("What you wrote will be removed. The passage itself is untouched.")
            }
            .alert("This Note Couldn’t Be Deleted", isPresented: $deleteFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("It is still in your notes. Try again.")
            }
            // In the sheet, a swipe down would throw away words that are
            // nowhere else yet.
            .interactiveDismissDisabled(editing.problem != nil)
            .task(id: model.annotations != nil) { await load() }
            // Write a moment after typing pauses. Restarted, and the pending
            // write cancelled, by every keystroke.
            .task(id: editing.text) {
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                editing.save()
            }
            .onChange(of: model.annotationsRevision) { _, _ in
                Task { await editing.storeChanged() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { editing.setDown() }
            }
            .onAppear { openingPassage = false }
            .onDisappear { editing.leave(toPassage: openingPassage) }
    }

    private var title: String {
        if editing.phase == .editing, let reference = editing.note?.reference, !reference.isEmpty {
            return reference
        }
        return "Note"
    }

    @ViewBuilder
    private var content: some View {
        switch editing.phase {
        case .loading:
            ProgressView()
        case .unreadable:
            ContentUnavailableView {
                Label("This Note Couldn’t Be Opened", systemImage: "exclamationmark.triangle")
            } description: {
                Text("It is still in your library.")
            } actions: {
                Button("Try Again") { Task { await load() } }
            }
        case .missing:
            ContentUnavailableView("Note Deleted", systemImage: "note.text",
                                   description: Text("This note is no longer in your library."))
        case .editing:
            VStack(alignment: .leading, spacing: QuietSpace.m) {
                if let note = editing.note, let quote = note.quote, !quote.isEmpty {
                    quotation(quote, note: note)
                }
                notice
                editor
            }
            // A column held to the reader's measure and centred, with the
            // page's margins, as every other screen is: the editor ran to
            // the window's edges, flush against the Mac's sidebar.
            .padding(.horizontal, QuietSpace.l)
            .padding(.top, QuietSpace.m)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }

    /// The passage the note is about: the corpus's words, so read-only, and
    /// a way back to them.
    private func quotation(_ quote: String, note: Note) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Capped, because a note about nine verses should still leave room
            // to write. The whole passage is a tap away.
            Text(quote)
                .foregroundStyle(palette.text)
                .lineSpacing(3)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 8)
                .textSelection(.enabled)
            let provenance = [note.reference, note.sourceTitle]
                .compactMap { $0?.isEmpty == false ? $0 : nil }
                .joined(separator: " · ")
            if !provenance.isEmpty {
                Text(provenance)
                    .font(.quietMeta)
                    .foregroundStyle(palette.secondaryLabel)
            }
            if !note.unplaced, let unitID = note.contentUnitId {
                NavigationLink(value: ReadingRoute.passage(id: unitID)) {
                    Label("Open Passage", systemImage: "text.quote")
                        .font(.quietSecondary.weight(.medium))
                }
                .buttonStyle(.borderless)
                .simultaneousGesture(TapGesture().onEnded {
                    openingPassage = true
                    editing.save()
                })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .quietQuotationMark(.card)
        .padding(QuietSpace.l)
        .background(palette.surface, in: .quietCard)
        .accessibilityElement(children: .contain)
    }

    /// What the reader needs to know about the words on screen, if anything.
    @ViewBuilder
    private var notice: some View {
        switch editing.problem {
        case .notSaved:
            noticeRow("This note couldn’t be saved. Keep it open and try again, or copy what you wrote.") {
                Button("Try Again") { editing.save() }
            }
        case .changedElsewhere:
            noticeRow("This note was also changed in another window.") {
                Button("Keep This One") { editing.keepMine() }
                Button("Use the Other") { Task { await editing.takeOther() } }
            }
        case nil:
            if let earlier = editing.earlier {
                noticeRow("Words you typed here before weren’t saved: “\(earlier)”") {
                    Button("Add Them") { editing.addEarlier() }
                    Button("Discard") { editing.discardEarlier() }
                }
            }
        }
    }

    private func noticeRow(_ text: LocalizedStringKey, @ViewBuilder actions: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: QuietSpace.s) {
            Label(text, systemImage: "exclamationmark.circle")
                .font(.quietSecondary)
                .foregroundStyle(palette.error)
                .lineLimit(6)
                .textSelection(.enabled)
            HStack(spacing: QuietSpace.m) { actions() }
                .buttonStyle(.borderless)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var editor: some View {
        TextEditor(text: $editing.text)
            .focused($bodyFocused)
            .font(.councilStyle(.body))
            .lineSpacing(4)
            .foregroundStyle(palette.text)
            .scrollContentBackground(.hidden)
            // No scroller of its own: with "Show scroll bars: Always" the Mac
            // drew an empty track beside even a one-line note (`.hidden`
            // gives way to that setting; `.never` doesn't). It still scrolls
            // with the wheel, trackpad and keyboard, and follows the caret.
            .scrollIndicators(.never)
            .scrollDismissesKeyboard(.interactively)
            #if os(iOS)
            .textInputAutocapitalization(.sentences)
            #endif
            .overlay(alignment: .topLeading) {
                if editing.text.isEmpty {
                    // TextEditor has no placeholder; this sits where its first
                    // line starts and lets taps through.
                    Text("Your thoughts on this passage…")
                        .foregroundStyle(palette.secondaryLabel)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel("Note")
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
    }

    /// Customisable on iPad (not the Mac: see `body`), so each has an id.
    @ToolbarContentBuilder
    private var toolbarContent: some CustomizableToolbarContent {
        // Always present, disabled until the note has loaded: an item that
        // comes and goes in a customisable toolbar can crash the Mac's
        // toolbar (see the shelf's Collapse All).
        ToolbarItem(id: "share", placement: .primaryAction) {
            if editing.phase == .editing, let note = editing.note {
                ShareLink(item: shareText(note)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            } else {
                Button {} label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .disabled(true)
            }
        }
        ToolbarItem(id: "delete", placement: .primaryAction) {
            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .disabled(editing.phase != .editing)
        }
    }

    /// The quotation with its reference, then what the reader wrote.
    private func shareText(_ note: Note) -> String {
        var parts: [String] = []
        if let quote = note.quote, !quote.isEmpty {
            parts.append("“\(quote)”")
            let provenance = [note.reference, note.sourceTitle]
                .compactMap { $0?.isEmpty == false ? $0 : nil }
                .joined(separator: ", ")
            if !provenance.isEmpty { parts.append("— \(provenance)") }
        }
        let body = editing.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty { parts.append(body) }
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Data

    private func load() async {
        guard let store = model.annotations else { return }
        // Again when the passage opened from here is closed: only the first
        // time puts the cursor in the body.
        guard editing.phase != .editing else { return }
        await editing.load(id: noteID, from: store)
        if editing.phase == .editing, autofocus { bodyFocused = true }
    }

    private func deleteNote() async {
        do {
            try await editing.delete()
            dismiss()
        } catch {
            deleteFailed = true
        }
    }
}

#Preview {
    NavigationStack { NoteEditorView(noteID: 1) }
        .environment(AppModel())
}
