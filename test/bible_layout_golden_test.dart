import 'dart:convert';
import 'dart:io';

import 'package:council/src/reader/bible_layout.dart';
import 'package:council/src/reader/passage_segments.dart';
import 'package:flutter_test/flutter_test.dart';

/// How each chapter in `shared/golden/layout/layout.json` is cut into
/// paragraphs and lines of poetry (lib/src/reader/bible_layout.dart).
///
/// The native Apple app draws the same breaks, so its port has to cut every
/// chapter in the same places (`BibleLayoutGoldenTests`). The fixture carries
/// its inputs; the outputs are written by this test. After an intended change:
///
///     flutter test test/bible_layout_golden_test.dart --dart-define=UPDATE_GOLDENS=true
///
/// See `shared/golden/layout/README.md`.
void main() {
  const update = bool.fromEnvironment('UPDATE_GOLDENS');
  const path = 'shared/golden/layout/layout.json';
  final golden =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  List<Map<String, dynamic>> list(String key) =>
      (golden[key] as List).cast<Map<String, dynamic>>();

  if (update) {
    test('rewrite $path', () {
      String lines(List<Map<String, dynamic>> rows,
              Map<String, dynamic> Function(Map<String, dynamic>) record) =>
          rows.map((r) => '  ${jsonEncode(record(r))}').join(',\n');
      File(path).writeAsStringSync('{\n'
          ' "comment": "Outputs written by test/bible_layout_golden_test.dart '
          '(--dart-define=UPDATE_GOLDENS=true). See README.md.",\n'
          ' "checksums": [\n${lines(list('checksums'), _checksum)}\n ],\n'
          ' "openings": [\n${lines(list('openings'), _opening)}\n ],\n'
          ' "cases": [\n${lines(list('cases'), _case)}\n ]\n}\n');
    });
    return;
  }

  for (final (key, record) in [
    ('checksums', _checksum),
    ('openings', _opening),
    ('cases', _case),
  ]) {
    group(key, () {
      for (final row in list(key)) {
        test('${row['id'] ?? row['title'] ?? row['text']}',
            () => expect(record(row), row));
      }
    });
  }

  // The rule the whole design stands on: a highlight is offsets into the
  // text, so setting the text in lines may not move or lose a letter of it.
  test('the blocks hold every word of the chapter, in order', () {
    for (final c in list('cases')) {
      final content = c['content'] as String;
      final passage = segmentPassage(content);
      final words = <int, List<String>>{};
      for (final block in pageBlocks(passage, content, _layout(c))) {
        for (final piece in block.pieces) {
          (words[piece.segment] ??= []).add(passage.segments[piece.segment].text
              .substring(piece.from, piece.to));
        }
      }
      expect(words.keys.toList(), [for (final s in passage.segments) s.index],
          reason: '${c['id']}');
      for (final segment in passage.segments) {
        expect(words[segment.index]!.join(' '), segment.text,
            reason: '${c['id']}');
      }
    }
  });

  // Whether each is right for its Bible's text is checked by
  // `tools/build_bible_layout.py check`, which tools/test_ingesters.py runs.
  test('the bundled files are of the format the app reads', () {
    final files = Directory('assets/layout').listSync().whereType<File>();
    expect(files, isNotEmpty);
    for (final file in files) {
      final layout = BibleLayout.parse(file.readAsStringSync());
      expect(layout, isNotNull, reason: file.path);
    }
  });
}

ChapterLayout? _layout(Map<String, dynamic> c) => c['breaks'] == null
    ? null
    : ChapterLayout(c['check'] as String, c['breaks'] as String);

Map<String, dynamic> _checksum(Map<String, dynamic> c) =>
    {'text': c['text'], 'checksum': layoutChecksum(c['text'] as String)};

Map<String, dynamic> _opening(Map<String, dynamic> c) {
  final opening = ChapterOpening.of(c['title'] as String);
  return {
    'title': c['title'],
    'book': opening?.book,
    'number': opening?.number,
  };
}

Map<String, dynamic> _case(Map<String, dynamic> c) {
  final content = c['content'] as String;
  return {
    'id': c['id'],
    'why': c['why'],
    'content': content,
    'check': c['check'],
    'breaks': c['breaks'],
    // A block is its kind, whether a space stands above it, and its pieces.
    'blocks': [
      for (final b in pageBlocks(segmentPassage(content), content, _layout(c)))
        [
          b.kind.code,
          b.gap,
          for (final p in b.pieces) [p.segment, p.from, p.to]
        ]
    ],
  };
}
