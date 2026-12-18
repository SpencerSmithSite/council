// Opt-in check of built release files through the app's actual pack installer.
// COUNCIL_WESLEY_PACKS=/absolute/path/to/packs flutter test test/wesley_notes_release_test.dart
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

class _SupportDirectory extends PathProviderPlatform {
  _SupportDirectory(this.path);
  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  final packsDirectory = Platform.environment['COUNCIL_WESLEY_PACKS'];
  final baselineDirectory =
      Platform.environment['COUNCIL_WESLEY_BASELINE_PACKS'];

  test(
    'built Methodist pack installs every Wesley note without losing text',
    () async {
      sqfliteFfiInit();
      final root = Directory.systemTemp.createTempSync('council-wesley-');
      final originalProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _SupportDirectory(root.path);
      final core = File(p.join(root.path, 'core.db'));
      core.writeAsBytesSync(
        gzip.decode(File('assets/theology.db.gz').readAsBytesSync()),
      );
      final db = await databaseFactoryFfi.openDatabase(core.path);
      addTearDown(() async {
        await db.close();
        PathProviderPlatform.instance = originalProvider;
        root.deleteSync(recursive: true);
      });
      await PackService.createTables(db);

      Future<void> install(String directory) async {
        final client = MockClient((request) async {
          final file = File(p.join(directory, request.url.pathSegments.last));
          return file.existsSync()
              ? http.Response.bytes(file.readAsBytesSync(), 200)
              : http.Response('', 404);
        });
        final service = PackService(
          db,
          client: client,
          manifestUrl: 'https://release.invalid/manifest.json',
        );
        try {
          final manifest = await service.fetchManifest();
          final collection = manifest.collections.singleWhere(
            (c) => c.id == 'tradition-methodist',
          );
          await service.install(
            collection,
            manifest,
            idSpace: DatabaseService.idSpace,
          );
        } finally {
          service.dispose();
        }
      }

      if (baselineDirectory != null) await install(baselineDirectory);
      final oldUnits = await db.rawQuery(
        'SELECT * FROM content_units ORDER BY id',
      );
      await install(packsDirectory!);
      final records = jsonDecode(
        File('tools/data/wesley_notes_units.json').readAsStringSync(),
      ) as List;
      final expected = (records.single as Map)['units'] as List;
      final sources = await db.rawQuery(
        'SELECT id, author, source_url FROM sources WHERE title = ?',
        ['Explanatory Notes upon the New Testament'],
      );
      expect(sources, hasLength(1));
      expect(sources.single['author'], 'John Wesley');
      expect(
        sources.single['source_url'],
        'https://ccel.org/ccel/wesley/notes',
      );
      final sourceId = sources.single['id'];
      final units = await db.rawQuery(
        'SELECT * FROM content_units WHERE source_id = ? ORDER BY sequence',
        [sourceId],
      );
      expect(units, hasLength(349));
      for (var i = 0; i < units.length; i++) {
        final text = units[i]['content'] as String;
        expect(units[i]['title'], (expected[i] as Map)['title']);
        expect(text, (expected[i] as Map)['content']);
        final segments = segmentPassage(text).segments;
        expect(segments, isNotEmpty);
        var end = 0;
        for (final segment in segments) {
          expect(segment.start, greaterThanOrEqualTo(end));
          expect(
            text.substring(end, segment.start).trim(),
            isEmpty,
            reason: '${units[i]['title']}: reader must retain every word',
          );
          expect(segment.end, lessThanOrEqualTo(text.length));
          end = segment.end;
        }
        expect(text.substring(end).trim(), isEmpty);
      }
      for (final old in oldUnits) {
        expect(
          await db.rawQuery('SELECT * FROM content_units WHERE id = ?', [
            old['id'],
          ]),
          [old],
        );
      }
      final missing = await db.rawQuery(
        '''
      SELECT count(*) AS n FROM content_chunks c
      JOIN content_units u ON u.id = c.content_unit_id
      LEFT JOIN chunk_embeddings e ON e.chunk_id = c.id
      WHERE u.source_id = ? AND (e.chunk_id IS NULL OR length(e.vector) != 384)
    ''',
        [sourceId],
      );
      expect(missing.single['n'], 0);
      final coverage = await db.rawQuery('''
        SELECT count(*) AS chunks, count(DISTINCT c.content_unit_id) AS units
        FROM content_chunks c JOIN content_units u ON u.id = c.content_unit_id
        WHERE u.source_id = ?
      ''', [sourceId]);
      expect(coverage.single, {'chunks': 1650, 'units': 349});
      final hits = await db.rawQuery(
        '''
      SELECT cu.id FROM content_fts f JOIN content_units cu ON cu.id = f.rowid
      WHERE content_fts MATCH '"no neuters in this war"' AND cu.source_id = ?
    ''',
        [sourceId],
      );
      expect(hits, isNotEmpty);
      await db.execute(
        "INSERT INTO content_fts(content_fts, rank) VALUES('integrity-check', 1)",
      );
    },
    skip: packsDirectory == null
        ? 'Set COUNCIL_WESLEY_PACKS to built release files'
        : false,
  );
}
