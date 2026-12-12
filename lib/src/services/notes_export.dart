import 'annotation_service.dart';
import 'bookmark_service.dart';

/// Everything the reader has written, marked and kept, as one Markdown file.
///
/// Notes, highlights and bookmarks live only on the device, and nothing syncs
/// them, so this file is the reader's way to keep a copy, move to another
/// device by hand, or paste their notes into something else. It is written to
/// be read as plain text as much as rendered: a heading per passage, its work
/// and date in one italic line, the corpus's words as a quotation and the
/// reader's own words as they typed them.
///
/// The Apple app builds the same file in
/// `CouncilCore/UserData/NotesExport.swift`; both are held to
/// `shared/golden/export/export.json` (`test/notes_export_golden_test.dart`,
/// `NotesExportGoldenTests`), so a file exported on one platform reads the
/// same as one exported on another.
///
/// The lists are written in the order given: callers pass them as the Notes
/// screen and Bookmarks list show them, most recent first.
String notesMarkdown({
  required List<Note> notes,
  required List<Highlight> highlights,
  required List<Bookmark> bookmarks,
  required DateTime exportedAt,
}) {
  final out = StringBuffer('# Council notes\n\n');

  final counts = [
    if (notes.isNotEmpty) _count(notes.length, 'note', 'notes'),
    if (highlights.isNotEmpty)
      _count(highlights.length, 'highlight', 'highlights'),
    if (bookmarks.isNotEmpty) _count(bookmarks.length, 'bookmark', 'bookmarks'),
  ];
  if (counts.isEmpty) {
    out.write('Exported ${exportDate(exportedAt)}. Nothing has been written, '
        'highlighted or bookmarked yet.\n');
    return out.toString();
  }
  out.write('Exported ${exportDate(exportedAt)}: ${_list(counts)}.\n');

  if (notes.isNotEmpty) {
    out.write('\n## Notes\n');
    for (final note in notes) {
      final edited = _sameDay(note.createdAt, note.updatedAt)
          ? null
          : 'edited ${exportDate(note.updatedAt)}';
      _entry(
        out,
        heading: _heading(
            [note.reference, note.unitTitle, note.sourceTitle], 'Note'),
        source: note.sourceTitle,
        details: [exportDate(note.createdAt), if (edited != null) edited],
        quote: note.quote,
        body: note.body,
      );
    }
  }

  if (highlights.isNotEmpty) {
    out.write('\n## Highlights\n');
    for (final highlight in highlights) {
      _entry(
        out,
        heading: _heading(
            [highlight.reference, highlight.unitTitle, highlight.sourceTitle],
            'Highlight'),
        source: highlight.sourceTitle,
        details: [
          if (highlight.colour.trim().isNotEmpty)
            _colourLabel(highlight.colour.trim()),
          exportDate(highlight.createdAt),
        ],
        quote: highlight.quote,
      );
    }
  }

  if (bookmarks.isNotEmpty) {
    out.write('\n## Bookmarks\n');
    for (final bookmark in bookmarks) {
      _entry(
        out,
        heading: _heading([bookmark.title, bookmark.source], 'Bookmark'),
        source: bookmark.source,
        details: [exportDate(bookmark.addedAt)],
        quote: bookmark.preview,
      );
    }
  }

  return out.toString();
}

/// The name offered for the file: `Council notes 2026-12-12.md`.
String notesExportFilename(DateTime exportedAt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Council notes ${exportedAt.year}-${two(exportedAt.month)}-'
      '${two(exportedAt.day)}.md';
}

/// "12 December 2026". Spelled out rather than numeric, so a file read in
/// another country isn't misread, and the same in both apps whatever the
/// device's language.
String exportDate(DateTime when) =>
    '${when.day} ${_months[when.month - 1]} ${when.year}';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

void _entry(
  StringBuffer out, {
  required String heading,
  required String? source,
  required List<String> details,
  String? quote,
  String? body,
}) {
  out.write('\n### ${_inline(heading)}\n\n');

  // The work is left out of the line under the heading when the heading
  // already is the work (a note on a passage with no title of its own).
  final work = (source ?? '').trim();
  final meta = [
    if (work.isNotEmpty && work != heading) _inline(work),
    ...details,
  ];
  out.write('*${meta.join(' · ')}*\n');

  final quoted = _clean(quote ?? '');
  if (quoted.isNotEmpty) {
    out.write('\n');
    for (final line in quoted.split('\n')) {
      final text = _inline(line.trimRight());
      out.write(text.isEmpty ? '>\n' : '> $text\n');
    }
  }

  // The reader's own words go in as they wrote them: they may well have
  // written Markdown on purpose, and escaping it would print their asterisks.
  final written = _clean(body ?? '');
  if (written.isNotEmpty) out.write('\n$written\n');
}

/// The first of [candidates] with any text, else [fallback].
String _heading(List<String?> candidates, String fallback) {
  for (final candidate in candidates) {
    final text = (candidate ?? '').trim();
    if (text.isNotEmpty) return text.replaceAll(_whitespace, ' ');
  }
  return fallback;
}

/// A run of the characters Dart's `String.trim` treats as white space, spelled
/// out so the Swift port can use exactly the same set.
final _whitespace = RegExp(
    '[\u0009-\u000D\u0020\u0085\u00A0\u1680\u2000-\u200A\u2028\u2029'
    '\u202F\u205F\u3000\uFEFF]+');

/// Line endings made `\n`, and blank lines and spaces at either end gone.
String _clean(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();

/// The corpus's words made safe to print as Markdown without changing how
/// they read: the characters that would turn into emphasis or code are
/// escaped, and so is a line that would otherwise begin a heading, quotation,
/// list or table. Brackets are left alone: a bare `[1]` is not a link, and
/// footnote markers are common in the texts.
String _inline(String text) {
  final escaped = text.replaceAllMapped(
      RegExp(r'[\\`*_<]'), (match) => '\\${match[0]}');
  final leading = RegExp(r'^([ \t]*)([#>+\-=|])').firstMatch(escaped);
  if (leading == null) return escaped;
  return '${leading[1]}\\${escaped.substring(leading[1]!.length)}';
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _count(int n, String one, String many) => n == 1 ? '1 $one' : '$n $many';

/// "a", "a and b", "a, b and c".
String _list(List<String> items) {
  if (items.length == 1) return items.single;
  return '${items.sublist(0, items.length - 1).join(', ')} and ${items.last}';
}

/// The colour's name, as the reader picked it: the stored id capitalised,
/// which is each colour's label, and still says something for an id written
/// by a later version that this build doesn't know.
String _colourLabel(String id) => id[0].toUpperCase() + id.substring(1);
