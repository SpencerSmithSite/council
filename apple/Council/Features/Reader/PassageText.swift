import CouncilCore
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A passage that can be marked up: tap a verse (or a paragraph, or a
/// sentence of a long one) to select it, tap more to extend the selection;
/// long-press or right-click for the actions. Tap a proof text to read the
/// verse. The native counterpart of Flutter's `PassageReader`
/// (lib/src/reader/passage_reader.dart).
///
/// A platform text view, `UITextView` / `NSTextView` on TextKit 2, wrapped for
/// SwiftUI, rather than SwiftUI `Text`: `Text` can't say which character is
/// under a touch, and making each segment a link brings the link preview on
/// long-press and has VoiceOver call every verse a link (apple/PLAN.md, Phase
/// 3). The view isn't editable and the system's own selection is off: the
/// units a reader wants (this verse, these three verses) are the ones the
/// corpus already knows about, and dragging handles across verses on a phone
/// is fiddly and imprecise.
///
/// It owns no state. The selection lives in the screen's `PassageSelection`
/// and comes back in as `selected`; highlights come in as `highlights`.
///
/// A click or tap also gives the text keyboard focus (it becomes the first
/// responder), so Edit ▸ Copy (⌘C) on the Mac, and on an iPad with a
/// keyboard, reaches `copy`: the screen's selection, as the toolbar's Copy
/// has it. Until then, or once something else (the composer, a search field,
/// the note editor) takes focus, ⌘C is that responder's as usual.
struct PassageText: View {
    let passage: SegmentedPassage
    /// The Scripture it cites (`ProofTexts`), drawn in the accent.
    var proofs: [ProofText] = []
    var highlights: [Highlight] = []
    var selected: Set<Int> = []
    /// A tap landed on segment `index`.
    var onTap: (Int) -> Void = { _ in }
    /// A tap landed on one of `proofs`, or VoiceOver was asked to open it.
    var onProof: (ProofText) -> Void = { _ in }
    /// False while the reader is choosing a passage: a tap on a citation then
    /// selects its segment, like a tap on the words around it.
    var tapOpensProofs = true
    /// A long-press or right-click landed on segment `index`: select it (if
    /// it isn't already) and return the actions, or nil for no menu.
    var menu: ((Int) -> PassageMenu?)?
    /// What Edit ▸ Copy does while this text has focus. The screen's one
    /// selection, which may be in another of its sections.
    var copy: PassageCopyCommand?
    /// Words a search matched, as offsets into the unit's content, marked.
    var found: [Range<Int>] = []
    /// Where the first of `found` landed, in this view's coordinates, once
    /// the text is laid out at its width: the reader scrolls it into view.
    var onFoundLayout: ((CGRect) -> Void)?
    /// A place to open at, unmarked, as offsets into the unit's content:
    /// reported to `onFoundLayout` when there is nothing `found`.
    var anchor: Range<Int>?
    /// The words read-aloud is saying, as offsets into the unit's content,
    /// marked in the accent so a listener can follow.
    var speaking: Range<Int>?
    /// Where `speaking` is, in this view's coordinates, each time it moves:
    /// the reader keeps it in view.
    var onSpeakingLayout: ((CGRect) -> Void)?
    /// How the passage is set when it is a chapter of the Bible.
    var page: BiblePage?

    @Environment(ReaderStyle.self) private var style
    @Environment(\.councilPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var currentDynamicTypeSize
    // The system's own step: the reader applies its size itself.
    @Environment(\.councilSystemDynamicTypeSize) private var systemDynamicTypeSize
    private var dynamicTypeSize: DynamicTypeSize { systemDynamicTypeSize ?? currentDynamicTypeSize }

    var body: some View {
        PassageTextView(rendering: rendering, onTap: onTap, onProof: onProof, tapOpensProofs: tapOpensProofs,
                        menu: menu, copy: copy, onFound: onFoundLayout, onSpeaking: onSpeakingLayout)
    }

    private var rendering: PassageRendering {
        PassageRendering(passage: passage, proofs: proofs, highlights: highlights, selected: selected,
                         typography: style.typography, dynamicType: dynamicTypeSize,
                         dark: colorScheme == .dark, textColor: textColor, accent: accent,
                         found: found, anchor: anchor, speaking: speaking, page: page)
    }

    /// Default draws with the system's own label colour, which follows
    /// light/dark and Increase Contrast by itself; a custom theme with its
    /// palette's text colour.
    private var textColor: PlatformColor {
        #if os(iOS)
        palette.isSystem ? .label : PlatformColor(palette.text)
        #else
        palette.isSystem ? .textColor : PlatformColor(palette.text)
        #endif
    }

    private var accent: PlatformColor {
        PlatformColor(palette.accent)
    }
}

// MARK: - iOS and iPadOS

#if os(iOS)

private struct PassageTextView: UIViewRepresentable {
    let rendering: PassageRendering
    let onTap: (Int) -> Void
    let onProof: (ProofText) -> Void
    let tapOpensProofs: Bool
    let menu: ((Int) -> PassageMenu?)?
    let copy: PassageCopyCommand?
    let onFound: ((CGRect) -> Void)?
    let onSpeaking: ((CGRect) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PassageUITextView {
        let view = PassageUITextView(usingTextLayoutManager: true)
        view.coordinator = context.coordinator
        view.isEditable = false
        view.isSelectable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.dataDetectorTypes = []
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let coordinator = context.coordinator
        coordinator.view = view
        view.addGestureRecognizer(UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped(_:))))
        view.addInteraction(UIContextMenuInteraction(delegate: coordinator))
        return view
    }

    func updateUIView(_ view: PassageUITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onTap = onTap
        coordinator.onProof = onProof
        coordinator.tapOpensProofs = tapOpensProofs
        coordinator.menu = menu
        coordinator.copy = copy
        coordinator.onFound = onFound
        coordinator.onSpeaking = onSpeaking
        coordinator.apply(rendering)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PassageUITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: context.coordinator.height(forWidth: width))
    }

    @MainActor
    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        weak var view: PassageUITextView?
        var onTap: (Int) -> Void = { _ in }
        var onProof: (ProofText) -> Void = { _ in }
        var tapOpensProofs = true
        private var proofPlaces: [ProofPlace] = []
        var menu: ((Int) -> PassageMenu?)?
        var copy: PassageCopyCommand?
        var onFound: ((CGRect) -> Void)?
        var onSpeaking: ((CGRect) -> Void)?
        private(set) var rendering: PassageRendering?
        private(set) var layout: PassageLayout?
        private var reported: FoundReport?
        /// Measured heights for the current text, by width: SwiftUI asks
        /// several times per layout pass, and measuring lays the text out.
        private var heights: [CGFloat: CGFloat] = [:]

        func apply(_ new: PassageRendering) {
            guard let view else { return }
            let old = rendering
            rendering = new
            if old?.metrics != new.metrics || old?.proofs != new.proofs {
                let layout = PassageLayout(new.metrics)
                self.layout = layout
                heights = [:]
                let painted = NSMutableAttributedString(attributedString: layout.string)
                proofPlaces = PassageGeometry.paintProofs(painted, ranges: layout.ranges, rendering: new)
                PassageGeometry.paintBackgrounds(painted, ranges: layout.ranges, rendering: new)
                if old?.page?.numeral != new.page?.numeral {
                    // The corner the numeral stands in.
                    view.textContainer.exclusionPaths = new.page?.numeral.map {
                        [UIBezierPath(rect: CGRect(origin: .zero, size: $0.room))]
                    } ?? []
                }
                view.attributedText = painted
                view.invalidateAccessibility()
                view.invalidateIntrinsicContentSize()
            } else if old != new, let layout {
                // Only the paint changed: the text and its layout stay.
                PassageGeometry.paintBackgrounds(view.textStorage, ranges: layout.ranges, rendering: new)
                view.updateAccessibilitySelection()
            }
            if old?.speaking != new.speaking { reportSpeaking() }
        }

        /// Tells the screen where the words being read aloud are, after the
        /// mark moves (or the text lays out at a new width).
        func reportSpeaking() {
            guard let onSpeaking, let view, let rendering, let speaking = rendering.speaking, let layout,
                  let layoutManager = view.textLayoutManager, view.bounds.width > 0,
                  let range = PassageLayout.displayRange(ofContent: speaking, passage: rendering.passage,
                                                         ranges: layout.ranges) else { return }
            let rects = PassageGeometry.rects(for: range, in: layoutManager)
            guard let first = rects.first else { return }
            let whole = rects.dropFirst().reduce(first) { $0.union($1) }
            let inView = whole.offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top)
            Task { @MainActor in onSpeaking(inView) }
        }

        func height(forWidth width: CGFloat) -> CGFloat {
            if let cached = heights[width] { return cached }
            guard let view else { return 0 }
            let height = ceil(view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
            heights[width] = height
            return height
        }

        /// The segment under a point in the view's coordinates.
        func segment(at point: CGPoint) -> Int? {
            guard let layout, let index = characterIndex(at: point) else { return nil }
            return PassageGeometry.segment(at: index, in: layout.string)
        }

        /// The citation under a point, when a tap is to open it.
        private func proof(at point: CGPoint) -> ProofText? {
            guard tapOpensProofs, !proofPlaces.isEmpty, let index = characterIndex(at: point) else { return nil }
            return proofPlaces.first { NSLocationInRange(index, $0.range) }?.proof
        }

        private func characterIndex(at point: CGPoint) -> Int? {
            guard let view, let layoutManager = view.textLayoutManager else { return nil }
            let inContainer = CGPoint(x: point.x - view.textContainerInset.left,
                                      y: point.y - view.textContainerInset.top)
            return PassageGeometry.characterIndex(at: inContainer, in: layoutManager)
        }

        /// What a tap at `point` does: opens the citation there, or picks the
        /// segment.
        func tap(at point: CGPoint) {
            if let proof = proof(at: point) {
                onProof(proof)
            } else if let index = segment(at: point) {
                onTap(index)
            }
        }

        /// The citations in a segment, once each.
        func proofs(inSegment index: Int) -> [ProofText] {
            guard let layout, layout.ranges.indices.contains(index) else { return [] }
            return proofPlaces.filter { NSIntersectionRange($0.range, layout.ranges[index]).length > 0 }.map(\.proof)
        }

        /// A segment's line rectangles in the view's coordinates.
        /// Tells the screen where the first search mark landed, once per
        /// set of marks and width (the view lays out again for every scroll
        /// past, and the screen only needs to know once).
        func reportFound() {
            guard let onFound, let view, let rendering, let first = rendering.found.first ?? rendering.anchor, let layout,
                  let layoutManager = view.textLayoutManager, view.bounds.width > 0 else { return }
            let key = FoundReport(found: rendering.found, anchor: rendering.anchor, width: view.bounds.width)
            guard key != reported,
                  let range = PassageLayout.displayRange(ofContent: first, passage: rendering.passage,
                                                         ranges: layout.ranges),
                  let rect = PassageGeometry.rects(for: range, in: layoutManager).first else { return }
            reported = key
            let inView = rect.offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top)
            // After this layout pass: the callback sets the screen's state.
            Task { @MainActor in onFound(inView) }
        }

        func rects(forSegment index: Int) -> [CGRect] {
            guard let view, let layoutManager = view.textLayoutManager, let layout,
                  layout.ranges.indices.contains(index) else { return [] }
            return PassageGeometry.rects(for: layout.ranges[index], in: layoutManager).map {
                $0.offsetBy(dx: view.textContainerInset.left, dy: view.textContainerInset.top)
            }
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            let point = recognizer.location(in: view)
            guard recognizer.state == .ended, segment(at: point) != nil else { return }
            // Focus, for Edit ▸ Copy on an iPad with a keyboard.
            view?.becomeFirstResponder()
            tap(at: point)
        }

        // MARK: Context menu

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let index = segment(at: location), let actions = menu?(index) else { return nil }
            return UIContextMenuConfiguration(identifier: index as NSNumber, previewProvider: nil) { [weak self] _ in
                self?.makeMenu(actions, segment: index)
            }
        }

        /// Lifts just the pressed segment's lines, as text views lift a link,
        /// rather than the whole passage.
        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configuration: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            preview(for: configuration)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configuration: UIContextMenuConfiguration,
                                    dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            preview(for: configuration)
        }

        private func preview(for configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
            guard let view, let index = (configuration.identifier as? NSNumber)?.intValue else { return nil }
            let rects = rects(forSegment: index).map { $0.insetBy(dx: -4, dy: 0) }
            guard !rects.isEmpty else { return nil }
            let parameters = UIPreviewParameters(textLineRects: rects.map { NSValue(cgRect: $0) })
            return UITargetedPreview(view: view, parameters: parameters)
        }

        private func makeMenu(_ actions: PassageMenu, segment: Int) -> UIMenu {
            let dark = view?.traitCollection.userInterfaceStyle == .dark
            let annotate: UIMenuElement.Attributes = actions.canAnnotate ? [] : .disabled

            var highlightItems: [UIMenuElement] = HighlightColour.allCases.map { colour in
                let swatch = UIImage(systemName: "circle.fill")?
                    .withTintColor(colour.platformColor(dark: dark), renderingMode: .alwaysOriginal)
                return UIAction(title: colour.label, image: swatch, attributes: annotate) { _ in
                    actions.highlight(colour)
                }
            }
            if actions.hasHighlight {
                highlightItems.append(UIMenu(options: .displayInline, children: [
                    UIAction(title: "Remove Highlight", image: UIImage(systemName: "eraser"),
                             attributes: annotate.union(.destructive)) { _ in actions.removeHighlight() },
                ]))
            }

            var askAttributes: UIMenuElement.Attributes = []
            if actions.ask == nil { askAttributes.insert(.disabled) }

            let study: [UIMenuElement] = actions.study.map { study in
                [UIMenu(options: .displayInline, children: [
                    UIAction(title: "About This Verse", image: UIImage(systemName: "text.book.closed")) { _ in study() },
                ])]
            } ?? []

            return UIMenu(title: actions.title, children: study + [
                UIMenu(options: .displayInline, children: [
                    UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in actions.copy() },
                    UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                        self?.share(actions.shareText, segment: segment)
                    },
                ]),
                UIMenu(options: .displayInline, children: [
                    UIMenu(title: "Highlight", image: UIImage(systemName: "highlighter"), children: highlightItems),
                    UIAction(title: "Note", image: UIImage(systemName: "note.text.badge.plus"),
                             attributes: annotate) { _ in actions.note() },
                ]),
                UIAction(title: "Ask", image: UIImage(systemName: "sparkles"), attributes: askAttributes) { _ in
                    actions.ask?()
                },
            ])
        }

        /// The share sheet, anchored to the segment (iPad presents it as a
        /// popover, which needs a source).
        private func share(_ text: String, segment: Int) {
            guard let view, var presenter = view.window?.rootViewController else { return }
            while let presented = presenter.presentedViewController { presenter = presented }
            let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = view
            sheet.popoverPresentationController?.sourceRect = rects(forSegment: segment)
                .reduce(CGRect.null) { $0.union($1) }
            presenter.present(sheet, animated: true)
        }
    }
}

/// The text view, with one accessibility element per segment in place of the
/// whole text as one static block, so VoiceOver reads and selects a verse at
/// a time, as Flutter's per-span `semanticsLabel` does.
final class PassageUITextView: UITextView {
    fileprivate weak var coordinator: PassageTextView.Coordinator?
    private var segmentElements: [SegmentAccessibilityElement]?

    override var isAccessibilityElement: Bool {
        get { false }
        set {}
    }

    override var accessibilityElements: [Any]? {
        get { elements() }
        set {}
    }

    /// The text changed: elements are rebuilt on next access.
    func invalidateAccessibility() {
        segmentElements = nil
        UIAccessibility.post(notification: .layoutChanged, argument: nil)
    }

    /// The selection changed: same elements (so VoiceOver keeps its place),
    /// new traits.
    func updateAccessibilitySelection() {
        guard let segmentElements, let selected = coordinator?.rendering?.selected else { return }
        for element in segmentElements {
            element.accessibilityTraits = selected.contains(element.index) ? [.staticText, .selected] : .staticText
        }
    }

    // MARK: Copy

    // Not selectable, so a plain UITextView would decline focus; this one
    // takes it on a tap, for ⌘C. It isn't editable, so no keyboard comes up.
    override var canBecomeFirstResponder: Bool { true }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(copy(_:)) {
            return coordinator?.copy?.isAvailable() ?? false
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func copy(_ sender: Any?) {
        coordinator?.copy?.perform()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        coordinator?.reportFound()
        // Frames depend on the width; recompute them, keeping the objects.
        if let segmentElements, let coordinator {
            for element in segmentElements {
                element.accessibilityFrameInContainerSpace = coordinator.rects(forSegment: element.index)
                    .reduce(CGRect.null) { $0.union($1) }
            }
        }
    }

    private func elements() -> [SegmentAccessibilityElement] {
        if let segmentElements { return segmentElements }
        guard let coordinator, let rendering = coordinator.rendering else { return [] }
        let passage = rendering.passage
        let built = passage.segments.map { segment in
            let element = SegmentAccessibilityElement(accessibilityContainer: self)
            element.index = segment.index
            element.onActivate = { [weak coordinator] in coordinator?.onTap(segment.index) }
            let proofs = coordinator.proofs(inSegment: segment.index)
            element.accessibilityLabel = PassageLayout.accessibilityLabel(segment, in: passage, proofs: proofs)
            // A double-tap goes on selecting; each citation is an action.
            element.accessibilityCustomActions = proofs.map { proof in
                UIAccessibilityCustomAction(name: "Open \(proof.label)") { [weak coordinator] _ in
                    coordinator?.onProof(proof)
                    return true
                }
            }
            element.accessibilityHint = rendering.selected.contains(segment.index)
                ? "Double-tap to deselect." : "Double-tap to select."
            element.accessibilityTraits = rendering.selected.contains(segment.index)
                ? [.staticText, .selected] : .staticText
            element.accessibilityFrameInContainerSpace = coordinator.rects(forSegment: segment.index)
                .reduce(CGRect.null) { $0.union($1) }
            return element
        }
        segmentElements = built
        return built
    }
}

private final class SegmentAccessibilityElement: UIAccessibilityElement {
    var index = 0
    var onActivate: () -> Void = {}

    override var accessibilityHint: String? {
        get { accessibilityTraits.contains(.selected) ? "Double-tap to deselect." : "Double-tap to select." }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        onActivate()
        return true
    }
}

// MARK: - macOS

#else

private struct PassageTextView: NSViewRepresentable {
    let rendering: PassageRendering
    let onTap: (Int) -> Void
    let onProof: (ProofText) -> Void
    let tapOpensProofs: Bool
    let menu: ((Int) -> PassageMenu?)?
    let copy: PassageCopyCommand?
    let onFound: ((CGRect) -> Void)?
    let onSpeaking: ((CGRect) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PassageNSTextView {
        let view = PassageNSTextView(usingTextLayoutManager: true)
        view.coordinator = context.coordinator
        view.isEditable = false
        view.isSelectable = false
        view.focusRingType = .none
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let coordinator = context.coordinator
        coordinator.view = view
        return view
    }

    func updateNSView(_ view: PassageNSTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onTap = onTap
        coordinator.onProof = onProof
        coordinator.tapOpensProofs = tapOpensProofs
        coordinator.menu = menu
        coordinator.copy = copy
        coordinator.onFound = onFound
        coordinator.onSpeaking = onSpeaking
        coordinator.apply(rendering)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: PassageNSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: context.coordinator.height(forWidth: width))
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var view: PassageNSTextView?
        var onTap: (Int) -> Void = { _ in }
        var onProof: (ProofText) -> Void = { _ in }
        var tapOpensProofs = true
        private var proofPlaces: [ProofPlace] = []
        var menu: ((Int) -> PassageMenu?)?
        var copy: PassageCopyCommand?
        var onFound: ((CGRect) -> Void)?
        var onSpeaking: ((CGRect) -> Void)?
        private(set) var rendering: PassageRendering?
        private(set) var layout: PassageLayout?
        private var reported: FoundReport?
        private var heights: [CGFloat: CGFloat] = [:]

        func apply(_ new: PassageRendering) {
            guard let view else { return }
            let old = rendering
            rendering = new
            if old?.metrics != new.metrics || old?.proofs != new.proofs {
                let layout = PassageLayout(new.metrics)
                self.layout = layout
                heights = [:]
                let painted = NSMutableAttributedString(attributedString: layout.string)
                proofPlaces = PassageGeometry.paintProofs(painted, ranges: layout.ranges, rendering: new)
                PassageGeometry.paintBackgrounds(painted, ranges: layout.ranges, rendering: new)
                if old?.page?.numeral != new.page?.numeral {
                    // The corner the numeral stands in.
                    view.textContainer?.exclusionPaths = new.page?.numeral.map {
                        [NSBezierPath(rect: CGRect(origin: .zero, size: $0.room))]
                    } ?? []
                }
                view.textStorage?.setAttributedString(painted)
                view.invalidateAccessibility()
            } else if old != new, let layout, let storage = view.textStorage {
                PassageGeometry.paintBackgrounds(storage, ranges: layout.ranges, rendering: new)
                view.needsDisplay = true
                view.updateAccessibilitySelection()
            }
            if old?.speaking != new.speaking { reportSpeaking() }
        }

        /// Tells the screen where the words being read aloud are, after the
        /// mark moves (or the text lays out at a new width).
        func reportSpeaking() {
            guard let onSpeaking, let view, let rendering, let speaking = rendering.speaking, let layout,
                  let layoutManager = view.textLayoutManager, view.bounds.width > 0,
                  let range = PassageLayout.displayRange(ofContent: speaking, passage: rendering.passage,
                                                         ranges: layout.ranges) else { return }
            let rects = PassageGeometry.rects(for: range, in: layoutManager)
            guard let first = rects.first else { return }
            let whole = rects.dropFirst().reduce(first) { $0.union($1) }
            let origin = view.textContainerOrigin
            let inView = whole.offsetBy(dx: origin.x, dy: origin.y)
            Task { @MainActor in onSpeaking(inView) }
        }

        /// Lays the text out at `width` and measures it. NSTextView has no
        /// `sizeThatFits`, so this asks TextKit 2 directly.
        func height(forWidth width: CGFloat) -> CGFloat {
            if let cached = heights[width] { return cached }
            guard let view, let layoutManager = view.textLayoutManager,
                  let container = layoutManager.textContainer else { return 0 }
            container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            layoutManager.ensureLayout(for: layoutManager.documentRange)
            let height = ceil(layoutManager.usageBoundsForTextContainer.height)
            heights[width] = height
            return height
        }

        func segment(at point: CGPoint) -> Int? {
            guard let layout, let index = characterIndex(at: point) else { return nil }
            return PassageGeometry.segment(at: index, in: layout.string)
        }

        /// The citation under a point, when a tap is to open it.
        private func proof(at point: CGPoint) -> ProofText? {
            guard tapOpensProofs, !proofPlaces.isEmpty, let index = characterIndex(at: point) else { return nil }
            return proofPlaces.first { NSLocationInRange(index, $0.range) }?.proof
        }

        private func characterIndex(at point: CGPoint) -> Int? {
            guard let view, let layoutManager = view.textLayoutManager else { return nil }
            let origin = view.textContainerOrigin
            let inContainer = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            return PassageGeometry.characterIndex(at: inContainer, in: layoutManager)
        }

        /// What a tap at `point` does: opens the citation there, or picks the
        /// segment.
        func tap(at point: CGPoint) {
            if let proof = proof(at: point) {
                onProof(proof)
            } else if let index = segment(at: point) {
                onTap(index)
            }
        }

        /// The citations in a segment, once each.
        func proofs(inSegment index: Int) -> [ProofText] {
            guard let layout, layout.ranges.indices.contains(index) else { return [] }
            return proofPlaces.filter { NSIntersectionRange($0.range, layout.ranges[index]).length > 0 }.map(\.proof)
        }

        /// Tells the screen where the first search mark landed, once per
        /// set of marks and width (the view lays out again for every scroll
        /// past, and the screen only needs to know once).
        func reportFound() {
            guard let onFound, let view, let rendering, let first = rendering.found.first ?? rendering.anchor, let layout,
                  let layoutManager = view.textLayoutManager, view.bounds.width > 0 else { return }
            let key = FoundReport(found: rendering.found, anchor: rendering.anchor, width: view.bounds.width)
            guard key != reported,
                  let range = PassageLayout.displayRange(ofContent: first, passage: rendering.passage,
                                                         ranges: layout.ranges),
                  let rect = PassageGeometry.rects(for: range, in: layoutManager).first else { return }
            reported = key
            let inView = rect.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            // After this layout pass: the callback sets the screen's state.
            Task { @MainActor in onFound(inView) }
        }

        func rects(forSegment index: Int) -> [CGRect] {
            guard let view, let layoutManager = view.textLayoutManager, let layout,
                  layout.ranges.indices.contains(index) else { return [] }
            let origin = view.textContainerOrigin
            return PassageGeometry.rects(for: layout.ranges[index], in: layoutManager).map {
                $0.offsetBy(dx: origin.x, dy: origin.y)
            }
        }

        func makeMenu(_ actions: PassageMenu) -> NSMenu {
            let menu = NSMenu(title: actions.title)
            let dark = view?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua

            if let study = actions.study {
                menu.addItem(ClosureMenuItem("About This Verse", symbol: "text.book.closed", action: study))
                menu.addItem(.separator())
            }
            menu.addItem(ClosureMenuItem("Copy", symbol: "doc.on.doc", action: actions.copy))
            // The system's own Share submenu, with every service the Mac offers.
            let share = NSSharingServicePicker(items: [actions.shareText]).standardShareMenuItem
            menu.addItem(share)
            menu.addItem(.separator())

            let highlight = NSMenuItem(title: "Highlight", action: nil, keyEquivalent: "")
            highlight.image = NSImage(systemSymbolName: "highlighter", accessibilityDescription: nil)
            let palette = NSMenu(title: "Highlight")
            for colour in HighlightColour.allCases {
                let item = ClosureMenuItem(colour.label, action: { actions.highlight(colour) })
                item.image = Self.swatch(colour.platformColor(dark: dark))
                item.isEnabled = actions.canAnnotate
                palette.addItem(item)
            }
            if actions.hasHighlight {
                palette.addItem(.separator())
                let remove = ClosureMenuItem("Remove Highlight", symbol: "eraser", action: actions.removeHighlight)
                remove.isEnabled = actions.canAnnotate
                palette.addItem(remove)
            }
            highlight.submenu = palette
            menu.addItem(highlight)

            let note = ClosureMenuItem("Note", symbol: "note.text.badge.plus", action: actions.note)
            note.isEnabled = actions.canAnnotate
            menu.addItem(note)
            menu.addItem(.separator())

            let ask = ClosureMenuItem("Ask", symbol: "sparkles", action: { actions.ask?() })
            ask.isEnabled = actions.ask != nil
            menu.addItem(ask)
            menu.autoenablesItems = false
            return menu
        }

        private static func swatch(_ colour: NSColor) -> NSImage {
            NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
                colour.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                NSColor.separatorColor.setStroke()
                NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).stroke()
                return true
            }
        }
    }
}

/// The text view: clicks pick segments, a right-click (or Control-click)
/// picks the one under it and shows the actions, and each segment is its own
/// accessibility element.
final class PassageNSTextView: NSTextView {
    fileprivate weak var coordinator: PassageTextView.Coordinator?
    private var segmentElements: [SegmentAccessibilityElement]?

    override var isFlipped: Bool { true }

    // A non-selectable NSTextView declines clicks; this one takes them,
    // since a click is how a segment is picked.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            super.mouseDown(with: event)
            return
        }
        // Focus, for Edit ▸ Copy.
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        coordinator?.tap(at: point)
    }

    // MARK: Copy

    // Not selectable, so a plain NSTextView would decline focus; this one
    // takes it on a click, for ⌘C. It isn't editable or selectable, so Cut,
    // Paste and Select All stay disabled.
    override var acceptsFirstResponder: Bool { true }

    // Menus ask `validateMenuItem`, other controls the general form.
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(copy(_:)) ? canCopy : super.validateMenuItem(item)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(copy(_:)) ? canCopy : super.validateUserInterfaceItem(item)
    }

    private var canCopy: Bool {
        coordinator?.copy?.isAvailable() ?? false
    }

    override func copy(_ sender: Any?) {
        coordinator?.copy?.perform()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let coordinator, let index = coordinator.segment(at: point),
              let actions = coordinator.menu?(index) else { return nil }
        return coordinator.makeMenu(actions)
    }

    // The arrow, not the I-beam: this text can't be selected or edited.
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func mouseMoved(with event: NSEvent) {}

    // MARK: Accessibility

    /// The text changed: one element per segment replaces the text view's
    /// own text-area element.
    func invalidateAccessibility() {
        segmentElements = nil
        setAccessibilityRole(.group)
        setAccessibilityChildren(elements())
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }

    func updateAccessibilitySelection() {
        guard let segmentElements, let selected = coordinator?.rendering?.selected else { return }
        for element in segmentElements {
            element.setAccessibilitySelected(selected.contains(element.index))
        }
    }

    override func layout() {
        super.layout()
        coordinator?.reportFound()
    }

    /// Where segment `index` is on the screen now, for VoiceOver's outline.
    ///
    /// Asked for each time rather than handed to the element as a frame in
    /// this view (`setAccessibilityFrameInParentSpace`). AppKit measures those
    /// from the bottom though this view is flipped, so the outlines were
    /// mirrored top to bottom within the chapter: 53 points off in Psalm 117,
    /// thousands in Psalm 119. This is the way a click finds its
    /// verse (`mouseDown`), run backwards, so the two can't disagree, and it
    /// is never left over from before a scroll or a resize.
    fileprivate func screenFrame(ofSegment index: Int) -> NSRect {
        guard let window, let coordinator else { return .zero }
        let frame = coordinator.rects(forSegment: index).reduce(CGRect.null) { $0.union($1) }
        guard !frame.isNull else { return .zero }
        return window.convertToScreen(convert(frame, to: nil))
    }

    private func elements() -> [SegmentAccessibilityElement] {
        if let segmentElements { return segmentElements }
        guard let coordinator, let rendering = coordinator.rendering else { return [] }
        let passage = rendering.passage
        let built = passage.segments.map { segment in
            let element = SegmentAccessibilityElement()
            element.index = segment.index
            element.onPress = { [weak coordinator] in coordinator?.onTap(segment.index) }
            element.setAccessibilityParent(self)
            element.setAccessibilityRole(.staticText)
            let proofs = coordinator.proofs(inSegment: segment.index)
            element.setAccessibilityLabel(PassageLayout.accessibilityLabel(segment, in: passage, proofs: proofs))
            // A press goes on selecting; each citation is an action.
            element.setAccessibilityCustomActions(proofs.map { proof in
                NSAccessibilityCustomAction(name: "Open \(proof.label)") { [weak coordinator] in
                    coordinator?.onProof(proof)
                    return true
                }
            })
            element.setAccessibilitySelected(rendering.selected.contains(segment.index))
            element.frame = { [weak self] in self?.screenFrame(ofSegment: segment.index) ?? .zero }
            return element
        }
        segmentElements = built
        return built
    }
}

// Nonisolated: AppKit declares these overrides nonisolated. They're only
// ever called on the main thread, which `assumeIsolated` checks.
private nonisolated final class SegmentAccessibilityElement: NSAccessibilityElement {
    var index = 0
    var onPress: @MainActor () -> Void = {}
    /// Where it is, in screen coordinates.
    var frame: @MainActor () -> NSRect = { .zero }

    override func accessibilityFrame() -> NSRect {
        let frame = frame
        return MainActor.assumeIsolated { frame() }
    }

    override func accessibilityPerformPress() -> Bool {
        let press = onPress
        MainActor.assumeIsolated { press() }
        return true
    }
}

/// A menu item that runs a closure, so the passage menu can be built from
/// `PassageMenu` without a responder-chain selector per action.
private nonisolated final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(_ title: String, symbol: String? = nil, action handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func invoke() {
        let handler = handler
        MainActor.assumeIsolated { handler() }
    }
}

#endif

/// What a found-mark report was made for: the same marks at the same width
/// need no second report.
private struct FoundReport: Equatable {
    let found: [Range<Int>]
    let anchor: Range<Int>?
    let width: CGFloat
}
