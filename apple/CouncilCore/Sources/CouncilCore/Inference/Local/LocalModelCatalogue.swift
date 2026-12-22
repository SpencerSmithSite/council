// The published model list. Mirrors lib/src/services/inference/
// local_model_catalogue.dart; both apps read the one file.

import Foundation
import Synchronization

/// The list of downloadable models, as published on the site.
///
/// The models used to be fixed in the app, so offering a newer or smaller one
/// meant a release. The list now lives at `remoteURL`, beside `updates.json`,
/// and `LocalModel.builtIn` is only the fallback for a first launch, an
/// offline device or a file that doesn't make sense.
///
/// The file is checked at most once a day and only *kept* by `refresh`; it
/// takes effect at the next launch (`loadCached`). Swapping the list under a
/// screen that is showing it, or under a download in progress, would buy a
/// day's freshness at the cost of states nobody has tested.
///
/// Each model carries one build per runtime: `mlx` is read here, `litertlm`
/// by the Flutter app (Android, Windows, Linux). A model without an `mlx`
/// build isn't offered on Apple devices.
public enum LocalModelCatalogue {
    public static let remoteURL = URL(string: "https://www.spencersmith.site/council/models.json")!

    /// The newest `schema` this build understands. A file with a higher one
    /// was written for a later app and is ignored whole.
    public static let supportedSchema = 1

    public static let checkInterval: TimeInterval = 24 * 60 * 60
    static let cacheName = "local_models.json"

    private struct State {
        var active: [LocalModel]?
        var retired: [LocalModel] = []
        var superseded: [LocalModel] = []
    }

    private static let state = Mutex(State())

    /// The published list as of this launch, or nil to use the built-in one.
    public static var active: [LocalModel]? { state.withLock { $0.active } }

    /// Models published once and since dropped, kept so a reader who
    /// downloaded one can still have it recognised, used and deleted.
    public static var retired: [LocalModel] { state.withLock { $0.retired } }

    /// Models still listed but replaced by one this app can use, so no longer
    /// offered. Kept for the readers who have one: it must still be found on
    /// disk, and it is a link in the chain from their model to the newest
    /// (`LocalModelUpgrade.successor`).
    public static var superseded: [LocalModel] { state.withLock { $0.superseded } }

    /// Test seam, and what `loadCached` ends in.
    public static func set(active: [LocalModel]?, retired: [LocalModel] = [], superseded: [LocalModel] = []) {
        state.withLock { $0 = State(active: active, retired: retired, superseded: superseded) }
    }

    // MARK: - The kept copy

    /// Reads the list kept by the last `refresh` from `directory`. Never
    /// throws: anything wrong with the file means the built-in list.
    public static func loadCached(from directory: URL, appVersion: AppVersion = .running()) {
        guard let data = try? Data(contentsOf: directory.appending(path: cacheName)),
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        let catalogue = stored["catalogue"] as? [String: Any]
        let active = catalogue.flatMap { parse($0, appVersion: appVersion) }
        let superseded = active == nil ? [] : catalogue.map { supersededIn($0, appVersion: appVersion) } ?? []
        let retired = (stored["retired"] as? [[String: Any]] ?? []).compactMap { model($0, appVersion: nil) }
        set(active: active, retired: retired, superseded: superseded)
    }

    /// Fetches the published list and keeps it in `directory` for the next
    /// launch, if the last check is older than `checkInterval` and the list
    /// makes sense. Never throws, and shows nothing: this runs unprompted.
    public static func refresh(into directory: URL,
                               appVersion: AppVersion = .running(),
                               force: Bool = false,
                               fetch: @Sendable (URL) async throws -> (Data, Int) = defaultFetch) async {
        let file = directory.appending(path: cacheName)
        let stored = (try? Data(contentsOf: file))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        if !force, let checked = (stored?["checked"] as? String).flatMap(ISO8601DateFormatter().date(from:)),
           Date().timeIntervalSince(checked) < checkInterval {
            return
        }
        guard let response = try? await fetch(remoteURL), response.1 == 200,
              let next = try? JSONSerialization.jsonObject(with: response.0) as? [String: Any],
              parse(next, appVersion: appVersion) != nil
        else { return }

        let kept: [String: Any] = [
            "checked": ISO8601DateFormatter().string(from: Date()),
            "catalogue": next,
            "retired": retiredAfter(stored: stored, next: next, appVersion: appVersion),
        ]
        guard let out = try? JSONSerialization.data(withJSONObject: kept) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? out.write(to: file, options: .atomic)
    }

    public static let defaultFetch: @Sendable (URL) async throws -> (Data, Int) = { url in
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// The raw entries `next` no longer has in a form this app can read: those
    /// already retired, plus those the stored list had and `next` drops or has
    /// rewritten for a later app. Raw, so they read back exactly as they were
    /// published.
    static func retiredAfter(stored: [String: Any]?, next: [String: Any], appVersion: AppVersion) -> [[String: Any]] {
        let nextIDs = Set((usable(next, appVersion: appVersion) ?? []).map(\.id))
        var out: [String: [String: Any]] = [:]
        var order: [String] = []
        func keep(_ list: Any?) {
            for entry in list as? [[String: Any]] ?? [] {
                guard let id = entry["id"] as? String, !nextIDs.contains(id) else { continue }
                if out[id] == nil { order.append(id) }
                out[id] = entry
            }
        }
        keep(stored?["retired"])
        // Only what this build could once have downloaded. An entry it never
        // understood has left nothing on the device to keep track of.
        let previous = (stored?["catalogue"] as? [String: Any])?["models"] as? [[String: Any]] ?? []
        keep(previous.filter { model($0, appVersion: appVersion) != nil })
        return order.compactMap { out[$0] }
    }

    // MARK: - Reading a published list

    /// The models in a published list that this build can offer, smallest
    /// first, or nil when the list as a whole can't be used.
    ///
    /// One bad entry is skipped rather than sinking the list; but a list that
    /// leaves nothing to offer on a phone is refused, since the picker always
    /// needs a smallest model to fall back on.
    public static func parse(_ catalogue: [String: Any], appVersion: AppVersion) -> [LocalModel]? {
        guard var out = usable(catalogue, appVersion: appVersion) else { return nil }
        // A model replaced by one this runtime can use is no longer offered
        // here, though it stays listed for the other app if its successor has
        // no build there yet. (It stays resolvable through `known`: see
        // `supersededIn`.)
        let replaced = Set(out.flatMap(\.replaces))
        out.removeAll { replaced.contains($0.id) }
        guard out.contains(where: { $0.minPhoneRAMMB != nil }) else { return nil }
        return out.sorted { $0.ramMB < $1.ramMB }
    }

    /// The models in `catalogue` that `parse` leaves out because another one
    /// replaces them.
    static func supersededIn(_ catalogue: [String: Any], appVersion: AppVersion) -> [LocalModel] {
        let all = usable(catalogue, appVersion: appVersion) ?? []
        let replaced = Set(all.flatMap(\.replaces))
        return all.filter { replaced.contains($0.id) }
    }

    /// Every entry this build can read, in the order listed.
    private static func usable(_ catalogue: [String: Any], appVersion: AppVersion) -> [LocalModel]? {
        guard let schema = catalogue["schema"] as? Int, schema >= 1, schema <= supportedSchema,
              let entries = catalogue["models"] as? [[String: Any]]
        else { return nil }
        var ids = Set<String>()
        var out: [LocalModel] = []
        for entry in entries {
            guard let model = model(entry, appVersion: appVersion), ids.insert(model.id).inserted else { continue }
            out.append(model)
        }
        return out
    }

    public static func parse(_ data: Data, appVersion: AppVersion) -> [LocalModel]? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any]).flatMap { parse($0, appVersion: appVersion) }
    }

    /// One entry, or nil if it has no usable MLX build. `appVersion` nil
    /// skips the `minAppVersion` check, for entries already downloaded.
    static func model(_ m: [String: Any], appVersion: AppVersion?) -> LocalModel? {
        guard let build = (m["builds"] as? [String: Any])?["mlx"] as? [String: Any],
              let id = m["id"] as? String, isPlainName(id),
              let name = m["name"] as? String, !name.isEmpty,
              let note = m["note"] as? String,
              let maxTokens = int(m["maxTokens"]), maxTokens > 0,
              let budget = int(m["contextBudgetChars"]), budget > 0,
              let repository = build["repository"] as? String, matches(repository, repositoryPattern),
              let revision = build["revision"] as? String, matches(revision, "^[0-9a-f]{40}$"),
              let rawFiles = build["files"] as? [[String: Any]], !rawFiles.isEmpty,
              let ram = int(build["ramMB"]), ram > 0,
              let minDevice = int(build["minDeviceRAMMB"]), minDevice > 0
        else { return nil }

        if let appVersion, let raw = build["minAppVersion"], !(raw is NSNull) {
            guard let needed = AppVersion(parsing: raw as? String), needed <= appVersion else { return nil }
        }

        var minPhone: Int?
        if let raw = build["minPhoneRAMMB"], !(raw is NSNull) {
            guard let value = int(raw), value > 0 else { return nil }
            minPhone = value
        }

        var files: [LocalModelFile] = []
        for raw in rawFiles {
            guard let path = raw["path"] as? String, isSafePath(path),
                  let bytes = int(raw["bytes"]), bytes > 0,
                  let sha = raw["sha256"] as? String, matches(sha, "^[0-9a-f]{64}$")
            else { return nil }
            files.append(LocalModelFile(path: path, bytes: Int64(bytes), sha256: sha))
        }
        let paths = Set(files.map(\.path))
        // What MLX needs to load anything, and no file listed twice.
        guard paths.count == files.count,
              ["config.json", "tokenizer.json", "tokenizer_config.json"].allSatisfy(paths.contains),
              paths.contains(where: { $0.hasSuffix(".safetensors") })
        else { return nil }

        return LocalModel(id: id, name: name, repository: repository, revision: revision, files: files,
                          ramMB: ram, minDeviceRAMMB: minDevice, minPhoneRAMMB: minPhone, maxTokens: maxTokens,
                          contextBudgetChars: budget, thinksByDefault: m["thinksByDefault"] as? Bool ?? false,
                          note: note, replaces: (m["replaces"] as? [Any] ?? []).compactMap { $0 as? String })
    }

    static let repositoryPattern = "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"

    /// A plain relative path inside the model directory: no `..`, no leading
    /// slash, nothing a download could use to write elsewhere.
    static func isSafePath(_ path: String) -> Bool {
        guard matches(path, "^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*$") else { return false }
        return !path.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    /// Letters, digits, dots, hyphens and underscores, beginning and ending
    /// with a letter or digit. A model's id is the name of its folder, which
    /// `LocalModelStore` replaces and deletes whole, so it must never be able
    /// to mean another one.
    static func isPlainName(_ name: String) -> Bool {
        matches(name, "^[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?\\z")
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    /// JSON numbers arrive as NSNumber; a Bool is one too, and isn't a count.
    private static func int(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.rounded() == value, abs(value) < 1e15 else { return nil }
        return number.intValue
    }
}

/// Which model replaces which, from the published list's `replaces`.
/// Mirrors `LocalModelUpgrade.successor` in
/// lib/src/services/inference/local_model_upgrade.dart.
public enum LocalModelUpgrade {
    /// Settings' "Keep the model up to date". On unless turned off.
    public static let enabledKey = "local_model_auto_upgrade"
    /// The names of the models the last upgrade replaced and installed, for
    /// one line in Settings.
    public static let upgradedFromKey = "local_model_upgraded_from"
    public static let upgradedToKey = "local_model_upgraded_to"
    /// Successors that failed their first answer, or that the reader stopped
    /// downloading, so they aren't fetched again at every launch.
    public static let failedKey = "local_model_upgrade_failed"

    /// What the reader's model `id` should become, following `replaces`
    /// through any number of generations, or nil when nothing replaces it. A
    /// `retired` model, no longer published, is a step on the way to its own
    /// successor and never where the line ends.
    public static func successor(of id: String, in catalogue: [LocalModel],
                                 retired: [LocalModel] = []) -> LocalModel? {
        let gone = Set(retired.map(\.id))
        var found: LocalModel?
        var current = id
        var seen: Set<String> = [id]
        while let next = (catalogue + retired).first(where: { $0.replaces.contains(current) }),
              seen.insert(next.id).inserted {
            if !gone.contains(next.id) { found = next }
            current = next.id
        }
        return found
    }
}
