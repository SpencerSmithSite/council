/// What read-aloud says for a section, and where in the text each piece is.
///
/// A voice engine takes one utterance at a time: a heading, a verse, or a
/// sentence or two of prose. Each one keeps the UTF-16 range of the unit's
/// content it was read from, so the reader can mark the words being spoken
/// and a reader can start from the verse they tapped. What is *spoken* is not
/// what is printed. Verse numbers are left out, footnote markers are dropped,
/// `LORD` is said as a word rather than spelled, and a citation such as
/// `1 Cor. 2:9` is read the way a person reads one aloud.
///
/// Nothing here depends on a voice engine. The native app has the same rules
/// in `SpeechScript.swift`, so the two apps say the same thing.
library;

import '../reader/passage_segments.dart';

/// One piece of a section for a voice to say.
class SpeechUtterance {
  /// The segment this was read from, or null for the section's heading.
  final int? segment;

  /// UTF-16 offsets into the unit's content of the words this says. Both are
  /// 0 for the heading, which is not part of the content.
  final int start;
  final int end;

  /// The words to say, already made speakable ([speakable]).
  final String text;

  const SpeechUtterance({
    required this.segment,
    required this.start,
    required this.end,
    required this.text,
  });

  bool get isHeading => segment == null;

  @override
  bool operator ==(Object other) =>
      other is SpeechUtterance &&
      other.segment == segment &&
      other.start == start &&
      other.end == end &&
      other.text == text;

  @override
  int get hashCode => Object.hash(segment, start, end, text);

  @override
  String toString() => 'SpeechUtterance($segment, $start..$end, "$text")';
}

/// The longest piece handed to a voice at once, in characters.
///
/// Neural voices read a few hundred phonemes at a time and get slower and
/// less steady past that; system voices cope with any length but can only be
/// paused or skipped between utterances. A long sentence is broken at its
/// clauses to stay under this.
const int maxUtteranceLength = 320;

/// Everything read-aloud says for one section, in order: the heading, then
/// the passage, a verse or a sentence at a time.
List<SpeechUtterance> speechScript({
  required String? title,
  required String content,
  required SegmentedPassage passage,
}) {
  final out = <SpeechUtterance>[];
  final heading = speakable(title ?? '');
  if (heading.isNotEmpty) {
    out.add(SpeechUtterance(segment: null, start: 0, end: 0, text: heading));
  }
  for (final segment in passage.segments) {
    // A paragraph that is nothing but an editor's bracketed note
    // (`[LVII. Ben.]`, an edition's sermon numbers) is apparatus, not text.
    if (_editorialNote.hasMatch(segment.text)) continue;
    // A verse's range starts at its number, which isn't read; the words are
    // `segment.text`, found from the start of the range.
    var from = content.indexOf(segment.text, segment.start);
    if (from < 0 || from > segment.end) from = segment.start;
    for (final (start, end) in _pieces(content, from, segment.end)) {
      final raw = content.substring(start, end);
      // A paragraph's own number (`4.`, `LVII.`), which the patristic and
      // conciliar texts print as a sentence of its own: not read, as a
      // verse's number isn't.
      if (_paragraphNumber.hasMatch(raw)) continue;
      final text = speakable(raw);
      if (text.isEmpty) continue;
      out.add(SpeechUtterance(
        segment: segment.index,
        start: start,
        end: end,
        text: text,
      ));
    }
  }
  return out;
}

/// Every pattern here spells out its character classes rather than using
/// `\s`, `\d` or `\b`, which Dart and ICU (the native app's
/// NSRegularExpression) define differently. Written this way the two apps'
/// patterns are the same strings and match the same text.
///
/// Dart's `\s`: Unicode spaces and line ends, and U+FEFF.
const String _ws =
    r'[\t\n\x0B\f\r \u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]';

/// Dart's `\b`, at the start and at the end of a word of ASCII letters and
/// digits.
const String _wordStart = r'(?<![A-Za-z0-9_])';
const String _wordEnd = r'(?![A-Za-z0-9_])';

final RegExp _editorialNote = RegExp(r'^\[[^\[\]]*\]$');

final RegExp _paragraphNumber = RegExp(r'^(?:[0-9]{1,4}|[IVXLCDM]{1,8})\.$');

/// Sentence ends, as the reader's segmenter finds them, but without its
/// length threshold: every sentence of a paragraph is its own piece, so the
/// one being read can be marked.
final RegExp _sentenceEnd = RegExp('(?<=[.!?][")\\]”’]?)$_ws+(?=[A-Z"“‘(\\[])');

/// Words a full stop follows without ending the sentence: titles, the Latin
/// pointers, and the books of the Bible as citations shorten them.
final Set<String> _noBreakAfter = {
  'mr', 'mrs', 'ms', 'messrs', 'dr', 'st', 'sts', 'rev', 'revd', 'fr', //
  'prof', 'cf', 'viz', 'e.g', 'i.e', 'ch', 'chap', 'ver', 'vv', 'vol', //
  'no', 'p', 'pp', 'ibid', 'comp', 'sc', 'ps', 'psa', //
  ..._books.keys,
};

/// [start]..[end] of [content] split into sentences, and any sentence longer
/// than [maxUtteranceLength] split again at its clauses.
List<(int, int)> _pieces(String content, int start, int end) {
  final text = content.substring(start, end);
  final sentences = <(int, int)>[];
  var cursor = 0;
  for (final boundary in _sentenceEnd.allMatches(text)) {
    if (_abbreviationBefore(text, boundary.start)) continue;
    sentences.add((cursor, boundary.start));
    cursor = boundary.end;
  }
  sentences.add((cursor, text.length));

  final out = <(int, int)>[];
  for (final (s, e) in sentences) {
    for (final (a, b) in _clauses(text, s, e)) {
      final raw = text.substring(a, b);
      final lead = raw.length - raw.trimLeft().length;
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      out.add((start + a + lead, start + a + lead + trimmed.length));
    }
  }
  return out;
}

/// Splits [s]..[e] of [text] into runs no longer than [maxUtteranceLength],
/// at the last `;`, `:`, `,` or dash before the limit, else the last space.
List<(int, int)> _clauses(String text, int s, int e) {
  final out = <(int, int)>[];
  var from = s;
  while (e - from > maxUtteranceLength) {
    final limit = from + maxUtteranceLength;
    var cut = -1;
    for (final mark in const [';', ':', '—', ',']) {
      final at = text.lastIndexOf(mark, limit - 1);
      // Not so early that the piece is a word or two.
      if (at > from + maxUtteranceLength ~/ 3 && at > cut) {
        cut = at + 1;
        break;
      }
    }
    if (cut < 0) {
      final space = text.lastIndexOf(' ', limit);
      cut = space > from ? space : limit;
    }
    out.add((from, cut));
    from = cut;
  }
  out.add((from, e));
  return out;
}

bool _abbreviationBefore(String text, int end) {
  if (end < 1 || text.codeUnitAt(end - 1) != 0x2E) return false;
  var start = end - 1;
  while (start > 0 && _isWordUnit(text.codeUnitAt(start - 1))) {
    start--;
  }
  final word = text.substring(start, end - 1);
  if (word.isEmpty) return false;
  if (word.length == 1) {
    final unit = word.codeUnitAt(0);
    if (unit >= 0x41 && unit <= 0x5A) return true;
  }
  return _noBreakAfter.contains(word.toLowerCase());
}

bool _isWordUnit(int unit) =>
    (unit >= 0x41 && unit <= 0x5A) ||
    (unit >= 0x61 && unit <= 0x7A) ||
    unit == 0x2E;

/// The books of the Bible as citations in the corpus abbreviate them
/// (`Matt.`, `1 Cor.`, `Psa.`), keyed in lower case, with the name to say.
const Map<String, String> _books = {
  'gen': 'Genesis',
  'exod': 'Exodus',
  'ex': 'Exodus',
  'lev': 'Leviticus',
  'num': 'Numbers',
  'deut': 'Deuteronomy',
  'josh': 'Joshua',
  'judg': 'Judges',
  'sam': 'Samuel',
  'kgs': 'Kings',
  'chron': 'Chronicles',
  'neh': 'Nehemiah',
  'esth': 'Esther',
  'psa': 'Psalm',
  'ps': 'Psalm',
  'prov': 'Proverbs',
  'eccl': 'Ecclesiastes',
  'eccles': 'Ecclesiastes',
  'cant': 'Song of Songs',
  'isa': 'Isaiah',
  'esa': 'Isaiah',
  'jer': 'Jeremiah',
  'lam': 'Lamentations',
  'ezek': 'Ezekiel',
  'dan': 'Daniel',
  'hos': 'Hosea',
  'obad': 'Obadiah',
  'mic': 'Micah',
  'nah': 'Nahum',
  'hab': 'Habakkuk',
  'zeph': 'Zephaniah',
  'hag': 'Haggai',
  'zech': 'Zechariah',
  'mal': 'Malachi',
  'matt': 'Matthew',
  'mt': 'Matthew',
  'mk': 'Mark',
  'lk': 'Luke',
  'jn': 'John',
  'rom': 'Romans',
  'cor': 'Corinthians',
  'gal': 'Galatians',
  'eph': 'Ephesians',
  'phil': 'Philippians',
  'col': 'Colossians',
  'thess': 'Thessalonians',
  'tim': 'Timothy',
  'tit': 'Titus',
  'philem': 'Philemon',
  'heb': 'Hebrews',
  'jas': 'James',
  'pet': 'Peter',
  'rev': 'Revelation',
};

/// A book abbreviation with its full stop, followed by a chapter number:
/// `Matt. 5`, `Rev. 3:4`. The number is required, so `Rev. Baxter` is left
/// for the voice to read as Reverend.
final RegExp _bookCitation =
    RegExp('$_wordStart([A-Za-z]{2,6})\\.(?=$_ws*[0-9])');

/// `5:3`, `5:3-12`, `5:3, 7`: chapter and verse, read as words.
final RegExp _chapterVerse = RegExp('$_wordStart([0-9]{1,3}):([0-9]{1,3})'
    '(?:$_ws*[-–]$_ws*([0-9]{1,3}))?$_wordEnd');

/// Footnote and editorial markers that are not read: `[4]`, `[sic]`, a
/// lone `*`, `†` or `‡`.
final RegExp _markers = RegExp('$_ws*\\[(?:[0-9]{1,3}|sic|$_ws*)\\]|[*†‡]');

/// A word printed in capitals, as small caps (`LORD`, `GOD`) or a heading
/// set in capitals (`THE FIRST STAGE`). A voice may spell these out letter by
/// letter, so they are read as ordinary words. Roman numerals are left alone
/// so `Book IV` still reads as a number, and so are a few abbreviations that
/// are meant to be spelled.
final RegExp _capitalWord = RegExp("$_wordStart[A-Z][A-Z’']+$_wordEnd");
final RegExp _romanNumeral =
    RegExp(r'^M{0,4}(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})$');
const Set<String> _spelled = {
  'AD',
  'BC',
  'KJV',
  'ASV',
  'NT',
  'OT',
  'UK',
  'USA'
};

/// `1 Cor.` is read "First Corinthians", as a person reads it.
final RegExp _numberedBook = RegExp('$_wordStart([123])$_ws+'
    '(Samuel|Kings|Chronicles|Corinthians|Thessalonians|Timothy|Peter|John)'
    '$_wordEnd');
const List<String> _ordinals = ['First', 'Second', 'Third'];

/// Short forms read in full.
final List<(RegExp, String)> _shortForms = [
  // The stop stays, as it may also end the sentence.
  (RegExp('&c(?![A-Za-z])'), 'et cetera'),
  (RegExp('${_wordStart}viz\\.'), 'namely'),
  (RegExp('${_wordStart}i\\.$_ws?e\\.'), 'that is'),
  (RegExp('${_wordStart}e\\.$_ws?g\\.'), 'for example'),
  (RegExp('${_wordStart}cf\\.'), 'compare'),
  (RegExp('${_wordStart}ibid\\.'), 'in the same place'),
  (RegExp('$_wordStart(?:ch|chap)\\.(?=$_ws*[0-9])'), 'chapter'),
  (RegExp('${_wordStart}vv\\.(?=$_ws*[0-9])'), 'verses'),
  (RegExp('$_wordStart(?:ver|v)\\.(?=$_ws*[0-9])'), 'verse'),
  (RegExp('$_ws&$_ws'), ' and '),
];

/// [text] as it should be said: markers dropped, editorial brackets opened,
/// capitals and citations made readable, whitespace collapsed.
String speakable(String text) {
  var out = text.replaceAll(_markers, '');
  // `[part of]`: the editor's words are read, the brackets aren't.
  out = out.replaceAll('[', '').replaceAll(']', '');

  out = out.replaceAllMapped(_capitalWord, (m) {
    final word = m.group(0)!;
    if (_romanNumeral.hasMatch(word) || _spelled.contains(word)) return word;
    return word[0] + word.substring(1).toLowerCase();
  });

  out = out.replaceAllMapped(_bookCitation, (m) {
    final book = _books[m.group(1)!.toLowerCase()];
    return book ?? m.group(0)!;
  });
  out = out.replaceAllMapped(_numberedBook,
      (m) => '${_ordinals[int.parse(m.group(1)!) - 1]} ${m.group(2)}');
  out = out.replaceAllMapped(_chapterVerse, (m) {
    final last = m.group(3);
    return last == null
        ? '${m.group(1)} verse ${m.group(2)}'
        : '${m.group(1)} verses ${m.group(2)} to $last';
  });
  for (final (pattern, words) in _shortForms) {
    out = out.replaceAll(pattern, words);
  }
  return out
      .replaceAll(RegExp('$_ws+'), ' ')
      // Where a dropped marker left a space before a stop or a comma.
      .replaceAll(RegExp(r' (?=[,.;:!?])'), '')
      .trim();
}
