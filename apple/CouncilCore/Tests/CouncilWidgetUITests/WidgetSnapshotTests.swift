import CoreGraphics
import CoreText
import CouncilShared
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import CouncilWidgetUI

/// Draws every widget face, light and dark, at its iPhone size: each must
/// render whole, in Quiet's faces. With COUNCIL_WIDGET_SNAPSHOTS set to a
/// folder, the drawings are written there as PNGs to look at
/// (`COUNCIL_WIDGET_SNAPSHOTS=/tmp/widgets swift test --filter WidgetSnapshot`).
@MainActor
@Suite struct WidgetSnapshotTests {
    init() {
        _ = Self.registerFonts
    }

    /// The repository's assets folder, whose files the extension bundles.
    private static let assets: URL = {
        var dir = URL(filePath: #filePath).deletingLastPathComponent()
        while dir.path != "/", !FileManager.default.fileExists(atPath: dir.appending(path: "pubspec.yaml").path) {
            dir = dir.deletingLastPathComponent()
        }
        return dir.appending(path: "assets")
    }()

    private static func asset(_ name: String) throws -> Data {
        try Data(contentsOf: assets.appending(path: "\(name).json"))
    }

    static let registerFonts: Void = {
        let urls = WidgetFonts.files.map { assets.appending(path: "fonts/\($0).ttf") }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }()

    @Test(arguments: WidgetGallery.allCases)
    func everyFaceDrawsInLightAndDark(item: WidgetGallery) throws {
        for dark in [false, true] {
            let renderer = ImageRenderer(content: item.card(dark: dark, drawsLinksPlain: true))
            renderer.scale = 2
            let image = try #require(renderer.cgImage, "\(item) didn't draw")
            #expect(image.width == Int(item.size.width * 2))
            #expect(image.height == Int(item.size.height * 2))
            try Self.write(image, name: "\(item.rawValue)-\(dark ? "dark" : "light")")
        }
    }

    @Test func theSheetOfEveryFaceDraws() throws {
        let renderer = ImageRenderer(content: WidgetGallery.sheet(drawsLinksPlain: true))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        try Self.write(image, name: "all-widgets")
    }

    /// The Lock Screen's faces at an iPhone's sizes, white on a dark
    /// wallpaper as the system draws them.
    @Test func theLockScreenFacesDraw() throws {
        let rectangular = CGSize(width: 172, height: 76), circular = CGSize(width: 76, height: 76)
        func face(_ size: CGSize, @ViewBuilder _ content: () -> some View) -> some View {
            content().frame(width: size.width, height: size.height)
        }
        let plan = WidgetSamples.planDay(), stats = WidgetSamples.stats
        let sheet = VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 20) {
                ChurchYearInlineView(day: WidgetSamples.churchDay)
                StreakInlineView(stats: stats)
            }
            HStack(spacing: 20) {
                face(rectangular) { TodayRectangularView(plan: plan) }
                face(rectangular) { VerseRectangularView(verse: WidgetSamples.verse) }
            }
            HStack(spacing: 20) {
                face(rectangular) { CatechismRectangularView(question: WidgetSamples.question) }
                face(rectangular) { DevotionalRectangularView(reading: WidgetSamples.eveningReading) }
            }
            HStack(spacing: 20) {
                face(circular) { StreakRingView(stats: stats) }
                face(circular) { PlanRingView(plan: plan) }
            }
        }
        .padding(24)
        .background(Color(hex: 0x1F2A38))
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        try Self.write(#require(renderer.cgImage), name: "lock-screen")
    }

    /// Every face in the shades it takes where the system tints it: no page,
    /// no glow, still legible over a wallpaper.
    @Test(arguments: [false, true])
    func theTintedFacesDraw(dark: Bool) throws {
        let palette = WidgetPalette(accent: .slate, colorScheme: dark ? .dark : .light, renderingMode: .accented)
        #expect(!palette.quiet)
        let sheet = VStack(spacing: 16) {
            ForEach(WidgetGallery.allCases, id: \.self) { item in
                item.content(palette)
                    .padding(widgetPadding)
                    .frame(width: item.size.width, height: item.size.height)
                    .background(.white.opacity(dark ? 0.12 : 0.35), in: .rect(cornerRadius: 22))
            }
        }
        .padding(24)
        .background(LinearGradient(colors: dark ? [Color(hex: 0x24344C), Color(hex: 0x3B2A44)]
                                              : [Color(hex: 0xC9D6E6), Color(hex: 0xE6D2C4)],
                                   startPoint: .top, endPoint: .bottom))
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.widgetLinksDrawPlain, true)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 1
        try Self.write(#require(renderer.cgImage), name: "tinted-\(dark ? "dark" : "light")")
    }

    /// The longest of each daily list, from the files the extension bundles,
    /// where text would be cut first.
    @Test func theLongestOfEachDailyListDraws() throws {
        let palette = WidgetPalette.preview(dark: false)
        let quotes = try DailyQuotes(data: Self.asset("daily_quotes"))
        let verses = try DailyVerses(data: Self.asset("daily_verses"))
        let catechisms = try DailyCatechisms(data: Self.asset("daily_catechism"))
        let devotionals = try DailyDevotionals(data: Self.asset("daily_devotional"))
        let calendar = WidgetSamples.calendar
        let year = (0..<366).compactMap { calendar.date(byAdding: .day, value: $0, to: WidgetSamples.evening) }
        let quote = year.compactMap { quotes.quote(for: $0, calendar: calendar) }.max { $0.text.count < $1.text.count }
        let verse = year.compactMap { verses.verse(for: $0, calendar: calendar) }.max { $0.text.count < $1.text.count }
        let questions = year.compactMap { catechisms.question(for: $0, choice: nil, calendar: calendar) }
        let question = questions.max { $0.question.count < $1.question.count }
        let answer = questions.max { $0.answer.count < $1.answer.count }
        let reading = year.compactMap { devotionals.reading(for: $0, choice: nil, calendar: calendar) }
            .max { $0.text.count < $1.text.count }
        #expect(quote != nil && verse != nil && question != nil && answer != nil && reading != nil)
        func card(_ width: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
            content().padding(widgetPadding).frame(width: width, height: 170)
                .background(palette.page).clipShape(.rect(cornerRadius: 22))
        }
        func catechism(_ question: CatechismQuestion?, shown: Bool, small: Bool) -> some View {
            CatechismView(question: question, shown: shown, small: small, opens: true, palette: palette) {
                CatechismToggleLabel(shown: shown, palette: palette)
            }
        }
        let sheet = VStack(alignment: .leading, spacing: 16) {
            card(364) { QuoteView(quote: quote, palette: palette) }
            card(364) { DevotionalView(reading: reading, palette: palette) }
            card(364) { catechism(question, shown: false, small: false) }
            card(364) { catechism(answer, shown: true, small: false) }
            HStack(spacing: 16) {
                card(170) { VerseView(verse: verse, palette: palette) }
                card(170) { catechism(question, shown: false, small: true) }
                card(170) { catechism(answer, shown: true, small: true) }
            }
        }
        .padding(24)
        .background(Color(white: 0.85))
        .environment(\.colorScheme, .light)
        .environment(\.widgetLinksDrawPlain, true)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        try Self.write(#require(renderer.cgImage), name: "longest")
    }

    @Test func theFacesAreQuietsOwn() {
        #expect(CTFontCreateWithName("InstrumentSerif-Regular" as CFString, 12, nil).postScriptName == "InstrumentSerif-Regular")
        #expect(CTFontCreateWithName("Literata-Regular" as CFString, 12, nil).postScriptName == "Literata-Regular")
    }

    @Test func theAccentsAreQuiets() {
        // The design's pairs, light then dark.
        #expect(WidgetAccent.slate.hex.light == 0x3D5A80 && WidgetAccent.slate.hex.dark == 0xA9C2E6)
        #expect(WidgetAccent(stored: "plum") == .plum)
        #expect(WidgetAccent(stored: "retired") == .slate)
        #expect(WidgetAccent(stored: nil) == .slate)
    }

    private static func write(_ image: CGImage, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["COUNCIL_WIDGET_SNAPSHOTS"] else { return }
        let directory = URL(filePath: folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "\(name).png")
        // Asked for and not written is a failure, not a pass with no PNG.
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString,
                                                                       1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination), "Couldn't write \(url.path())")
    }
}

extension CTFont {
    var postScriptName: String { CTFontCopyPostScriptName(self) as String }
}
