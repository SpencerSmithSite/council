import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:shared_preferences/shared_preferences.dart';

import 'preference_writes.dart';
import 'user_database.dart';

class BookmarkService {
  static const String key = 'bookmarks';
  
  Future<SharedPreferences> get _prefs async => await SharedPreferences.getInstance();
  
  /// Get all bookmarks sorted by date added (newest first)
  Future<List<Bookmark>> getBookmarks() async => _read(await _prefs).bookmarks;

  /// The bookmarks that can be read and, if any of what is stored can't be,
  /// all of it as stored.
  ({List<Bookmark> bookmarks, String? unreadable}) _read(
      SharedPreferences prefs) {
    final json = prefs.getString(key);
    if (json == null) return (bookmarks: [], unreadable: null);
    
    // Entry by entry, and deliberately so. This used to decode the whole list
    // inside one try and return an empty list if anything in it threw — so a
    // single unreadable entry cost the reader every bookmark they had, and the
    // next tap on a bookmark icon wrote that empty list back over the key, which
    // made the loss permanent. One bad entry should cost one bookmark. The same
    // rule the chat history already follows for a malformed citation blob, which
    // costs the citations and not the message.
    final List<dynamic> decoded;
    try {
      final parsed = jsonDecode(json);
      // Growable, since adding a bookmark adds to what this returns.
      if (parsed is! List) return (bookmarks: [], unreadable: json);
      decoded = parsed;
    } catch (_) {
      return (bookmarks: [], unreadable: json);
    }

    final bookmarks = <Bookmark>[];
    for (final entry in decoded) {
      final bookmark = Bookmark.tryFromJson(entry);
      if (bookmark != null) bookmarks.add(bookmark);
    }
    bookmarks.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return (
      bookmarks: bookmarks,
      unreadable: bookmarks.length == decoded.length ? null : json,
    );
  }
  
  /// Where a list that can't be read, or not all of it, is kept, so that the
  /// next change to the bookmarks doesn't destroy it.
  static const String unreadableKey = 'bookmarks_unreadable';

  /// The ones kept after the first, if it happens again.
  static const String moreUnreadableKey = 'bookmarks_unreadable_more';

  /// Keeps [json] where no later write goes. Throws if it can't be kept, so
  /// that the caller doesn't write over the only copy.
  Future<void> _setAside(SharedPreferences prefs, String json) async {
    final first = prefs.getString(unreadableKey);
    final more = prefs.getStringList(moreUnreadableKey) ?? const [];
    if (first == json || more.contains(json)) return;
    await prefs.store((prefs) => first == null
        ? prefs.setString(unreadableKey, json)
        : prefs.setStringList(moreUnreadableKey, [...more, json]));
  }

  /// Applies [change] to the bookmarks and saves them, first keeping whatever
  /// is stored that couldn't be read. Throws, with what was stored still in
  /// place, if either can't be written.
  Future<void> _change(void Function(List<Bookmark> bookmarks) change) async {
    final prefs = await _prefs;
    final (:bookmarks, :unreadable) = _read(prefs);
    change(bookmarks);
    if (unreadable != null) await _setAside(prefs, unreadable);
    final json = jsonEncode(bookmarks.map((b) => b.toJson()).toList());
    await prefs.store((prefs) => prefs.setString(key, json));
  }

  /// Bookmarks which survived a replacement without a safe passage link.
  Future<List<Bookmark>> unplacedBookmarks() async {
    final db = await UserDatabase.open();
    return (await db.query('unplaced_bookmarks',
            orderBy: 'source_title, title'))
        .map((row) => Bookmark(
            contentId: row['content_unit_id'] as int,
            title: row['title'] as String,
            source: row['source_title'] as String,
            preview: row['preview'] as String?,
            addedAt: DateTime.parse(row['added_at'] as String)))
        .toList();
  }

  /// Delete a saved bookmark with no passage link.
  Future<void> deleteUnplacedBookmark(int contentId) async {
    final db = await UserDatabase.open();
    await db.delete('unplaced_bookmarks',
        where: 'content_unit_id = ?', whereArgs: [contentId]);
  }

  /// Add a bookmark
  Future<void> addBookmark({
    required int contentId,
    required String title,
    required String source,
    String? preview,
  }) async {
    if (await isBookmarked(contentId)) return;

    await _change((bookmarks) => bookmarks.add(Bookmark(
          contentId: contentId,
          title: title,
          source: source,
          preview: preview,
          addedAt: DateTime.now(),
        )));
  }
  
  /// Remove a bookmark
  Future<void> removeBookmark(int contentId) => _change((bookmarks) =>
      bookmarks.removeWhere((b) => b.contentId == contentId));
  
  /// Toggle bookmark status
  Future<bool> toggleBookmark({
    required int contentId,
    required String title,
    required String source,
    String? preview,
  }) async {
    final currentlyBookmarked = await isBookmarked(contentId);
    if (currentlyBookmarked) {
      await removeBookmark(contentId);
      return false;
    } else {
      await addBookmark(
        contentId: contentId,
        title: title,
        source: source,
        preview: preview,
      );
      return true;
    }
  }
  
  /// Check if content is bookmarked
  Future<bool> isBookmarked(int contentId) async {
    final bookmarks = await getBookmarks();
    return bookmarks.any((b) => b.contentId == contentId);
  }
  
  /// Get bookmark count
  Future<int> getBookmarkCount() async {
    final bookmarks = await getBookmarks();
    return bookmarks.length;
  }
}

class Bookmark {
  /// The condensed passage text for a bookmark.
  static String previewText(String text) {
    final cleaned = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    const limit = 100;
    if (cleaned.length <= limit) return cleaned;
    var length = 0;
    for (final character in cleaned.characters) {
      if (length + character.length > limit) break;
      length += character.length;
    }
    return '${cleaned.substring(0, length)}...';
  }

  final int contentId;
  final String title;
  final String source;
  final String? preview;
  final DateTime addedAt;
  
  Bookmark({
    required this.contentId,
    required this.title,
    required this.source,
    this.preview,
    required this.addedAt,
  });
  
  factory Bookmark.fromJson(Map<String, dynamic> json) {
    return Bookmark(
      contentId: json['contentId'] as int,
      title: json['title'] as String,
      source: json['source'] as String,
      preview: json['preview'] as String?,
      addedAt: DateTime.parse(json['addedAt'] as String),
    );
  }

  /// One stored entry, or null if it cannot be read.
  ///
  /// Every field above is an unguarded cast, which is fine for a list this app
  /// wrote itself and not fine as the only line of defence: a contentId stored
  /// as a double by some earlier version, or a missing addedAt, throws. What
  /// matters is where the throw is caught — around one entry, not around the
  /// whole list.
  static Bookmark? tryFromJson(Object? entry) {
    if (entry is! Map<String, dynamic>) return null;
    try {
      return Bookmark.fromJson(entry);
    } catch (_) {
      return null;
    }
  }
  
  Map<String, dynamic> toJson() {
    return {
      'contentId': contentId,
      'title': title,
      'source': source,
      'preview': preview,
      'addedAt': addedAt.toIso8601String(),
    };
  }
}
