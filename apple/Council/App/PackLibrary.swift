import CouncilCore
import Foundation
import Observation
import os

/// The content library as the screens see it: what's installed, what could
/// be, and the downloads in flight. Mirrors `PackProvider` in
/// lib/src/services/packs/pack_provider.dart.
///
/// Phase 5's chat uses it for the coverage notice (a collection that would
/// have helped isn't installed, with a button to add it); Phase 6's Browse
/// builds on it.
///
/// Two sources, kept apart as Flutter keeps them. The *catalogue*
/// (`pack_catalogue.json`, bundled) says what every pack holds, so the app can
/// say what it is missing on first launch, offline, before anyone opens
/// Browse. The *manifest* is fetched from the network only when a collection
/// is actually wanted, so a gap can always be described even when the fix
/// can't be offered yet.
@Observable @MainActor
final class PackLibrary {
    /// The bundled description of every pack. Nil only for a broken bundle,
    /// in which case no gaps are ever reported.
    let catalogue: PackCatalogue?

    private(set) var manifest: PackManifest?
    private(set) var installed: Set<String> = []
    /// Installed collection id -> its name, from the local record. What Browse
    /// lists when the manifest can't be fetched, so an offline reader can
    /// still see and remove what they have.
    private(set) var installedNames: [String: String] = [:]
    /// Fragments physically present, as opposed to collections the reader
    /// chose.
    private(set) var installedFragments: Set<String> = []
    /// Installed fragment id -> the checksum it was installed from, to tell
    /// which ones the catalogue now offers in a newer version.
    private(set) var installedChecksums: [String: String?] = [:]
    private(set) var error: String?
    /// Each collection's own, since several can be downloading at once and one
    /// failure mustn't hide another.
    private var errors: [String: String] = [:]

    /// Why this collection's last download or removal failed, if it did.
    func error(for id: String) -> String? { errors[id] }

    private(set) var loading = false
    /// The collections downloading, each with its progress in 0...1. Several
    /// at once: a reader who starts a second download while the first is
    /// still going shouldn't have to wait for it, or come back to press the
    /// button again.
    private(set) var downloads: [String: Double] = [:]
    /// The collection being removed. A removal waits for every download to
    /// finish and holds new ones while it runs: it works out which fragments
    /// no other collection needs from the collections recorded as installed,
    /// and one still downloading isn't recorded yet.
    private(set) var removingID: String?

    /// Each download in flight, so asking again for one already under way
    /// (from Browse and then from Ask's notice, say) waits for it rather than
    /// starting another.
    @ObservationIgnored private var running: [String: Task<String?, Never>] = [:]

    /// Whether anything is downloading or being removed.
    var busy: Bool { !downloads.isEmpty || removingID != nil }

    /// Whether `id` is downloading or being removed.
    func isBusy(_ id: String) -> Bool { downloads[id] != nil || removingID == id }

    /// How far `id`'s download has got, in 0...1; 0 when it isn't
    /// downloading or no bytes have arrived yet.
    func progress(of id: String) -> Double { downloads[id] ?? 0 }

    @ObservationIgnored private var service: PackService?

    private static let logger = Logger(subsystem: "site.spencersmith.council", category: "Packs")

    init(bundle: Bundle = .main) {
        do {
            guard let url = bundle.url(forResource: "pack_catalogue", withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile)
            }
            catalogue = try PackCatalogue.load(from: url)
        } catch {
            Self.logger.error("Pack catalogue unavailable: \(String(describing: error), privacy: .public)")
            catalogue = nil
        }
    }

    /// Hands over the service once the corpus is open, and loads what is
    /// installed. No network: the coverage notice has to work offline.
    func attach(_ service: PackService) async {
        self.service = service
        attached = true
        await loadInstalled()
    }

    /// Whether the service has been handed over, so screens can wait for it
    /// (`.task(id:)`) rather than refreshing into nothing on a cold launch.
    private(set) var attached = false

    func loadInstalled() async {
        guard let service else { return }
        do {
            installed = try await service.installedCollections()
            installedFragments = try await service.installedFragments()
            installedNames = try await service.installedCollectionNames()
            installedChecksums = try await service.installedFragmentChecksums()
        } catch {
            Self.logger.error("Couldn't read installed packs: \(String(describing: error), privacy: .public)")
        }
    }

    /// Which uninstalled collections would have helped answer `question`.
    ///
    /// The app can only search text it holds, so without this a library
    /// missing the fathers answers a question about the Eucharist from
    /// confessions alone: fluent, well cited, and drawn from under a tenth of
    /// what exists.
    func coverageGaps(for question: String, tags: [String]) -> [PackSuggestion] {
        catalogue?.suggest(question: question, queryTags: tags, installedFragments: installedFragments) ?? []
    }

    /// A pack's name for a notice that names it, or its id.
    func name(of packID: String) -> String {
        let name = catalogue?.name(of: packID) ?? ""
        return name.isEmpty ? packID : name
    }

    /// The collection with this id, once the manifest has been fetched.
    func collection(_ id: String) -> PackCollection? {
        manifest?.collection(id)
    }

    /// What this collection would cost to add now. Zero is a real and common
    /// answer: someone holding "Church Fathers" already has every fragment
    /// "Augustine of Hippo" needs.
    func bytesToInstall(_ collection: PackCollection) -> Int {
        manifest?.bytesToInstall(collection, installed: installedChecksums) ?? 0
    }

    func isInstalled(_ id: String) -> Bool {
        installed.contains(id)
    }

    /// Installed fragments the catalogue now offers in a newer version, such
    /// as corrected text. Nothing replaces them until the reader chooses to:
    /// `PackService.install` swaps a stale fragment, but an installed
    /// collection otherwise only offers Remove, so without this a correction
    /// never reached anyone who already had the text.
    var staleFragments: Set<String> {
        manifest?.staleFragments(installedChecksums: installedChecksums) ?? []
    }

    /// What this installed collection is missing: text the catalogue now
    /// offers in a newer version, and text added to the collection since, which
    /// would otherwise never reach anyone who already had the collection.
    private func toUpdate(_ collection: PackCollection) -> Set<String> {
        guard isInstalled(collection.id), let manifest else { return [] }
        return manifest.fragmentsToFetch(collection, installed: installedChecksums)
    }

    /// What updating this installed collection would download now.
    func bytesToUpdate(_ collection: PackCollection) -> Int {
        manifest?.bytes(of: toUpdate(collection)) ?? 0
    }

    /// Installed collections with something newer to download.
    var collectionsToUpdate: [PackCollection] {
        manifest?.collections.filter { bytesToUpdate($0) > 0 } ?? []
    }

    /// The whole download for `updateAll`, each fragment counted once however
    /// many collections share it.
    var updateBytes: Int {
        guard let manifest else { return 0 }
        return manifest.bytes(of: Set(manifest.collections.flatMap(toUpdate)))
    }

    /// Brings every installed collection up to date, one at a time, stopping
    /// at the first failure (which `error` then describes). One at a time
    /// rather than all at once so that a failure stops the rest instead of
    /// racing them. Each update keeps
    /// the old copy until its replacement is downloaded and checked, and
    /// highlights and notes are re-found in the new text when next shown.
    func updateAll() async {
        for collection in collectionsToUpdate {
            // Re-checked each time: a fragment shared with a collection
            // updated a moment ago is current now.
            guard bytesToUpdate(collection) > 0 else { continue }
            if await install(collection) != nil { return }
        }
    }

    /// Loads what is installed, then what is available. Installed packs come
    /// from the local database and stand even when the fetch fails, and so
    /// does a manifest fetched earlier: as in Flutter, a failed refresh only
    /// adds the error.
    ///
    /// Skipped while another refresh is in flight (Browse refreshes on
    /// appear and on pull, and the two can overlap). A refresh whose task was
    /// cancelled (the screen went away mid-fetch) reports nothing: the
    /// reader didn't see it fail, they left.
    func refresh() async {
        guard let service, !loading else { return }
        loading = true
        error = nil
        errors = [:]
        defer { loading = false }
        await loadInstalled()
        do {
            manifest = try await service.fetchManifest()
            catalogueWaits = true
        } catch {
            if Task.isCancelled { return }
            self.error = "Could not load the list of available content. \(error.localizedDescription)"
        }
        await applyCatalogue()
    }

    /// Whether a catalogue has been fetched that the library on the device has
    /// not yet been brought into line with.
    @ObservationIgnored private var catalogueWaits = false

    /// Does what a new catalogue asks of the text already here: works taken
    /// out of the library leave the device, and each collection is recorded as
    /// holding what the catalogue now lists in it.
    ///
    /// Not while a download is merging into the same tables. It then waits,
    /// and so does one that failed, for the next download or removal to end or
    /// the next refresh, which is at every launch (`AppModel`).
    private func applyCatalogue() async {
        guard catalogueWaits, let service, let manifest, !busy else { return }
        catalogueWaits = false
        do {
            if try await service.removeWithdrawn(manifest.withdrawn, traditions: manifest.withdrawnTraditions,
                                                 manifest: manifest) {
                await loadInstalled()
            }
        } catch {
            catalogueWaits = true
            self.error = "Could not remove content withdrawn from the library. \(error.localizedDescription)"
        }
        do {
            try await service.reconcileFragments(with: manifest)
        } catch {
            // Not said: nothing the reader asked for failed.
            catalogueWaits = true
            Self.logger.error("Couldn't record what the collections hold: \(String(describing: error), privacy: .public)")
        }
    }

    /// Downloads `collection`, alongside any other download already running.
    /// Returns why it failed, or nil when it worked; `error` says so too, for
    /// screens that show the latest failure. Asking again for a collection
    /// already downloading waits for that download.
    @discardableResult
    func install(_ collection: PackCollection) async -> String? {
        if let task = running[collection.id] { return await task.value }
        // Said rather than passed over: nil means it worked.
        guard removingID == nil else {
            return String(localized: "Another collection is being removed. Try again when that has finished.")
        }
        guard let service, let manifest else {
            return String(localized: "The list of available content hasn’t loaded. Check your connection and try again.")
        }
        let task = Task { await self.run(collection, service: service, manifest: manifest) }
        running[collection.id] = task
        let failure = await task.value
        running[collection.id] = nil
        await applyCatalogue()
        return failure
    }

    private func run(_ collection: PackCollection, service: PackService, manifest: PackManifest) async -> String? {
        let id = collection.id
        downloads[id] = 0
        error = nil
        errors[id] = nil
        defer { downloads[id] = nil }
        do {
            try await service.install(collection, from: manifest) { received, total in
                guard total > 0 else { return }
                let next = Double(received) / Double(total)
                Task { @MainActor [weak self] in
                    // Gone already when a late report lands after the end.
                    guard let self, let last = self.downloads[id] else { return }
                    // Every chunk would redraw hundreds of times a second
                    // for no visible gain.
                    if next - last >= 0.01 || next >= 1 { self.downloads[id] = next }
                }
            }
            await loadInstalled()
            return nil
        } catch {
            let failure = error.localizedDescription
            self.error = failure
            errors[id] = failure
            // After a failure too: the fragments merged before it are here to
            // stay.
            await loadInstalled()
            return failure
        }
    }

    /// Removes the collection with this id, keeping any fragment another
    /// installed collection still needs. Afterwards `error` says why if it
    /// failed. `PackProvider.uninstall` in Dart.
    ///
    /// Takes an id rather than a `PackCollection` because removal works from
    /// the local record (`PackService.uninstall`), so it works offline, when
    /// Browse has no manifest to take a collection from.
    ///
    /// The installed sets are reloaded here, not left to
    /// `AppModel.contentRevision`: the service announces a change only when
    /// text actually left the corpus, and removing a collection whose
    /// fragments another one still needs removes none, yet it is no longer
    /// installed.
    func uninstall(_ id: String) async {
        guard let service, !busy else { return }
        removingID = id
        error = nil
        errors[id] = nil
        do {
            try await service.uninstall(id, manifest: manifest)
        } catch {
            self.error = error.localizedDescription
            errors[id] = error.localizedDescription
        }
        await loadInstalled()
        removingID = nil
        await applyCatalogue()
    }
}
