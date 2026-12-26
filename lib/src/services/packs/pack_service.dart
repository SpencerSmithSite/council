import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../database_service.dart';
import '../search/spelling_index.dart';
import 'pack_manifest.dart';

/// Downloads content and merges it into the app's database.
///
/// Two layers, because the reader and the file system want different things.
/// The reader wants overlapping ways to find text — by author, by era, by
/// tradition — and the same work belongs to several of them. The file system
/// wants each body of text published and stored exactly once.
///
/// So **fragments** are the unit that is downloaded, stored and reference
/// counted, and **collections** are lists of fragment ids. Installing a
/// collection fetches the fragments not already present; removing one drops
/// only the fragments no other installed collection still needs. Nothing is
/// ever downloaded or deleted twice, and adding a new way to browse costs no
/// bytes at all.
class PackService {
  /// Where the published manifest and fragments live.
  ///
  /// GitHub Releases: static file hosting, free, CDN-backed and versioned,
  /// which is all this needs. No backend, and nothing requiring the Flutter
  /// web target that was dropped.
  static const String latestManifestUrl =
      'https://github.com/SpencerSmithSite/council/releases/latest/download/manifest.json';

  /// A test build's catalogue, given at build time with
  /// `--dart-define=COUNCIL_PACKS_MANIFEST=<url of a manifest.json>`.
  ///
  /// A release that changes the id space needs packs the shipping apps would
  /// refuse, so those packs go up as a pre-release first, and a release
  /// candidate is pointed at that release's manifest rather than at "latest".
  /// Fragment files are found beside whichever manifest is used. Left unset,
  /// as in every public build, the app reads [latestManifestUrl].
  static const String _manifestOverride =
      String.fromEnvironment('COUNCIL_PACKS_MANIFEST');

  static const String defaultManifestUrl =
      _manifestOverride == '' ? latestManifestUrl : _manifestOverride;

  /// How long to wait for the catalogue before calling it unreachable.
  ///
  /// Without this the request has no deadline at all, and a connection that
  /// hangs rather than fails leaves the onboarding screen on a spinner
  /// forever — no error, no retry, nothing but "Skip for now". Observed on the
  /// iOS 27 simulator, where the request neither completed nor raised.
  ///
  /// The screen already knows how to say the catalogue is unreachable and
  /// offer to try again. It simply never got the chance, because a hang is not
  /// an error until something decides it is.
  static const Duration networkTimeout = Duration(seconds: 20);

  /// Longer, because this one covers a multi-megabyte body on a phone
  /// connection. It bounds the *whole* transfer, so it has to accommodate the
  /// largest fragment — 33.9 MB — over a slow link.
  static const Duration downloadTimeout = Duration(minutes: 10);

  final Database db;
  final http.Client _client;

  /// Overridable so tests can serve real fragments from a local server and
  /// exercise download, checksum and merge together.
  final String manifestUrl;

  /// Invoked after content is added or removed.
  ///
  /// Semantic search holds the vectors in memory as a snapshot taken at
  /// startup, so without this newly installed text is found by lexical search
  /// and ignored by semantic search — an install that looks successful with
  /// quietly worse answers.
  final Future<void> Function()? onContentChanged;

  PackService(
    this.db, {
    http.Client? client,
    this.manifestUrl = defaultManifestUrl,
    this.onContentChanged,
  }) : _client = client ?? http.Client();

  /// Bookkeeping, kept in the app's database so it cannot drift from the
  /// content it describes.
  ///
  /// [collectionFragments] records what each installed collection required, at
  /// the time it was installed. It duplicates the manifest deliberately:
  /// removing a collection has to work out which fragments are still needed by
  /// the others, and that must not depend on being online — nor on the
  /// published manifest still saying what it said last month.
  static Future<void> createTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS installed_collections (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        corpus_version INTEGER NOT NULL,
        installed_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS collection_fragments (
        collection_id TEXT NOT NULL,
        fragment_id TEXT NOT NULL,
        PRIMARY KEY (collection_id, fragment_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS installed_fragments (
        id TEXT PRIMARY KEY,
        bytes INTEGER NOT NULL,
        units INTEGER NOT NULL,
        installed_at TEXT NOT NULL,
        sha256 TEXT
      )
    ''');
    // The checksum is what makes a *republished* fragment distinguishable from
    // the one already installed. Added after the table shipped, so an existing
    // library needs the column bolted on; it is nullable because the fragments
    // already on disk were installed before anything recorded which build they
    // came from, and guessing would be worse than admitting it. A null reads as
    // "unknown, so replace when the catalogue offers one" in [install].
    final columns = await db.rawQuery('PRAGMA table_info(installed_fragments)');
    if (!columns.any((c) => c['name'] == 'sha256')) {
      await db.execute('ALTER TABLE installed_fragments ADD COLUMN sha256 TEXT');
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS fragment_sources (
        fragment_id TEXT NOT NULL,
        source_id INTEGER NOT NULL,
        PRIMARY KEY (fragment_id, source_id)
      )
    ''');
  }

  Future<Set<String>> installedCollections() async {
    final rows = await db.query('installed_collections', columns: ['id']);
    return rows.map((r) => r['id'] as String).toSet();
  }

  Future<Set<String>> installedFragments() async {
    final rows = await db.query('installed_fragments', columns: ['id']);
    return rows.map((r) => r['id'] as String).toSet();
  }

  /// Installed fragment id -> the checksum of the file it came from.
  ///
  /// Null for anything installed before checksums were recorded. Callers treat
  /// that as "not known to be current" rather than as "current", because the
  /// whole point of asking is to find fragments that need replacing.
  Future<Map<String, String?>> installedFragmentChecksums() async {
    final rows =
        await db.query('installed_fragments', columns: ['id', 'sha256']);
    return {
      for (final row in rows) row['id'] as String: row['sha256'] as String?,
    };
  }

  Future<PackManifest> fetchManifest() async {
    final http.Response response;
    try {
      response = await _client
          .get(Uri.parse(manifestUrl))
          .timeout(networkTimeout);
    } on TimeoutException {
      throw const PackException(
          'Could not reach the library catalogue: the connection timed out.');
    }
    if (response.statusCode != 200) {
      throw PackException(
          'Could not reach the library catalogue (HTTP ${response.statusCode}).');
    }
    return PackManifest.parse(utf8.decode(response.bodyBytes));
  }

  /// Install every fragment [collection] needs that is not already present.
  ///
  /// [onProgress] reports across the whole operation rather than per fragment,
  /// since the reader chose a collection and does not know fragments exist.
  Future<void> install(
    Collection collection,
    PackManifest manifest, {
    required int idSpace,
    void Function(int received, int total)? onProgress,
  }) async {
    if (manifest.idSpace != idSpace) {
      throw const PackException(
        'This content was built for a different version of the app. Update '
        'the app and try again.',
      );
    }

    // The check PackManifest.embeddingsCompatibleWith was written for, which
    // until now had no caller at all. Vectors built by one embedding model and
    // compared against queries encoded by another are noise, and nothing
    // downstream would notice: every checksum, count and row stays correct while
    // semantic retrieval quietly stops working. That is the failure the doc
    // comments on both DatabaseService.embeddingModel and this manifest field
    // describe as the reason the field exists.
    if (!manifest.embeddingsCompatibleWith(DatabaseService.embeddingModel)) {
      throw const PackException(
        'This content was built for a newer version of the app. Update the app '
        'and try again.',
      );
    }

    // A fragment already present is skipped — unless the catalogue is offering
    // a different file than the one installed, in which case it is replaced.
    //
    // Skipping on presence alone was the reason a corrected corpus could not
    // reach anyone who already had it: the City of God was republished with
    // its actual text instead of its contents page, and every reader holding
    // `f-augustine` would have been told they were up to date and kept the
    // summary. Presence is not currency.
    final installed = await installedFragmentChecksums();
    final wanted = <Fragment>[];
    for (final id in collection.fragments) {
      final fragment = manifest.fragment(id);
      if (fragment == null) {
        // Said before anything is downloaded, not passed over: the collection
        // would be recorded as installed with part of it never fetched, and
        // nothing would offer to repair it.
        throw PackException('The library catalogue does not list everything '
            '${collection.name} needs. Try again later.');
      }
      // A null checksum (installed before they were recorded) differs too.
      if (installed[id] != fragment.sha256) {
        wanted.add(fragment);
      }
    }

    for (final fragment in wanted) {
      _checkNames(fragment);
    }

    final total = wanted.fold(0, (sum, f) => sum + f.bytes);
    var done = 0;
    var merged = false;

    for (final fragment in wanted) {
      // Torn down inside the same call rather than beforehand, so a download
      // that fails leaves the old copy in place. Replacing content the reader
      // already has should never be able to end with them holding neither.
      try {
        await _ensureFragment(
          fragment,
          onProgress: (received, _) =>
              onProgress?.call(done + received, total),
        );
      } catch (_) {
        // The ones before it are merged and stay, so that trying again only
        // fetches the rest. Search has to be told about them all the same, and
        // so does any installed collection that lists them.
        if (merged) {
          try {
            await reconcileFragments(manifest);
          } catch (error) {
            debugPrint('Could not record what the collections hold: $error');
          }
          await onContentChanged?.call();
        }
        rethrow;
      }
      merged = true;
      done += fragment.bytes;
      onProgress?.call(done, total);
    }

    // Recorded even when every fragment was already present: the collection is
    // what the reader chose, and it has to be removable later. All of it or
    // none: a collection recorded with only some of its fragments would let
    // removing another one take the rest.
    await db.transaction((txn) async {
      await txn.insert(
        'installed_collections',
        {
          'id': collection.id,
          'name': collection.name,
          'corpus_version': idSpace,
          'installed_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      // Every installed collection's record, not only this one's: another may
      // list text that has just arrived.
      await _reconcile(txn, manifest.collections);
    });

    // After the merge, because every fragment carries the whole tradition
    // list: one built before a withdrawal brings the withdrawn names back.
    final purged = await db.transaction(
        (txn) => _purgeTraditions(txn, manifest.withdrawnTraditions));

    if (wanted.isNotEmpty || purged) await onContentChanged?.call();
  }

  /// Brings the record of which installed collection holds which fragment into
  /// line with what [manifest] lists now.
  ///
  /// The catalogue can move a fragment into or out of a collection with
  /// nothing to download, so no update is offered and [install] never runs.
  /// Without this, removing one collection would take text that another shows
  /// as its own, or leave text behind that no collection lists any more.
  Future<void> reconcileFragments(PackManifest manifest) =>
      db.transaction((txn) => _reconcile(txn, manifest.collections));

  /// Adds what each of [listed] holds and takes away what it no longer lists,
  /// where an installed collection still does. A fragment that none lists any
  /// more stays on record with every one that had it, and on the device until
  /// the last of them is removed: it is text the reader has, and may have
  /// marked. A collection the catalogue doesn't know keeps its record.
  static Future<void> _reconcile(
      Transaction txn, List<Collection> listed) async {
    Future<Set<String>> ids(String table) async =>
        (await txn.query(table, columns: ['id']))
            .map((row) => row['id'] as String)
            .toSet();
    final installed = await ids('installed_collections');
    final present = await ids('installed_fragments');
    final held = listed.where((c) => installed.contains(c.id)).toList();
    final known = {for (final collection in held) collection.id};
    final recorded = [
      for (final row in await txn.query('collection_fragments'))
        (
          collection: row['collection_id'] as String,
          fragment: row['fragment_id'] as String
        ),
    ];
    final kept = {
      for (final collection in held) ...collection.fragments,
      for (final (:collection, :fragment) in recorded)
        if (installed.contains(collection) && !known.contains(collection))
          fragment,
    };
    for (final collection in held) {
      for (final id in collection.fragments.where(present.contains)) {
        await txn.insert(
          'collection_fragments',
          {'collection_id': collection.id, 'fragment_id': id},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }
    for (final collection in held) {
      for (final (collection: holder, :fragment) in recorded) {
        if (holder != collection.id || collection.fragments.contains(fragment)) {
          continue;
        }
        if (present.contains(fragment) && !kept.contains(fragment)) continue;
        await txn.delete('collection_fragments',
            where: 'collection_id = ? AND fragment_id = ?',
            whereArgs: [holder, fragment]);
      }
    }
  }

  static final RegExp _plainName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

  /// Refuses a fragment whose id or file is anything but a plain name. Both
  /// become the names of files in the download folder, and one with a path in
  /// it would land somewhere else.
  static void _checkNames(Fragment fragment) {
    if (_plainName.hasMatch(fragment.id) &&
        _plainName.hasMatch(fragment.file)) {
      return;
    }
    throw const PackException(
        'The library catalogue names a file this app will not write. Try '
        'again later.');
  }

  /// Delete the traditions named by [slugs] once no source is filed under
  /// them, with the author rows filed under them and those authors' works,
  /// as `tools/withdraw_sources.py` does to the corpus. A tradition that
  /// still holds text is kept until that text is gone. Returns whether any
  /// row was deleted.
  static Future<bool> _purgeTraditions(
      DatabaseExecutor db, Set<String> slugs) async {
    if (slugs.isEmpty) return false;
    final rows = await db.rawQuery('''
      SELECT id FROM traditions
      WHERE slug IN (${List.filled(slugs.length, '?').join(', ')})
        AND id NOT IN (
          SELECT tradition_id FROM sources WHERE tradition_id IS NOT NULL)
    ''', slugs.toList());
    final ids = rows.map((row) => row['id'] as int).toList();
    if (ids.isEmpty) return false;
    final marks = List.filled(ids.length, '?').join(', ');
    await db.rawDelete('''
      DELETE FROM works WHERE author_id IN (
        SELECT id FROM authors WHERE tradition_id IN ($marks))
    ''', ids);
    await db.rawDelete(
        'DELETE FROM authors WHERE tradition_id IN ($marks)', ids);
    await db.rawUpdate(
        'UPDATE traditions SET parent_id = NULL WHERE parent_id IN ($marks)',
        ids);
    await db.rawDelete('DELETE FROM traditions WHERE id IN ($marks)', ids);
    return true;
  }

  /// Fragments being fetched right now, so two collections that share one
  /// fetch it once. Several collections can download at the same time (the
  /// reader can start a second while the first is still going), and the
  /// second to want a fragment waits for the first's copy instead of
  /// downloading it again into the same workspace file names and then failing
  /// to merge rows that are already there.
  ///
  /// Each with the checksum it is fetching, because the wait only helps a
  /// collection that wants the same text.
  final Map<String, (String, Future<void>)> _inFlight = {};

  /// The tail of the merge queue. Downloads run side by side, but merges take
  /// turns: each one ATTACHes its fragment as `pack` around a transaction of
  /// its own, and a second ATTACH under the same name while the first is
  /// merging fails.
  Future<void> _mergeQueue = Future.value();

  /// Brings [fragment] to the build the catalogue offers, unless it already
  /// is one, or is on its way there for another collection.
  ///
  /// Whether it is present is read again here, not taken from when the
  /// collection's install began: another collection may have merged it since.
  /// The read happens inside the registered future, so a caller arriving
  /// meanwhile finds that future and waits on it.
  Future<void> _ensureFragment(
    Fragment fragment, {
    void Function(int, int)? onProgress,
  }) {
    final running = _inFlight[fragment.id];
    if (running case (final checksum, final done)) {
      if (checksum == fragment.sha256) return done;
      // An older or newer copy of it, asked for from another catalogue. Wait
      // for that, however it ends, then see to the one asked for here.
      return done
          .catchError((_) {})
          .then((_) => _ensureFragment(fragment, onProgress: onProgress));
    }

    Future<void> run() async {
      final installed = await installedFragmentChecksums();
      if (installed.containsKey(fragment.id) &&
          installed[fragment.id] == fragment.sha256) {
        return;
      }
      await _installFragment(
        fragment,
        replacing: installed.containsKey(fragment.id),
        onProgress: onProgress,
      );
    }

    // A block, not an arrow: remove() returns this very future, and
    // whenComplete would wait for it, forever.
    final future = run().whenComplete(() {
      _inFlight.remove(fragment.id);
    });
    _inFlight[fragment.id] = (fragment.sha256, future);
    return future;
  }

  /// Runs [merge] once every merge queued before it has finished, whether
  /// that one worked or not.
  Future<void> _queuedMerge(Future<void> Function() merge) {
    final next = _mergeQueue.catchError((_) {}).then((_) => merge());
    _mergeQueue = next.catchError((_) {});
    return next;
  }

  Future<void> _installFragment(
    Fragment fragment, {
    bool replacing = false,
    void Function(int, int)? onProgress,
  }) async {
    final dir = await getApplicationSupportDirectory();
    final workspace = Directory(p.join(dir.path, 'packs'));
    await workspace.create(recursive: true);

    final archive = File(p.join(workspace.path, fragment.file));
    final expanded = File(p.join(workspace.path, '${fragment.id}.db'));

    try {
      await _download(fragment, archive, onProgress);
      await _verify(fragment, archive);
      await _expand(archive, expanded);
      // Only once the replacement is downloaded, checksummed and unpacked. Any
      // failure above this line leaves the reader with the copy they had, and
      // the teardown commits only together with the merge, so a failure in it
      // does too.
      await _queuedMerge(
          () => _merge(fragment, expanded, replacing: replacing));
    } finally {
      // Whether or not it worked: a failed install that leaves 100 MB of
      // temporary files behind is its own bug.
      if (await archive.exists()) await archive.delete();
      if (await expanded.exists()) await expanded.delete();
    }
  }

  /// The longest a download of [bytes] is given in all, on top of the wait
  /// for each piece of it. By size, at 4 KB a second, so that a large pack on
  /// a poor connection still arrives and only one that is going nowhere, a
  /// byte now and then, is given up on.
  @visibleForTesting
  static Duration deadlineFor(int bytes) =>
      downloadTimeout + Duration(seconds: bytes ~/ 4096);

  Future<void> _download(
    Fragment fragment,
    File destination,
    void Function(int, int)? onProgress,
  ) async {
    final url = manifestUrl.replaceFirst('manifest.json', fragment.file);
    final http.StreamedResponse response;
    try {
      response = await _client
          .send(http.Request('GET', Uri.parse(url)))
          .timeout(networkTimeout);
    } on TimeoutException {
      throw PackException(
          'Could not start downloading ${fragment.id}: the connection '
          'timed out.');
    }
    if (response.statusCode != 200) {
      throw PackException('Download failed (HTTP ${response.statusCode}).');
    }

    // Streamed to disk rather than buffered: holding a fragment in memory and
    // then its expanded copy as well is avoidable on a phone.
    final sink = destination.openWrite();
    var received = 0;
    final waited = Stopwatch()..start();
    final deadline = deadlineFor(fragment.bytes);
    try {
      // Bounded too. A connection that opens and then stalls mid-body would
      // otherwise hang on "Downloading…" as indefinitely as the catalogue
      // fetch used to hang on its spinner.
      await for (final chunk in response.stream.timeout(downloadTimeout)) {
        sink.add(chunk);
        received += chunk.length;
        // Stopped as soon as it is known to be wrong, not once a server that
        // never stops sending has filled the disk.
        if (received > fragment.bytes) {
          throw const PackException('A download was larger than it should be '
              'and was discarded. Try again later.');
        }
        if (waited.elapsed > deadline) {
          throw const PackException('The download was too slow to finish. '
              'Check your connection and try again.');
        }
        onProgress?.call(received, fragment.bytes);
      }
    } finally {
      await sink.close();
    }
  }

  /// Reject anything whose bytes do not match the manifest.
  ///
  /// A fragment is a database about to be merged into the reader's library, so
  /// a truncated download is not merely useless — it is a partially valid
  /// SQLite file that could merge and leave the library subtly wrong.
  Future<void> _verify(Fragment fragment, File archive) async {
    final digest = await sha256.bind(archive.openRead()).first;
    if (digest.toString() != fragment.sha256) {
      throw const PackException(
        'A download did not match its checksum and was discarded. Check your '
        'connection and try again.',
      );
    }
  }

  Future<void> _expand(File archive, File destination) async {
    final sink = destination.openWrite();
    try {
      await sink.addStream(archive.openRead().transform(gzip.decoder));
    } finally {
      await sink.close();
    }
  }

  Future<void> _merge(
    Fragment fragment,
    File expanded, {
    bool replacing = false,
  }) async {
    // ATTACH cannot run inside a transaction, so it brackets one.
    await db.execute("ATTACH DATABASE ? AS pack", [expanded.path]);
    try {
      await db.transaction((txn) async {
        // In the same transaction as the merge, not one of its own. It used to
        // commit first, so a replacement that verified but then failed to
        // merge left the reader holding neither copy.
        //
        // The same teardown [uninstall] performs, minus the collection
        // bookkeeping: the reader is not removing anything, so their
        // collections stay exactly as they were and only the text underneath
        // is exchanged.
        if (replacing) await _removeFragments(txn, {fragment.id});

        // Reference rows legitimately overlap — every fragment carries the
        // full tradition and tag vocabulary, so no source can arrive pointing
        // at a tradition the app has never seen. Branches come first because
        // traditions point at them.
        for (final table in const [
          'branches',
          'traditions',
          'source_types',
          'tags',
          'authors',
          'works',
        ]) {
          await txn.execute(
              'INSERT OR IGNORE INTO $table SELECT * FROM pack.$table');
        }

        // Content rows deliberately do *not* use OR IGNORE. Fragments are a
        // partition, so their ids are disjoint and a collision means the
        // fragment and the app disagree about the corpus — which should fail
        // loudly rather than silently drop half of it and report success.
        for (final table in const [
          'sources',
          'content_units',
          'content_tags',
          'content_chunks',
          'chunk_embeddings',
        ]) {
          await txn.execute('INSERT INTO $table SELECT * FROM pack.$table');
        }

        // Appended to the existing index rather than rebuilding it. The column
        // list must match the FTS declaration order (content, title).
        await txn.execute('''
          INSERT INTO content_fts(rowid, content, title)
          SELECT id, content, title FROM pack.content_units
        ''');
        await SpellingIndex.add(txn,
            where: 'source_id IN (SELECT id FROM pack.sources)');

        await txn.execute('''
          INSERT INTO fragment_sources(fragment_id, source_id)
          SELECT ?, id FROM pack.sources
        ''', [fragment.id]);

        await txn.insert('installed_fragments', {
          'id': fragment.id,
          'bytes': fragment.bytes,
          'units': fragment.units,
          'installed_at': DateTime.now().toIso8601String(),
          // What a later catalogue is compared against to decide whether this
          // fragment has been republished since.
          'sha256': fragment.sha256,
        });
      });
    } finally {
      await db.execute('DETACH DATABASE pack');
    }
  }

  /// Remove a collection, keeping any fragment another collection still needs.
  ///
  /// This is the whole reason fragments exist as a separate layer. Someone with
  /// both "Church Fathers" and "Augustine of Hippo" who removes the former must
  /// keep Augustine; someone who removes the latter must keep everything, since
  /// Church Fathers needs it too.
  ///
  /// With the catalogue to hand ([manifest]) the record of who needs what is
  /// first brought up to date, since it is what decides what goes.
  Future<void> uninstall(String collectionId, {PackManifest? manifest}) async {
    if (manifest != null) await reconcileFragments(manifest);
    final ownFragments = (await db.query(
      'collection_fragments',
      columns: ['fragment_id'],
      where: 'collection_id = ?',
      whereArgs: [collectionId],
    ))
        .map((r) => r['fragment_id'] as String)
        .toSet();

    // What the *other* installed collections still require. Read from the
    // local record rather than the manifest, so this works offline and cannot
    // be changed underneath the reader by a new publication.
    final stillNeeded = (await db.rawQuery('''
      SELECT DISTINCT cf.fragment_id FROM collection_fragments cf
      JOIN installed_collections ic ON ic.id = cf.collection_id
      WHERE cf.collection_id != ?
    ''', [collectionId]))
        .map((r) => r['fragment_id'] as String)
        .toSet();

    // Fragments no installed collection needs, this one's and any that a
    // download left behind when it failed partway and was never tried again:
    // nothing else would ever remove those.
    final present = await installedFragments();
    final doomed = ownFragments.union(present).difference(stillNeeded);

    await db.transaction((txn) async {
      await _removeFragments(txn, doomed.intersection(present));

      await txn.delete('collection_fragments',
          where: 'collection_id = ?', whereArgs: [collectionId]);
      await txn.delete('installed_collections',
          where: 'id = ?', whereArgs: [collectionId]);
    });

    if (doomed.isNotEmpty) await onContentChanged?.call();
  }

  /// Remove whatever the catalogue has [withdrawn]: the content of every such
  /// fragment the reader holds, whichever collection brought it, and every
  /// installed collection left with nothing in it.
  ///
  /// A collection that still holds other fragments stays installed, with the
  /// withdrawn ones struck from its record so that removing it later reckons
  /// with what it actually holds. Highlights and notes on the removed works
  /// stay in the reader's lists, as they do after [uninstall].
  ///
  /// The [traditions] they were filed under go too, once nothing is filed
  /// under them ([_purgeTraditions]).
  ///
  /// With the catalogue to hand ([manifest]) each collection is first recorded
  /// as holding what it lists now. One whose text has been withdrawn can have
  /// been given other text the reader already has, and isn't empty then.
  ///
  /// Returns whether anything was removed. Safe to call on every refresh:
  /// once nothing withdrawn is left on the device it changes nothing.
  Future<bool> removeWithdrawn(
    Set<String> withdrawn, {
    Set<String> traditions = const {},
    PackManifest? manifest,
  }) async {
    if (withdrawn.isEmpty && traditions.isEmpty) return false;
    if (manifest != null) await reconcileFragments(manifest);
    final doomed = (await installedFragments()).intersection(withdrawn);

    final byCollection = <String, Set<String>>{};
    for (final row in await db.query('collection_fragments')) {
      byCollection
          .putIfAbsent(row['collection_id'] as String, () => <String>{})
          .add(row['fragment_id'] as String);
    }
    final emptied = (await installedCollections()).where((id) {
      final fragments = byCollection[id] ?? const <String>{};
      return fragments.isNotEmpty && fragments.difference(withdrawn).isEmpty;
    }).toList();
    final recorded = byCollection.values.any(
        (fragments) => fragments.intersection(withdrawn).isNotEmpty);

    final purged = await db.transaction((txn) async {
      await _removeFragments(txn, doomed);
      for (final fragment in withdrawn) {
        await txn.delete('collection_fragments',
            where: 'fragment_id = ?', whereArgs: [fragment]);
      }
      for (final collection in emptied) {
        await txn.delete('collection_fragments',
            where: 'collection_id = ?', whereArgs: [collection]);
        await txn.delete('installed_collections',
            where: 'id = ?', whereArgs: [collection]);
      }
      return _purgeTraditions(txn, traditions);
    });

    if (doomed.isNotEmpty || purged) await onContentChanged?.call();
    return doomed.isNotEmpty || emptied.isNotEmpty || recorded || purged;
  }

  /// Delete [fragments]' content and take it out of the search index.
  ///
  /// The index is external-content with no sync triggers, so deleting the rows
  /// alone would leave it pointing at text that is gone, and searches would
  /// return matches that cannot be opened. It is put right here, inside the
  /// caller's transaction, so no commit ever holds an index that disagrees
  /// with the text.
  Future<void> _removeFragments(Transaction txn, Set<String> fragments) async {
    if (fragments.isEmpty) return;
    // First, while the text to take out of the index is still there to read.
    final unindexed = await unindex(txn, fragments);
    for (final fragment in fragments) {
      await _deleteFragment(txn, fragment);
    }
    if (!unindexed) {
      await txn
          .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
    }
  }

  /// Take [fragments]' text out of the search index, before it is deleted.
  /// Returns false, having changed nothing, when the caller has to rebuild the
  /// index instead.
  ///
  /// A rebuild reads and indexes everything the reader keeps, which for the
  /// whole library is many seconds of work, repeated for each fragment an
  /// update replaces. FTS5's 'delete' command costs only what is leaving, but
  /// it has to be given exactly the text that was indexed: anything else
  /// corrupts the index silently. That text is still in content_units. A merge
  /// writes both in one transaction from the same rows, and nothing in the app
  /// edits a unit afterwards.
  ///
  /// That is checked rather than trusted, as far as it can be cheaply. The
  /// index keeps how many words it holds of each unit, so the outgoing text is
  /// counted again the same way, and one difference means a rebuild. It would
  /// not notice a word swapped for another. FTS5's own integrity check would,
  /// but it reads the whole library too.
  @visibleForTesting
  static Future<bool> unindex(
      DatabaseExecutor db, Set<String> fragments) async {
    final ids = fragments.toList();
    final outgoing = '''
      FROM content_units WHERE source_id IN (
        SELECT source_id FROM fragment_sources
        WHERE fragment_id IN (${List.filled(ids.length, '?').join(', ')}))
    ''';

    // Counting and deleting text takes about twice as long as indexing it, so
    // past a third of the library a rebuild of the rest is the quicker way.
    final leaving = Sqflite.firstIntValue(
            await db.rawQuery('SELECT count(*) $outgoing', ids)) ??
        0;
    final indexed = Sqflite.firstIntValue(
            await db.rawQuery('SELECT count(*) FROM content_fts_docsize')) ??
        0;
    if (leaving * 3 > indexed) return false;

    // Only the counts are wanted, so it keeps no text and no positions.
    await db.execute('CREATE VIRTUAL TABLE temp.outgoing_fts USING '
        "fts5(content, title, content='', detail=none)");
    await db.execute(
        'INSERT INTO temp.outgoing_fts(rowid, content, title) '
        'SELECT id, content, title $outgoing',
        ids);
    final different = Sqflite.firstIntValue(await db.rawQuery('''
      SELECT count(*) FROM temp.outgoing_fts_docsize o
      LEFT JOIN main.content_fts_docsize i ON i.id = o.id
      WHERE i.sz IS NOT o.sz
    '''));
    await db.execute('DROP TABLE temp.outgoing_fts');
    if (different != 0) return false;

    await db.execute(
        'INSERT INTO content_fts(content_fts, rowid, content, title) '
        "SELECT 'delete', id, content, title $outgoing",
        ids);
    return true;
  }

  Future<void> _deleteFragment(Transaction txn, String fragmentId) async {
    await SpellingIndex.remove(txn,
        where:
            'u.source_id IN (SELECT source_id FROM fragment_sources WHERE fragment_id = ?)',
        arguments: [fragmentId]);
    const scope =
        '(SELECT source_id FROM fragment_sources WHERE fragment_id = ?)';

    await txn.execute('''
      DELETE FROM chunk_embeddings WHERE chunk_id IN (
        SELECT c.id FROM content_chunks c
        JOIN content_units u ON c.content_unit_id = u.id
        WHERE u.source_id IN $scope)
    ''', [fragmentId]);
    await txn.execute('''
      DELETE FROM content_chunks WHERE content_unit_id IN (
        SELECT id FROM content_units WHERE source_id IN $scope)
    ''', [fragmentId]);
    await txn.execute('''
      DELETE FROM content_tags WHERE content_unit_id IN (
        SELECT id FROM content_units WHERE source_id IN $scope)
    ''', [fragmentId]);
    await txn.execute(
        'DELETE FROM content_units WHERE source_id IN $scope', [fragmentId]);
    await txn.execute('DELETE FROM sources WHERE id IN $scope', [fragmentId]);

    await txn.delete('fragment_sources',
        where: 'fragment_id = ?', whereArgs: [fragmentId]);
    await txn.delete('installed_fragments',
        where: 'id = ?', whereArgs: [fragmentId]);
  }

  void dispose() => _client.close();
}
