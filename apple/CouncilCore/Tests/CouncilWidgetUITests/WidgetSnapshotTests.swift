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
        Self.registerFonts
    }

    /// The faces from assets/fonts, which the extension bundles.
    static let registerFonts: Void = {
        var dir = URL(filePath: #filePath).deletingLastPathComponent()
        while dir.path != "/", !FileManager.default.fileExists(atPath: dir.appending(path: "pubspec.yaml").path) {
            dir = dir.deletingLastPathComponent()
        }
        let urls = WidgetFonts.files.map { dir.appending(path: "assets/fonts/\($0).ttf") }
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }()

    @Test(arguments: WidgetGallery.allCases)
    func everyFaceDrawsInLightAndDark(item: WidgetGallery) throws {
        for dark in [false, true] {
            let renderer = ImageRenderer(content: item.card(dark: dark))
            renderer.scale = 2
            let image = try #require(renderer.cgImage, "\(item) didn't draw")
            #expect(image.width == Int(item.size.width * 2))
            #expect(image.height == Int(item.size.height * 2))
            try Self.write(image, name: "\(item.rawValue)-\(dark ? "dark" : "light")")
        }
    }

    @Test func theSheetOfEveryFaceDraws() throws {
        let renderer = ImageRenderer(content: WidgetGallery.sheet())
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        try Self.write(image, name: "all-widgets")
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
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
    }
}

extension CTFont {
    var postScriptName: String { CTFontCopyPostScriptName(self) as String }
}
