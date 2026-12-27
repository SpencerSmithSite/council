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
  /// Bible has no verse of these numbers.
  final List<(int, int, int)> _rows;

  const VerseNumbers._(this._rows);

  /// A Bible numbered as the King James is throughout.
  static const VerseNumbers kingJames = VerseNumbers._([]);

  /// The numbers of the Bible whose source is [slug], or null for a work that
  /// isn't a Bible or whose verses haven't all been matched: the Douay-Rheims
  /// and Brenton's Septuagint number most of the Psalms, and more, their own
  /// way. The verse sheet isn't offered in those.
  static VerseNumbers? of(String? slug) {
    final rows = _rowsByBible[slug];
    return rows == null ? null : VerseNumbers._(rows);
  }

  /// The King James verses that [verse] of this Bible is, in order: nearly
  /// always one, and two where it has the words of both.
  List<VerseKey> toKingJames(VerseKey verse) {
    final key = verse.verseKey;
    final found = [
      for (final (first, last, there) in _rows)
        if (there != 0 && key >= first && key <= last) there + key - first,
    ]..sort();
    return found.isEmpty ? [verse] : [for (final k in found) VerseKey.at(k)];
  }

  /// The verses of this Bible with the words of the King James's [verse], in
  /// order. Empty when it has none.
  List<VerseKey> fromKingJames(VerseKey verse) {
    final key = verse.verseKey;
    final found = [
      for (final (first, last, there) in _rows)
        if (there != 0 && key >= there && key <= there + last - first)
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
    final book = bibleBooks.indexWhere((b) => b.name == reference.book.name) + 1;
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
    final verses = [
      for (final v in here)
        if (v.chapter == chapter) v.verse,
    ]..sort();
    final ends = fromKingJames(last);
    if (ends.isNotEmpty && ends.last.chapter > chapter) {
      return ScriptureReference(reference.book, chapter,
          verse: verses.first,
          endChapter: ends.last.chapter,
          endVerse: ends.last.verse);
    }
    return ScriptureReference(reference.book, chapter,
        verse: verses.first,
        endVerse: verses.last == verses.first ? null : verses.last);
  }

  /// What the King James calls [verse], where that isn't just the same number:
  /// "Philippians 1:17", "Genesis 8:15–16", "John 7:53 and John 8:1". Null
  /// where it is.
  String? kingJamesDisplay(VerseKey verse) {
    final there = toKingJames(verse);
    if (there.length == 1 && there.single.verseKey == verse.verseKey) {
      return null;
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
