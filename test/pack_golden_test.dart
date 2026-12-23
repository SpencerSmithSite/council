import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/packs/pack_catalogue.dart';
import 'package:council/src/services/packs/pack_manifest.dart';
import 'package:council/src/services/packs/pack_provider.dart';
import 'package:council/src/services/packs/pack_service.dart';

/// The pack golden fixtures in `shared/golden/packs/`, replayed through the
/// real PackService.
///
/// The native Apple app reimplements pack download, verification and merge,
/// and has to end up with exactly the database this app ends up with. The
/// fixtures are the contract: a tiny bundled core, packs cut from it by
/// tools/build_packs.py, and the expected tables after every step of every
/// scenario in `scenarios.json`. This test is what keeps them true of the
/// Flutter app — if it fails after a change to pack_service.dart, either the
/// change is a regression or the fixtures need regenerating deliberately with
/// `python3 tools/build_pack_goldens.py` (and the Swift side updating to
/// match). See the README there for what each file is.
///
/// Fragments are served by a MockClient reading the scenario's directory, so
/// download, checksum, gunzip, ATTACH and merge all run for real against the
/// fixture bytes; only the socket is replaced.
class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
}

final _golden = p.join('shared', 'golden', 'packs');

dynamic _readJson(String relative) =>
    jsonDecode(File(p.join(_golden, relative)).readAsStringSync());

/// A scenario directory served as if it were the published release. Records
/// which fragment files were requested, in order.
class _Release {
  _Release(this.dir);
  final String dir;
  final requests = <String>[];

  String get manifestUrl => 'https://golden.invalid/$dir/manifest.json';

  late final http.Client client = MockClient.streaming((request, _) async {
    final name = request.url.pathSegments.last;
    if (name != 'manifest.json') requests.add(name);
    final file = File(p.join(_golden, dir, name));
    if (!file.existsSync()) {
      return http.StreamedResponse(const Stream.empty(), 404);
    }
    final bytes = file.readAsBytesSync();
    const chunk = 1024;
    return http.StreamedResponse(
      Stream.fromIterable([
        for (var i = 0; i < bytes.length; i += chunk)
          bytes.sublist(i, (i + chunk).clamp(0, bytes.length)),
      ]),
      200,
      contentLength: bytes.length,
    );
  });
}

String _hex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Object? _jsonable(Object? value) =>
    value is Uint8List ? {'blob': _hex(value)} : value;

/// The same view of the database that tools/build_pack_goldens.py records:
/// every table the expected states name, ordered by all columns left to right,
/// `installed_at` left out; and the FTS index read from the index itself
/// (fts5vocab), so a missing or stale entry is a difference.
Future<Map<String, dynamic>> _dump(Database db, Iterable<String> tables) async {
  final out = <String, dynamic>{};
  for (final table in tables) {
    final columns = [
      for (final c in await db.rawQuery('PRAGMA table_info($table)'))
        if (c['name'] != 'installed_at') c['name'] as String,
    ];
    final order = [for (var i = 1; i <= columns.length; i++) '$i'].join(', ');
    final rows = await db
        .rawQuery('SELECT ${columns.join(', ')} FROM $table ORDER BY $order');
    out[table] = {
      'columns': columns,
      'rows': [
        for (final row in rows) [for (final c in columns) _jsonable(row[c])],
      ],
    };
  }

  await db.execute('CREATE VIRTUAL TABLE temp.golden_vocab '
      'USING fts5vocab(main, content_fts, instance)');
  final tokens = <String, Map<String, List<String>>>{};
  for (final row in await db.rawQuery('SELECT doc, col, term FROM '
      'temp.golden_vocab ORDER BY doc, col, offset')) {
    tokens
        .putIfAbsent('${row['doc']}', () => {})
        .putIfAbsent(row['col'] as String, () => [])
        .add(row['term'] as String);
  }
  await db.execute('DROP TABLE temp.golden_vocab');

  return {
    'tables': out,
    'fts': {
      for (final doc in tokens.entries)
        doc.key: {
          for (final col in doc.value.entries) col.key: col.value.join(' '),
        },
    },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final plan = _readJson('scenarios.json') as Map<String, dynamic>;
  final appIdSpace = plan['appIdSpace'] as int;
  final baseState = _readJson(plan['baseState'] as String) as Map;
  final tables = (baseState['tables'] as Map).keys.cast<String>().toList();

  late Directory support;
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    support = await Directory.systemTemp.createTemp('council-pack-golden');
    PathProviderPlatform.instance = _FakePathProvider(support.path);
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    // The bundled core, then the bookkeeping DatabaseService.initialize adds.
    await db.execute(
        File(p.join(_golden, plan['baseSql'] as String)).readAsStringSync());
    await PackService.createTables(db);
  });

  tearDown(() async {
    await db.close();
    if (await support.exists()) await support.delete(recursive: true);
  });

  Future<void> expectState(String file, String where) async {
    final expected = _readJson(file) as Map<String, dynamic>;
    final actual = await _dump(db, tables);
    for (final table in tables) {
      expect(actual['tables'][table], expected['tables'][table],
          reason: '$where: table $table differs from $file');
    }
    expect(actual['fts'], expected['fts'],
        reason: '$where: the FTS index differs from $file');
    // And the index agrees with content_units — throws if it does not.
    await db.execute(
        "INSERT INTO content_fts(content_fts) VALUES('integrity-check')");
  }

  group('the fixtures', () {
    test('describe this build of the app', () {
      // A fixture for another id space or embedding model would be testing a
      // gate this app does not have. Regenerate after changing either.
      expect(appIdSpace, DatabaseService.idSpace);
      expect(plan['appEmbeddingModel'], DatabaseService.embeddingModel);
      final published = _readJson('manifest.json') as Map<String, dynamic>;
      expect(published['idSpace'], DatabaseService.idSpace);
      expect(published['embeddingModel'], DatabaseService.embeddingModel);
    });

    test('carry checksums that match their files, but for the one corrupted '
        'on purpose', () {
      final mismatched = <String>[];
      for (final scenario in plan['scenarios'] as List) {
        final dir = scenario['dir'] as String;
        final manifest = _readJson(p.join(dir, 'manifest.json')) as Map;
        for (final fragment in manifest['fragments'] as List) {
          final file = File(p.join(_golden, dir, fragment['file'] as String));
          final bytes = file.readAsBytesSync();
          if (sha256.convert(bytes).toString() != fragment['sha256'] ||
              bytes.length != fragment['bytes']) {
            mismatched.add(p.posix.join(dir, fragment['file'] as String));
          }
        }
      }
      expect(mismatched, ['negative/checksum-mismatch/f-beta.db.gz']);
    });

    test('the bundled core loads to the base state', () async {
      await expectState(plan['baseState'] as String, 'base');
    });
  });

  for (final scenario in (plan['scenarios'] as List).cast<Map>()) {
    final name = scenario['name'] as String;
    test('scenario $name', () async {
      // A step may be served from a release other than its scenario's: a
      // fragment republished between two installs.
      final services = <PackService>[];
      Future<(_Release, PackService, PackManifest)> serve(String dir) async {
        final release = _Release(dir);
        final service = PackService(
          db,
          client: release.client,
          manifestUrl: release.manifestUrl,
        );
        services.add(service);
        return (release, service, await service.fetchManifest());
      }

      final scenarioRelease = await serve(scenario['dir'] as String);

      var number = 0;
      for (final step in (scenario['steps'] as List).cast<Map>()) {
        number++;
        final where = '$name step $number (${step['op']} '
            '${step['collection'] ?? step['fragment']})';
        final (release, service, manifest) = step['dir'] == null
            ? scenarioRelease
            : await serve(step['dir'] as String);
        release.requests.clear();

        Object? error;
        try {
          switch (step['op']) {
            case 'install':
              await service.install(
                manifest.collections
                    .firstWhere((c) => c.id == step['collection']),
                manifest,
                idSpace: step['appIdSpace'] as int? ?? appIdSpace,
              );
            case 'uninstall':
              await service.uninstall(step['collection'] as String);
            case 'markStale':
              await db.update('installed_fragments', {'sha256': 'stale'},
                  where: 'id = ?', whereArgs: [step['fragment']]);
            default:
              fail('$where: unknown op');
          }
        } catch (e) {
          error = e;
        }

        final throws = step['throws'] as Map?;
        if (throws == null) {
          expect(error, isNull, reason: '$where: should succeed');
        } else if (throws['type'] == 'PackException') {
          expect(error, isA<PackException>(), reason: where);
          expect(error.toString(), throws['message'], reason: where);
        } else {
          expect(throws['type'], 'DatabaseException');
          expect(error, isA<DatabaseException>(), reason: where);
          expect(error.toString(), contains(throws['messageContains']),
              reason: where);
        }

        if (step.containsKey('downloads')) {
          expect(release.requests, step['downloads'],
              reason: '$where: fragments fetched');
        }
        if (step.containsKey('state')) {
          await expectState(step['state'] as String, where);
        }

        // Success or failure, nothing is left behind: no attached pack, no
        // archive or expanded database in the workspace.
        final attached = await db.rawQuery('PRAGMA database_list');
        expect(attached.map((r) => r['name']), isNot(contains('pack')),
            reason: '$where: pack left attached');
        final workspace = Directory(p.join(support.path, 'packs'));
        if (workspace.existsSync()) {
          expect(workspace.listSync(), isEmpty,
              reason: '$where: temporary files left in the workspace');
        }
      }
      for (final service in services) {
        service.dispose();
      }
    });
  }

  // Not a fixture scenario, so no fixture needs regenerating; PackGoldenTests
  // runs the same steps in Swift. The end state is still pinned against the
  // fixtures, because with f-beta gone the content must be golden-alpha's.
  test('a withdrawn fragment leaves the device, and so does a collection '
      'left empty', () async {
    final release = _Release('.');
    var changed = 0;
    final service = PackService(
      db,
      client: release.client,
      manifestUrl: release.manifestUrl,
      onContentChanged: () async => changed++,
    );
    final manifest = await service.fetchManifest();
    Collection named(String id) =>
        manifest.collections.firstWhere((c) => c.id == id);
    await service.install(named('golden-all'), manifest, idSpace: appIdSpace);
    await service.install(named('golden-beta'), manifest, idSpace: appIdSpace);
    changed = 0;

    expect(await service.removeWithdrawn({'f-beta'}), isTrue);
    expect(changed, 1, reason: 'semantic search hears that text left');

    // golden-beta held nothing else, so it goes; golden-all keeps f-alpha.
    expect(await service.installedCollections(), {'golden-all'});
    expect(await db.query('collection_fragments'),
        [{'collection_id': 'golden-all', 'fragment_id': 'f-alpha'}]);

    // The content is golden-alpha's alone. Reference rows f-beta brought stay,
    // as they do after an uninstall, so only content tables are compared.
    final expected = _readJson('expected/1-alpha.json') as Map<String, dynamic>;
    final actual = await _dump(db, tables);
    for (final table in const [
      'sources', 'content_units', 'content_tags', 'content_chunks',
      'chunk_embeddings', 'installed_fragments', 'fragment_sources',
    ]) {
      expect(actual['tables'][table], expected['tables'][table],
          reason: 'table $table');
    }
    expect(actual['fts'], expected['fts']);
    await db.execute(
        "INSERT INTO content_fts(content_fts) VALUES('integrity-check')");

    // Every later refresh passes the same list; nothing is left to remove.
    expect(await service.removeWithdrawn({'f-beta'}), isFalse);
    expect(await service.removeWithdrawn(const {}), isFalse);
    expect(changed, 1);
    service.dispose();
  });

  // Not a fixture scenario either: the reader pressing Download on a second
  // collection while the first is still downloading. The two share f-alpha,
  // which must be fetched and merged once, and the library must end exactly
  // as installing them one after the other leaves it.
  test('two collections downloading at once share what they both need',
      () async {
    final release = _Release('.');
    final service = PackService(
      db,
      client: release.client,
      manifestUrl: release.manifestUrl,
    );
    final manifest = await service.fetchManifest();
    Collection named(String id) =>
        manifest.collections.firstWhere((c) => c.id == id);

    await Future.wait([
      service.install(named('golden-alpha'), manifest, idSpace: appIdSpace),
      service.install(named('golden-all'), manifest, idSpace: appIdSpace),
    ]);

    expect(release.requests..sort(), ['f-alpha.db.gz', 'f-beta.db.gz'],
        reason: 'each fragment fetched once');
    await expectState('expected/2-all.json', 'both at once');
    final attached = await db.rawQuery('PRAGMA database_list');
    expect(attached.map((r) => r['name']), isNot(contains('pack')));
    final workspace = Directory(p.join(support.path, 'packs'));
    if (workspace.existsSync()) expect(workspace.listSync(), isEmpty);
    service.dispose();
  });

  // The catalogue lists f-beta in golden-alpha from now on. A reader with both
  // collections already has it, so there is nothing to update.
  test('text a collection gains without a download is kept with it', () async {
    final release = _Release('.');
    final service = PackService(db,
        client: release.client, manifestUrl: release.manifestUrl);
    final manifest = await service.fetchManifest();
    Collection named(PackManifest m, String id) =>
        m.collections.firstWhere((c) => c.id == id);
    await service.install(named(manifest, 'golden-alpha'), manifest,
        idSpace: appIdSpace);
    await service.install(named(manifest, 'golden-beta'), manifest,
        idSpace: appIdSpace);

    final published = _readJson('manifest.json') as Map<String, dynamic>;
    ((published['collections'] as List).first as Map)['fragments'] = [
      'f-alpha',
      'f-beta',
    ];
    final wider = PackService(db,
        client: MockClient((_) async =>
            http.Response(jsonEncode(published), 200)));
    addTearDown(wider.dispose);
    final packs = PackProvider(wider, const PackCatalogue({}, {}));
    await packs.refresh();
    expect(packs.error, isNull);
    expect(packs.collectionsToUpdate, isEmpty);

    await service.uninstall('golden-beta');
    expect(await service.installedFragments(), {'f-alpha', 'f-beta'});
    service.dispose();
  });

  // The other way about: golden-all stops listing f-beta.
  test('text a collection no longer lists goes with the last one that has it',
      () async {
    final release = _Release('.');
    final service = PackService(db,
        client: release.client, manifestUrl: release.manifestUrl);
    final manifest = await service.fetchManifest();
    final published = _readJson('manifest.json') as Map<String, dynamic>;
    ((published['collections'] as List).last as Map)['fragments'] = ['f-alpha'];
    final narrower = PackManifest.parse(jsonEncode(published));
    Collection named(PackManifest m, String id) =>
        m.collections.firstWhere((c) => c.id == id);

    // Nothing else holds it, so removing another collection leaves it.
    await service.install(named(manifest, 'golden-all'), manifest,
        idSpace: appIdSpace);
    await service.install(named(narrower, 'golden-all'), narrower,
        idSpace: appIdSpace);
    await service.install(named(narrower, 'golden-alpha'), narrower,
        idSpace: appIdSpace);
    await service.uninstall('golden-alpha');
    expect(await service.installedFragments(), {'f-alpha', 'f-beta'});

    // golden-beta does now, so it goes with golden-beta.
    await service.install(named(narrower, 'golden-beta'), narrower,
        idSpace: appIdSpace);
    await service.install(named(narrower, 'golden-all'), narrower,
        idSpace: appIdSpace);
    await service.uninstall('golden-beta');
    expect(await service.installedFragments(), {'f-alpha'});
    service.dispose();
  });

  /// The published catalogue with each of [fragments] listed in its place.
  PackManifest listing(Map<String, List<String>> fragments,
      {List<String> withdrawn = const []}) {
    final published = _readJson('manifest.json') as Map<String, dynamic>;
    published['withdrawn'] = withdrawn;
    for (final collection in published['collections'] as List) {
      final other = fragments[(collection as Map)['id']];
      if (other != null) collection['fragments'] = other;
    }
    return PackManifest.parse(jsonEncode(published));
  }

  /// A provider whose catalogue is whatever [catalogue] is at each refresh.
  (PackProvider, PackService) browsing(PackManifest Function() catalogue) {
    final release = _Release('.');
    final service = _Listed(db,
        client: release.client,
        manifestUrl: release.manifestUrl,
        catalogue: catalogue);
    addTearDown(service.dispose);
    return (PackProvider(service, const PackCatalogue({}, {})), service);
  }

  test('a refresh lets go of text that moved to another collection', () async {
    var catalogue = listing({});
    final (packs, service) = browsing(() => catalogue);
    await packs.refresh();
    Collection named(String id) =>
        packs.manifest!.collections.firstWhere((c) => c.id == id);
    await packs.install(named('golden-all'));
    await packs.install(named('golden-beta'));

    // Nothing to download, so no update is offered.
    catalogue = listing({
      'golden-all': ['f-alpha']
    });
    await packs.refresh();
    expect(packs.collectionsToUpdate, isEmpty);
    await packs.uninstall(named('golden-beta'));
    expect(packs.error, isNull);
    expect(await service.installedFragments(), {'f-alpha'});
  });

  test('a collection given other text as its own is withdrawn keeps that',
      () async {
    var catalogue = listing({});
    final (packs, service) = browsing(() => catalogue);
    await packs.refresh();
    Collection named(String id) =>
        packs.manifest!.collections.firstWhere((c) => c.id == id);
    await packs.install(named('golden-alpha'));
    await packs.install(named('golden-beta'));
    catalogue = listing({
      'golden-all': ['f-alpha'],
      'golden-beta': ['f-alpha'],
    }, withdrawn: [
      'f-beta'
    ]);
    await packs.refresh();
    expect(packs.error, isNull);
    expect(await service.installedCollections(),
        {'golden-alpha', 'golden-beta'});
    await packs.uninstall(named('golden-alpha'));
    expect(await service.installedFragments(), {'f-alpha'});
  });

  test('a refresh keeps text no collection lists with all that had it',
      () async {
    var catalogue = listing({});
    final (packs, service) = browsing(() => catalogue);
    await packs.refresh();
    Collection named(String id) =>
        packs.manifest!.collections.firstWhere((c) => c.id == id);
    await packs.install(named('golden-all'));
    await packs.install(named('golden-beta'));
    catalogue = listing({
      'golden-all': ['f-alpha'],
      'golden-beta': ['f-alpha'],
    });
    for (final leaving in ['golden-all', 'golden-beta']) {
      await packs.refresh();
      expect(await service.installedFragments(), {'f-alpha', 'f-beta'});
      await packs.uninstall(named(leaving));
    }
    expect(await service.installedFragments(), isEmpty);
  });

  test('text that arrives with one collection is kept for another that lists it',
      () async {
    var catalogue = listing({});
    final (packs, service) = browsing(() => catalogue);
    await packs.refresh();
    Collection named(String id) =>
        packs.manifest!.collections.firstWhere((c) => c.id == id);
    await packs.install(named('golden-alpha'));
    catalogue = listing({
      'golden-alpha': ['f-alpha', 'f-beta']
    });
    await packs.refresh();
    await packs.install(named('golden-beta'));
    expect(packs.collectionsToUpdate, isEmpty);
    await packs.uninstall(named('golden-beta'));
    expect(await service.installedFragments(), {'f-alpha', 'f-beta'});
  });

  test('a catalogue fetched during a download is applied when it ends',
      () async {
    var catalogue = listing({});
    final (packs, service) = browsing(() => catalogue);
    await packs.refresh();
    Collection named(String id) =>
        packs.manifest!.collections.firstWhere((c) => c.id == id);
    await packs.install(named('golden-alpha'));

    final download = packs.install(named('golden-beta'));
    catalogue = listing({
      'golden-alpha': ['f-alpha', 'f-beta']
    });
    await packs.refresh();
    expect(await download, isNull);
    // By the service alone, so nothing at the removal puts it right.
    await pumpEventQueue();
    for (var i = 0; i < 100 && packs.busy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await service.uninstall('golden-beta');
    expect(await service.installedFragments(), {'f-alpha', 'f-beta'});
  });

  test('a refresh whose record could not be kept is made up for at a removal',
      () async {
    var catalogue = listing({});
    final (packs, service) = browsing(() => catalogue);
    await packs.refresh();
    Collection named(String id) =>
        packs.manifest!.collections.firstWhere((c) => c.id == id);
    await packs.install(named('golden-alpha'));
    await packs.install(named('golden-beta'));
    catalogue = listing({
      'golden-alpha': ['f-alpha', 'f-beta']
    });
    await db.execute('''
      CREATE TRIGGER refuse BEFORE INSERT ON collection_fragments
      BEGIN SELECT RAISE(ABORT, 'refused'); END
    ''');
    await packs.refresh();
    await db.execute('DROP TRIGGER refuse');
    await packs.uninstall(named('golden-beta'));
    expect(await service.installedFragments(), {'f-alpha', 'f-beta'});
  });

  test('a collection is recorded with all of its fragments or not at all',
      () async {
    final release = _Release('.');
    final service = PackService(db,
        client: release.client, manifestUrl: release.manifestUrl);
    final manifest = await service.fetchManifest();
    final all = manifest.collections.firstWhere((c) => c.id == 'golden-all');
    await db.execute('''
      CREATE TRIGGER refuse_beta BEFORE INSERT ON collection_fragments
      WHEN NEW.fragment_id = 'f-beta'
      BEGIN SELECT RAISE(ABORT, 'refused'); END
    ''');
    await expectLater(service.install(all, manifest, idSpace: appIdSpace),
        throwsA(isA<DatabaseException>()));
    expect(await service.installedCollections(), isEmpty);
    expect(await db.query('collection_fragments'), isEmpty);

    // Trying again completes it without fetching anything twice.
    await db.execute('DROP TRIGGER refuse_beta');
    release.requests.clear();
    await service.install(all, manifest, idSpace: appIdSpace);
    expect(release.requests, isEmpty);
    expect(await db.query('collection_fragments'), hasLength(2));
    service.dispose();
  });

  test('a download that runs past its size is stopped', () async {
    var sent = 0;
    final endless = PackService(db,
        manifestUrl: 'https://golden.invalid/manifest.json',
        client: MockClient.streaming((_, __) async => http.StreamedResponse(
            Stream.periodic(Duration.zero, (_) => List.filled(1024, 0))
                .take(4096)
                .map((piece) {
              sent += piece.length;
              return piece;
            }),
            200)));
    addTearDown(endless.dispose);
    final manifest = PackManifest.parse(
        File(p.join(_golden, 'manifest.json')).readAsStringSync());
    final alpha = manifest.collections.first;
    await expectLater(endless.install(alpha, manifest, idSpace: appIdSpace),
        throwsA(isA<PackException>()));
    expect(sent, lessThan(64 * 1024));
    expect(await endless.installedFragments(), isEmpty);
  });

  test('a download is given longer the larger it is, but not for ever', () {
    expect(PackService.deadlineFor(0), PackService.downloadTimeout);
    expect(PackService.deadlineFor(100 << 20), greaterThan(
        const Duration(hours: 7)));
    expect(PackService.deadlineFor(100 << 20),
        lessThan(const Duration(hours: 8)));
  });

  test('a collection naming a fragment the catalogue lacks is refused',
      () async {
    final release = _Release('.');
    final service = PackService(db,
        client: release.client, manifestUrl: release.manifestUrl);
    final published = _readJson('manifest.json') as Map<String, dynamic>;
    ((published['collections'] as List).first as Map)['fragments'] = [
      'f-alpha',
      'f-gone',
    ];
    final manifest = PackManifest.parse(jsonEncode(published));
    await expectLater(
        service.install(manifest.collections.first, manifest,
            idSpace: appIdSpace),
        throwsA(isA<PackException>()));
    expect(release.requests, isEmpty, reason: 'nothing is downloaded first');
    expect(await service.installedCollections(), isEmpty);
    service.dispose();
  });

  // The second fragment fails its checksum, so the first is merged with no
  // collection recorded (expected/4-alpha-without-collection.json).
  test('a download that fails partway is searched, and cleared up later',
      () async {
    var changed = 0;
    Future<(PackService, PackManifest)> serve(String dir) async {
      final release = _Release(dir);
      final service = PackService(
        db,
        client: release.client,
        manifestUrl: release.manifestUrl,
        onContentChanged: () async => changed++,
      );
      return (service, await service.fetchManifest());
    }

    Collection named(PackManifest manifest, String id) =>
        manifest.collections.firstWhere((c) => c.id == id);

    final (broken, brokenList) = await serve('negative/checksum-mismatch');
    await expectLater(
        broken.install(named(brokenList, 'golden-all'), brokenList,
            idSpace: appIdSpace),
        throwsA(isA<PackException>()));
    expect(changed, 1, reason: 'semantic search hears about what did arrive');
    broken.dispose();

    // Never tried again. It goes with the next collection removed, since no
    // other collection has a claim on it.
    final (service, manifest) = await serve('.');
    await service.install(named(manifest, 'golden-beta'), manifest,
        idSpace: appIdSpace);
    expect(await service.installedFragments(), {'f-alpha', 'f-beta'});
    await service.uninstall('golden-beta');
    expect(await service.installedFragments(), isEmpty);
    service.dispose();
  });

  test('a catalogue that names a file outside the download folder is refused',
      () async {
    final release = _Release('.');
    final service = PackService(db,
        client: release.client, manifestUrl: release.manifestUrl);
    final published = _readJson('manifest.json') as Map<String, dynamic>;
    for (final field in ['id', 'file']) {
      for (final name in ['../elsewhere', '/tmp/x', r'..\x', '..', '']) {
        final edited = json.decode(json.encode(published)) as Map;
        final fragment = (edited['fragments'] as List).first as Map;
        final old = fragment[field];
        fragment[field] = name;
        if (field == 'id') {
          for (final c in edited['collections'] as List) {
            final ids = (c as Map)['fragments'] as List;
            c['fragments'] = [for (final id in ids) id == old ? name : id];
          }
        }
        final manifest = PackManifest.parse(json.encode(edited));
        await expectLater(
            service.install(
                manifest.collections
                    .firstWhere((c) => c.id == 'golden-alpha'),
                manifest,
                idSpace: appIdSpace),
            throwsA(isA<PackException>()),
            reason: '$field "$name"');
      }
    }
    expect(release.requests, isEmpty, reason: 'refused before downloading');
    service.dispose();
  });

  test('Browse starts a second download while the first is still going',
      () async {
    final release = _Release('.');
    final service = PackService(
      db,
      client: release.client,
      manifestUrl: release.manifestUrl,
    );
    final packs = PackProvider(service, const PackCatalogue({}, {}));
    await packs.refresh();
    Collection named(String id) =>
        packs.manifest!.collections.firstWhere((c) => c.id == id);

    final first = packs.install(named('golden-alpha'));
    final second = packs.install(named('golden-beta'));
    expect(packs.downloading.toSet(), {'golden-alpha', 'golden-beta'});
    expect(packs.isBusy('golden-alpha') && packs.isBusy('golden-beta'), isTrue);
    // Asking again for one under way waits for it rather than starting over.
    expect(identical(packs.install(named('golden-alpha')), first), isTrue);

    expect(await Future.wait([first, second]), [null, null]);
    expect(packs.busy, isFalse);
    expect(packs.installed, {'golden-alpha', 'golden-beta'});
    service.dispose();
  });

  // A withdrawn tradition's name rides in every fragment's vocabulary, so it
  // is deleted outright, but only once nothing on the device is filed under
  // it. Lutheran holds f-beta's catechism; Eastern Orthodox holds nothing.
  test('a withdrawn tradition goes once nothing is filed under it, and stays '
      'gone when a fragment brings it back', () async {
    final release = _Release('.');
    var changed = 0;
    final service = PackService(
      db,
      client: release.client,
      manifestUrl: release.manifestUrl,
      onContentChanged: () async => changed++,
    );
    final manifest = await service.fetchManifest();
    Collection named(String id) =>
        manifest.collections.firstWhere((c) => c.id == id);
    Future<List<String>> slugs() async => [
          for (final row in await db.query('traditions', orderBy: 'id'))
            row['slug'] as String,
        ];
    await service.install(named('golden-all'), manifest, idSpace: appIdSpace);
    await service.install(named('golden-beta'), manifest, idSpace: appIdSpace);
    changed = 0;

    expect(await service.removeWithdrawn(const {}, traditions: {'lutheran'}),
        isFalse,
        reason: 'f-beta still files a work under Lutheran');
    expect(await slugs(),
        ['universal', 'reformed', 'lutheran', 'eastern-orthodox']);

    expect(
        await service.removeWithdrawn({'f-beta'},
            traditions: {'lutheran', 'universal'}),
        isTrue);
    expect(await slugs(), ['universal', 'reformed', 'eastern-orthodox'],
        reason: 'Universal still holds the core creed and Alpha');
    expect((await db.query('authors')).length, 1);
    expect(changed, 1);

    // A catalogue naming Eastern Orthodox: installing f-beta again brings
    // the whole vocabulary back, and the install takes that name out again.
    final later = PackManifest(
      corpusVersion: manifest.corpusVersion,
      idSpace: manifest.idSpace,
      embeddingModel: manifest.embeddingModel,
      fragments: manifest.fragments,
      collections: manifest.collections,
      withdrawnTraditions: {'eastern-orthodox'},
    );
    await service.install(named('golden-beta'), later, idSpace: appIdSpace);
    expect(await slugs(), ['universal', 'reformed', 'lutheran']);
    expect(changed, 2);

    expect(
        await service.removeWithdrawn(const {},
            traditions: {'eastern-orthodox'}),
        isFalse,
        reason: 'nothing is left to remove');
    service.dispose();
  });
}

/// The real service, with a catalogue the test chooses.
class _Listed extends PackService {
  final PackManifest Function() catalogue;

  _Listed(super.db,
      {super.client, super.manifestUrl, required this.catalogue});

  @override
  Future<PackManifest> fetchManifest() async => catalogue();
}
