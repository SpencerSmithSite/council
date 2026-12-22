import 'package:sqflite/sqflite.dart';

import 'user_database.dart';

/// A stretch of a passage the reader has marked.
class Highlight {
  final int id;
  final int contentUnitId;
  final bool unplaced;
  final bool needsPlacement;
  final int charStart;
  final int charEnd;

  /// A [HighlightColour] id. Held as a string so the service layer carries no
  /// dependency on Flutter's painting library.
  final String colour;

  final String quote;
  final String? sourceTitle;
  final String? unitTitle;
  final String? reference;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Highlight({
    required this.id,
    this.unplaced = false,
    this.needsPlacement = false,
    required this.contentUnitId,
    required this.charStart,
    required this.charEnd,
    required this.colour,
    required this.quote,
    this.sourceTitle,
    this.unitTitle,
    this.reference,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Highlight.fromRow(Map<String, Object?> row) => Highlight(
        id: row['id'] as int,
        unplaced: row['unplaced'] == 1,
        needsPlacement: row['unplaced'] == 2,
        contentUnitId: row['content_unit_id'] as int,
        charStart: row['char_start'] as int,
        charEnd: row['char_end'] as int,
        colour: row['colour'] as String,
        quote: row['quote'] as String,
        sourceTitle: row['source_title'] as String?,
        unitTitle: row['unit_title'] as String?,
        reference: row['reference'] as String?,
        createdAt: DateTime.parse(row['created_at'] as String),
        updatedAt: DateTime.parse(row['updated_at'] as String),
      );

  bool overlaps(int start, int end) => charStart < end && start < charEnd;

  /// This highlight at [start]–[end] instead.
  Highlight movedTo(int start, int end) => Highlight(
        id: id,
        unplaced: unplaced,
        needsPlacement: needsPlacement,
        contentUnitId: contentUnitId,
        charStart: start,
        charEnd: end,
        colour: colour,
        quote: quote,
        sourceTitle: sourceTitle,
        unitTitle: unitTitle,
        reference: reference,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );
}

/// A passage the reader wanted to write about, and what they wrote.
///
/// [quote] and [body] are separate because they answer to different owners: the
/// quote is the corpus's words and must not be edited, the body is the
/// reader's. A note may also stand alone — [contentUnitId] null — though
/// nothing in the app creates one that way yet.
class Note {
  final int id;
  final int? contentUnitId;
  final bool unplaced;
  final bool needsPlacement;
  final int? charStart;
  final int? charEnd;
  final String? quote;
  final String body;
  final String? sourceTitle;
  final String? unitTitle;
  final String? reference;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Note({
    required this.id,
    this.unplaced = false,
    this.needsPlacement = false,
    this.contentUnitId,
    this.charStart,
    this.charEnd,
    this.quote,
    required this.body,
    this.sourceTitle,
    this.unitTitle,
    this.reference,
    required this.createdAt,
    required this.updatedAt,
  });

  factory Note.fromRow(Map<String, Object?> row) => Note(
        id: row['id'] as int,
        unplaced: row['unplaced'] == 1,
        needsPlacement: row['unplaced'] == 2,
        contentUnitId: row['content_unit_id'] as int?,
        charStart: row['char_start'] as int?,
        charEnd: row['char_end'] as int?,
        quote: row['quote'] as String?,
        body: row['body'] as String,
        sourceTitle: row['source_title'] as String?,
        unitTitle: row['unit_title'] as String?,
        reference: row['reference'] as String?,
        createdAt: DateTime.parse(row['created_at'] as String),
        updatedAt: DateTime.parse(row['updated_at'] as String),
      );
}

/// Reads and writes the reader's highlights and notes.
///
/// Constructed freely wherever it is needed — it holds no state of its own and
/// the underlying connection is shared by [UserDatabase].
class AnnotationService {
  Future<Database> get _db async => UserDatabase.open();

  // ---------------------------------------------------------------- highlights

  /// Every highlight on one passage, oldest first so that later marks paint
  /// over earlier ones where they overlap.
  Future<List<Highlight>> highlightsFor(int contentUnitId) async {
    final db = await _db;
    final rows = await db.query(
      'highlights',
      where: 'unplaced != 1 AND content_unit_id = ?',
      whereArgs: [contentUnitId],
      orderBy: 'char_start, id',
    );
    return rows.map(Highlight.fromRow).toList();
  }

  /// Every highlight, most recent first.
  Future<List<Highlight>> allHighlights(
      {int limit = 500, bool? unplaced}) async {
    final db = await _db;
    final rows = await db.query('highlights',
        where: unplaced == null
            ? null
            : (unplaced ? 'unplaced = 1' : 'unplaced != 1'),
        orderBy: 'created_at DESC, id DESC',
        limit: limit);
    return rows.map(Highlight.fromRow).toList();
  }

  /// Mark [charStart]–[charEnd] in [colour], replacing whatever was already
  /// marked there.
  ///
  /// Overlapping marks are removed rather than layered. Two colours over one
  /// verse has no meaning the reader could act on, and leaving the old row
  /// behind would make "highlight, change your mind, highlight again" grow the
  /// database without ever changing what is on screen.
  ///
  /// [placeOf] says where the page shows a mark, or null for one it doesn't:
  /// the words may have moved since its offsets were stored, or left the
  /// passage, when those offsets fall on words it was never made on.
  Future<Highlight> addHighlight({
    required int contentUnitId,
    required int charStart,
    required int charEnd,
    required String colour,
    required String quote,
    String? sourceTitle,
    String? unitTitle,
    String? reference,
    (int, int)? Function(Highlight)? placeOf,
  }) async {
    final db = await _db;
    final now = DateTime.now();

    // One transaction, so the old mark goes only if the new one takes its
    // place: recolouring a verse must never end with no mark at all.
    final id = await db.transaction((txn) async {
      await _clear(txn, contentUnitId, charStart, charEnd, placeOf);

      return txn.insert('highlights', {
        'content_unit_id': contentUnitId,
        'char_start': charStart,
        'char_end': charEnd,
        'colour': colour,
        'quote': quote,
        'source_title': sourceTitle,
        'unit_title': unitTitle,
        'reference': reference,
        'created_at': now.toIso8601String(),
        'updated_at': now.toIso8601String(),
      });
    });

    return Highlight(
      id: id,
      contentUnitId: contentUnitId,
      charStart: charStart,
      charEnd: charEnd,
      colour: colour,
      quote: quote,
      sourceTitle: sourceTitle,
      unitTitle: unitTitle,
      reference: reference,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// Clear any highlight touching [charStart]–[charEnd], going by [placeOf]
  /// as [addHighlight] does. Returns how many went.
  Future<int> removeHighlightsIn({
    required int contentUnitId,
    required int charStart,
    required int charEnd,
    (int, int)? Function(Highlight)? placeOf,
  }) async {
    final db = await _db;
    return db.transaction(
        (txn) => _clear(txn, contentUnitId, charStart, charEnd, placeOf));
  }

  Future<int> _clear(Transaction txn, int contentUnitId, int charStart,
      int charEnd, (int, int)? Function(Highlight)? placeOf) async {
    final rows = await txn.query('highlights',
        where: 'unplaced != 1 AND content_unit_id = ?',
        whereArgs: [contentUnitId]);
    final touching = [
      for (final h in rows.map(Highlight.fromRow))
        if (placeOf == null ? (h.charStart, h.charEnd) : placeOf(h)
            case (final start, final end)
            when start < charEnd && charStart < end)
          h.id,
    ];
    if (touching.isEmpty) return 0;
    return txn.delete('highlights', where: 'id IN (${touching.join(', ')})');
  }

  /// Store where corrected text has moved highlights and notes to, keyed by
  /// id, in one transaction.
  ///
  /// Offsets and migration placement can change. `updated_at` is left alone: the reader did
  /// nothing, and Notes orders by it, so a note the corpus moved must not jump
  /// to the top of the list.
  Future<void> moveAnchors({
    Map<int, (int, int)> highlights = const {},
    Map<int, (int, int)> notes = const {},
    Map<int, bool> highlightPlacement = const {},
    Map<int, bool> notePlacement = const {},
  }) async {
    if (highlights.isEmpty &&
        notes.isEmpty &&
        highlightPlacement.isEmpty &&
        notePlacement.isEmpty) {
      return;
    }
    final db = await _db;
    await db.transaction((txn) async {
      for (final MapEntry(key: id, value: (start, end)) in highlights.entries) {
        await txn.update('highlights', {'char_start': start, 'char_end': end},
            where: 'id = ?', whereArgs: [id]);
      }
      for (final MapEntry(key: id, value: (start, end)) in notes.entries) {
        await txn.update('notes', {'char_start': start, 'char_end': end},
            where: 'id = ?', whereArgs: [id]);
      }
      for (final (table, placement) in [
        ('highlights', highlightPlacement),
        ('notes', notePlacement)
      ]) {
        for (final entry in placement.entries) {
          await txn.update(table, {'unplaced': entry.value ? 0 : 1},
              where: 'id = ? AND unplaced = 2', whereArgs: [entry.key]);
        }
      }
    });
  }

  Future<void> deleteHighlight(int id) async {
    final db = await _db;
    await db.delete('highlights', where: 'id = ?', whereArgs: [id]);
  }

  // --------------------------------------------------------------------- notes

  /// Every note, most recent first — which is the order the Notes screen shows
  /// them in, and the only order it offers.
  ///
  /// Ordered by [Note.updatedAt] rather than creation: a note the reader came
  /// back to and added a thought to is live again, and burying it under things
  /// merely created more recently would be wrong.
  Future<List<Note>> allNotes({int limit = 1000, bool? unplaced}) async {
    final db = await _db;
    final rows = await db.query('notes',
        where: unplaced == null
            ? null
            : (unplaced ? 'unplaced = 1' : 'unplaced != 1'),
        orderBy: 'updated_at DESC, id DESC',
        limit: limit);
    return rows.map(Note.fromRow).toList();
  }

  Future<List<Note>> notesFor(int contentUnitId) async {
    final db = await _db;
    final rows = await db.query(
      'notes',
      where: 'unplaced != 1 AND content_unit_id = ?',
      whereArgs: [contentUnitId],
      orderBy: 'updated_at DESC, id DESC',
    );
    return rows.map(Note.fromRow).toList();
  }

  Future<int> countNotes() async {
    final db = await _db;
    return Sqflite.firstIntValue(
            await db.rawQuery('SELECT COUNT(*) FROM notes')) ??
        0;
  }

  Future<Note> createNote({
    int? contentUnitId,
    int? charStart,
    int? charEnd,
    String? quote,
    String body = '',
    String? sourceTitle,
    String? unitTitle,
    String? reference,
    bool unplaced = false,
    bool needsPlacement = false,
  }) async {
    final db = await _db;
    final now = DateTime.now();
    final values = {
      'content_unit_id': contentUnitId,
      'char_start': charStart,
      'char_end': charEnd,
      'quote': quote,
      'body': body,
      if (unplaced || needsPlacement) 'unplaced': unplaced ? 1 : 2,
      'source_title': sourceTitle,
      'unit_title': unitTitle,
      'reference': reference,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    };
    final id = await db.insert('notes', values);
    return Note.fromRow({...values, 'id': id});
  }

  /// Stores [body], and says whether the note was there to store it in.
  Future<bool> updateNoteBody(int id, String body) async {
    final db = await _db;
    final changed = await db.update(
      'notes',
      {'body': body, 'updated_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
    return changed > 0;
  }

  Future<void> deleteNote(int id) async {
    final db = await _db;
    await db.delete('notes', where: 'id = ?', whereArgs: [id]);
  }
}
