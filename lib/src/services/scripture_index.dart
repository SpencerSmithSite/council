/// What the library says about a verse: the commentaries that treat it and
/// the works that cite it.
///
/// The answers come from `assets/scripture_index.db.gz`, built over the whole
/// corpus by tools/build_scripture_index.py (which says why it is a file of
/// its own rather than part of the packs). It names units by id, so a work
/// the reader hasn't installed simply isn't found.
///
/// The native Apple app has the same look-up (`ScriptureIndex` in
/// apple/CouncilCore/Sources/CouncilCore/Reading/ScriptureIndex.swift), and
/// both are held to shared/golden/scripture-index.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'scripture_reference.dart';
import 'verse_numbers.dart';

/// One verse: of the King James Version where the index counts them, or of the
/// Bible being read, whose numbers [VerseNumbers] turns into those.
class VerseKey {
  /// 1 to 66, in the King James order.
  final int book;
  final int chapter;
  final int verse;

  const VerseKey(this.book, this.chapter, this.verse);

  /// The verse whose [verseKey] is [key].
  const VerseKey.at(int key)
      : this(key ~/ 1000000, key ~/ 1000 % 1000, key % 1000);

  /// The verse [number] of the Bible chapter titled [unitTitle] ("Romans 3",
  /// "Jude 1"), or null when the title isn't one of the 66 books' or the
  /// chapter is past the King James's last: Psalm 151, but not the Septuagint's
  /// Joel 4, which its [numbers] have.
  static VerseKey? of(String? unitTitle, int number,
      [VerseNumbers numbers = VerseNumbers.kingJames]) {
    final title = unitTitle ?? '';
    final space = title.lastIndexOf(' ');
    if (space < 0) return null;
    final chapter = int.tryParse(title.substring(space + 1));
    final name = title.substring(0, space);
    final book = bibleBooks.indexWhere((b) => b.name == name);
    if (chapter == null || book < 0) return null;
    final key = VerseKey(book + 1, chapter, number);
    if (chapter < 1 ||
        chapter > bibleBooks[book].chapters && !numbers.hasChapter(key)) {
      return null;
    }
    return key;
  }

  int get chapterKey => book * 1000 + chapter;
  int get verseKey => chapterKey * 1000 + verse;

  /// "Romans 3:28".
  String get display =>
      ScriptureReference(bibleBooks[book - 1], chapter, verse: verse).display;
}

/// The groups the sheet shows, in order.
enum MentionGroup {
  commentaries('Commentaries'),
  standards('Creeds, confessions and catechisms'),
  fathers('Church Fathers'),
  others('Other works');

  final String heading;
  const MentionGroup(this.heading);
}

/// One section of a work that treats or cites the verse.
class VerseMention {
  final int unitId;
  final String? unitTitle;

  /// The verses named, 0 to 0 for the whole chapter.
  final int first;
  final int last;

  /// Where it begins in the section's text, in UTF-16 units.
  final int at;

  const VerseMention({
    required this.unitId,
    required this.unitTitle,
    required this.first,
    required this.last,
    required this.at,
  });
}

/// A work with something on the verse: its closest section, and the rest.
class WorkMentions {
  final MentionGroup group;
  final int sourceId;
  final String title;
  final String? author;

  /// In reading order, one a section.
  final List<VerseMention> sections;

  /// The section nearest the point: the one on the fewest verses.
  final VerseMention best;

  /// The words around [best], for the list.
  final String excerpt;

  const WorkMentions({
    required this.group,
    required this.sourceId,
    required this.title,
    required this.author,
    required this.sections,
    required this.best,
    required this.excerpt,
  });
}

/// A verse, or a run of them, related to the one asked about.
class RelatedVerse {
  final ScriptureReference reference;

  /// The chapter's unit in the Bible it was looked up in.
  final int unitId;

  /// Its words there, without verse numbers.
  final String words;

  const RelatedVerse(this.reference, this.unitId, this.words);
}

class ScriptureIndex {
  /// Must match tools/build_scripture_index.py's INDEX_VERSION, which it
  /// stamps on the file. The unpacked copy is replaced when this changes.
  static const int version = 1;

  static const String _asset = 'assets/scripture_index.db.gz';

  final Database _index;

  ScriptureIndex(this._index);

  static Future<ScriptureIndex>? _shared;

  /// The bundled index, unpacked the first time a verse is looked up.
  static Future<ScriptureIndex> bundled() =>
      _shared ??= _open().catchError((Object e) {
        // Let the next tap try again rather than remember the failure.
        _shared = null;
        throw e;
      });

  static Future<ScriptureIndex> _open() async {
    final folder = (await getApplicationSupportDirectory()).path;
    // The version is in the name, so an old copy is never opened by mistake.
    final file = File(p.join(folder, 'scripture-index-$version.db'));
    if (!await file.exists()) {
      final data = await rootBundle.load(_asset);
      final bytes = gzip.decode(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      await Directory(folder).create(recursive: true);
      await for (final old in Directory(folder).list()) {
        if (p.basename(old.path).startsWith('scripture-index-')) {
          await old.delete();
        }
      }
      // Written aside and moved, so a half-written file is never the index.
      final partial = File('${file.path}.partial');
      await partial.writeAsBytes(bytes, flush: true);
      await partial.rename(file.path);
    }
    return ScriptureIndex(await openDatabase(file.path, readOnly: true));
  }

  /// The works in [corpus] on [verse], by group: commentaries on it, then
  /// the works that cite it, a work appearing once. [verse] is counted as its
  /// Bible counts, by [numbers].
  Future<List<WorkMentions>> lookUp(DatabaseExecutor corpus, VerseKey verse,
      {VerseNumbers numbers = VerseNumbers.kingJames}) async {
    final verses = numbers.toKingJames(verse);
    if (verses.isEmpty) return const [];
    final holds = List.filled(verses.length,
            '(chapter = ? AND ((first <= ? AND last >= ?) OR first = 0))')
        .join(' OR ');
    final rows = await _index.rawQuery('''
      SELECT kind, unit_id, first, last, at FROM passage_refs
      WHERE $holds
      ORDER BY kind, unit_id, first, last
    ''', [
      for (final v in verses) ...[v.chapterKey, v.verse, v.verse],
    ]);
    if (rows.isEmpty) return const [];

    final units = <int, Map<String, Object?>>{};
    final ids = {for (final r in rows) r['unit_id'] as int}.toList();
    for (var i = 0; i < ids.length; i += 500) {
      final some = ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
      final found = await corpus.rawQuery('''
        SELECT u.id, u.title, u.sequence, u.source_id, s.title AS work,
               s.author, COALESCE(t.slug, '') AS type
        FROM content_units u
        JOIN sources s ON s.id = u.source_id
        LEFT JOIN source_types t ON t.id = s.source_type_id
        WHERE u.id IN (${List.filled(some.length, '?').join(',')})
      ''', some);
      for (final u in found) {
        units[u['id'] as int] = u;
      }
    }

    // source id -> its rows. A work that treats the verse is a commentary on
    // it even where it also cites it.
    final byWork = <int, List<Map<String, Object?>>>{};
    final commenting = <int>{};
    for (final row in rows) {
      final unit = units[row['unit_id']];
      if (unit == null) continue;
      final source = unit['source_id'] as int;
      if (row['kind'] == 0) commenting.add(source);
      byWork.putIfAbsent(source, () => []).add(row);
    }

    final works = <(WorkMentions, String)>[];
    for (final MapEntry(key: source, value: all) in byWork.entries) {
      final isCommentary = commenting.contains(source);
      final sections = <int, VerseMention>{};
      for (final row in all) {
        if (isCommentary != (row['kind'] == 0)) continue;
        final id = row['unit_id'] as int;
        final mention = VerseMention(
          unitId: id,
          unitTitle: units[id]!['title'] as String?,
          first: row['first'] as int,
          last: row['last'] as int,
          at: row['at'] as int,
        );
        final other = sections[id];
        if (other == null || _closer(mention, other)) sections[id] = mention;
      }
      final ordered = sections.values.toList()
        ..sort((a, b) {
          final byPlace = (units[a.unitId]!['sequence'] as int)
              .compareTo(units[b.unitId]!['sequence'] as int);
          return byPlace != 0 ? byPlace : a.unitId.compareTo(b.unitId);
        });
      var best = ordered.first;
      for (final mention in ordered.skip(1)) {
        if (_closer(mention, best)) best = mention;
      }
      final unit = units[best.unitId]!;
      final type = unit['type'] as String;
      works.add((
        WorkMentions(
          group: isCommentary
              ? MentionGroup.commentaries
              : _standards.contains(type)
                  ? MentionGroup.standards
                  : type == 'father'
                      ? MentionGroup.fathers
                      : MentionGroup.others,
          sourceId: source,
          title: unit['work'] as String,
          author: unit['author'] as String?,
          sections: ordered,
          best: best,
          excerpt: await _excerpt(corpus, best, isCommentary),
        ),
        type,
      ));
    }
    works.sort((a, b) {
      final (one, oneType) = a;
      final (two, twoType) = b;
      var order = one.group.index.compareTo(two.group.index);
      if (order != 0) return order;
      if (one.group == MentionGroup.standards) {
        order = _standards.indexOf(oneType).compareTo(_standards.indexOf(twoType));
      } else if (one.group != MentionGroup.commentaries) {
        order = two.sections.length.compareTo(one.sections.length);
      }
      if (order != 0) return order;
      order = one.title.compareTo(two.title);
      return order != 0 ? order : one.sourceId.compareTo(two.sourceId);
    });
    return [for (final (work, _) in works) work];
  }

  /// The verses related to [verse], strongest first, in the words of the
  /// Bible whose source id is [bible]. One that Bible hasn't got is left out.
  /// Both [verse] and the references are counted as that Bible counts, by
  /// [numbers].
  ///
  /// From OpenBible.info's cross references, which must be credited (CC BY)
  /// wherever they are shown.
  Future<List<RelatedVerse>> related(DatabaseExecutor corpus, VerseKey verse,
      {required int bible,
      VerseNumbers numbers = VerseNumbers.kingJames}) async {
    final verses = numbers.toKingJames(verse);
    if (verses.isEmpty) return const [];
    final links = await _index.rawQuery(
        'SELECT first, last FROM verse_links '
        'WHERE verse IN (${List.filled(verses.length, '?').join(',')}) '
        'ORDER BY rank, verse',
        [for (final v in verses) v.verseKey]);
    final references = <ScriptureReference>[];
    final seen = {verse.display};
    for (final link in links) {
      final here = numbers
          .referenceHere(_reference(link['first'] as int, link['last'] as int));
      // A verse with the words of two has both their links, some of them the
      // same and some to each other.
      if (here != null && seen.add(here.display)) references.add(here);
    }
    if (references.isEmpty) return const [];
    final titles = {for (final r in references) r.chapterTitle}.toList();
    final rows = await corpus.rawQuery('''
      SELECT id, title, content FROM content_units
      WHERE source_id = ? AND title IN (${List.filled(titles.length, '?').join(',')})
      ORDER BY id
    ''', [bible, ...titles]);
    final chapters = <String, Map<String, Object?>>{};
    for (final row in rows) {
      chapters.putIfAbsent(row['title'] as String, () => row);
    }
    final found = <RelatedVerse>[];
    for (final reference in references) {
      final chapter = chapters[reference.chapterTitle];
      if (chapter == null) continue;
      final verses = reference.versesInFirstChapter!;
      final words = _words(scriptureVerseLines(
          chapter['content'] as String, verses.first, verses.last,
          lettered: true));
      if (words.isEmpty) continue;
      found.add(RelatedVerse(reference, chapter['id'] as int, words));
    }
    return found;
  }

  static ScriptureReference _reference(int first, int last) {
    final chapter = first ~/ 1000 % 1000, endChapter = last ~/ 1000 % 1000;
    return ScriptureReference(
      bibleBooks[first ~/ 1000000 - 1],
      chapter,
      verse: first % 1000,
      endChapter: endChapter == chapter ? null : endChapter,
      endVerse: last == first ? null : last % 1000,
    );
  }

  /// Whole verses, until there are enough for a list.
  static String _words(String lines) {
    final words = StringBuffer();
    for (final line in lines.split('\n')) {
      final text = line.substring(line.indexOf('.') + 1).trim();
      if (text.isEmpty) continue;
      if (words.length >= 240) return '$words\u2026';
      if (words.isNotEmpty) words.write(' ');
      words.write(text);
    }
    return words.toString();
  }

  /// The source types that speak for a church, in the order shown.
  static const _standards = ['creed', 'confession', 'catechism', 'council'];

  /// Whether [a] is on the verse more closely than [b]: on verses rather than
  /// the whole chapter, then on fewer of them, then starting nearer to it
  /// (a later start, as both hold the verse).
  static bool _closer(VerseMention a, VerseMention b) {
    if ((a.first == 0) != (b.first == 0)) return b.first == 0;
    final spanA = a.last - a.first, spanB = b.last - b.first;
    if (spanA != spanB) return spanA < spanB;
    return a.first > b.first;
  }

  static const int _before = 140, _length = 320;

  /// The words at a mention: a commentary from where it takes up the verse, a
  /// citation with what leads up to it. SQLite counts characters where `at`
  /// counts UTF-16 units, which differ only after an emoji or a rare script's
  /// letter, and then by a few characters of an excerpt.
  static Future<String> _excerpt(
      DatabaseExecutor corpus, VerseMention mention, bool commentary) async {
    final start =
        commentary || mention.at <= _before ? (commentary ? mention.at : 0) : mention.at - _before;
    final rows = await corpus.rawQuery(
        'SELECT substr(content, ?, ?) AS words, length(content) AS size '
        'FROM content_units WHERE id = ?',
        [start + 1, _length, mention.unitId]);
    if (rows.isEmpty) return '';
    var words = rows.first['words'] as String;
    final more = start + _length < (rows.first['size'] as int);
    final cutStart = !commentary && start > 0;
    if (cutStart) {
      final space = words.indexOf(' ');
      if (space >= 0) words = words.substring(space + 1);
    }
    if (more) {
      final space = words.lastIndexOf(' ');
      if (space > 0) words = words.substring(0, space);
    }
    words = words.split(RegExp(r'[ \t\r\n]+')).where((w) => w.isNotEmpty).join(' ');
    return '${cutStart ? '\u2026' : ''}$words${more ? '\u2026' : ''}';
  }
}
