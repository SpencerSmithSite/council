// Opt-in verification through the real installer, using locally built archives.
// COUNCIL_EEBO_PACKS=... COUNCIL_EEBO_BASELINE_PACKS=... flutter test test/eebo_release_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/reader/passage_segments.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/packs/pack_service.dart';
import 'package:council/src/services/search/library_scope.dart';
import 'package:council/src/services/search/quote_check.dart';
import 'package:council/src/services/search/spelling_index.dart';

class _EeboSupport extends PathProviderPlatform {
  _EeboSupport(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  final directory = Platform.environment['COUNCIL_EEBO_PACKS'];
  final baseline = Platform.environment['COUNCIL_EEBO_BASELINE_PACKS'];
  final records =
      (jsonDecode(File('tools/data/eebo_units.json').readAsStringSync())
              as List)
          .cast<Map<String, dynamic>>();

  for (final upgrade in [false, true]) {
    test('real EEBO fragments: ${upgrade ? 'upgrade' : 'fresh install'}',
        () async {
      sqfliteFfiInit();
      final root = Directory.systemTemp.createTempSync('council-eebo-');
      final provider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _EeboSupport(root.path);
      final file = File(p.join(root.path, 'corpus.db'));
      file.writeAsBytesSync(
          gzip.decode(File('assets/theology.db.gz').readAsBytesSync()));
      final db = await databaseFactoryFfi.openDatabase(file.path);
      addTearDown(() async {
        await db.close();
        PathProviderPlatform.instance = provider;
        root.deleteSync(recursive: true);
      });
      await PackService.createTables(db);
      await db.transaction((txn) => SpellingIndex.prepare(txn));

      Future<void> installAll(String path) async {
        final client = MockClient((request) async {
          final archive = File(p.join(path, request.url.pathSegments.last));
          return archive.existsSync()
              ? http.Response.bytes(archive.readAsBytesSync(), 200)
              : http.Response('', 404);
        });
        final packs = PackService(db,
            client: client,
            manifestUrl: 'https://release.invalid/manifest.json');
        try {
          final manifest = await packs.fetchManifest();
          for (final collection in manifest.collections) {
            await packs.install(collection, manifest,
                idSpace: DatabaseService.idSpace);
          }
          expect(await packs.installedFragmentChecksums(),
              {for (final f in manifest.fragments) f.id: f.sha256});
        } finally {
          packs.dispose();
        }
      }

      if (upgrade) await installAll(baseline!);
      final snapshot = p.join(root.path, 'before.db');
      await db.execute('VACUUM INTO ?', [snapshot]);
      await installAll(directory!);
      await db.execute('ATTACH DATABASE ? AS before_install', [snapshot]);
      for (final table in ['sources', 'content_units', 'content_chunks']) {
        final difference = await db.rawQuery('SELECT count(*) AS n FROM '
            '(SELECT * FROM before_install.$table EXCEPT SELECT * FROM main.$table)');
        expect(difference.single['n'], 0, reason: '$table must stay unchanged');
      }

      var unitsRead = 0;
      var paragraphMarks = 0;
      var dotGaps = 0;
      var uncertainGaps = 0;
      var foreignGaps = 0;
      final dots = RegExp('·+');
      for (final record in records) {
        final sources = await db.rawQuery(
            'SELECT * FROM sources WHERE title = ?', [record['title']]);
        expect(sources, hasLength(1));
        final sourceId = sources.single['id'] as int;
        expect(sources.single['source_url'], record['url']);
        final units = await db.rawQuery(
            'SELECT * FROM content_units WHERE source_id = ? ORDER BY sequence',
            [sourceId]);
        final wanted = (record['units'] as List).cast<Map>();
        expect(units, hasLength(wanted.length));
        for (var i = 0; i < wanted.length; i++) {
          expect(units[i]['title'], wanted[i]['title']);
          expect(units[i]['content'], wanted[i]['content']);
          expect(units[i]['id'] as int, greaterThan(188463));
          final text = units[i]['content'] as String;
          final segments = segmentPassage(text).segments;
          expect(segments, isNotEmpty);
          var end = 0;
          for (final segment in segments) {
            expect(segment.start, greaterThanOrEqualTo(end));
            expect(text.substring(end, segment.start).trim(), isEmpty,
                reason: '${record['title']} / ${units[i]['title']}');
            expect(segment.end, lessThanOrEqualTo(text.length));
            end = segment.end;
          }
          expect(text.substring(end).trim(), isEmpty);
          unitsRead++;
          paragraphMarks += '¶'.allMatches(text).length;
          uncertainGaps += '[…]'.allMatches(text).length;
          dotGaps += dots.allMatches(text).length;
          foreignGaps += '〈in non-Latin alphabet〉'.allMatches(text).length;
        }
      }
      expect(unitsRead, 759);
      expect(paragraphMarks, 386);
      expect([dotGaps, uncertainGaps, foreignGaps], [374, 125, 10]);
      final coverage = await db.rawQuery('''
        SELECT count(*) AS chunks, count(DISTINCT c.content_unit_id) AS units,
          sum(CASE WHEN e.chunk_id IS NULL OR length(e.vector)!=384 THEN 1 ELSE 0 END) AS missing
        FROM content_chunks c JOIN content_units u ON u.id=c.content_unit_id
        LEFT JOIN chunk_embeddings e ON e.chunk_id=c.id WHERE u.id>188463
      ''');
      expect(coverage.single, {'chunks': 2803, 'units': 759, 'missing': 0});
      final service = DatabaseService()..useForTesting(db);
      final magnify = await service.search('magnify', limit: 40);
      expect(magnify.map((row) => row['id']), contains(188479));
      final cases =
          (jsonDecode(File('shared/search/cases.json').readAsStringSync())
                  as List)
              .cast<Map>();
      for (final item in cases) {
        final source = (await db.rawQuery(
                'SELECT id FROM sources WHERE title = ?', [item['source']]))
            .single;
        final scope = LibraryScope(
            kind: LibraryScopeKind.work,
            name: item['source'] as String,
            sourceIds: [source['id'] as int]);
        final found =
            await service.search(item['modernPhrase'] as String, within: scope);
        expect(found, isNotEmpty);
        expect(
            found.any((r) =>
                (r['content'] as String).contains(item['phrase'] as String)),
            isTrue);
        final ask = await service.searchForRAG('Explain ${item['modern']}',
            within: scope);
        expect(ask, isNotEmpty);
        expect(ask.every((r) => r['source_id'] == source['id']), isTrue);
        expect(
            QuoteCheck.match(item['phrase'] as String, item['text'] as String)
                .kind,
            QuoteMatchKind.exact);
        expect(
            QuoteCheck.match(
                    item['modernPhrase'] as String, item['text'] as String)
                .kind,
            QuoteMatchKind.near);
      }
      await db.execute(
          "INSERT INTO content_fts(content_fts, rank) VALUES('integrity-check', 1)");
      await db.execute(
          "INSERT INTO spelling_fts(spelling_fts) VALUES('integrity-check')");
    },
        timeout: const Timeout(Duration(minutes: 20)),
        skip: directory == null || (upgrade && baseline == null)
            ? 'Set COUNCIL_EEBO_PACKS and COUNCIL_EEBO_BASELINE_PACKS'
            : false);
  }
}
