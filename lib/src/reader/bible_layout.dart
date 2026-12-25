/// How a chapter of the Bible is set: where its paragraphs and its lines of
/// poetry begin.
///
/// The breaks come from each edition's own markup and are kept in files of
/// their own, `assets/layout/<source slug>.json`, built by
/// tools/build_bible_layout.py, which says why and gives the format. Nothing
/// here changes the text: a break only says that what follows starts a new
/// line, and a reader draws it in place of the space that stands there. So
/// highlights and notes, which are offsets into the text, never move.
///
/// The native Apple app's port is
/// apple/CouncilCore/Sources/CouncilCore/Reading/BibleLayout.swift, held to
/// the same answers by shared/golden/layout/layout.json.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'passage_segments.dart';

/// What a stretch of a chapter is set as.
enum BlockKind {
  /// A paragraph, its first line indented.
  paragraph('p'),

  /// A paragraph that carries on from before, or a psalm's title.
  flush('m'),

  /// A line of poetry, and lines of it set further in.
  line('q'),
  line2('r'),
  line3('s');

  const BlockKind(this.code);

  final String code;

  bool get isPoetry => index >= line.index;

  /// How far in a line of poetry is set, in steps.
  int get level => isPoetry ? index - line.index : 0;

  static BlockKind of(String code) =>
      values.firstWhere((k) => k.code == code, orElse: () => flush);
}

/// Part of a verse (or of an unnumbered segment) within one block: its words
/// from [from] to [to], in UTF-16 units of the segment's text.
class BlockPiece {
  final int segment;
  final int from;
  final int to;

  const BlockPiece(this.segment, this.from, this.to);

  /// Whether the verse begins here, so its number is shown.
  bool get opens => from == 0;
}

/// A paragraph or a line of poetry.
class PageBlock {
  final BlockKind kind;

  /// Whether the edition leaves a space above it, as between stanzas.
  final bool gap;
  final List<BlockPiece> pieces;

  PageBlock(this.kind, this.gap, this.pieces);
}

/// Where one chapter's blocks begin.
class ChapterLayout {
  /// [layoutChecksum] of the text the breaks were made for.
  final String check;
  final String breaks;

  const ChapterLayout(this.check, this.breaks);
}

/// A chapter's opening, from its title: "Psalms 23" is Psalm, 23.
class ChapterOpening {
  final String book;
  final int number;

  const ChapterOpening(this.book, this.number);

  static final RegExp _title = RegExp(r'^(.*[^\s]) +(\d{1,3})$');

  static ChapterOpening? of(String? title) {
    final match = _title.firstMatch((title ?? '').trim());
    if (match == null) return null;
    final book = match[1]!;
    // One of the Psalms is a psalm.
    return ChapterOpening(
        book == 'Psalms' ? 'Psalm' : book, int.parse(match[2]!));
  }
}

/// One Bible's layout file.
class BibleLayout {
  final Map<String, ChapterLayout> _chapters;

  const BibleLayout._(this._chapters);

  /// The version of the file's format this reads. A file of another is as good
  /// as none.
  static const int format = 1;

  ChapterLayout? chapter(String? title) => _chapters[(title ?? '').trim()];

  static BibleLayout? parse(String json) {
    final document = jsonDecode(json);
    if (document is! Map || document['format'] != format) return null;
    final chapters = document['chapters'];
    if (chapters is! Map) return null;
    return BibleLayout._({
      for (final MapEntry(:key, :value) in chapters.entries)
        if (value case [final String check, final String breaks])
          key as String: ChapterLayout(check, breaks),
    });
  }

  static final Map<String, Future<BibleLayout?>> _open = {};

  /// The layout of the Bible whose source slug is [slug], or null when the app
  /// has none for it. Such a Bible reads as one paragraph to a chapter.
  static Future<BibleLayout?> load(String slug, {AssetBundle? bundle}) =>
      _open[slug] ??= _load(slug, bundle ?? rootBundle);

  static Future<BibleLayout?> _load(String slug, AssetBundle bundle) async {
    try {
      final json =
          await bundle.loadString('assets/layout/$slug.json', cache: false);
      return parse(json);
    } catch (e) {
      debugPrint('No layout for $slug: $e');
      return null;
    }
  }
}

/// FNV-1a, 32 bits, over [text]'s UTF-16 code units, in hex.
String layoutChecksum(String text) {
  var value = 0x811C9DC5;
  for (final unit in text.codeUnits) {
    value = ((value ^ unit) * 0x01000193) & 0xFFFFFFFF;
  }
  return value.toRadixString(16).padLeft(8, '0');
}

final RegExp _break = RegExp(r'^(\d+)(?:\.(\d+))?(\+?)([pmqrs])$');

/// The blocks [passage] is set in.
///
/// With no [layout] the chapter is one block. Breaks inside a verse count only
/// while [content] is the text they were made for, and only where a space
/// stands; breaks at the start of a verse always hold.
List<PageBlock> pageBlocks(
    SegmentedPassage passage, String content, ChapterLayout? layout) {
  final byVerse = <int, List<(int, bool, BlockKind)>>{};
  if (layout != null) {
    final exact = layoutChecksum(content) == layout.check;
    for (final token in layout.breaks.split(' ')) {
      final match = _break.firstMatch(token);
      if (match == null) continue;
      final at = int.parse(match[2] ?? '0');
      if (at > 0 && !exact) continue;
      (byVerse[int.parse(match[1]!)] ??= [])
          .add((at, match[3]!.isNotEmpty, BlockKind.of(match[4]!)));
    }
  }

  final blocks = <PageBlock>[];
  for (final segment in passage.segments) {
    final text = segment.text;
    // Once each: a chapter that numbers a verse twice has one set of breaks.
    final breaks =
        segment.number == null ? null : byVerse.remove(segment.number);
    var from = 0;
    for (final (at, gap, kind) in breaks ?? const <(int, bool, BlockKind)>[]) {
      if (at == 0) {
        blocks.add(PageBlock(kind, gap, []));
        continue;
      }
      if (at <= from + 1 || at >= text.length) continue;
      if (text.codeUnitAt(at - 1) != 0x20) continue;
      if (blocks.isEmpty) blocks.add(PageBlock(BlockKind.flush, false, []));
      blocks.last.pieces.add(BlockPiece(segment.index, from, at - 1));
      blocks.add(PageBlock(kind, gap, []));
      from = at;
    }
    if (blocks.isEmpty) blocks.add(PageBlock(BlockKind.flush, false, []));
    blocks.last.pieces.add(BlockPiece(segment.index, from, text.length));
  }
  return blocks;
}
