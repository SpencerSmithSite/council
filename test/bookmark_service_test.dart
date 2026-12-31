import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:council/src/services/bookmark_service.dart';

/// A key store that says no to one key, as a full disk does.
class _RefusingStore extends InMemorySharedPreferencesStore {
  _RefusingStore(super.data, {required this.refuse}) : super.withData();
  final String refuse;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      key != refuse && await super.setValue(valueType, key, value);
}

/// One unreadable entry must cost one bookmark.
///
/// getBookmarks used to decode the whole stored list inside a single try and
/// return an empty list if anything in it threw. Every field of an entry is an
/// unguarded cast, so one contentId stored as a double — or one missing addedAt,
/// from any earlier version of the format — emptied the reader's bookmarks. The
/// next tap on a bookmark icon then wrote that empty list back over the key,
/// which turned a display bug into permanent loss.
void main() {
  test('bookmark previews never split a grapheme', () {
    final prefix = 'x' * 99;
    expect(Bookmark.previewText('$prefix🌿more'), '$prefix...');
    expect(Bookmark.previewText('${prefix}e\u0301more'), '$prefix...');
    expect(Bookmark.previewText('First\n  line'), 'First line');
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> store(List<Map<String, Object?>> entries) async {
    SharedPreferences.setMockInitialValues({'bookmarks': jsonEncode(entries)});
  }

  Map<String, Object?> good(int id, String title, String day) => {
        'contentId': id,
        'title': title,
        'source': 'The Confessions',
        'preview': null,
        'addedAt': '2026-09-${day}T12:00:00.000',
      };

  test('a well-formed list is read back newest first', () async {
    await store([good(1, 'Book I', '01'), good(2, 'Book II', '02')]);

    final bookmarks = await BookmarkService().getBookmarks();

    expect(bookmarks.map((b) => b.title), ['Book II', 'Book I']);
  });

  test('one malformed entry costs one bookmark, not all of them', () async {
    await store([
      good(1, 'Book I', '01'),
      {
        // The shape an older build could plausibly have written.
        'contentId': 2.0,
        'title': 'Book II',
        'source': 'The Confessions',
        'addedAt': '2026-09-02T12:00:00.000',
      },
      good(3, 'Book III', '03'),
    ]);

    final bookmarks = await BookmarkService().getBookmarks();

    expect(bookmarks.map((b) => b.title), ['Book III', 'Book I'],
        reason: 'the two readable bookmarks survive the unreadable one');
  });

  test('a bookmark can be added where the stored list is unreadable', () async {
    for (final stored in ['not json', '{"a": 1}']) {
      SharedPreferences.setMockInitialValues({'bookmarks': stored});
      final service = BookmarkService();
      await service.addBookmark(contentId: 1, title: 'Book I', source: 'A');
      expect((await service.getBookmarks()).single.title, 'Book I');
    }
  });

  test('a missing required field costs only its own entry', () async {
    await store([
      good(1, 'Book I', '01'),
      {'contentId': 2, 'title': 'Book II'},
    ]);

    expect((await BookmarkService().getBookmarks()).map((b) => b.title),
        ['Book I']);
  });

  test('an entry that is not an object at all is skipped', () async {
    await store([good(1, 'Book I', '01')]);
    SharedPreferences.setMockInitialValues({
      'bookmarks': jsonEncode([good(1, 'Book I', '01'), 'not an object', 42]),
    });

    expect(await BookmarkService().getBookmarks(), hasLength(1));
  });

  test('adding a bookmark does not overwrite the ones it could not read',
      () async {
    await store([
      good(1, 'Book I', '01'),
      {'contentId': 2.0, 'title': 'Book II', 'source': 'x', 'addedAt': 'y'},
    ]);

    await BookmarkService().addBookmark(
      contentId: 9,
      title: 'Book IX',
      source: 'The Confessions',
    );

    // The readable one is still there. Before, the save wrote back a list built
    // from nothing, and Book I was gone for good.
    final titles = (await BookmarkService().getBookmarks()).map((b) => b.title);
    expect(titles, containsAll(['Book I', 'Book IX']));
  });

  test('stored JSON that is not a list at all is not a crash', () async {
    SharedPreferences.setMockInitialValues({'bookmarks': '{"not":"a list"}'});
    expect(await BookmarkService().getBookmarks(), isEmpty);
  });

  test('unparsable JSON is not a crash', () async {
    SharedPreferences.setMockInitialValues({'bookmarks': '{{{'});
    expect(await BookmarkService().getBookmarks(), isEmpty);
  });

  test('a list that cannot be read at all is set aside, not written over',
      () async {
    SharedPreferences.setMockInitialValues({'bookmarks': '[{"contentId":1,'});

    final service = BookmarkService();
    expect(await service.getBookmarks(), isEmpty);
    await service.addBookmark(contentId: 2, title: 'Book II', source: 'S');

    expect((await service.getBookmarks()).single.contentId, 2);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(BookmarkService.unreadableKey), '[{"contentId":1,');
  });

  test('each list that cannot be read is kept, not only the first', () async {
    final service = BookmarkService();
    final prefs = await SharedPreferences.getInstance();
    for (final stored in ['first broken', 'second broken', 'third broken']) {
      await prefs.setString(BookmarkService.key, stored);
      await service.addBookmark(contentId: 2, title: 'Book II', source: 'S');
    }
    expect(prefs.getString(BookmarkService.unreadableKey), 'first broken');
    expect(prefs.getStringList(BookmarkService.moreUnreadableKey),
        ['second broken', 'third broken']);
  });

  test('a list with an entry that cannot be read is kept whole', () async {
    final stored = jsonEncode([good(1, 'Book I', '01'), 'not an object']);
    SharedPreferences.setMockInitialValues({'bookmarks': stored});
    await BookmarkService().removeBookmark(1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(BookmarkService.unreadableKey), stored);
  });

  test('what cannot be set aside is not written over', () async {
    SharedPreferencesStorePlatform.instance = _RefusingStore(
        {'flutter.bookmarks': 'broken'},
        refuse: 'flutter.${BookmarkService.unreadableKey}');
    SharedPreferences.resetStatic();
    addTearDown(SharedPreferences.resetStatic);
    // However often it is tried: the first time must not pass for a copy kept.
    for (var i = 0; i < 3; i++) {
      await expectLater(
          BookmarkService().addBookmark(contentId: 2, title: 'II', source: 'S'),
          throwsStateError);
    }
    final stored = await SharedPreferencesStorePlatform.instance.getAll();
    expect(stored['flutter.bookmarks'], 'broken');
  });

  test('a bookmark that was not saved is not shown as saved', () async {
    SharedPreferencesStorePlatform.instance =
        _RefusingStore({}, refuse: 'flutter.bookmarks');
    SharedPreferences.resetStatic();
    addTearDown(SharedPreferences.resetStatic);
    await expectLater(
        BookmarkService().addBookmark(contentId: 2, title: 'II', source: 'S'),
        throwsStateError);
    expect(await BookmarkService().isBookmarked(2), isFalse);
  });
}
