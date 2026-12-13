import Foundation
import Testing
@testable import CouncilCore

/// A release candidate may name its own pack catalogue; public builds read "latest".
@Suite struct PackEndpointsTests {
    @Test func publicBuildsReadLatest() {
        // The test bundle carries no CouncilPacksManifestURL, like every public build.
        #expect(PackEndpoints.defaultManifestURL == PackEndpoints.latestManifestURL)
        #expect(PackEndpoints.latestManifestURL.absoluteString.hasSuffix("/releases/latest/download/manifest.json"))
    }

    @Test func overrideTakesAnHTTPSManifest() {
        let url = "https://github.com/SpencerSmithSite/council/releases/download/corpus-v19/manifest.json"
        #expect(PackEndpoints.override(url)?.absoluteString == url)
        #expect(PackEndpoints.override(" \(url) ")?.absoluteString == url)
    }

    @Test func overrideIgnoresEmptyOrUnsafeValues() {
        // An unset build setting reaches the Info.plist as an empty string.
        #expect(PackEndpoints.override(nil) == nil)
        #expect(PackEndpoints.override("") == nil)
        #expect(PackEndpoints.override("$(COUNCIL_PACKS_MANIFEST)") == nil)
        #expect(PackEndpoints.override("http://example.com/manifest.json") == nil)
        #expect(PackEndpoints.override("file:///tmp/manifest.json") == nil)
    }
}
