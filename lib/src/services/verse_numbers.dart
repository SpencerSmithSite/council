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
  /// order. Empty when it has none.
  List<VerseKey> fromKingJames(VerseKey verse) {
    final key = verse.verseKey;
    final found = [
      for (final (first, last, there) in _rows)
        if (there > 0 && key >= there && key <= there + last - first)
          first + key - there,
      if (!_rows.any((r) => key >= r.$1 && key <= r.$2)) key,
    ]..sort();
    return [for (final k in found) VerseKey.at(k)];
  }

  /// Where this Bible has the King James's [reference], or null when it has
  /// none of it. A run whose verses have moved apart is where it begins.
  ScriptureReference? referenceHere(ScriptureReference reference) {
    final verse = reference.verse;
    if (_rows.isEmpty || verse == null) return reference;
    final book =
        bibleBooks.indexWhere((b) => b.name == reference.book.name) + 1;
    final crosses = reference.endChapter != null;
    final last = VerseKey(book, reference.endChapter ?? reference.chapter,
        reference.endVerse ?? verse);
    final here = [
      if (crosses) ...[
        ...fromKingJames(VerseKey(book, reference.chapter, verse)),
        ...fromKingJames(last),
      ] else
        for (var v = verse; v <= last.verse; v++)
          ...fromKingJames(VerseKey(book, reference.chapter, v)),
    ];
    if (here.isEmpty) return null;
    final chapter = here.first.chapter;
    final verses = {
      for (final v in here)
        if (v.chapter == chapter) v.verse,
    };
    // The verses on either side that are in the run too, or that this Bible
    // skips or adds.
    var from = here.first.verse, to = from;
    bool joins(int v, bool Function(int) inside) => crosses
        ? verses.any(inside)
        : verses.contains(v) ||
            _isExtra(book, chapter, v) && verses.any(inside);
    while (joins(from - 1, (v) => v < from)) {
      from--;
    }
    while (joins(to + 1, (v) => v > to)) {
      to++;
    }
    // It goes on into the next chapter, or into the two halves here of a psalm
    // there. A verse that is only found again further on isn't a run.
    final ends = fromKingJames(last);
    final next = chapter +
        1 +
        (reference.endChapter ?? reference.chapter) -
        reference.chapter;
    if (ends.isNotEmpty &&
        ends.last.chapter > chapter &&
        ends.last.chapter <= next &&
        (crosses ||
            here.any((v) => v.chapter == ends.last.chapter && v.verse == 1))) {
      return ScriptureReference(reference.book, chapter,
          verse: from,
          endChapter: ends.last.chapter,
          endVerse: ends.last.verse);
    }
    return ScriptureReference(reference.book, chapter,
        verse: from, endVerse: to == from ? null : to);
  }

  /// Whether nothing in the King James is this verse: a number that this Bible
  /// skips, or a verse of its own.
  bool _isExtra(int book, int chapter, int verse) {
    final key = VerseKey(book, chapter, verse).verseKey;
    return _rows.any((r) => r.$3 <= 0 && key >= r.$1 && key <= r.$2);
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
