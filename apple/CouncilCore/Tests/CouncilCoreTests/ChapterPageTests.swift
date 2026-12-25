import CoreText
import Foundation
import Testing
@testable import CouncilCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// How a chapter of the Bible is set (ChapterPage), and where TextKit puts it.
//
// First and above all, that setting it changes no words: highlights and notes
// are offsets into the text, so the words of a verse must be drawn whole and
// at the length they are stored in, whatever lines they are broken into.

@MainActor
@Suite("Chapter page")
struct ChapterPageTests {
    init() {
        _ = Self.registerFonts
    }

    static let registerFonts: Void = {
        let urls = ["InstrumentSerif-Regular", "Literata-Regular", "Literata-SemiBold"]
            .map { Repo.asset("fonts/\($0).ttf") }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }()

    static func type(size: CGFloat = 17, lineSpacing: Double = 1.3) -> ChapterType {
        ChapterType(body: PageFont(name: "Literata-Regular", size: size)!,
                    number: PageFont(name: "Literata-SemiBold", size: size * ChapterType.numberScale)!,
                    text: .black, accent: .brown, lineSpacing: lineSpacing, justified: false)
    }

    static func page(_ content: String, layout: ChapterLayout?, type: ChapterType,
                     hasNumeral: Bool) -> (passage: SegmentedPassage, page: ChapterPage) {
        let passage = SegmentedPassage(content)
        let blocks = PageBlock.blocks(of: passage, content: content, layout: layout)
        return (passage, ChapterPage(passage, blocks: blocks, type: type, hasNumeral: hasNumeral))
    }

    /// Where `range` of the content is drawn, segment by segment, as the
    /// app's `PassageLayout.displayRanges` works it out: from the end of each
    /// segment's range.
    static func drawn(_ range: Range<Int>, in passage: SegmentedPassage, page: ChapterPage) -> [String] {
        passage.segments.compactMap { segment in
            let length = segment.text.utf16.count
            let from = max(range.lowerBound, segment.end - length), to = min(range.upperBound, segment.end)
            guard from < to else { return nil }
            let end = NSMaxRange(page.ranges[segment.index])
            let shown = NSRange(location: end - (segment.end - from), length: to - from)
            return (page.string.string as NSString).substring(with: shown)
        }
    }

    // MARK: Words

    @Test(arguments: GoldenLayout.file.cases, [true, false])
    func everyWordIsStillWhereAMarkWouldLook(golden: GoldenLayoutCase, hasNumeral: Bool) {
        for size: CGFloat in [17, 40] {
            let (passage, page) = Self.page(golden.content, layout: golden.layout, type: Self.type(size: size),
                                            hasNumeral: hasNumeral)
            for segment in passage.segments {
                // The whole verse, and a mark on part of it: its second to
                // its last-but-one unit.
                let start = segment.end - segment.text.utf16.count
                for range in [start..<segment.end, start + 1..<segment.end - 1] {
                    let shown = Self.drawn(range, in: passage, page: page).joined()
                    let stored = (golden.content as NSString)
                        .substring(with: NSRange(location: range.lowerBound, length: range.count))
                    #expect(shown.replacing("\n", with: " ") == stored)
                }
                // Every unit of it answers to a tap as this verse.
                let range = page.ranges[segment.index]
                var whole = NSRange()
                let tapped = page.string.attribute(.councilSegment, at: range.location,
                                                   longestEffectiveRange: &whole, in: range) as? Int
                #expect(tapped == segment.index)
                #expect(whole == range)
            }
        }
    }

    @Test func theNumeralStandsForTheFirstVersesNumber() {
        let content = "1. In the beginning.\n2. And the earth."
        #expect(Self.page(content, layout: nil, type: Self.type(), hasNumeral: true).page.string.string
            == "In the beginning. 2\u{202F}And the earth.")
        #expect(Self.page(content, layout: nil, type: Self.type(), hasNumeral: false).page.string.string
            == "1\u{202F}In the beginning. 2\u{202F}And the earth.")
        // A chapter that begins later keeps its number.
        #expect(Self.page("4. Then.\n5. Now.", layout: nil, type: Self.type(), hasNumeral: true).page.string.string
            == "4\u{202F}Then. 5\u{202F}Now.")
    }

    // MARK: The page

    /// A line as TextKit set it, in the container's coordinates.
    struct Line {
        let text: String
        /// Where its first letter begins, and the line its letters stand on.
        let x: CGFloat
        let baseline: CGFloat
    }

    static func lines(_ page: ChapterPage, width: CGFloat, numeral: DroppedNumeral?) -> [Line] {
        let (manager, storage) = layOut(page, width: width, numeral: numeral)
        var lines: [Line] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location,
                                             options: [.ensuresLayout]) { fragment in
            let origin = fragment.layoutFragmentFrame.origin
            for line in fragment.textLineFragments {
                let text = (line.attributedString.string as NSString).substring(with: line.characterRange)
                let bounds = line.typographicBounds
                lines.append(Line(
                    text: text.trimmingCharacters(in: .newlines),
                    x: origin.x + bounds.minX + line.locationForCharacter(at: line.characterRange.location).x,
                    baseline: origin.y + bounds.minY + line.glyphOrigin.y))
            }
            return true
        }
        _ = storage
        return lines
    }

    static func layOut(_ page: ChapterPage, width: CGFloat,
                       numeral: DroppedNumeral?) -> (NSTextLayoutManager, NSTextContentStorage) {
        let storage = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        storage.addTextLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: width, height: 0))
        container.lineFragmentPadding = 0
        if let numeral {
            let room = CGRect(origin: .zero, size: numeral.room)
            #if canImport(UIKit)
            container.exclusionPaths = [UIBezierPath(rect: room)]
            #else
            container.exclusionPaths = [NSBezierPath(rect: room)]
            #endif
        }
        manager.textContainer = container
        storage.attributedString = page.string
        manager.ensureLayout(for: manager.documentRange)
        return (manager, storage)
    }

    static func golden(_ id: String) throws -> GoldenLayoutCase {
        try #require(GoldenLayout.file.cases.first { $0.id == id })
    }

    static func numeral(_ number: Int, type: ChapterType, layout: ChapterLayout?, widest: CGFloat = 120) -> DroppedNumeral? {
        DroppedNumeral(number, beside: type, startsWithPoetry: layout?.startsWithPoetry ?? false, widest: widest) {
            PageFont(name: "InstrumentSerif-Regular", size: $0)!
        }
    }

    @Test(arguments: [1.0, 1.3, 1.8])
    func theNumeralIsThreeLinesDeep(lineSpacing: Double) throws {
        let ruth = try Self.golden("ruth-1")
        let type = Self.type(lineSpacing: lineSpacing)
        let numeral = try #require(Self.numeral(1, type: type, layout: ruth.layout))
        let page = Self.page(ruth.content, layout: ruth.layout, type: type, hasNumeral: true).page
        let lines = Self.lines(page, width: 345, numeral: numeral)
        for line in lines.prefix(8) { print("ruth", lineSpacing, line.x, line.baseline, line.text) }
        print("ruth numeral", numeral)

        for line in lines[0..<3] { #expect(abs(line.x - numeral.room.width) < 1, "\(line)") }
        #expect(abs(lines[3].x) < 1, "the fourth line runs under the numeral: \(lines[3])")
        #expect(abs(lines[2].baseline - numeral.baseline) < 1.5, "\(lines[2]) against \(numeral)")
    }

    @Test func aPsalmHangsBesideItsNumeral() throws {
        let psalm = try Self.golden("psalm-23")
        let type = Self.type()
        let numeral = try #require(Self.numeral(23, type: type, layout: psalm.layout))
        let page = Self.page(psalm.content, layout: psalm.layout, type: type, hasNumeral: true).page
        let lines = Self.lines(page, width: 345, numeral: numeral)
        for line in lines { print("psalm", line.x, line.baseline, line.text) }
        print("psalm numeral", numeral)
        for line in lines where line.baseline <= numeral.baseline {
            #expect(line.x >= numeral.room.width - 1, "\(line)")
        }
        // Below it every line of poetry begins at one place, and one that
        // turns over goes on further in.
        let margin = ChapterPage.gutter * 17
        let turned = margin + ChapterPage.hang * 17
        for line in lines where line.baseline > numeral.baseline + 40 {
            #expect(abs(line.x) < 1 || abs(line.x - margin) < 1 || abs(line.x - turned) < 1, "\(line)")
        }
    }

    @Test func aLongNumberIsLetInShallowerAndLargeTextNotAtAll() throws {
        let type = Self.type()
        let short = try #require(Self.numeral(1, type: type, layout: nil))
        let long = try #require(Self.numeral(119, type: type, layout: nil, widest: 100))
        #expect(long.size < short.size)
        #expect(long.baseline < short.baseline)
        #expect(Self.numeral(1, type: Self.type(size: 40), layout: nil) == nil)
        #expect(Self.numeral(119, type: type, layout: nil, widest: 20) == nil)
    }

    #if os(macOS)
    /// Draws the pages to look at when COUNCIL_PAGE_SNAPSHOTS names a folder.
    @Test func pagesDraw() throws {
        for (id, number) in [("ruth-1", 1), ("psalm-23", 23), ("luke-2", 2)] {
            for width: CGFloat in [345, 640] {
                let golden = try Self.golden(id)
                let type = Self.type()
                let numeral = try #require(Self.numeral(number, type: type, layout: golden.layout))
                let page = Self.page(golden.content, layout: golden.layout, type: type, hasNumeral: true).page
                let (manager, storage) = Self.layOut(page, width: width, numeral: numeral)
                let height = min(ceil(manager.usageBoundsForTextContainer.height), 900)
                #expect(height > numeral.baseline)

                let scale: CGFloat = 1
                let context = try #require(CGContext(
                    data: nil, width: Int((width + 40) * scale), height: Int((height + 40) * scale),
                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
                context.translateBy(x: 0, y: CGFloat(context.height))
                context.scaleBy(x: scale, y: -scale)
                context.translateBy(x: 20, y: 20)
                manager.enumerateTextLayoutFragments(from: manager.documentRange.location,
                                                     options: [.ensuresLayout]) { fragment in
                    fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context)
                    return true
                }
                _ = storage
                let face = PageFont(name: "InstrumentSerif-Regular", size: numeral.size)!
                let graphics = NSGraphicsContext(cgContext: context, flipped: true)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = graphics
                ("\(number)" as NSString).draw(at: CGPoint(x: 0, y: numeral.baseline - face.ascender),
                                              withAttributes: [.font: face, .foregroundColor: NSColor.black])
                NSGraphicsContext.restoreGraphicsState()
                let image = try #require(context.makeImage())
                let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                // Temporary: the drawings, to look at from the check's log.
                let text = Array(png.base64EncodedString())
                for (n, at) in stride(from: 0, to: text.count, by: 900).enumerated() {
                    print("PNG|\(id)-\(Int(width))|\(n)|\(String(text[at..<min(at + 900, text.count)]))|")
                }
                if let folder = ProcessInfo.processInfo.environment["COUNCIL_PAGE_SNAPSHOTS"] {
                    try png.write(to: URL(filePath: folder).appending(path: "\(id)-\(Int(width)).png"))
                }
            }
        }
    }
    #endif
}
