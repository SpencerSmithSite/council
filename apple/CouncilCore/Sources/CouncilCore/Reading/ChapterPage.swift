// A chapter of the Bible set as a page of a book: the counterpart of
// `_bible` in lib/src/reader/passage_reader.dart, whose measures these are.
//
// Text and measures only, no views, and here rather than in the app so the
// tests can lay a page out with TextKit and look at where the words fell
// (ChapterPageTests). The app's PassageLayout hands it the reader's type.
//
// The two apps open a chapter differently on purpose (TODO.md): this one with
// a numeral let into the text, three lines deep, the Flutter one with the
// number standing open above it.

import Foundation
#if canImport(UIKit)
import UIKit
public typealias PageFont = UIFont
public typealias PageColour = UIColor
#else
import AppKit
public typealias PageFont = NSFont
public typealias PageColour = NSColor
#endif

extension NSAttributedString.Key {
    /// The index of the `PassageSegment` a run of passage text belongs to.
    /// Carried on the verse number and the words, not on the separators, so a
    /// tap between two verses selects neither.
    public static var councilSegment: NSAttributedString.Key { .init("CouncilPassageSegment") }
    /// On what belongs to a verse but never takes its highlight: a number
    /// hung in the margin of a poem with the space after it, and a line's
    /// end.
    public static var councilUnpainted: NSAttributedString.Key { .init("CouncilPassageUnpainted") }
}

/// The type a chapter is set in.
public struct ChapterType {
    public var body: PageFont
    /// The verse numbers' face, at `ChapterType.numberScale` of the body.
    public var number: PageFont
    public var text: PageColour
    public var accent: PageColour
    /// Multiple of the face's natural line height.
    public var lineSpacing: Double
    public var justified: Bool

    public static let numberScale = 0.64

    public init(body: PageFont, number: PageFont, text: PageColour, accent: PageColour,
                lineSpacing: Double, justified: Bool) {
        self.body = body
        self.number = number
        self.text = text
        self.accent = accent
        self.lineSpacing = lineSpacing
        self.justified = justified
    }

    /// The text size from which poetry gives up its margin and a chapter its
    /// numeral: a phone's line then holds three or four words, and needs all
    /// of them.
    static let large: CGFloat = 34
    var isLarge: Bool { body.pointSize >= Self.large }
}

public struct ChapterPage {
    public let string: NSAttributedString
    /// Each segment's range in `string`, its number included, in UTF-16
    /// units. A segment's words are the end of its range, unchanged in
    /// length: a break stands in the place of a space.
    public let ranges: [NSRange]

    // In ems of the text.
    static let indent: CGFloat = 1.5
    static let gutter: CGFloat = 1.45
    static let hang: CGFloat = 1.3
    static let levelStep: CGFloat = 1.3
    static let stanzaGap: CGFloat = 0.7
    static let verseGap: CGFloat = 0.32
    static let numberRise: CGFloat = 0.27

    /// - Parameter hasNumeral: The chapter's numeral is let into the text, and
    ///   stands for the number of its first verse.
    public init(_ passage: SegmentedPassage, blocks: [PageBlock], type: ChapterType, hasNumeral: Bool) {
        let em = type.body.pointSize
        let blocks = blocks.filter { !$0.pieces.isEmpty }
        // Poetry among prose is set in from it; a psalm, all poetry, isn't.
        let amongProse = blocks.contains { $0.kind == .paragraph }

        let out = NSMutableAttributedString()
        var ranges = [NSRange](repeating: NSRange(location: 0, length: 0), count: passage.segments.count)
        var before: (block: PageBlock, style: NSParagraphStyle)?
        let firstVerse = passage.segments.first { $0.number != nil }?.index

        for block in blocks {
            let hung = block.kind.isPoetry && !type.isLarge
            let margin = em * (Self.gutter + (amongProse ? Self.indent : 0))

            let style = NSMutableParagraphStyle()
            style.lineHeightMultiple = type.lineSpacing
            if type.justified, !block.kind.isPoetry {
                style.alignment = .justified
                // Justified text without hyphenation opens rivers in a narrow
                // column; with it the spacing stays even, as in Books.
                style.usesDefaultHyphenation = true
            } else {
                style.alignment = .natural
            }
            if let previous = before?.block {
                if block.gap || previous.kind.isPoetry != block.kind.isPoetry {
                    style.paragraphSpacingBefore = em * Self.stanzaGap
                } else if block.kind.isPoetry && block.pieces[0].opens
                            // In place of the indent, which large text gives up.
                            || type.isLarge && block.kind == .paragraph {
                    style.paragraphSpacingBefore = em * Self.verseGap
                }
                if block.kind == .paragraph, !previous.kind.isPoetry, !type.isLarge {
                    style.firstLineHeadIndent = em * Self.indent
                }
            }
            let start = margin + em * Self.levelStep * CGFloat(block.kind.level ?? 0)
            if hung {
                style.firstLineHeadIndent = start
                // A line too long for the page turns over further in.
                style.headIndent = start + em * Self.hang
            }

            let base: [NSAttributedString.Key: Any] = [
                .font: type.body,
                .foregroundColor: type.text,
                .paragraphStyle: style,
            ]

            for (position, piece) in block.pieces.enumerated() {
                let segment = passage.segments[piece.segment]
                var words = base
                words[.councilSegment] = segment.index

                // What stands between this piece and the one before.
                if let previous = before, position == 0 {
                    // The line's end belongs to the paragraph it ends.
                    var end = base
                    end[.paragraphStyle] = previous.style
                    if !piece.opens {
                        end[.councilSegment] = segment.index
                        end[.councilUnpainted] = true
                    }
                    out.append(NSAttributedString(string: "\n", attributes: end))
                } else if position > 0 {
                    out.append(NSAttributedString(string: " ", attributes: base))
                }

                if piece.opens { ranges[segment.index].location = out.length }
                let hasNumber = !(hasNumeral && segment.index == firstVerse && segment.number == 1)
                if piece.opens, hasNumber, let number = segment.number {
                    var figures = words
                    figures[.font] = type.number
                    figures[.foregroundColor] = type.accent
                    figures[.baselineOffset] = em * Self.numberRise
                    if hung, position == 0 {
                        // The number hangs beside the line. The space after
                        // it is stretched to where the words begin, rather
                        // than being a tab, whose stops are counted from the
                        // column's edge and so not from beside a numeral.
                        style.firstLineHeadIndent = amongProse ? em * Self.indent : 0
                        figures[.councilUnpainted] = true
                        let marker = NSMutableAttributedString(string: "\(number)\u{00A0}", attributes: figures)
                        let short = start - style.firstLineHeadIndent - marker.size().width
                        marker.addAttribute(.kern, value: max(0, short),
                                            range: NSRange(location: marker.length - 1, length: 1))
                        out.append(marker)
                    } else {
                        // Held to its word: a number alone at a line's end is
                        // lost.
                        out.append(NSAttributedString(string: "\(number)\u{202F}", attributes: figures))
                    }
                }
                let text = segment.text as NSString
                out.append(NSAttributedString(
                    string: text.substring(with: NSRange(location: piece.from, length: piece.to - piece.from)),
                    attributes: words))
                ranges[segment.index].length = out.length - ranges[segment.index].location
            }
            before = (block, style)
        }
        string = out
        self.ranges = ranges
    }
}

/// A chapter's number let into the top of its text, as deep as its first
/// three lines: its figures stand on the third line and reach the top of the
/// first line's capitals.
public struct DroppedNumeral: Equatable, Sendable {
    public let number: Int
    /// The size of the display face, Instrument Serif.
    public let size: CGFloat
    /// From the top of the text to the line the figures stand on.
    public let baseline: CGFloat
    /// The corner of the page the text keeps clear of.
    public let room: CGSize

    /// Instrument Serif's figures are this much of its size high.
    static let figureHeight: CGFloat = 0.73
    /// Between the numeral and the words, in ems of the text. Less before
    /// poetry, which has its own margin.
    static let gap: CGFloat = 0.5
    static let gapBeforePoetry: CGFloat = 0.3

    /// Nil when the text is too large for a numeral beside it, or the number
    /// too long for the page, which then has the chapter's name above it.
    ///
    /// - Parameters:
    ///   - widest: As wide as the numeral may be. One too wide at three lines
    ///     is tried at two.
    ///   - face: The display face at a size.
    public init?(_ number: Int, beside type: ChapterType, startsWithPoetry: Bool, widest: CGFloat,
                 face: (CGFloat) -> PageFont) {
        guard !type.isLarge else { return nil }
        let body = type.body
        // As TextKit sets a line whose height is a multiple of the face's
        // own: the space over is all above the letters.
        let descent = abs(body.descender) + body.leading
        let line = (body.ascender + descent) * type.lineSpacing
        var fit: (size: CGFloat, width: CGFloat, baseline: CGFloat)?
        for depth: CGFloat in [3, 2] where fit == nil {
            let size = (line * (depth - 1) + body.capHeight) / Self.figureHeight
            let width = ("\(number)" as NSString).size(withAttributes: [.font: face(size)]).width
            if width <= widest { fit = (size, width, line * depth - descent) }
        }
        guard let fit else { return nil }
        let gap = startsWithPoetry ? Self.gapBeforePoetry : Self.gap
        self.number = number
        size = fit.size
        baseline = fit.baseline
        room = CGSize(width: ceil(fit.width + gap * body.pointSize), height: fit.baseline)
    }
}
