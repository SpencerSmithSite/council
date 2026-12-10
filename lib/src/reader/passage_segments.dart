/// Splitting a passage into the pieces a reader can tap.
///
/// The right piece depends on what the text is. Scripture in this corpus is
/// stored one numbered verse per line — `1. In the beginning…` — and a verse is
/// unarguably the unit someone means to select. Prose has no such markers, so
/// paragraphs serve, except that a paragraph can run to several hundred words,
/// at which point "select the paragraph" is no longer a useful thing to offer
/// and sentences are.
///
/// Nothing here knows what a Bible is. It knows what a numbered line looks
/// like, which is also true of numbered canons and articles.
library;

/// One tappable piece of a passage.
class PassageSegment {
  /// Position in the passage, counting from zero. This is what selection state
  /// and rendering key off.
  final int index;

  /// Character offsets into the *unit's* content, so an annotation made here
  /// can be stored against the passage rather than against this parse of it.
  final int start;
  final int end;

  /// The text itself, trimmed — and, for a numbered segment, *without* the
  /// number. The marker is rendered separately and is not part of what gets
  /// quoted: nobody pastes "4. and they encamped against them" into a note.
  final String text;

  /// The verse (or article) number, when the segment carried one. Null for
  /// prose, where a segment has no name of its own.
  final int? number;

  const PassageSegment({
    required this.index,
    required this.start,
    required this.end,
    required this.text,
    this.number,
  });

  bool overlaps(int otherStart, int otherEnd) =>
      start < otherEnd && otherStart < end;
}

/// How the passage was divided, which the reader is told so the interface can
/// say "3 verses" rather than "3 selected".
enum SegmentKind { verse, paragraph, sentence }

class SegmentedPassage {
  final List<PassageSegment> segments;
  final SegmentKind kind;

  const SegmentedPassage({required this.segments, required this.kind});

  bool get isEmpty => segments.isEmpty;

  /// "verse" / "verses", "paragraph" / "paragraphs", …
  String noun(int count) {
    final singular = switch (kind) {
      SegmentKind.verse => 'verse',
      SegmentKind.paragraph => 'paragraph',
      SegmentKind.sentence => 'sentence',
    };
    return count == 1 ? singular : '${singular}s';
  }
}

/// A paragraph longer than this is split at sentence boundaries instead.
///
/// Chosen so that a confessional article — typically one dense paragraph of
/// two or three hundred characters — stays whole and selectable in a single
/// tap, while a page-long stretch of Augustine becomes something a reader can
/// pick a line out of.
const int _paragraphSplitThreshold = 700;

/// A numbered line: `12. And the LORD said…`, at the start of a line.
final RegExp _versePattern = RegExp(r'^[ \t]*(\d{1,3})\.[ \t]+', multiLine: true);

/// The longest a numbered run can be and still read as a verse or an article.
///
/// Measured against the shipped corpus rather than guessed. For the source types
/// that genuinely are numbered — Scripture, Confession, Council, Catechism,
/// Encyclical, Liturgy — the median numbered run is 130 to 344 characters, and
/// the 99th percentile of those medians is 213. For the prose types, Commentary,
/// Father, Sermon and Treatise, the 25th percentile is 651 and the median 1,319.
/// 400 sits in the gap, and the gap is wide.
const int _maxNumberedRunLength = 400;

/// A sentence end: terminal punctuation, optionally one closing quote or
/// bracket (straight or curly), whitespace, then something that can begin a
/// sentence.
///
/// The lookahead is what keeps `Gen. 1` and `e.g. the` in one piece: a digit
/// or a lower-case word never begins a sentence. It can't do the same for
/// `St. Paul`, because an abbreviation is followed by a capitalised word just
/// as a sentence end is; [_abbreviationBefore] turns those matches down. This
/// is a reading aid, not a parser: an occasional wrong split costs a reader
/// one extra tap.
final RegExp _sentenceEnd = RegExp(r'(?<=[.!?][")\]”’]?)\s+(?=[A-Z"“‘(\[])');

/// Words that take a full stop and are followed by a name rather than by the
/// next sentence, compared in lower case: titles (`St. Paul`, `Mr. Smith`,
/// `Rev. Baxter`) and the Latin pointers a theological text cites with
/// (`cf. Augustine`, `i.e. Christ`).
const Set<String> _abbreviations = {
  'mr', 'mrs', 'ms', 'messrs', 'dr', 'st', 'sts', 'rev', 'revd', 'fr', //
  'prof', 'cf', 'viz', 'e.g', 'i.e',
};

/// Whether the full stop just before [end] closes an abbreviation rather than
/// a sentence: one of [_abbreviations], or a lone capital, which is an initial
/// (`C. S. Lewis`, `J. Calvin`).
///
/// The word is the run of ASCII letters and inner stops before the stop, so
/// `e.g.` is found as `e.g`. Only a stop right before the space counts; after
/// a closing quote or bracket (`"Dr." Then`) the sentence has ended.
bool _abbreviationBefore(String text, int end) {
  if (end < 1 || text.codeUnitAt(end - 1) != 0x2E) return false;
  var start = end - 1;
  while (start > 0 && _isAbbreviationUnit(text.codeUnitAt(start - 1))) {
    start--;
  }
  final word = text.substring(start, end - 1);
  if (word.isEmpty) return false;
  if (word.length == 1) {
    final unit = word.codeUnitAt(0);
    if (unit >= 0x41 && unit <= 0x5A) return true;
  }
  return _abbreviations.contains(word.toLowerCase());
}

/// ASCII letters and `.`, the characters an abbreviation is made of.
bool _isAbbreviationUnit(int unit) =>
    (unit >= 0x41 && unit <= 0x5A) ||
    (unit >= 0x61 && unit <= 0x7A) ||
    unit == 0x2E;

/// A section number at the head of a paragraph (`1. With regard to…`), as the
/// patristic and conciliar texts number their paragraphs.
///
/// [sentence] is everything from the last boundary to a stop. When that is
/// nothing but ASCII digits and the stop, the stop numbers what follows
/// rather than ending anything, and on its own `1.` would be a sentence a
/// reader could select and nothing else. Only a paragraph's opening number
/// can be one: [_sentenceEnd] never lets a digit begin a sentence, so a number
/// further in (`read. 12. The`) stays at the end of the sentence before it,
/// and a number that ends a sentence of words (`in 358. Then`) still splits.
bool _isSectionNumber(String sentence) =>
    RegExp(r'^\d+\.$').hasMatch(sentence.trim());

/// Divide [content] into the pieces a reader can select.
SegmentedPassage segmentPassage(String content) {
  if (content.trim().isEmpty) {
    return const SegmentedPassage(segments: [], kind: SegmentKind.paragraph);
  }

  final verses = _segmentVerses(content);
  if (verses != null) {
    return SegmentedPassage(segments: verses, kind: SegmentKind.verse);
  }

  return _segmentProse(content);
}

/// Verses, or null when the passage is not numbered like that.
///
/// Two markers are required before this is believed. A single leading `1.` is
/// as likely to be a list item, or the opening of an enumerated argument, as it
/// is the start of a numbered text.
List<PassageSegment>? _segmentVerses(String content) {
  final matches = _versePattern.allMatches(content).toList();
  if (matches.length < 2) return null;

  // Two markers are not enough on their own, and this is where that showed. A
  // sermon that enumerates two points, or a commentary listing three objections,
  // matches the pattern as readily as a psalm does — and 23,143 of the corpus's
  // 99,651 non-scripture units came through here as "verses". Everything
  // downstream then believed it: referenceFor put a fabricated verse number into
  // every citation taken from them ("Holiness XV:1, 2" for a prose sermon), the
  // toolbar counted "3 verses", and because the verse path returns before
  // _segmentProse the paragraph-splitting threshold never ran — so the prose
  // above the first number stayed one untappable block, 2,567 characters in the
  // case that turned this up.
  //
  // What separates the two is how much text a number governs. A verse or a
  // confessional article is short; a numbered point in an argument carries
  // paragraphs. See [_maxNumberedRunLength] for the measurement.
  final runs = <int>[];
  for (var i = 0; i < matches.length; i++) {
    final end = i + 1 < matches.length ? matches[i + 1].start : content.length;
    runs.add(end - matches[i].end);
  }
  runs.sort();
  if (runs[runs.length ~/ 2] > _maxNumberedRunLength) return null;

  // Numbered text that does not *begin* numbered — a chapter heading above
  // verse 1, say — would put everything before the first marker into no
  // segment at all. Give it one.
  final segments = <PassageSegment>[];

  /// [start] is where the segment begins for annotation purposes — the number
  /// included, so highlighting a verse colours its number too. [textStart] is
  /// where the words begin.
  void add(int start, int textStart, int end, int? number) {
    final text = content.substring(textStart, end).trim();
    if (text.isEmpty) return;
    segments.add(PassageSegment(
      index: segments.length,
      start: start,
      end: textStart + content.substring(textStart, end).trimRight().length,
      text: text,
      number: number,
    ));
  }

  if (matches.first.start > 0) {
    // A heading stays one segment, starting at 0. Prose above verse 1 that
    // runs longer than a paragraph may (a preface, an argument) is divided as
    // any other prose is, or it would be one block a page long to tap.
    final preface = content.substring(0, matches.first.start);
    if (preface.trim().length > _paragraphSplitThreshold) {
      for (final s in _segmentProse(preface).segments) {
        segments.add(PassageSegment(
          index: segments.length,
          start: s.start,
          end: s.end,
          text: s.text,
        ));
      }
    } else {
      add(0, 0, matches.first.start, null);
    }
  }

  for (var i = 0; i < matches.length; i++) {
    final match = matches[i];
    final end =
        i + 1 < matches.length ? matches[i + 1].start : content.length;
    add(match.start, match.end, end, int.tryParse(match.group(1)!));
  }

  return segments.isEmpty ? null : segments;
}

/// Paragraphs, with over-long ones broken into sentences.
SegmentedPassage _segmentProse(String content) {
  final segments = <PassageSegment>[];
  var sawSplitParagraph = false;

  void add(int start, int end) {
    final raw = content.substring(start, end);
    final leading = raw.length - raw.trimLeft().length;
    final text = raw.trim();
    if (text.isEmpty) return;
    segments.add(PassageSegment(
      index: segments.length,
      start: start + leading,
      end: start + leading + text.length,
      text: text,
    ));
  }

  for (final block in _blocks(content)) {
    final text = content.substring(block.$1, block.$2);
    if (text.trim().length <= _paragraphSplitThreshold) {
      add(block.$1, block.$2);
      continue;
    }

    sawSplitParagraph = true;
    var cursor = block.$1;
    for (final boundary in _sentenceEnd.allMatches(text)) {
      if (_abbreviationBefore(text, boundary.start)) continue;
      final sentence = content.substring(cursor, block.$1 + boundary.start);
      if (_isSectionNumber(sentence)) continue;
      add(cursor, block.$1 + boundary.start);
      cursor = block.$1 + boundary.end;
    }
    add(cursor, block.$2);
  }

  if (segments.isEmpty) {
    // A passage with no blank lines and no sentence ends — a title, a fragment.
    // One segment is still better than none: it can be copied and highlighted.
    add(0, content.length);
  }

  return SegmentedPassage(
    segments: segments,
    // Reported as sentences only when something actually was split that way;
    // calling a list of whole paragraphs "sentences" would be a lie the count
    // in the toolbar repeats back to the reader.
    kind: sawSplitParagraph ? SegmentKind.sentence : SegmentKind.paragraph,
  );
}

/// Paragraph spans: runs separated by a blank line, or — when the text has
/// none — by single newlines.
///
/// A blank line may hold a `\r`, so CRLF text (`\r\n\r\n`) divides at its blank
/// lines too; each paragraph's trailing `\r` is trimmed off with the rest of its
/// whitespace.
List<(int, int)> _blocks(String content) {
  final byBlankLine = _spansSplitBy(content, RegExp(r'\n[ \t\r]*\n+'));
  if (byBlankLine.length > 1) return byBlankLine;
  return _spansSplitBy(content, RegExp(r'\n+'));
}

List<(int, int)> _spansSplitBy(String content, RegExp separator) {
  final spans = <(int, int)>[];
  var cursor = 0;
  for (final match in separator.allMatches(content)) {
    if (match.start > cursor) spans.add((cursor, match.start));
    cursor = match.end;
  }
  if (cursor < content.length) spans.add((cursor, content.length));
  return spans;
}

/// How a selection should be cited: "Genesis 1:4–6", "Genesis 1:4, 9", or for
/// prose simply the section's own title.
///
/// Contiguous runs are collapsed to a range because that is how anyone writes a
/// reference down, and a reader selecting nine verses does not want nine
/// numbers listed back at them.
String referenceFor(String? unitTitle, Iterable<PassageSegment> selected) {
  final title = (unitTitle ?? '').trim();
  final chosen = selected.toList();
  final numbers = chosen
      .map((s) => s.number)
      .whereType<int>()
      .toSet()
      .toList()
    ..sort();
  if (numbers.isEmpty) return title;

  // A selection that also takes in an unnumbered segment cannot be cited by
  // verse number, because the quote would then contain text the reference does
  // not cover. The common case is a chapter heading sitting above verse 1:
  // selecting both produced the quote "THE FIRST BOOK OF MOSES In the
  // beginning." under the reference "Genesis 1:1", and that pair is what goes to
  // the clipboard, the share sheet, a saved note, and the model as a pinned
  // passage. The title alone is less precise and it is true, which is the right
  // way round for a citation — the same reasoning as the ellipsis in [quoteFor],
  // which refuses to run verses 4 and 9 together as though they were adjacent.
  if (chosen.any((s) => s.number == null)) return title;

  final parts = <String>[];
  var runStart = numbers.first;
  var previous = numbers.first;

  void closeRun() {
    if (runStart == previous) {
      parts.add('$runStart');
    } else if (previous == runStart + 1) {
      parts.add('$runStart, $previous');
    } else {
      parts.add('$runStart–$previous');
    }
  }

  for (final number in numbers.skip(1)) {
    if (number == previous + 1) {
      previous = number;
      continue;
    }
    closeRun();
    runStart = number;
    previous = number;
  }
  closeRun();

  final verses = parts.join(', ');
  return title.isEmpty ? verses : '$title:$verses';
}

/// The selected text, joined as it would be quoted.
///
/// Verses run together with a space, the way a quoted passage reads; prose
/// keeps its paragraph breaks. A gap in the selection is marked with an
/// ellipsis rather than silently closed, because quoting verses 4 and 9 as
/// though they were consecutive misrepresents the text.
String quoteFor(SegmentedPassage passage, Iterable<int> selectedIndices) {
  final indices = selectedIndices.toList()..sort();
  if (indices.isEmpty) return '';

  final joiner = passage.kind == SegmentKind.verse ? ' ' : '\n\n';
  final buffer = StringBuffer();

  for (var i = 0; i < indices.length; i++) {
    if (i > 0) {
      buffer.write(indices[i] == indices[i - 1] + 1 ? joiner : '$joiner… ');
    }
    buffer.write(passage.segments[indices[i]].text);
  }
  return buffer.toString();
}
