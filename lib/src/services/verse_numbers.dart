/// Which King James verse a verse of another Bible is.
///
/// What the library says about a verse is found by the King James Version's
/// numbers ([ScriptureIndex]). In a few chapters another Bible has other words
/// under the same number, and would be answered with another verse's
/// commentaries (issue 323). The verses that differ are listed in
/// shared/verse-numbers.json, which tools/verse_numbers.py checks against the
/// Bibles' own words and turns into the table for both apps.
///
/// The native Apple app has the same in
/// apple/CouncilCore/Sources/CouncilCore/Reading/VerseNumbers.swift, and both
/// are held to shared/golden/verse-numbers.
library;

import 'scripture_index.dart';
import 'scripture_reference.dart';

part 'verse_numbers.g.dart';

/// The Bibles that number most of the Psalms as the Greek and Latin do, one
/// lower than the King James, by slug.
const Set<String> greekNumberedBibles = {
  'the-holy-bible-douay-rheims-challoner-revision',
  'the-septuagint-brenton-s-english-translation',
};

class VerseNumbers {
  /// (first, last, the King James verse the first one is), as
  /// [VerseKey.verseKey]s. A verse in more than one row is all of them; a
  /// verse in none has the King James's own number. The last is 0 where this
  /// Bible has no verse of these numbers, and -1 where the King James hasn't
  /// got the verses. A psalm's title is the King James's verse 0.
  final List<(int, int, int)> _rows;

  const VerseNumbers._(this._rows);

  /// A Bible numbered as the King James is throughout.
  static const VerseNumbers kingJames = VerseNumbers._([]);

  /// The numbers of the Bible whose source is [slug], or null for a work that
  /// isn't a Bible or whose verses haven't all been matched. The verse sheet
  /// isn't offered in those.
  static VerseNumbers? of(String? slug) {
    final rows = _rowsByBible[slug];
    return rows == null ? null : VerseNumbers._(rows);
  }

  /// Whether this Bible has the chapter of [verse] under a number that the King
  /// James's book doesn't go up to: the Septuagint's Joel 4.
  bool hasChapter(VerseKey verse) =>
      _rows.any((r) => r.$3 > 0 && r.$1 ~/ 1000 == verse.chapterKey);

  /// The King James verses that [verse] of this Bible is, in order: nearly
  /// always one, two or more where it has the words of several, and none where
  /// the King James hasn't got it. A psalm's title, a verse here and only a
  /// heading there, is verse 0, which nothing is indexed under but what treats
  /// the whole psalm.
  List<VerseKey> toKingJames(VerseKey verse) {
    final key = verse.verseKey;
    final found = [
      for (final (first, last, there) in _rows)
        if (there != 0 && key >= first && key <= last)
          there < 0 ? there : there + key - first,
    ]..sort();
    if (found.isEmpty) return [verse];
    return [
      for (final k in found)
        if (k > 0) VerseKey.at(k),
    ];
  }

  /// The verses of this Bible with the words of the King James's [verse], in
  /// order. Empty when it has none, or there is no such verse.
  List<VerseKey> fromKingJames(VerseKey verse) {
    final key = verse.verseKey;
    final found = [
      for (final (first, last, there) in _rows)
        if (there > 0 && key >= there && key <= there + last - first)
          first + key - there,
      if (_inKingJames(key) && !_rows.any((r) => key >= r.$1 && key <= r.$2))
        key,
    ]..sort();
    return [for (final k in found) VerseKey.at(k)];
  }

  /// Where this Bible has the King James's [reference], or null when it has
  /// none of it. Verses that have moved apart are where they begin.
  ScriptureReference? referenceHere(ScriptureReference reference) {
    final verse = reference.verse;
    if (_rows.isEmpty || verse == null) return reference;
    final here = _versesHere(reference);
    if (here.isEmpty) return null;
    final (from, to) = _run(here.first, here);
    var end = to;
    // It goes on into the next chapter: a psalm that is two here.
    while (_beside(end, 1) == null) {
      final next = _beside((end ~/ 1000 + 1) * 1000, 1);
      if (next == null || !here.contains(next)) break;
      end = _run(next, here).$2;
    }
    final last = VerseKey.at(end);
    return _within(reference.book, from, to,
        endChapter: end == to ? null : last.chapter, endVerse: last.verse);
  }

  /// Everywhere this Bible has the King James's [reference], in order, each
  /// place within one chapter: Psalm 116:8-12 is 114:8-9 and 115:1-3 in the
  /// Greek numbering, and the whole psalm is those two. A whole chapter isn't
  /// also the one that has less than a fifth of its verses: the Douay-Rheims's
  /// Judges 18 has one of Judges 19. A reference that the King James hasn't got
  /// is this Bible's own number: the Douay-Rheims's Daniel 3:52.
  List<ScriptureReference> passagesHere(ScriptureReference reference) {
    final book =
        bibleBooks.indexWhere((b) => b.name == reference.book.name) + 1;
    if ((reference.verse ?? 1) > _kingJamesLength(book, reference.chapter)) {
      return [reference];
    }
    if (reference.verse == null) {
      return [
        for (final chapter in {
          for (var c = reference.chapter;
              c <= (reference.endChapter ?? reference.chapter);
              c++)
            ..._chaptersHere(ScriptureReference(reference.book, c)),
        })
          ScriptureReference(reference.book, chapter),
      ];
    }
    final here = _versesHere(reference);
    final found = <ScriptureReference>[];
    final left = {...here};
    while (left.isNotEmpty) {
      final (from, to) = _run(left.first, here);
      left.removeWhere((k) => k >= from && k <= to);
      found.add(_within(reference.book, from, to));
    }
    return found;
  }

  /// The chapters of this Bible with a fifth or more of the King James's
  /// [chapter], in its order.
  List<int> _chaptersHere(ScriptureReference chapter) {
    final here = [for (final k in _versesHere(chapter)) k ~/ 1000 % 1000];
    return [
      for (final c in {...here})
        if (here.where((h) => h == c).length * 5 >= here.length) c,
    ];
  }

  static ScriptureReference _within(BibleBook book, int from, int to,
      {int? endChapter, int? endVerse}) {
    final first = VerseKey.at(from), last = VerseKey.at(to);
    return ScriptureReference(book, first.chapter,
        verse: first.verse,
        endChapter: endChapter,
        endVerse: endChapter != null
            ? endVerse
            : to == from
                ? null
                : last.verse);
  }

  /// This Bible's verses with any of the King James's [reference], in the King
  /// James's order.
  Set<int> _versesHere(ScriptureReference reference) {
    final book =
        bibleBooks.indexWhere((b) => b.name == reference.book.name) + 1;
    final chapter = reference.chapter, endChapter = reference.endChapter;
    final first = reference.verse ?? 1;
    return {
      for (var c = chapter; c <= (endChapter ?? chapter); c++)
        for (var v = c == chapter ? first : 1;
            v <=
                (c < (endChapter ?? chapter) || reference.verse == null
                    ? _kingJamesLength(book, c)
                    : reference.endVerse ?? first);
            v++)
          for (final k in fromKingJames(VerseKey(book, c, v))) k.verseKey,
    };
  }

  /// The verses around [key] that follow on from it in [verses], within its
  /// chapter.
  (int, int) _run(int key, Set<int> verses) {
    var from = key, to = key;
    for (int? k = key; k != null && verses.contains(k); k = _beside(k, -1)) {
      from = k;
    }
    for (int? k = key; k != null && verses.contains(k); k = _beside(k, 1)) {
      to = k;
    }
    return (from, to);
  }

  /// The verse of this Bible after [key] in its chapter, or before it where
  /// [step] is -1, passing over the numbers that it skips and those that are no
  /// King James verse. Null at the chapter's end.
  int? _beside(int key, int step) {
    final chapter = key ~/ 1000;
    var last = _kingJamesLength(chapter ~/ 1000, chapter % 1000);
    for (final (_, end, there) in _rows) {
      if (there > 0 && end ~/ 1000 == chapter && end % 1000 > last) {
        last = end % 1000;
      }
    }
    for (var k = key + step; k % 1000 >= 1 && k % 1000 <= last; k += step) {
      if (k ~/ 1000 != chapter) return null;
      final found = [
        for (final (first, end, there) in _rows)
          if (k >= first && k <= end) there <= 0 ? 0 : there + k - first,
      ];
      if (found.isEmpty ? _inKingJames(k) : found.any((t) => t % 1000 > 0)) {
        return k;
      }
    }
    return null;
  }

  static bool _inKingJames(int key) =>
      key % 1000 >= 1 &&
      key % 1000 <= _kingJamesLength(key ~/ 1000000, key ~/ 1000 % 1000);

  /// How many verses a chapter of the King James has, 0 where it hasn't got
  /// the chapter.
  static int _kingJamesLength(int book, int chapter) {
    if (book < 1 || book > bibleBooks.length) return 0;
    if (chapter < 1 || chapter > bibleBooks[book - 1].chapters) return 0;
    var at = chapter - 1;
    for (var b = 0; b < book - 1; b++) {
      at += bibleBooks[b].chapters;
    }
    return _kingJamesLengths[at];
  }

  /// What the King James calls [verse], where that isn't just the same number:
  /// "Philippians 1:17", "Genesis 8:15–16", "John 7:53 and John 8:1", "The
  /// title of Psalm 51". Null where it is, and where the King James hasn't got
  /// the verse.
  String? kingJamesDisplay(VerseKey verse) {
    final there = toKingJames(verse);
    if (there.isEmpty ||
        there.length == 1 && there.single.verseKey == verse.verseKey) {
      return null;
    }
    if (there.first.verse == 0) {
      final psalm = ScriptureReference(
          bibleBooks[there.first.book - 1], there.first.chapter);
      return 'The title of ${psalm.display}';
    }
    final runs = <List<VerseKey>>[];
    for (final v in there) {
      if (runs.isNotEmpty && runs.last.last.verseKey + 1 == v.verseKey) {
        runs.last.add(v);
      } else {
        runs.add([v]);
      }
    }
    return [
      for (final run in runs)
        ScriptureReference(bibleBooks[run.first.book - 1], run.first.chapter,
                verse: run.first.verse,
                endVerse: run.length == 1 ? null : run.last.verse)
            .display,
    ].join(' and ');
  }
}
