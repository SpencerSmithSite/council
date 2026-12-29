import CouncilCore
import SwiftUI

extension View {
    /// The actions on a passage selection, for a screen showing `PassageText`:
    /// the system toolbar while something is selected (a bottom bar on iPhone
    /// and iPad, window toolbar items on the Mac) and the note editor sheet
    /// that "Note" opens. Shared by the reader and the passage screen.
    ///
    /// The toolbar is Flutter's `PassageActionBar` (lib/src/reader/
    /// passage_action_bar.dart) as system chrome: Flutter drew a floating pill
    /// of its own; here the bar is the platform's Liquid Glass toolbar and the
    /// palette a menu rather than a sheet. The count ("3 verses selected") is
    /// the screen's navigation subtitle while the selection lasts, as Photos
    /// and Files show their count in the title in select mode: on an iPhone
    /// the bottom bar has room for the clear button and the five actions, and
    /// with the count as well it folds Highlight, Note and Ask into an
    /// overflow menu. Screens read it from `PassageSelection.subtitle`.
    func passageActions(_ selection: PassageSelection) -> some View {
        modifier(PassageActionsModifier(selection: selection))
    }
}

private struct PassageActionsModifier: ViewModifier {
    let selection: PassageSelection
    @Environment(AppModel.self) private var model
    @Environment(WindowRouter.self) private var router: WindowRouter?
    #if os(macOS)
    @Environment(\.isLookUp) private var isLookUp
    #endif

    func body(content: Content) -> some View {
        @Bindable var selection = selection

        content
            .toolbar {
                if !selection.isEmpty {
                    #if os(iOS)
                    ToolbarItem(placement: .bottomBar) {
                        Button("Clear Selection", systemImage: "xmark") {
                            withAnimation { selection.clear() }
                        }
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItemGroup(placement: .bottomBar) {
                        PassageActionButtons(selection: selection, store: model.annotations,
                                             ask: { router?.ask(about: $0) })
                    }
                    #else
                    if isLookUp {
                        // A sheet's top bar doesn't show these; the system's
                        // bar at its foot does.
                        ToolbarItemGroup(placement: .automatic) {
                            Group {
                                PassageActionButtons(selection: selection, store: model.annotations,
                                                     ask: { router?.ask(about: $0) })
                                clearButton(symbol: "text.badge.xmark")
                            }
                            .sheetFootButtons()
                        }
                    } else {
                        ToolbarItemGroup(placement: .primaryAction) {
                            PassageActionButtons(selection: selection, store: model.annotations,
                                                 ask: { router?.ask(about: $0) })
                        }
                        ToolbarItem(placement: .primaryAction) { clearButton(symbol: "xmark") }
                    }
                    #endif
                }
            }
            .alert(selection.problem ?? "", isPresented: Binding { selection.problem != nil } set: { shown in
                if !shown { selection.problem = nil }
            }) {
                Button("OK") {}
            }
            .sheet(item: $selection.studying) { study in
                VerseSheet(study: study)
                    .councilSheet()
            }
            .sheet(item: $selection.proof) { proof in
                ProofTextSheet(proof: proof)
                    .councilSheet()
            }
            .sheet(item: $selection.editingNote) { note in
                NoteSheet(noteID: note.id)
                    .councilTextScale()
            }
    }

    #if os(macOS)
    /// Another symbol in the sheet, where a plain ✕ would stand beside the
    /// sheet's own Close.
    private func clearButton(symbol: String) -> some View {
        Button("Clear Selection", systemImage: symbol) { selection.clear() }
            .keyboardShortcut(.cancelAction)
    }
    #endif
}

#if os(macOS)
extension View {
    /// Buttons in the bar at the foot of a Mac sheet: the system's glass
    /// buttons, without their names so that they fit, which are read by
    /// VoiceOver all the same.
    func sheetFootButtons() -> some View {
        labelStyle(SheetFootLabelStyle())
            .buttonStyle(.glass)
    }
}

/// The symbol alone, in one size of frame: a button otherwise takes its
/// symbol's height, and a row of them comes out uneven.
private struct SheetFootLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label { configuration.title } icon: {
            configuration.icon.frame(width: 18, height: 16)
        }
        .labelStyle(.iconOnly)
    }
}
#endif

/// Copy, Share, Highlight, Note, Ask: the same actions, in the same order, as
/// the context menu. One verse of a Bible has About This Verse first; on an
/// iPhone, whose bar has room for five, it takes Copy's place, since Copy is
/// also in the share sheet and in the context menu.
private struct PassageActionButtons: View {
    let selection: PassageSelection
    let store: AnnotationStore?
    let ask: @MainActor (PinnedPassage) -> Void
    @Environment(\.colorScheme) private var colorScheme
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var isNarrow: Bool { sizeClass == .compact }
    #else
    private let isNarrow = false
    #endif

    var body: some View {
        let canStudy = selection.studyVerse != nil
        if canStudy {
            Button("About This Verse", systemImage: "text.book.closed") {
                selection.study()
            }
        }

        if !(canStudy && isNarrow) {
            Button("Copy", systemImage: "doc.on.doc") {
                selection.copy()
            }
        }

        ShareLink(item: selection.shareText,
                  subject: Text(selection.reference.isEmpty ? "From Council" : selection.reference)) {
            Label("Share", systemImage: "square.and.arrow.up")
        }

        Menu {
            Picker("Highlight Colour", selection: colourChoice) {
                ForEach(HighlightColour.allCases) { colour in
                    #if os(iOS)
                    // On iOS the swatch is an image already in its colour: a
                    // template symbol coloured by `.tint`, as the palette
                    // style suggests, came out with a thin square outline
                    // round each colour.
                    Label {
                        Text(colour.label)
                    } icon: {
                        colour.swatchImage(dark: colorScheme == .dark)
                    }
                    .tag(Optional(colour))
                    #else
                    // A palette picker colours each swatch with its tint.
                    Label(colour.label, systemImage: "circle.fill")
                        .tint(colour.color(dark: colorScheme == .dark))
                        .tag(Optional(colour))
                    #endif
                }
            }
            .pickerStyle(.palette)
            .disabled(store == nil)

            if selection.hasHighlight {
                Button("Remove Highlight", systemImage: "eraser", role: .destructive) {
                    selection.removeHighlight(store: store)
                }
                .disabled(store == nil)
            }
        } label: {
            Label("Highlight", systemImage: "highlighter")
        }

        Button("Note", systemImage: "note.text.badge.plus") {
            selection.note(store: store)
        }
        .disabled(store == nil)

        // Pins the passage in the Ask tab (Flutter's `_ask`).
        Button("Ask", systemImage: "sparkles") {
            selection.ask(ask)
        }
    }

    /// The palette has no "current" colour (a selection can span several
    /// marks, or none), so it reads as unset and picking a colour applies it.
    private var colourChoice: Binding<HighlightColour?> {
        Binding(get: { nil }, set: { colour in
            if let colour { selection.highlight(colour, store: store) }
        })
    }
}

/// The note just made from a selection, in the editor, in its own stack with
/// a Done button, as Flutter pushes `NoteEditorScreen(autofocus: true)`.
private struct NoteSheet: View {
    let noteID: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            NoteEditorView(noteID: noteID, autofocus: true)
                // The editor's "Open Passage" pushes inside this stack.
                .readingDestinations()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                    }
                }
        }
        .closesForWindowRequests()
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 420)
        #endif
    }
}
