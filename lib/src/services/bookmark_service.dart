import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import 'user_database.dart';

class BookmarkService {
  static const String key = 'bookmarks';
  
  Future<SharedPreferences> get _prefs async => await SharedPreferences.getInstance();
  
  /// Get all bookmarks sorted by date added (newest first)
  Future<List<Bookmark>> getBookmarks() async {
    final prefs = await _prefs;
    final json = prefs.getString(key);
    if (json == null) return [];
    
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
      if (parsed is! List) return _setAside(prefs, json);
      decoded = parsed;
    } catch (_) {
      return _setAside(prefs, json);
    }

    final bookmarks = <Bookmark>[];
    for (final entry in decoded) {
      final bookmark = Bookmark.tryFromJson(entry);
      if (bookmark != null) bookmarks.add(bookmark);
    }
    bookmarks.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return bookmarks;
  }
  
  /// Where a list that can't be read at all is kept, so that the next bookmark
  /// starts a new one without destroying it.
  static const String unreadableKey = 'bookmarks_unreadable';

  Future<List<Bookmark>> _setAside(SharedPreferences prefs, String json) async {
    if (!prefs.containsKey(unreadableKey)) {
      await prefs.setString(unreadableKey, json);
    }
    return [];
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
    final bookmarks = await getBookmarks();
    
    // Check if already bookmarked
    if (bookmarks.any((b) => b.contentId == contentId)) {
      return; // Already bookmarked
    }
    
    bookmarks.add(Bookmark(
      contentId: contentId,
      title: title,
      source: source,
      preview: preview,
      addedAt: DateTime.now(),
    ));
    
    await _saveBookmarks(bookmarks);
  }
  
  /// Remove a bookmark
  Future<void> removeBookmark(int contentId) async {
    final bookmarks = await getBookmarks();
    bookmarks.removeWhere((b) => b.contentId == contentId);
    await _saveBookmarks(bookmarks);
  }
  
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
  
  /// Save bookmarks to preferences
  Future<void> _saveBookmarks(List<Bookmark> bookmarks) async {
    final prefs = await _prefs;
    final json = jsonEncode(bookmarks.map((b) => b.toJson()).toList());
    await prefs.setString(key, json);
  }
}

class Bookmark {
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
