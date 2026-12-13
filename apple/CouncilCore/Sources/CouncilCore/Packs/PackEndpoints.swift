import Foundation

/// Where downloadable packs are published. Mirrors `PackService` in
/// lib/src/services/packs/pack_service.dart.
public enum PackEndpoints {
    /// GitHub Releases: static, free, CDN-backed hosting; no backend needed.
    public static let latestManifestURL = URL(
        string: "https://github.com/SpencerSmithSite/council/releases/latest/download/manifest.json"
    )!

    /// The catalogue the app reads: [latestManifestURL], unless a test build
    /// names another in its Info.plist (`CouncilPacksManifestURL`, set from the
    /// `COUNCIL_PACKS_MANIFEST` build setting, e.g.
    /// `xcodebuild … COUNCIL_PACKS_MANIFEST=https://…/corpus-v19/manifest.json`).
    ///
    /// A release that changes the id space needs packs the shipping apps would
    /// refuse, so those packs go up as a pre-release first and a release
    /// candidate is pointed at them. Fragments are found beside the manifest.
    /// Only an https URL is taken; anything else falls back to "latest".
    public static let defaultManifestURL: URL = override(
        Bundle.main.object(forInfoDictionaryKey: "CouncilPacksManifestURL") as? String
    ) ?? latestManifestURL

    static func override(_ value: String?) -> URL? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty,
              let url = URL(string: value), url.scheme == "https", url.host != nil
        else { return nil }
        return url
    }
}
