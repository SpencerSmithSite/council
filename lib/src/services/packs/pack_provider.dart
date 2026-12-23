import 'package:flutter/foundation.dart';

import '../database_service.dart';
import 'pack_catalogue.dart';
import 'pack_manifest.dart';
import 'pack_service.dart';

/// UI state for the content library.
class PackProvider extends ChangeNotifier {
  final PackService _service;

  /// Bundled description of what every pack holds, so the app can say what it
  /// is missing without a network call.
  final PackCatalogue catalogue;

  PackProvider(this._service, this.catalogue);

  /// Load what is already installed.
  ///
  /// Separate from [refresh] because it needs no network: the coverage notice
  /// has to work on first launch, offline, before anyone opens Browse.
  Future<void> loadInstalled() async {
    await _loadLocal();
    notifyListeners();
  }

  Future<void> _loadLocal() async {
    _installed = await _service.installedCollections();
    _fragments = await _service.installedFragments();
    _checksums = await _service.installedFragmentChecksums();
  }

  /// Which uninstalled collections would have helped answer [question].
  ///
  /// The app can only search text it holds, so without this a library missing
  /// the fathers answers a question about the Eucharist from confessions
  /// alone — fluent, well-cited, and drawn from under a tenth of what exists.
  List<PackSuggestion> coverageGapsFor(String question, List<String> tags) =>
      catalogue.suggest(
        question: question,
        queryTags: tags,
        installedFragments: _fragments,
      );

  /// The human-readable name of a pack, for a notice that names it.
  String nameOf(String packId) {
    final bundled = catalogue.packs[packId]?.name;
    if (bundled != null && bundled.isNotEmpty) return bundled;
    return packId;
  }

  PackManifest? _manifest;
  Set<String> _installed = {};
  Set<String> _fragments = {};
  Map<String, String?> _checksums = {};
  String? _error;
  bool _loading = false;

  /// Collections downloading, each with its progress in 0..1. Several at
  /// once: a reader who starts a second download while the first is still
  /// going should not have to wait for it, or come back to press the button
  /// again.
  final Map<String, double> _progress = {};

  /// Each download in flight, so asking again for one already under way
  /// (from Browse and then from Ask's notice, say) waits for it rather than
  /// starting another.
  final Map<String, Future<String?>> _running = {};

  /// The collection being removed. A removal waits for every download to
  /// finish and blocks new ones while it runs: it decides which fragments no
  /// other collection needs from the collections recorded as installed, and
  /// one still downloading is not recorded yet.
  String? _removingId;

  PackManifest? get manifest => _manifest;
  Set<String> get installed => _installed;

  /// Fragments physically present, as opposed to collections the reader chose.
  Set<String> get installedFragments => _fragments;

  /// The checksum of each installed fragment. Changes when an update replaces
  /// a fragment's text in place, which [installedFragments] alone never shows.
  Map<String, String?> get installedChecksums => _checksums;

  /// What this collection would actually cost to add now.
  ///
  /// Zero is a real and common answer: someone holding "Church Fathers"
  /// already has every fragment "Augustine of Hippo" needs, and quoting a
  /// download that will not happen would be a lie the library tells routinely.
  int bytesToInstall(Collection collection) =>
      _manifest?.bytesToInstall(collection, _checksums) ?? 0;
  String? get error => _error;

  /// [error], if it is about [id]'s own download or removal.
  String? errorFor(String id) => _errors[id];

  /// By collection, since several can be downloading at once and one failure
  /// mustn't hide another.
  final Map<String, String> _errors = {};

  bool get loading => _loading;
  /// Whether anything is downloading or being removed.
  bool get busy => _progress.isNotEmpty || _removingId != null;

  /// Whether a removal is running, which holds every other operation.
  bool get removing => _removingId != null;

  /// The collections downloading now.
  Iterable<String> get downloading => _progress.keys;

  /// Whether [id] is downloading or being removed.
  bool isBusy(String id) => _progress.containsKey(id) || _removingId == id;

  /// How far [id]'s download has got, in 0..1; 0 when it is not downloading
  /// or no bytes have arrived yet.
  double progressOf(String id) => _progress[id] ?? 0;

  bool isInstalled(String id) => _installed.contains(id);

  /// Installed fragments the catalogue now offers in a newer version, such as
  /// corrected text.
  Set<String> get staleFragments =>
      _manifest?.staleFragments(_checksums) ?? const {};

  /// What this installed collection is missing: text the catalogue now offers
  /// in a newer version, and text added to the collection since.
  ///
  /// Nothing fetches it until the reader chooses to. An installed collection
  /// otherwise only offers Remove, so without this neither a correction nor an
  /// addition reached anyone who already had the collection.
  Set<String> _toUpdate(Collection collection) => isInstalled(collection.id)
      ? _manifest?.fragmentsToFetch(collection, _checksums) ?? const {}
      : const {};

  /// What updating this installed collection would download now.
  int bytesToUpdate(Collection collection) =>
      _manifest?.bytesOf(_toUpdate(collection)) ?? 0;

  /// The installed collections by name, for a screen that has no catalogue to
  /// list: offline, the reader still sees what they have and can remove it.
  List<Collection> get installedCollections => [
        for (final id in _installed)
          Collection(
            id: id,
            name: nameOf(id),
            description: '',
            kind: CollectionKind.other,
            fragments: const [],
          ),
      ]..sort((a, b) => a.name.compareTo(b.name));

  /// Installed collections with something newer to download.
  List<Collection> get collectionsToUpdate => [
        for (final c in _manifest?.collections ?? const <Collection>[])
          if (bytesToUpdate(c) > 0) c,
      ];

  /// The whole download for [updateAll], each fragment counted once however
  /// many collections share it.
  int get updateBytes {
    final manifest = _manifest;
    if (manifest == null) return 0;
    return manifest.bytesOf([
      for (final c in manifest.collections) ..._toUpdate(c),
    ]);
  }

  /// Brings every installed collection up to date, one at a time, stopping at
  /// the first failure (which [error] then describes). One at a time rather
  /// than all at once so that a failure stops the rest instead of racing them. Each update leaves the
  /// old copy in place until its replacement is downloaded and checked, and
  /// highlights and notes are re-found in the new text when next shown.
  Future<void> updateAll() async {
    for (final collection in collectionsToUpdate) {
      // Re-checked each time: a fragment shared with a collection updated a
      // moment ago is current now.
      if (bytesToUpdate(collection) == 0) continue;
      if (await install(collection) != null) return;
    }
  }

  /// Load what is installed, then what is available.
  ///
  /// Installed packs come from the local database and are shown even when the
  /// network fetch fails: someone offline should still see, and be able to
  /// remove, the content they already have.
  Future<void> refresh() async {
    _loading = true;
    _error = null;
    _errors.clear();
    notifyListeners();

    await _loadLocal();
    notifyListeners();

    try {
      _manifest = await _service.fetchManifest();
    } catch (error) {
      _error = 'Could not load the list of available content. $error';
    }

    // Works taken out of the library leave the reader's device too. Runs
    // whenever the catalogue is fetched, which is at every launch; not while
    // a download is merging into the same tables.
    final manifest = _manifest;
    final withdrawn = _manifest?.withdrawn ?? const <String>{};
    final traditions = _manifest?.withdrawnTraditions ?? const <String>{};
    try {
      if (!busy &&
          await _service.removeWithdrawn(withdrawn, traditions: traditions)) {
        await _loadLocal();
      }
    } catch (error) {
      _error = 'Could not remove content withdrawn from the library. $error';
    }

    // What the catalogue has added to an installed collection and the reader
    // already holds. Not said if it fails: nothing they asked for did, and it
    // runs again at the next refresh.
    try {
      if (!busy && manifest != null) await _service.adoptFragments(manifest);
    } catch (error) {
      debugPrint('Could not record what the collections hold: $error');
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Downloads [collection], alongside any other download already running.
  /// Returns why it failed, or null when it worked; [error] says so too, for
  /// screens that show the latest failure.
  Future<String?> install(Collection collection) {
    final running = _running[collection.id];
    if (running != null) return running;
    final manifest = _manifest;
    // Said rather than passed over: null means it worked.
    if (_removingId != null) {
      return Future.value('Another collection is being removed. Try again '
          'when that has finished.');
    }
    if (manifest == null) {
      return Future.value('The list of available content has not loaded. '
          'Check your connection and try again.');
    }

    // A block, not an arrow: remove() returns this very future, and
    // whenComplete would wait for it, forever.
    final future = _install(collection, manifest).whenComplete(() {
      _running.remove(collection.id);
    });
    _running[collection.id] = future;
    return future;
  }

  Future<String?> _install(Collection collection, PackManifest manifest) async {
    _progress[collection.id] = 0;
    _error = null;
    _errors.remove(collection.id);
    notifyListeners();

    String? failure;
    try {
      await _service.install(
        collection,
        manifest,
        idSpace: DatabaseService.idSpace,
        onProgress: (received, total) {
          if (total <= 0) return;
          final next = received / total;
          final last = _progress[collection.id] ?? 0;
          // Notifying on every chunk rebuilds the list hundreds of times a
          // second for no visible gain.
          if (next - last >= 0.01 || next >= 1) {
            _progress[collection.id] = next;
            notifyListeners();
          }
        },
      );
    } catch (error) {
      failure = '$error';
      _error = _errors[collection.id] = failure;
    }
    try {
      // After a failure too: the fragments merged before it are here to stay.
      await _loadLocal();
    } catch (error) {
      failure ??= '$error';
      _error = _errors[collection.id] = failure;
    } finally {
      _progress.remove(collection.id);
      notifyListeners();
    }
    return failure;
  }

  Future<void> uninstall(Collection collection) async {
    if (busy) return;
    _removingId = collection.id;
    _error = null;
    _errors.remove(collection.id);
    notifyListeners();

    try {
      await _service.uninstall(collection.id);
      await _loadLocal();
    } catch (error) {
      _error = _errors[collection.id] = '$error';
    } finally {
      _removingId = null;
      notifyListeners();
    }
  }
}
