import 'dart:convert';
import 'dart:io';

import 'package:council/src/services/annotation_service.dart';
import 'package:council/src/services/bookmark_service.dart';
import 'package:council/src/services/notes_export.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Markdown file `notesMarkdown` writes for every case in
/// `shared/golden/export/export.json`.
///
/// The Apple app builds the same file in CouncilCore's `NotesExport` and checks
/// itself against this fixture in `NotesExportGoldenTests`, so an export reads
/// the same whichever device it came from.
///
/// The fixture carries its inputs: notes and highlights as rows of the user
/// database, bookmarks as stored in preferences. After an intended change to
/// the file's layout, rewrite the outputs with
///
///     flutter test test/notes_export_golden_test.dart --dart-define=UPDATE_GOLDENS=true
void main() {
  const update = bool.fromEnvironment('UPDATE_GOLDENS');
  const path = 'shared/golden/export/export.json';

  final golden =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  final cases = (golden['cases'] as List).cast<Map<String, dynamic>>();

  String build(Map<String, dynamic> c) => notesMarkdown(
        notes: [
          for (final row in c['notes'] as List)
            Note.fromRow((row as Map).cast<String, Object?>()),
        ],
        highlights: [
          for (final row in c['highlights'] as List)
            Highlight.fromRow((row as Map).cast<String, Object?>()),
        ],
        bookmarks: [
          for (final entry in c['bookmarks'] as List)
            Bookmark.fromJson((entry as Map).cast<String, dynamic>()),
        ],
        exportedAt: DateTime.parse(c['exportedAt'] as String),
      );

  if (update) {
    test('rewrite $path', () {
      final fixture = {
        'comment': 'Inputs: notes and highlights as user-database rows, '
            'bookmarks as stored in preferences, timestamps in the local '
            'format both apps write. Outputs (markdown) written by '
            'test/notes_export_golden_test.dart '
            '(--dart-define=UPDATE_GOLDENS=true) from '
            'lib/src/services/notes_export.dart. Checked by that test and by '
            'apple/CouncilCore NotesExportGoldenTests.',
        'cases': [
          for (final c in cases)
            {
              'id': c['id'],
              'why': c['why'],
              'exportedAt': c['exportedAt'],
              'notes': c['notes'],
              'highlights': c['highlights'],
              'bookmarks': c['bookmarks'],
              'filename': notesExportFilename(
                  DateTime.parse(c['exportedAt'] as String)),
              'markdown': build(c),
            },
        ],
      };
      File(path).writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(fixture)}\n');
    });
    return;
  }

  test('case ids are unique and every case has its output', () {
    final ids = cases.map((c) => c['id']).toList();
    expect(ids.toSet(), hasLength(ids.length));
    for (final c in cases) {
      expect(c['markdown'], isA<String>(),
          reason: '${c['id']} has no output; regenerate with '
              '--dart-define=UPDATE_GOLDENS=true');
    }
  });

  group('notes export golden', () {
    for (final c in cases) {
      test(c['id'] as String, () {
        expect(build(c), c['markdown']);
        expect(notesExportFilename(DateTime.parse(c['exportedAt'] as String)),
            c['filename']);
      });
    }
  });
}
