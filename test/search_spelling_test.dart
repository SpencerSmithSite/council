import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/packs/pack_service.dart';
import 'package:council/src/services/search/library_scope.dart';
import 'package:council/src/services/search/quote_check.dart';
import 'package:council/src/services/search/search_spelling.dart';
import 'package:council/src/services/search/spelling_index.dart';
import 'package:council/src/services/search/wordpiece_tokenizer.dart';

class _SpellingSupport extends PathProviderPlatform {
  _SpellingSupport(this.directory);
  final String directory;
  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final cases =
      (jsonDecode(File('shared/search/cases.json').readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();
  late Database corpus;
  late Directory root;
  late DatabaseService service;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    root = Directory.systemTemp.createTempSync('council-spelling-');
    final file = File(p.join(root.path, 'core.db'));
    file.writeAsBytesSync(
        gzip.decode(File('assets/theology.db.gz').readAsBytesSync()));
    corpus = await databaseFactoryFfi.openDatabase(file.path);
    for (var i = 0; i < cases.length; i++) {
      final item = cases[i];
      await corpus.insert('sources', {
        'id': 900001 + i,
        'source_type_id': 1,
        'title': item['source'],
        'slug': 'spelling-$i',
        'author': item['author'],
        'date_composed': item['date'],
        'source_url': item['url']
      });
      await corpus.insert('content_units', {
        'id': 900001 + i,
        'source_id': 900001 + i,
        'unit_type': 'section',
        'sequence': 1,
        'title': item['unit'],
        'content': item['text'],
        'provenance': 'primary_text'
      });
    }
    await corpus
        .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
    service = DatabaseService()..useForTesting(corpus);
  });
  tearDown(() async {
    await corpus.close();
    root.deleteSync(recursive: true);
  });
  LibraryScope scope(int i) => LibraryScope(
      kind: LibraryScopeKind.work,
      name: cases[i]['source'] as String,
      sourceIds: [900001 + i]);

  test('known words fold, complete tokens and modern words are preserved',
      () async {
    final data =
        jsonDecode(File('shared/search/spelling.json').readAsStringSync())
            as Map;
    for (final entry in (data['variants'] as Map).entries) {
      expect(SearchSpelling.normalize(entry.key as String), entry.value);
      expect(SearchSpelling.normalize(entry.value as String), entry.value);
    }
    expect(SearchSpelling.normalize('Vertue HEAUEN sinne iustifie loue'),
        'Virtue HEAVEN sin justify love');
    const untouched = 'true clue duel bee doe wee sin sincere lover loue_more '
        'éloue loue\u0301 Νίκαια ὁμοούσιος';
    expect(SearchSpelling.normalize(untouched), untouched);
    final tokenizer = await WordPieceTokenizer.load();
    expect(tokenizer.encode(SearchSpelling.normalize('heauen loue iustifie')),
        tokenizer.encode('heaven love justify'));
  });

  test('ambiguous vs and powre stay unchanged in search inputs', () {
    for (final original in [
      'vs',
      'vs.',
      'VS',
      'Calvin vs Arminius',
      'John 3, vs. 16',
      'powre',
      'Powre out thy wrath',
      'POWRE',
    ]) {
      expect(SearchSpelling.normalize(original), original);
    }
    expect(SearchSpelling.word('vs'), 'vs');
    expect(SearchSpelling.word('powre'), 'powre');
    expect(DatabaseService.ftsMatchQuery('powre'), '"powre"*');
  });

  test('modern word and phrase searches find real TCP passages in their scope',
      () async {
    final before =
        await corpus.rawQuery('SELECT * FROM content_units ORDER BY id');
    await corpus.transaction((txn) => SpellingIndex.prepare(txn));
    for (var i = 0; i < cases.length; i++) {
      final item = cases[i];
      for (final query in [
        item['modern'],
        item['modernPhrase'],
        item['word']
      ].cast<String>()) {
        final results = await service.search(query, within: scope(i));
        expect(results.map((r) => r['id']), contains(900001 + i),
            reason: query);
        expect(results.every((r) => r['source_id'] == 900001 + i), isTrue);
        expect(results.first['content'], item['text']);
      }
      final ask = await service.searchForRAG('Explain ${item['modern']}',
          within: scope(i));
      expect(ask.map((r) => r['id']), contains(900001 + i));
      expect(ask.first['content'], item['text']);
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
    expect(await corpus.rawQuery('SELECT * FROM content_units ORDER BY id'),
        before,
        reason: 'IDs, text and every annotation coordinate stay unchanged');
    await corpus.execute(
        "INSERT INTO content_fts(content_fts, rank) VALUES('integrity-check', 1)");
    await corpus.execute(
        "INSERT INTO spelling_fts(spelling_fts) VALUES('integrity-check')");
    await corpus.transaction((txn) => SpellingIndex.prepare(txn));
    expect(
        (await corpus.rawQuery(
                'SELECT count(*) AS n FROM spelling_fts WHERE rowid >= 900001'))
            .single['n'],
        cases.length);
  });

  test('literal famous lines precede spelling-equivalent lines', () async {
    // The Jewel case (index 4) is the one this test was written around.
    final item = cases[4];
    await corpus.insert('content_units', {
      'id': 900100,
      'source_id': 900005,
      'unit_type': 'section',
      'sequence': 2,
      'title': 'Modern witness',
      'content': SearchSpelling.normalize(item['text'] as String)
    });
    await corpus
        .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
    await corpus.transaction((txn) => SpellingIndex.prepare(txn));
    final results =
        await service.search('"${item['modernPhrase']}"', within: scope(4));
    expect(results.map((r) => r['id']), [900100, 900005]);
    expect(
        QuoteCheck.match(item['modernPhrase'] as String,
                results.first['content'] as String)
            .kind,
        QuoteMatchKind.exact);
  });

  test('an old spelling does not boost unrelated words in its passage',
      () async {
    await corpus.transaction((txn) => SpellingIndex.prepare(txn));
    final expression = SearchSpelling.variantMatch('"light"*')!;
    expect(
        await corpus.rawQuery(
            'SELECT rowid FROM spelling_fts '
            'WHERE spelling_fts MATCH ? AND rowid=900001',
            [expression]),
        isEmpty);
  });

  test(
      'real pack install, replacement and uninstall maintain the spelling index',
      () async {
    await PackService.createTables(corpus);
    await corpus.transaction((txn) => SpellingIndex.prepare(txn));
    final packPath = p.join(root.path, 'source-pack.db');
    await corpus.execute('VACUUM INTO ?', [packPath]);
    final pack = await databaseFactoryFfi.openDatabase(packPath);
    addTearDown(pack.close);
    for (final table in [
      'chunk_embeddings',
      'content_chunks',
      'content_tags'
    ]) {
      await pack.delete(table);
    }
    await pack.delete('content_units', where: 'id != 900001');
    await pack.delete('sources', where: 'id != 900001');
    await corpus.transaction((txn) async {
      await SpellingIndex.remove(txn, where: 'u.id >= 900001', arguments: []);
      await txn.delete('content_units', where: 'id >= 900001');
      await txn.delete('sources', where: 'id >= 900001');
      await txn
          .execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')");
    });
    await pack.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    var payload = gzip.encode(File(packPath).readAsBytesSync());
    String manifest() => jsonEncode({
          'corpusVersion': DatabaseService.corpusVersion,
          'idSpace': DatabaseService.idSpace,
          'embeddingModel': DatabaseService.embeddingModel,
          'fragments': [
            {
              'id': 'f-spelling',
              'file': 'f-spelling.db.gz',
              'bytes': payload.length,
              'sha256': sha256.convert(payload).toString(),
              'sources': 1,
              'units': 1,
              'chunks': 0
            }
          ],
          'collections': [
            {
              'id': 'spelling',
              'kind': 'tradition',
              'name': 'Spelling fixture',
              'fragments': ['f-spelling']
            }
          ],
        });
    final originalProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SpellingSupport(root.path);
    addTearDown(() => PathProviderPlatform.instance = originalProvider);
    final packs = PackService(corpus,
        manifestUrl: 'https://fixture.invalid/manifest.json',
        client: MockClient((request) async =>
            request.url.path.endsWith('manifest.json')
                ? http.Response(manifest(), 200)
                : http.Response.bytes(payload, 200)));
    addTearDown(packs.dispose);
    Future<void> install() async {
      final release = await packs.fetchManifest();
      await packs.install(release.collections.single, release,
          idSpace: DatabaseService.idSpace);
    }

    await install();
    expect(await service.search('virtue', within: scope(0)), hasLength(1));
    expect((await service.getContentUnit(900001))!['content'],
        cases.first['text']);
    await pack.update('content_units', {'title': 'Updated witness'},
        where: 'id=900001');
    await pack.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    payload = gzip.encode(File(packPath).readAsBytesSync());
    await install();
    expect(await service.search('virtue', within: scope(0)), hasLength(1));
    expect((await service.getContentUnit(900001))!['content'],
        cases.first['text']);
    await packs.uninstall('spelling');
    expect(await service.search('virtue', within: scope(0)), isEmpty);
    expect(
        await corpus
            .rawQuery('SELECT rowid FROM spelling_fts WHERE rowid=900001'),
        isEmpty);
  });

  test(
      'removing, replacing and rolling back index entries never leaves stale tokens',
      () async {
    await corpus.transaction((txn) => SpellingIndex.prepare(txn));
    final snapshot = await corpus
        .rawQuery('SELECT id, content FROM content_units ORDER BY id');
    await expectLater(corpus.transaction((txn) async {
      await SpellingIndex.remove(txn, where: 'u.id = ?', arguments: [900001]);
      throw StateError('pack merge failed');
    }), throwsStateError);
    expect(await service.search('virtue', within: scope(0)), isNotEmpty);
    await corpus.transaction((txn) async {
      await SpellingIndex.remove(txn, where: 'u.id = ?', arguments: [900001]);
      await SpellingIndex.add(txn, where: 'id = ?', arguments: [900001]);
    });
    expect(await service.search('virtue', within: scope(0)), isNotEmpty);
    await corpus.transaction((txn) =>
        SpellingIndex.remove(txn, where: 'u.id = ?', arguments: [900001]));
    expect(
        await corpus.rawQuery(
            "SELECT rowid FROM spelling_fts WHERE spelling_fts MATCH 'virtue' AND rowid=900001"),
        isEmpty);
    expect(
        await corpus
            .rawQuery('SELECT id, content FROM content_units ORDER BY id'),
        snapshot);
  });
}
