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

import 'dart:math';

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

/// A run of whole segments a quote may be on, as letter indices, and whether
/// the quote's words begin and end where theirs do.
class _Place {
  final int start;
  final int end;
  final bool opens;
  final bool closes;
  const _Place(this.start, this.end, {this.opens = false, this.closes = false});

  bool get aligned => opens && closes;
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
  var endA = a.length - 2;
  var endB = b.length - 2;
  // The same runs at the start of both, and at the end, are in common however
  // the rest falls, so only what lies between them has to be counted. A
  // correction is a few words, and the mark it is in can be a chapter.
  var from = 0;
  while (from < endA && from < endB && run(a, from) == run(b, from)) {
    from++;
  }
  var shared = from;
  while (endA > from && endB > from && run(a, endA - 1) == run(b, endB - 1)) {
    endA--;
    endB--;
    shared++;
  }
  final left = <int, int>{};
  for (var i = from; i < endB; i++) {
    left.update(run(b, i), (n) => n + 1, ifAbsent: () => 1);
  }
  for (var i = from; i < endA; i++) {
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
      snapped = _search(start, end, pieces);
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

    // Only where all of it stands: found by its parts, it stands whole nowhere,
    // and looking for the parts of a long quote is most of the work here.
    final whole = _search(start, end, pieces, inParts: false);
    if (whole == null || !_inPlace(whole.$1, whole.$2, pieces)) return place;
    // Across only some of these verses, or past them. Not for a quote with a
    // gap whose verses have one too: between its pieces it may have stretched
    // from another refrain.
    final unbroken = pieces.length == 1 ||
        verses.last.index - verses.first.index == verses.length - 1;
    if (unbroken && whole.$1 < place.$2 && place.$1 < whole.$2) return whole;
    return _readsClosely(now, then) ? place : whole;
  }

  /// Each segment that has letters, as letter indices: where its own begin and
  /// where they end, in the order of the page.
  List<(int, int)> get _spans => _spansCache ??= [
        for (final segment in _lettered)
          (_all.countBefore(segment.start), _all.countBefore(segment.end)),
      ];
  List<(int, int)>? _spansCache;

  /// The segments that have letters.
  late final List<PassageSegment> _lettered = [
    for (final segment in passage.segments)
      if (_all.countBefore(segment.start) < _all.countBefore(segment.end))
        segment,
  ];

  /// The first segment that ends after the letter at [at], or as many as there
  /// are when none does.
  int _segmentAt(int at) {
    var low = 0;
    var high = _spans.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_spans[mid].$2 <= at) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }

  /// The letters [from]–[to] as the segments they touch, or null when they
  /// touch none.
  _Place? _place(int from, int to) {
    final first = _segmentAt(from);
    var last = _segmentAt(to - 1);
    if (last == _spans.length || _spans[last].$1 >= to) last--;
    if (first > last) return null;
    return _Place(_spans[first].$1, _spans[last].$2,
        opens: _spans[first].$1 == from, closes: _spans[last].$2 == to);
  }

  /// The segments the quote is on now, as [locate] stores them.
  ///
  /// Every place the pieces occur in order is a candidate. One that begins
  /// where a segment's words begin and ends where a segment's words end is
  /// preferred to one that doesn't: a highlight is whole segments, so a short
  /// quote ("John 12:36-41") is the citation that stands alone, not those
  /// words in the middle of a sentence. Of those left, the one nearest the
  /// stored offsets wins ([_nearest]).
  ///
  /// The stored offsets do nothing else. What the candidates are, and which are
  /// the better ones, is read from the quote and the passage alone, and
  /// nearness is measured between whole segments. So once a mark has been moved
  /// its own place is at no distance, and looking again finds it there: the
  /// result is written back, and may not wander or grow with each opening.
  ///
  /// Without [inParts], only where all of the quote stands unchanged.
  (int, int)? _search(int oldStart, int oldEnd, List<List<int>> pieces,
      {bool inParts = true}) {
    final near = (_all.countBefore(oldStart), _all.countBefore(oldEnd));
    final place = _nearest(_whole(pieces), near) ??
        (inParts ? _inParts(pieces, near) : null);
    if (place == null) return null;
    return (
      _lettered[_segmentAt(place.start)].start,
      _lettered[_segmentAt(place.end - 1)].end,
    );
  }

  /// Every place all of [pieces] stand unchanged and in order.
  List<_Place> _whole(List<List<int>> pieces) {
    final hay = _all.units;
    final last = pieces.last;
    final lasts = pieces.length == 1 ? const <int>[] : _occurrences(hay, last);
    final found = <_Place?>[];
    for (final at in _occurrences(hay, pieces.first)) {
      if (pieces.length == 1) {
        found.add(_place(at, at + last.length));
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
      for (final lastAt in lasts) {
        if (lastAt >= end) found.add(_place(at, lastAt + last.length));
      }
    }
    return found.nonNulls.toList();
  }

  /// Of [places], the one [_search] describes, the first of two as near.
  _Place? _nearest(List<_Place> places, (int, int) near) {
    _Place? best;
    var bestDistance = 0;
    for (final place in places) {
      final distance =
          (place.start - near.$1).abs() + (place.end - near.$2).abs();
      if (best == null ||
          (place.aligned && !best.aligned) ||
          (place.aligned == best.aligned && distance < bestDistance)) {
        best = place;
        bestDistance = distance;
      }
    }
    return best;
  }

  /// The quote found by what is left of it, for text whose words were
  /// corrected inside the quote itself.
  ///
  /// A quote with a gap is looked for by its first piece and its last, each by
  /// itself ([_placesOf]), and the mark runs from the one to the other. What
  /// was skipped isn't in the quote, so how far apart they may be is judged by
  /// the letters the mark took in before: twice as many at most. Failing that,
  /// the mark keeps its length, measured from the one that was found. Measured
  /// in whole segments, so it comes to the same place the next time; and where
  /// the mark already stands on one of these places, it stays.
  _Place? _inParts(List<List<int>> pieces, (int, int) near) {
    if (pieces.length == 1) return _nearest(_placesOf(pieces.single), near);
    final firsts = _placesOf(pieces.first);
    final lasts = _placesOf(pieces.last);
    final length = pieces.fold<int>(0, (sum, piece) => sum + piece.length);
    final before = near.$2 - near.$1;
    final most = 2 * max(before, length);
    final across = [
      for (final first in firsts)
        for (final last in lasts)
          if (last.start >= first.start &&
              last.end >= first.end &&
              last.end - first.start <= most)
            _Place(first.start, last.end),
    ];
    final byFirst = lasts.isEmpty ||
        (firsts.isNotEmpty && pieces.first.length >= pieces.last.length);
    final alone = [
      for (final first in byFirst ? firsts : const <_Place>[])
        _place(first.start, max(first.end, _clamped(first.start + before))),
      for (final last in byFirst ? const <_Place>[] : lasts)
        _place(min(last.start, _clamped(last.end - before)), last.end),
    ].nonNulls.map((p) => _Place(p.start, p.end)).toList();
    for (final place in [...across, ...alone]) {
      if (place.start == near.$1 && place.end == near.$2) return place;
    }
    return _nearest(across.isEmpty ? alone : across, near);
  }

  /// Everywhere [piece] may stand now: where all of it does; or else where its
  /// first and last few dozen letters do, half to twice its length apart; or
  /// else the segments one of those is on, with as many more as have the rest
  /// of the piece ([_grown]). A place found by one end takes in nothing else.
  List<_Place> _placesOf(List<int> piece) {
    final whole = _whole([piece]);
    if (whole.isNotEmpty) return whole;
    final edge = _edgeLength(piece.length);
    if (piece.length <= edge) return const [];
    final hay = _all.units;
    final head = piece.sublist(0, edge);
    final tail = piece.sublist(piece.length - edge);
    final heads = _occurrences(hay, head);
    final tails = _occurrences(hay, tail);
    final pairs = [
      for (final headAt in heads)
        for (final tailAt in tails)
          if (tailAt >= headAt &&
              (tailAt + edge - headAt) * 2 >= piece.length &&
              tailAt + edge - headAt <= piece.length * 2)
            _place(headAt, tailAt + edge),
    ].nonNulls.toList();
    if (pairs.isNotEmpty) return pairs;

    // One end alone. If the other end's letters are there too, only corrected,
    // that is where the piece is, unless another place has more of it: a note
    // names the words it belongs to, and those can be the piece's own first.
    final corrected = <_Place>[];
    final opened = <_Place>[];
    final closed = <_Place>[];
    var most = 0;
    var mostCorrected = 0;
    void add(
        List<_Place> places, _Place? place, List<int> other, int from, int to) {
      if (place == null) return;
      places.add(place);
      final has = _shared(piece, hay.sublist(place.start, place.end));
      most = max(most, has);
      if (has * 2 >= piece.length - 2 && _hasNearly(other, from, to)) {
        corrected.add(place);
        mostCorrected = max(mostCorrected, has);
      }
    }

    for (final at in heads) {
      final to = _clamped(at + piece.length);
      add(opened, _grown(piece, at, to, forward: true), tail, at + edge, to);
    }
    for (final at in tails) {
      final from = _clamped(at + edge - piece.length);
      add(closed, _grown(piece, from, at + edge, forward: false), head, from,
          at);
    }
    if (corrected.isNotEmpty && mostCorrected == most) return corrected;
    // Otherwise the piece has been taken apart. A scan runs a page's
    // footnotes into its paragraphs, and a correction moves them to the end of
    // the passage. So what comes first in the passage is the text and what comes
    // after it the note, whichever is longer.
    final opens =
        tails.isEmpty || (heads.isNotEmpty && heads.first < tails.first);
    return opens ? opened : closed;
  }

  /// [at], or as near it as the passage's letters go.
  int _clamped(int at) => at.clamp(0, _all.length);

  /// Whether [letters] stand somewhere in [from]–[to] but for corrections: half
  /// of their runs of three letters within twice their length.
  bool _hasNearly(List<int> letters, int from, int to) {
    final hay = _all.units;
    for (var at = from; at < to; at += letters.length) {
      final end = at + letters.length * 2;
      if (_sharesHalf(letters, hay.sublist(at, min(end, to)))) {
        return true;
      }
      if (end >= to) break;
    }
    return false;
  }

  /// The segments of [from]–[to] that [piece] is on, given that it is on the
  /// first of them ([forward]) or on the last: as far as the furthest one with
  /// half its runs of three letters in what the ones before leave of the piece.
  _Place? _grown(List<int> piece, int from, int to, {required bool forward}) {
    final hay = _all.units;
    final reach = _place(from, to);
    if (reach == null) return null;
    final first = _segmentAt(from);
    final last = _segmentAt(reach.end - 1);
    var edge = forward ? first : last;
    var had = 0;
    for (var i = edge; i >= first && i <= last; i += forward ? 1 : -1) {
      final has = forward
          ? _shared(hay.sublist(from, _spans[i].$2), piece)
          : _shared(hay.sublist(_spans[i].$1, to), piece);
      final length = _spans[i].$2 - _spans[i].$1 - 2;
      final left = piece.length - 2 - had;
      final most = min(length, left);
      if (most > 0 && (has - had) * 2 >= most) edge = i;
      had = has;
    }
    return forward
        ? _Place(reach.start, _spans[edge].$2, opens: reach.opens)
        : _Place(_spans[edge].$1, reach.end, closes: reach.closes);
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
