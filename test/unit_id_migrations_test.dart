import 'dart:convert';
import 'dart:io';

import 'package:council/src/reader/annotation_anchors.dart';
import 'package:council/src/reader/passage_segments.dart';
import 'package:council/src/services/annotation_service.dart';
import 'package:council/src/services/bookmark_service.dart';
import 'package:council/src/services/database_service.dart';
import 'package:council/src/services/unit_id_migrations.dart';
import 'package:council/src/services/user_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Support extends PathProviderPlatform {
  _Support(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const root = 'shared/golden/unit-id-migrations';
  const update = bool.fromEnvironment('UPDATE_GOLDENS');

  test('upgrade a saved work and resolve its anchors at new ids', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final directory = await Directory.systemTemp.createTemp('council-id-map');
    final beforeProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Support(directory.path);
    addTearDown(() async {
      PathProviderPlatform.instance = beforeProvider;
      UserDatabase.resetForTesting();
      await directory.delete(recursive: true);
    });

    final input = File('$root/input.json').readAsStringSync();
    final data = jsonDecode(input) as Map;
    final oldText = data['oldText'] as String;
    final newText = data['newText'] as String;
    final quote = data['quote'] as String;
    final lost = data['unplacedQuote'] as String;
    final oldStart = oldText.indexOf(quote);
    final oldEnd = oldStart + quote.length;

    final path = '${directory.path}/${UserDatabase.fileName}';
    final old = await UserDatabase.openAt(path);
    UserDatabase.adoptForTesting(old);
    final annotations = AnnotationService();
    final bookmarks = BookmarkService();
    for (final unit in [
      (11, quote, oldStart, oldEnd),
      (12, lost, 0, lost.length)
    ]) {
      final (id, text, start, end) = unit;
      await annotations.addHighlight(
          contentUnitId: id,
          charStart: start,
          charEnd: end,
          colour: 'yellow',
          quote: text);
      await annotations.createNote(
          contentUnitId: id,
          charStart: start,
          charEnd: end,
          quote: text,
          body: 'My note $id');
    }
    // A quote already lost to an in-place edit before this release must
    // detach even when its enclosing unit has a safe identity match.
    await annotations.addHighlight(
        contentUnitId: 11,
        charStart: 0,
        charEnd: 5,
        colour: 'yellow',
        quote: lost);
    await annotations.createNote(
        contentUnitId: 11,
        charStart: 0,
        charEnd: 5,
        quote: lost,
        body: 'An older note');
    for (final id in [11, 12, 13, 21, 113]) {
      await bookmarks.addBookmark(
          contentId: id,
          title: 'Section $id',
          source: id == 21 ? 'Another work' : 'The Homilies',
          preview: 'Preview $id');
    }
    await old.execute('ALTER TABLE highlights DROP COLUMN unplaced');
    await old.execute('ALTER TABLE notes DROP COLUMN unplaced');
    await old.execute('DROP TABLE unplaced_bookmarks');
    await old.setVersion(2);
    await old.close();

    final former = DatabaseService();
    await former.initialize();
    await former.database.execute('CREATE TABLE old_download (id INTEGER)');
    await former.database.close();

    final db = await UserDatabase.openAt(path);
    UserDatabase.adoptForTesting(db);
    addTearDown(db.close);
    final migration = UnitIdMigrations.fromJson(input, data['idSpace'] as int);
    await migration.applyTo(db, prefs);
    await migration.applyTo(db, prefs);
    expect(await annotations.notesFor(12), isEmpty);
    expect(await annotations.highlightsFor(12), isEmpty);
    expect(await annotations.notesFor(11), isEmpty);
    expect(await annotations.notesFor(110), isEmpty);
    expect(await bookmarks.isBookmarked(12), isFalse);
    expect(await bookmarks.isBookmarked(210), isTrue);

    final next = DatabaseService();
    await next.initialize(migrationIdSpace: migration.corpusIdSpace);
    addTearDown(next.database.close);
    expect(
        await next.database
            .query('sqlite_master', where: "name = 'old_download'"),
        isEmpty);
    // Simulate the work's replacement arriving in its new pack.
    await next.database.insert(
        'content_units',
        {
          'id': 210,
          'source_id': 1,
          'unit_type': 'section',
          'sequence': 1,
          'title': 'Replacement',
          'content': newText,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
    final text = (await next.database.query('content_units', where: 'id = 210'))
        .single['content'] as String;
    final visible = await anchoredHighlights(annotations,
        contentUnitId: 210, passage: segmentPassage(text), content: text);
    expect(visible.single.charStart, text.indexOf(quote));
    expect((await annotations.notesFor(210)).single.body, 'My note 11');
    expect(await annotations.allNotes(unplaced: true), hasLength(2));

    final results = {
      'notes': (await annotations.allNotes())
          .map((n) => [
                n.id,
                n.contentUnitId,
                n.charStart,
                n.charEnd,
                n.quote,
                n.body,
                n.sourceTitle,
                n.unplaced
              ])
          .toList()
          .reversed
          .toList(),
      'highlights': (await annotations.allHighlights())
          .map((h) => [
                h.id,
                h.contentUnitId,
                h.charStart,
                h.charEnd,
                h.quote,
                h.sourceTitle,
                h.unplaced
              ])
          .toList()
          .reversed
          .toList(),
      'bookmarks':
          (await bookmarks.getBookmarks()).map((b) => b.contentId).toList()
            ..sort(),
      'unplacedBookmarks': (await bookmarks.unplacedBookmarks())
          .map((b) => [b.contentId, b.title, b.source, b.preview])
          .toList(),
    };
    final output = File('$root/expected.json');
    if (update) {
      output.writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(results)}\n');
    } else {
      expect(results, jsonDecode(output.readAsStringSync()));
    }
  });
}
