/// Finding a saved highlight or note again after the passage's text changed.
///
/// Highlights and notes are stored as UTF-16 offsets into a content unit, and
/// the corpus can correct a unit's text in place, keeping its id
/// (`tools/correct_in_place.py`). Corpus v19 did that to 27,109 units: stray
/// spaces closed up, web-page footers and proof-text lists dropped, lines
/// Heidelberg had lost restored. The offsets stay as they were, so without
/// this a highlight slides onto the wrong words by however much text was
/// removed in front of it.
///
/// Every annotation also keeps its quote, the words it was made on, and that
/// is what this goes by. The comparison ignores everything but letters:
/// spacing, punctuation and digits are exactly what such corrections touch,
/// and digits also take verse numbers out of the comparison, which a quote
/// never includes but a verse's span does. Where the letters are unchanged
/// (all but 91 of v19's units) the quote is found exactly. Where words were
/// changed too, the first and last few dozen letters are looked for instead.
///
/// A mark made on numbered verses has something surer. Its reference names them
/// ("John 8:4–6"), and a correction in place never renumbers a verse, so those
/// verses are looked at before anything else, and taken unless they no longer
/// have even half of the quote in common. However much was corrected, and
/// wherever in the selection, the mark stays on its verses and off a refrain
/// that reads the same a few verses away.
///
/// The result is always whole segments, as the reader makes them: a highlight
/// covers verses or sentences, never half of one.
///
/// The Apple app ports this as `AnnotationAnchors` in CouncilCore and both are
/// held to `shared/golden/anchors/anchors.json`.
library;

import '../services/annotation_service.dart';
import 'passage_segments.dart';

/// Where an annotation belongs in a passage as it now reads.
sealed class Anchor {
  const Anchor();
}

/// Its stored offsets still cover its quote. Nothing to do.
class AnchorInPlace extends Anchor {
  const AnchorInPlace();

  @override
  String toString() => 'AnchorInPlace()';
}

/// Its quote is now at [start]–[end]: store those instead.
class AnchorMoved extends Anchor {
  final int start;
  final int end;
  const AnchorMoved(this.start, this.end);

  @override
  bool operator ==(Object other) =>
      other is AnchorMoved && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'AnchorMoved($start, $end)';
}

/// Its quote is no longer in the passage, or never could be looked for. Its
/// offsets would mark words it was never made on, so it isn't painted; the
/// stored row, quote and all, is left alone.
class AnchorLost extends Anchor {
  const AnchorLost();

  @override
  String toString() => 'AnchorLost()';
}

/// The first and last letters looked for when the quote as a whole is no
/// longer in the passage: 32, or for a quote of fewer than 64 letters half of
/// it (at least 12), so that a short line with one word corrected in its
/// middle ("What is the forbidden in the Fifth Commandment?" made "What is
/// forbidden…") is still found by the half that wasn't touched.
int _edgeLength(int total) =>
    total >= 64 ? 32 : (total ~/ 2 < 12 ? 12 : total ~/ 2);

/// A passage's text as the anchor search sees it: its letters, each with
/// where it sits in the text.
class _Letters {
  final List<int> units;
  final List<int> at;
  const _Letters(this.units, this.at);

  int get length => units.length;

  factory _Letters.of(String text, [int from = 0, int? to]) {
    final end = to ?? text.length;
    final units = <int>[];
    final at = <int>[];
    for (var i = from; i < end; i++) {
      final unit = text.codeUnitAt(i);
      if (_isLetter(unit)) {
        units.add(unit);
        at.add(i);
      }
    }
    return _Letters(units, at);
  }

  /// How many letters come before [offset].
  int countBefore(int offset) {
    var low = 0;
    var high = at.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (at[mid] < offset) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}

/// Whether a UTF-16 code unit is kept for comparison.
///
/// ASCII letters, and above U+00BF everything but the blocks of punctuation and
/// symbols (U+2000–U+2BFF: dashes, curly quotes, the ellipsis, arrows; CJK
/// punctuation; the small and full-width forms' punctuation; the BOM) and
/// `×` `÷`. Decided by code unit alone, with no Unicode tables, so that Dart
/// and Swift can't disagree; both halves of a surrogate pair are kept.
bool _isLetter(int unit) {
  if (unit < 0x80) {
    return (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A);
  }
  if (unit < 0xC0) return false;
  if (unit == 0xD7 || unit == 0xF7) return false;
  if (unit >= 0x2000 && unit <= 0x2BFF) return false;
  if (unit >= 0x3000 && unit <= 0x303F) return false;
  if (unit >= 0xFE10 && unit <= 0xFE1F) return false;
  if (unit >= 0xFE30 && unit <= 0xFE6F) return false;
  if (unit == 0xFEFF) return false;
  if (unit >= 0xFF00 && unit <= 0xFF20) return false;
  return true;
}

/// The quote's letters, in the pieces a gap divides it into.
///
/// `quoteFor` marks a gap in a selection with `… `, and the verses it skipped
/// sit between the pieces in the passage. Every `…` is a cut, including one
/// that is the text's own: a cut only lets the pieces be further apart, and
/// contiguous text still matches.
List<List<int>> _pieces(String quote) {
  final pieces = <List<int>>[];
  var current = <int>[];
  for (var i = 0; i < quote.length; i++) {
    final unit = quote.codeUnitAt(i);
    if (unit == 0x2026) {
      if (current.isNotEmpty) pieces.add(current);
      current = <int>[];
    } else if (_isLetter(unit)) {
      current.add(unit);
    }
  }
  if (current.isNotEmpty) pieces.add(current);
  return pieces;
}

/// Whether [needle] sits in [hay] at [at].
bool _matchesAt(List<int> hay, List<int> needle, int at) {
  if (at < 0 || at + needle.length > hay.length) return false;
  for (var i = 0; i < needle.length; i++) {
    if (hay[at + i] != needle[i]) return false;
  }
  return true;
}

/// Every place [needle] starts in [hay], in order.
List<int> _occurrences(List<int> hay, List<int> needle) {
  final found = <int>[];
  if (needle.isEmpty) return found;
  final last = hay.length - needle.length;
  final first = needle[0];
  for (var i = 0; i <= last; i++) {
    if (hay[i] == first && _matchesAt(hay, needle, i)) found.add(i);
  }
  return found;
}

/// The first place at or after [from] that [needle] starts in [hay], or -1.
int _indexOf(List<int> hay, List<int> needle, int from) {
  final last = hay.length - needle.length;
  for (var i = from; i <= last; i++) {
    if (_matchesAt(hay, needle, i)) return i;
  }
  return -1;
}

/// The verses [reference] names in the passage titled [title]: the numbers after
/// the title and a colon, which is how `referenceFor` puts them, or with no
/// title to go by, after the last colon. A reference that is only the title
/// names none, and neither does one that begins with another title.
List<int> _versesIn(String? reference, String? title) {
  if (reference == null) return const [];
  final unit = title?.trim() ?? '';
  if (unit.isEmpty) return _verseNumbers(reference);
  if (!reference.startsWith('$unit:')) return const [];
  final verses = reference.substring(unit.length + 1);
  return verses.contains(':') ? const [] : _verseNumbers(verses);
}

/// The verse numbers a reference ends in, as `referenceFor` writes them
/// (`Genesis 1:4–6, 9`); empty when it names none. `referenceFor` only ever
/// counts up, so a list that doesn't isn't one of its own and names none.
List<int> _verseNumbers(String reference) {
  final match = _versesAtEnd.firstMatch(reference);
  if (match == null) return const [];
  final numbers = <int>[];
  for (final part in match.group(1)!.split(', ')) {
    final ends = part.split('\u2013').map(int.parse).toList();
    if (ends.last < ends.first) return const [];
    if (numbers.isNotEmpty && ends.first <= numbers.last) return const [];
    for (var n = ends.first; n <= ends.last; n++) {
      numbers.add(n);
    }
  }
  return numbers;
}

final RegExp _versesAtEnd = RegExp(
    r'(?:^|:)([0-9]{1,3}(?:\u2013[0-9]{1,3})?(?:, [0-9]{1,3}(?:\u2013[0-9]{1,3})?)*)$');

/// Whether [now] could be [then] after corrections: at least half of the runs
/// of three letters in the shorter are in the other too.
///
/// Counting runs rather than lining the two up means it doesn't matter where
/// the corrections are, how many verses apart, or whether a note was taken out
/// as well. One wrong letter costs three runs. Measured on the Geneva Bible:
/// its corrected verses keep 85% or more, verses with one letter in twelve
/// spoilt 76%, and a neighbouring verse has 20% at the median.
///
/// Any few words have most of their runs somewhere in a long enough text, so
/// where one is more than twice the other only that much of its beginning, or
/// of its end, is looked at: what a cut or an added note would leave.
bool _reads(List<int> now, List<int> then) {
  final (shorter, longer) =
      now.length < then.length ? (now, then) : (then, now);
  final most = shorter.length * 2;
  if (longer.length <= most) return _sharesHalf(shorter, longer);
  return _sharesHalf(shorter, longer.sublist(0, most)) ||
      _sharesHalf(shorter, longer.sublist(longer.length - most));
}

bool _sharesHalf(List<int> shorter, List<int> longer) =>
    shorter.length > 2 && _shared(shorter, longer) * 2 >= shorter.length - 2;

/// Whether at least three quarters of the runs of three letters in the longer
/// of the two are in the other: [_reads], but for all of both.
bool _readsClosely(List<int> now, List<int> then) {
  final longer = now.length < then.length ? then.length : now.length;
  return _shared(now, then) * 4 >= (longer - 2) * 3;
}

/// How many runs of three letters [a] and [b] have in common.
int _shared(List<int> a, List<int> b) {
  int run(List<int> of, int i) => of[i] << 32 | of[i + 1] << 16 | of[i + 2];
  final left = <int, int>{};
  for (var i = 0; i < b.length - 2; i++) {
    left.update(run(b, i), (n) => n + 1, ifAbsent: () => 1);
  }
  var shared = 0;
  for (var i = 0; i < a.length - 2; i++) {
    final key = run(a, i);
    final n = left[key] ?? 0;
    if (n == 0) continue;
    left[key] = n - 1;
    shared++;
  }
  return shared;
}

/// Whether [pieces] make up [hay] from end to end: the first at its start,
/// the last at its end, and the rest in order between them.
bool _fills(List<int> hay, List<List<int>> pieces) {
  final first = pieces.first;
  final last = pieces.last;
  if (pieces.length == 1) {
    return hay.length == first.length && _matchesAt(hay, first, 0);
  }
  final lastAt = hay.length - last.length;
  if (lastAt < first.length) return false;
  if (!_matchesAt(hay, first, 0) || !_matchesAt(hay, last, lastAt)) {
    return false;
  }
  var end = first.length;
  for (final piece in pieces.sublist(1, pieces.length - 1)) {
    final next = _indexOf(hay, piece, end);
    if (next < 0 || next + piece.length > lastAt) return false;
    end = next + piece.length;
  }
  return true;
}

/// The anchoring of every annotation on one passage. Build one per passage
/// and ask it about each annotation: the passage's letters are read once, the
/// first time one has to be looked for.
class PassageAnchors {
  final SegmentedPassage passage;
  final String content;
  _Letters? _letters;

  PassageAnchors(this.passage, this.content);

  _Letters get _all => _letters ??= _Letters.of(content);

  /// Where the annotation stored at [start]–[end] with [quote] belongs now.
  /// [reference] is the citation stored with it and [title] the title of the
  /// passage it was made on, if there are any.
  ///
  /// A quote with no letters in it can't be looked for. Its offsets are kept
  /// while they still fall within the passage and cover a segment, as they
  /// were before any of this existed.
  Anchor locate(int start, int end, String? quote,
      {String? reference, String? title}) {
    final pieces = _pieces(quote ?? '');
    if (pieces.isEmpty) {
      final valid = start >= 0 &&
          start < end &&
          end <= content.length &&
          passage.segments.any((s) => s.overlaps(start, end));
      return valid ? const AnchorInPlace() : const AnchorLost();
    }

    // The reference before the offsets: words that read the same can have come
    // to stand exactly where the mark was. But a mark that takes in anything
    // without a number has only a title for a reference, and any numbers in
    // that are the title's own.
    final exact = _inPlace(start, end, pieces);
    if (exact &&
        passage.segments
            .any((s) => s.number == null && s.start >= start && s.end <= end)) {
      return const AnchorInPlace();
    }
    var snapped =
        _byVerse(_versesIn(reference, title), start, end, pieces, exact: exact);
    if (snapped == null) {
      if (exact) return const AnchorInPlace();
      final region = _search(start, end, pieces);
      if (region == null) return const AnchorLost();
      snapped = _snap(region.$1, region.$2);
    }
    if (snapped == null) return const AnchorLost();
    if (snapped.$1 == start && snapped.$2 == end) return const AnchorInPlace();
    return AnchorMoved(snapped.$1, snapped.$2);
  }

  /// Whether [start]–[end] is still a run of whole segments holding the
  /// quote's letters. The common case, so it reads only the span.
  ///
  /// Both are needed. Letters alone would accept a short quote ("John
  /// 12:36-41") that a correction has slid the span onto another "John" in
  /// the next paragraph; and segment boundaries alone are what the old
  /// offsets no longer mean.
  bool _inPlace(int start, int end, List<List<int>> pieces) {
    if (start < 0 || end > content.length || start >= end) return false;
    final segments = passage.segments;
    if (!segments.any((s) => s.start == start) ||
        !segments.any((s) => s.end == end)) {
      return false;
    }
    return _fills(_Letters.of(content, start, end).units, pieces);
  }

  /// The verses [reference] names, from the start of the first on the page to
  /// the end of the last, if the passage has each of them once and together
  /// they still read as the quote could.
  ///
  /// Every mark's reference is written with its quote, from the same verses, so
  /// they should never disagree. If they do, the quote decides: where it still
  /// stands ([exact]), where it stands whole across some of these verses, or
  /// where it stands whole elsewhere, if these verses have less than three
  /// quarters of it. Verses that have more keep the mark: they were corrected,
  /// and the other place is a refrain that reads as they used to.
  (int, int)? _byVerse(
      List<int> named, int start, int end, List<List<int>> pieces,
      {required bool exact}) {
    final numbers = named.toSet();
    if (numbers.isEmpty) return null;
    final verses =
        passage.segments.where((s) => numbers.contains(s.number)).toList();
    // As many as were named, and none named twice: each once.
    if (verses.length != numbers.length ||
        verses.map((s) => s.number).toSet().length != numbers.length) {
      return null;
    }
    final place = (verses.first.start, verses.last.end);
    final now = [
      for (final verse in verses)
        ..._Letters.of(content, verse.start, verse.end).units,
    ];
    final then = [for (final piece in pieces) ...piece];
    if (now.length == then.length && _matchesAt(now, then, 0)) return place;
    if (exact || !_reads(now, then)) return null;

    final region = _search(start, end, pieces);
    final whole = region == null ? null : _snap(region.$1, region.$2);
    if (whole == null || !_inPlace(whole.$1, whole.$2, pieces)) return place;
    // Across only some of these verses, or past them. Not for a quote with a
    // gap whose verses have one too: between its pieces it may have stretched
    // from another refrain.
    final unbroken = pieces.length == 1 ||
        verses.last.index - verses.first.index == verses.length - 1;
    if (unbroken && whole.$1 < place.$2 && place.$1 < whole.$2) return whole;
    return _readsClosely(now, then) ? place : whole;
  }

  /// Where each segment's letters begin and end, as letter indices: the
  /// places a quote of whole segments starts and stops.
  (Set<int>, Set<int>) get _bounds => _boundsCache ??= () {
        final letters = _all;
        final starts = <int>{};
        final ends = <int>{};
        for (final segment in passage.segments) {
          final first = letters.countBefore(segment.start);
          final last = letters.countBefore(segment.end);
          if (last <= first) continue;
          starts.add(first);
          ends.add(last);
        }
        return (starts, ends);
      }();
  (Set<int>, Set<int>)? _boundsCache;

  /// The quote found elsewhere in the passage, as UTF-16 offsets of its first
  /// letter and just past its last.
  ///
  /// Every place the pieces occur in order is a candidate. One that begins
  /// where a segment's words begin and ends where a segment's words end is
  /// preferred to one that doesn't: a highlight is whole segments, so a short
  /// quote ("John 12:36-41") is the citation that stands alone, not those
  /// words in the middle of a sentence. Of those left, the one nearest where
  /// the annotation used to start and end wins, the earlier of two as near.
  (int, int)? _search(int oldStart, int oldEnd, List<List<int>> pieces) {
    final letters = _all;
    final hay = letters.units;
    final near = (letters.countBefore(oldStart), letters.countBefore(oldEnd));

    final candidates = <(int, int)>[];
    final last = pieces.last;
    for (final at in _occurrences(hay, pieces.first)) {
      if (pieces.length == 1) {
        candidates.add((at, at + last.length));
        continue;
      }
      // The pieces between the first and the last, each at its earliest. The
      // last is free to be any later occurrence, so that where it ends can be
      // judged like where the first begins.
      var end = at + pieces.first.length;
      for (final piece in pieces.sublist(1, pieces.length - 1)) {
        final next = _indexOf(hay, piece, end);
        if (next < 0) {
          end = -1;
          break;
        }
        end = next + piece.length;
      }
      if (end < 0) continue;
      for (final lastAt in _occurrences(hay, last)) {
        if (lastAt >= end) candidates.add((at, lastAt + last.length));
      }
    }

    final best = _best(candidates, near);
    if (best != null) return (letters.at[best.$1], letters.at[best.$2 - 1] + 1);
    return _searchEdges(near, pieces);
  }

  /// Of [candidates] (letter ranges), the one [_search] describes.
  (int, int)? _best(List<(int, int)> candidates, (int, int) near) {
    if (candidates.isEmpty) return null;
    final (starts, ends) = _bounds;
    (int, int)? best;
    var bestAligned = false;
    var bestDistance = 0;
    for (final candidate in candidates) {
      final aligned =
          starts.contains(candidate.$1) && ends.contains(candidate.$2);
      final distance =
          (candidate.$1 - near.$1).abs() + (candidate.$2 - near.$2).abs();
      if (best == null ||
          (aligned && !bestAligned) ||
          (aligned == bestAligned && distance < bestDistance)) {
        best = candidate;
        bestAligned = aligned;
        bestDistance = distance;
      }
    }
    return best;
  }

  /// The quote found by its opening and closing letters, for text whose words
  /// were corrected inside the quote itself.
  ///
  /// Every opening followed by a closing is a candidate, chosen between as
  /// [_search] chooses, so long as it spans between half and twice the quote's
  /// letters; anything else is something else that happens to start or end
  /// the same way. With no such pair, one of them alone is taken and the other
  /// end put the quote's length away: the opening, unless it stands inside a
  /// segment and what the closing gives has more of the quote's runs of three
  /// letters. So a paragraph that began with a stray footnote stays where it is
  /// when the note is moved away, and so does one that ended with it.
  ///
  /// A quote with a gap leaves out what was skipped, so the most it spans is
  /// judged by the letters its old offsets took in, if that is more.
  (int, int)? _searchEdges((int, int) near, List<List<int>> pieces) {
    final letters = _all;
    final hay = letters.units;
    final length = pieces.fold<int>(0, (sum, piece) => sum + piece.length);
    final before = near.$2 - near.$1;
    final span = pieces.length > 1 && before > length ? before : length;
    final firstPiece = pieces.first;
    final lastPiece = pieces.last;
    final edge = _edgeLength(length);
    final head = firstPiece.sublist(
        0, firstPiece.length < edge ? firstPiece.length : edge);
    final tail = lastPiece.sublist(
        lastPiece.length - (lastPiece.length < edge ? lastPiece.length : edge));

    final heads = _occurrences(hay, head);
    final tails = _occurrences(hay, tail);
    final pairs = <(int, int)>[];
    for (final headAt in heads) {
      for (final tailAt in tails) {
        final end = tailAt + tail.length;
        if (tailAt < headAt) continue;
        final found = end - headAt;
        if (found * 2 >= length && found <= span * 2) {
          pairs.add((headAt, end));
        }
      }
    }
    var best = _best(pairs, near);
    if (best == null) {
      final opens = _best([
        for (final headAt in heads)
          (headAt, headAt + span > hay.length ? hay.length : headAt + span)
      ], near);
      final closes = _best([
        for (final tailAt in tails)
          (
            tailAt + tail.length - span < 0 ? 0 : tailAt + tail.length - span,
            tailAt + tail.length
          )
      ], near);
      best = opens ?? closes;
      if (opens != null && closes != null && !_bounds.$1.contains(opens.$1)) {
        final quote = [for (final piece in pieces) ...piece];
        int has((int, int) range) =>
            _shared(hay.sublist(range.$1, range.$2), quote);
        if (has(closes) > has(opens)) best = closes;
      }
    }
    if (best == null) return null;
    return (letters.at[best.$1], letters.at[best.$2 - 1] + 1);
  }

  /// [start]–[end] widened to the segments it touches, as a selection of them
  /// would be stored: from the first one's start to the last one's end.
  (int, int)? _snap(int start, int end) {
    PassageSegment? first;
    PassageSegment? last;
    for (final segment in passage.segments) {
      if (!segment.overlaps(start, end)) continue;
      first ??= segment;
      last = segment;
    }
    if (first == null || last == null) return null;
    return (first.start, last.end);
  }
}

extension HighlightAnchors on PassageAnchors {
  /// Where [highlight] belongs now, by all that was stored with it.
  ///
  /// Painting a mark and choosing the marks to recolour or erase both ask
  /// here. Asked with less, the second can find a mark on another verse than
  /// the page shows it on, and take away one the reader never touched.
  Anchor locateHighlight(Highlight highlight) =>
      locate(highlight.charStart, highlight.charEnd, highlight.quote,
          reference: highlight.reference, title: highlight.unitTitle);
}

/// The highlights to paint on a passage, each where its quote now is.
///
/// Reads the passage's highlights and notes, stores any that corrected text
/// has moved (so the next open finds them in place), and leaves out any
/// highlight whose quote is gone. Run whenever a passage's highlights are
/// read: corrections arrive with the bundled corpus and with packs alike, so
/// there is no one moment to do it all at once.
Future<List<Highlight>> anchoredHighlights(
  AnnotationService annotations, {
  required int contentUnitId,
  required SegmentedPassage passage,
  required String content,
}) async {
  final highlights = await annotations.highlightsFor(contentUnitId);
  final notes = await annotations.notesFor(contentUnitId);
  final anchors = PassageAnchors(passage, content);

  final visible = <Highlight>[];
  final movedHighlights = <int, (int, int)>{};
  final highlightPlacement = <int, bool>{};
  for (final highlight in highlights) {
    final result = anchors.locateHighlight(highlight);
    if (highlight.needsPlacement) {
      highlightPlacement[highlight.id] = result is! AnchorLost;
    }
    switch (result) {
      case AnchorInPlace():
        visible.add(highlight);
      case AnchorMoved(:final start, :final end):
        visible.add(highlight.movedTo(start, end));
        movedHighlights[highlight.id] = (start, end);
      case AnchorLost():
        break;
    }
  }

  final movedNotes = <int, (int, int)>{};
  final notePlacement = <int, bool>{};
  for (final note in notes) {
    final (start, end) = (note.charStart, note.charEnd);
    // A note without offsets belongs to the whole unit.
    final result = start != null && end != null
        ? anchors.locate(start, end, note.quote,
            reference: note.reference, title: note.unitTitle)
        : null;
    if (note.needsPlacement) notePlacement[note.id] = result is! AnchorLost;
    if (result case AnchorMoved(:final start, :final end)) {
      movedNotes[note.id] = (start, end);
    }
  }

  await annotations.moveAnchors(
    highlights: movedHighlights,
    notes: movedNotes,
    highlightPlacement: highlightPlacement,
    notePlacement: notePlacement,
  );
  // Re-sorted as highlightsFor sorts, since a move can change the order.
  visible.sort((a, b) => a.charStart != b.charStart
      ? a.charStart.compareTo(b.charStart)
      : a.id.compareTo(b.id));
  return visible;
}
