/// The words a proof text points at, looked up in the library.
///
/// They come from the King James Version, which every install has and whose
/// numbers these works' citations follow. A book it hasn't got (Sirach,
/// 2 Maccabees) comes from a Bible on the device that has it, and where none
/// does, the reader is told which would.
///
/// The native Apple app has the same in
/// apple/CouncilCore/Sources/CouncilCore/Reading/ProofPassage.swift.
library;

import 'database_service.dart';
import 'proof_texts.dart';
import 'scripture_reference.dart';

/// One verse as the sheet shows it.
typedef ProofVerse = ({int number, String text});

/// A chapter cited, and its verses in the runs they are cited in: "John
/// 16:13, 16-18" is two.
class ProofChapter {
  final String title;
  final int unitId;
  final List<List<ProofVerse>> runs;

  const ProofChapter(this.title, this.unitId, this.runs);
}

class ProofPassage {
  /// The Bible the words are from; null where no Bible on the device has the
  /// book.
  final int? bibleId;
  final String? bible;

  /// In order. Without runs, the chapter is there but not the verse: these
  /// works misprint a number now and then.
  final List<ProofChapter> chapters;

  const ProofPassage({this.bibleId, this.bible, this.chapters = const []});

  bool get hasWords => chapters.any((c) => c.runs.isNotEmpty);
}

/// The Bibles here with books outside the 66, in the order they are asked, and
/// what to call them where none is on the device.
const Map<String, String> apocryphaBibles = {
  'the-holy-bible-world-english-bible': 'the World English Bible',
  'the-septuagint-brenton-s-english-translation': 'Brenton\u2019s Septuagint',
  'the-holy-bible-douay-rheims-challoner-revision': 'the Douay-Rheims',
};

extension ProofPassages on DatabaseService {
  /// How the work [sourceId] cites Scripture, or null where its citations
  /// don't open ([ProofTextStyle.of]).
  Future<ProofTextStyle?> proofTextStyle(int sourceId) async {
    final rows = await database.rawQuery('''
      SELECT s.slug, st.slug AS type
      FROM sources s JOIN source_types st ON st.id = s.source_type_id
      WHERE s.id = ?
    ''', [sourceId]);
    if (rows.isEmpty) return null;
    return ProofTextStyle.of(
        type: rows.first['type'] as String?,
        slug: rows.first['slug'] as String?);
  }

  /// The words of [proof], cited by a work of [style].
  Future<ProofPassage> proofPassage(
      ProofText proof, ProofTextStyle style) async {
    final first = proof.references.firstOrNull;
    if (first == null) return const ProofPassage();
    final apocryphal = apocryphalBooks.any((b) => b.name == first.book.name);
    final latinFirst = apocryphaBibles.keys.toList().reversed;
    final slugs = !apocryphal
        ? const [kjvSourceSlug]
        : style.latin
            ? latinFirst
            : apocryphaBibles.keys;
    for (final slug in slugs) {
      final passage = await _passageIn(slug, proof.references);
      if (passage != null) return passage;
    }
    return const ProofPassage();
  }

  Future<ProofPassage?> _passageIn(
      String slug, List<ScriptureReference> references) async {
    final first = references.first;
    final titles = [
      for (var c = first.chapter; c <= (first.endChapter ?? first.chapter); c++)
        '${first.book.name} $c',
    ];
    final rows = await database.rawQuery('''
      SELECT cu.id, cu.title, cu.content, s.id AS bible_id, s.title AS bible
      FROM content_units cu JOIN sources s ON s.id = cu.source_id
      WHERE s.slug = ? AND cu.title IN (${List.filled(titles.length, '?').join(', ')})
      ORDER BY cu.id
    ''', [slug, ...titles]);
    if (rows.isEmpty) return null;
    final chapters = <ProofChapter>[];
    for (final title in titles) {
      final row = rows.where((r) => r['title'] == title).firstOrNull;
      if (row == null) continue;
      // Read whole, then cut: a verse's lettered lines ("7a.") go with it.
      final verses = proofVerses(row['content'] as String? ?? '');
      final runs = [
        for (final (from, to) in _versesOf(references, title == titles.first,
            title == titles.last))
          [
            for (final v in verses)
              if (v.number >= from && (to == null || v.number <= to)) v,
          ],
      ];
      chapters.add(ProofChapter(
          title, row['id'] as int, [for (final r in runs) if (r.isNotEmpty) r]));
    }
    return ProofPassage(
      bibleId: rows.first['bible_id'] as int,
      bible: rows.first['bible'] as String?,
      chapters: chapters,
    );
  }

  /// The runs of verses that [references] take from one of their chapters,
  /// the last null to its end.
  static List<(int, int?)> _versesOf(
      List<ScriptureReference> references, bool isFirst, bool isLast) {
    if (references.first.endChapter == null) {
      return [
        for (final r in references)
          (r.verse ?? 1, r.verse == null ? null : r.endVerse ?? r.verse),
      ];
    }
    final run = references.first;
    return [(isFirst ? run.verse ?? 1 : 1, isLast ? run.endVerse : null)];
  }
}

/// The verses in [lines] of a chapter, "28. Therefore we conclude". A line
/// with no whole number of its own goes on with the verse before, as the
/// Septuagint's extra verses do ("4a. I will pay").
List<ProofVerse> proofVerses(String lines) {
  final verses = <ProofVerse>[];
  for (final line in lines.split('\n')) {
    final numbered = _numbered.firstMatch(line);
    final text = (numbered?.group(3) ?? line).trim();
    if (text.isEmpty) continue;
    final number = numbered == null ? null : int.parse(numbered.group(1)!);
    final before = verses.lastOrNull;
    if (number != null &&
        (numbered!.group(2)!.isEmpty || before?.number != number)) {
      verses.add((number: number, text: text));
    } else if (before != null) {
      verses.last = (number: before.number, text: '${before.text} $text');
    }
  }
  return verses;
}

final RegExp _numbered = RegExp(r'^[ \t]*([0-9]{1,3})([a-z]?)\.(.*)$', dotAll: true);
