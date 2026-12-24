import 'package:council/src/reader/annotation_anchors.dart';
import 'package:council/src/reader/passage_segments.dart';
import 'package:council/src/services/annotation_service.dart';
import 'package:council/src/services/user_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Highlights and notes, against a real SQLite.
///
/// In memory rather than on disk, but the same engine and the same schema the
/// app ships — which is the point: this is the layer that has to survive the
/// app being closed, and testing it against a stand-in would prove nothing
/// about that.
void main() {
  late Database db;
  late AnnotationService annotations;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await UserDatabase.useForTesting(db);
    annotations = AnnotationService();
  });

  tearDown(() async {
    UserDatabase.resetForTesting();
    await db.close();
  });

  // Corrected text moves a highlight's words; reading it for painting finds
  // them again, stores the new place, and leaves the note's updated_at alone.
  // A highlight whose words are gone isn't painted but is kept.
  test('anchored highlights follow corrected text', () async {
    const before = 'Set this page as your start page.\n\n'
        'The first paragraph , short.\n\nThe marked one.';
    const after = 'The first paragraph, short.\n\nThe marked one.';
    final old = segmentPassage(before);
    final marked = old.segments[2];
    final gone = old.segments[0];
    final kept = await annotations.addHighlight(
        contentUnitId: 7,
        charStart: marked.start,
        charEnd: marked.end,
        colour: 'yellow',
        quote: 'The marked one.');
    await annotations.addHighlight(
        contentUnitId: 7,
        charStart: gone.start,
        charEnd: gone.end,
        colour: 'blue',
        quote: 'Set this page as your start page.');
    final note = await annotations.createNote(
        contentUnitId: 7,
        charStart: marked.start,
        charEnd: marked.end,
        quote: 'The marked one.',
        body: 'Mine');

    Future<List<Highlight>> paint() => anchoredHighlights(annotations,
        contentUnitId: 7, passage: segmentPassage(after), content: after);

    final painted = await paint();
    expect(painted.map((h) => h.id), [kept.id]);
    expect([painted.single.charStart, painted.single.charEnd], [29, 44]);

    final stored = await annotations.highlightsFor(7);
    expect(stored, hasLength(2), reason: 'the lost highlight is still there');
    final moved = stored.singleWhere((h) => h.id == kept.id);
    expect([moved.charStart, moved.charEnd], [29, 44]);
    final movedNote = (await annotations.notesFor(7)).single;
    expect([movedNote.charStart, movedNote.charEnd], [29, 44]);
    expect(movedNote.updatedAt, note.updatedAt);

    // Settled: a second read finds everything where it was left.
    final again = await paint();
    expect(again.map((h) => [h.id, h.charStart, h.charEnd]), [
      [kept.id, 29, 44]
    ]);
  });

  test('a corrected verse is found by the number in its reference', () async {
    const after = '1. Let them confesse before the Lord his kindnesse.\n'
        '2. For he satisfied the thirstie soule.\n'
        '3. Let them confesse before the Lord his kindnesse.';
    final verse = segmentPassage(after).segments[2];
    // As the text read before: both ends of the verse were misprinted.
    const quote = 'Let the confesse before the Lord his kindnes.';
    final highlight = await annotations.addHighlight(
        contentUnitId: 7,
        charStart: 88,
        charEnd: 136,
        colour: 'yellow',
        quote: quote,
        reference: 'Psalms 107:3');
    await annotations.createNote(
        contentUnitId: 7,
        charStart: 88,
        charEnd: 136,
        quote: quote,
        reference: 'Psalms 107:3',
        body: 'Mine');

    final painted = await anchoredHighlights(annotations,
        contentUnitId: 7, passage: segmentPassage(after), content: after);

    expect(painted.map((h) => [h.id, h.charStart, h.charEnd]), [
      [highlight.id, verse.start, verse.end]
    ]);
    final note = (await annotations.notesFor(7)).single;
    expect([note.charStart, note.charEnd], [verse.start, verse.end]);

    // Settled: a second read finds both in place and moves nothing.
    final again = await anchoredHighlights(annotations,
        contentUnitId: 7, passage: segmentPassage(after), content: after);
    expect(again.map((h) => [h.id, h.charStart, h.charEnd]), [
      [highlight.id, verse.start, verse.end]
    ]);
    final settled = (await annotations.notesFor(7)).single;
    expect([settled.charStart, settled.charEnd], [verse.start, verse.end]);
  });

  // A recolour is a delete and an insert. If the second fails, the first must
  // not stand, or changing a colour could lose the mark.
  test('a recolour that fails leaves the old mark', () async {
    await annotations.addHighlight(
        contentUnitId: 7,
        charStart: 0,
        charEnd: 10,
        colour: 'yellow',
        quote: 'a quotation');
    await db.execute("CREATE TRIGGER full BEFORE INSERT ON highlights "
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END");

    await expectLater(
        annotations.addHighlight(
            contentUnitId: 7,
            charStart: 0,
            charEnd: 10,
            colour: 'blue',
            quote: 'a quotation'),
        throwsA(isA<DatabaseException>()));
    expect((await annotations.highlightsFor(7)).single.colour, 'yellow');
  });

  group('highlights', () {
    Future<void> mark(int start, int end, String colour) => annotations
        .addHighlight(
          contentUnitId: 23558,
          charStart: start,
          charEnd: end,
          colour: colour,
          quote: 'In the beginning',
          unitTitle: 'Genesis 1',
          reference: 'Genesis 1:1',
        )
        .then((_) {});

    test('round-trips', () async {
      await mark(0, 57, 'yellow');
      final stored = await annotations.highlightsFor(23558);
      expect(stored, hasLength(1));
      expect(stored.single.colour, 'yellow');
      expect(stored.single.reference, 'Genesis 1:1');
    });

    test('re-colouring replaces rather than layers', () async {
      // Two colours over one verse has no meaning the reader could act on, and
      // leaving the old row would grow the file on every change of mind.
      await mark(0, 57, 'yellow');
      await mark(0, 57, 'green');

      final stored = await annotations.highlightsFor(23558);
      expect(stored, hasLength(1));
      expect(stored.single.colour, 'green');
    });

    test('an overlapping mark clears what it covers', () async {
      await mark(0, 57, 'yellow');
      await mark(40, 120, 'blue');

      final stored = await annotations.highlightsFor(23558);
      expect(stored, hasLength(1));
      expect(stored.single.charStart, 40);
    });

    test('a mark that does not overlap is left alone', () async {
      await mark(0, 57, 'yellow');
      await mark(100, 160, 'blue');
      expect(await annotations.highlightsFor(23558), hasLength(2));
    });

    test('removal is by range, not by id', () async {
      await mark(0, 57, 'yellow');
      final removed = await annotations.removeHighlightsIn(
          contentUnitId: 23558, charStart: 10, charEnd: 20);
      expect(removed, 1);
      expect(await annotations.highlightsFor(23558), isEmpty);
    });

    test('removal goes by where the page shows a mark', () async {
      await mark(0, 57, 'yellow');
      (int, int)? moved(Highlight h) => (100, 157);
      expect(
          await annotations.removeHighlightsIn(
              contentUnitId: 23558, charStart: 0, charEnd: 57, placeOf: moved),
          0);
      expect(
          await annotations.removeHighlightsIn(
              contentUnitId: 23558,
              charStart: 100,
              charEnd: 120,
              placeOf: (_) => null),
          0);
      expect(
          await annotations.removeHighlightsIn(
              contentUnitId: 23558,
              charStart: 100,
              charEnd: 120,
              placeOf: moved),
          1);
    });

    test('highlights are scoped to their passage', () async {
      await mark(0, 57, 'yellow');
      expect(await annotations.highlightsFor(99999), isEmpty);
    });
  });

  group('notes', () {
    test('newest first, by when they were last written in', () async {
      final first = await annotations.createNote(
          contentUnitId: 1, body: 'first', quote: 'a');
      await annotations.createNote(
          contentUnitId: 2, body: 'second', quote: 'b');

      // Coming back to an older note makes it live again; it should not stay
      // buried under something merely created more recently.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await annotations.updateNoteBody(first.id, 'first, revisited');

      final notes = await annotations.allNotes();
      expect(notes.map((n) => n.body).toList(), ['first, revisited', 'second']);
    });

    test('the quotation survives editing the body', () async {
      final note = await annotations.createNote(
        contentUnitId: 546,
        quote: 'We believe and confess…',
        reference: 'Of the Holy Scripture',
        body: '',
      );
      await annotations.updateNoteBody(note.id, 'Compare with Trent.');

      final stored = (await annotations.notesFor(546)).single;
      expect(stored.quote, 'We believe and confess…');
      expect(stored.body, 'Compare with Trent.');
      expect(stored.reference, 'Of the Holy Scripture');
    });

    test('deleting one leaves the rest', () async {
      final note = await annotations.createNote(body: 'gone');
      await annotations.createNote(body: 'kept');
      await annotations.deleteNote(note.id);

      expect(await annotations.countNotes(), 1);
      expect((await annotations.allNotes()).single.body, 'kept');
    });
  });
}
