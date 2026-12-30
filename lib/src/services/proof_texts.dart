/// Finding the places in Scripture that a confession or a catechism cites, so
/// that a reader can tap one and read it (issue 244).
///
/// The works write them every way there is: "Rom. iii. 28", "Matthew
/// 22:37-40", "1 Cor. 8.6", "John 14, 23", "chap. xiv. 15" after Acts was
/// named, "ver. 5" after its chapter was. Nothing is stored about them and no
/// text is changed: they are read out of the passage as it is shown, and only
/// their offsets are kept, so highlights and notes stay where they are.
///
/// **A wrong verse is worse than none.** What can't be read for certain is
/// left as plain text: a scan's "2 Cor. iv. 1 6", a chapter the book hasn't
/// got, a "ver. 5" with no chapter named in its paragraph. So is a number the
/// work itself prints wrong, where the words it quotes are another verse's
/// (proof_text_misprints.dart).
///
/// The native Apple app has the same in
/// apple/CouncilCore/Sources/CouncilCore/Reading/ProofTexts.swift, and both
/// are held to shared/golden/proof-texts. Written as a walk over UTF-16 units
/// rather than as one pattern, so the two read alike.
library;

import 'proof_text_misprints.dart';
import 'scripture_reference.dart';

/// How one work cites Scripture.
class ProofTextStyle {
  /// "John 14, 23" is chapter 14, verse 23, as Lutheran books write it.
  /// Elsewhere "Romans 1, 2" is two chapters.
  final bool commas;

  /// The Psalms are numbered as in the Greek and Latin Bibles.
  final bool greekPsalms;

  /// The books are the Latin Bible's: 1 and 2 Kings are our 1 and 2 Samuel, and
  /// a book the King James Version hasn't got is counted as the Douay-Rheims
  /// counts it.
  final bool latin;

  /// 1 and 2 Kings are our 1 and 2 Samuel, as in the Greek Bible too, and the
  /// rest is as the King James Version has it.
  final bool fourKings;

  /// Citations that print a wrong number, which stay plain text: each as the
  /// words it ends with.
  final List<String> misprints;

  const ProofTextStyle({
    this.commas = false,
    this.greekPsalms = false,
    this.latin = false,
    this.fourKings = false,
    this.misprints = const [],
  });

  /// The kinds of work whose citations open: what the churches teach
  /// officially, and explanations of it. In a commentary or a sermon nearly
  /// every line cites something, and a tap there is for picking the line.
  static const Set<String> sourceTypes = {
    'creed', 'confession', 'catechism', 'council', 'church-order', //
    'discipline', 'conference-minutes', 'encyclical', 'liturgy', 'rule',
    'creed-exposition', 'catechism-exposition',
  };

  /// The works that write "John 14, 23".
  static const Set<String> commaWorks = {
    'the-apology-of-the-augsburg-confession',
    'the-augsburg-confession',
    'the-smalcald-articles',
    'lessons-in-the-small-catechism-of-dr-martin-luther',
  };

  /// The works whose psalms are the Greek Bible's. Not Philaret's catechism:
  /// its English translator used the King James's numbers.
  static const Set<String> greekPsalmWorks = {
    'the-canons-and-decrees-of-the-council-of-trent',
    'the-council-of-trent-session-22-on-the-sacrifice-of-the-mass',
    'the-confession-of-dositheus',
    'the-book-of-needs-of-the-holy-orthodox-church',
    'the-rule-of-st-benedict',
  };

  static const Set<String> latinWorks = {
    'the-canons-and-decrees-of-the-council-of-trent',
    'the-council-of-trent-session-22-on-the-sacrifice-of-the-mass',
    'an-explanation-of-the-baltimore-catechism-of-christian-doctrine',
  };

  static const Set<String> fourKingsWorks = {
    'nicaea-ii-787-councils',
    'the-longer-catechism-of-the-orthodox-catholic-eastern-church',
  };

  /// How the work [slug], of source type [type], cites Scripture; null where
  /// its citations don't open.
  static ProofTextStyle? of({String? type, String? slug}) {
    if (!sourceTypes.contains(type)) return null;
    final papal = type == 'encyclical';
    return ProofTextStyle(
      commas: commaWorks.contains(slug),
      greekPsalms: papal || greekPsalmWorks.contains(slug),
      latin: papal || latinWorks.contains(slug),
      fourKings: fourKingsWorks.contains(slug),
      misprints: proofTextMisprints[slug] ?? const [],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ProofTextStyle &&
      other.commas == commas &&
      other.greekPsalms == greekPsalms &&
      other.latin == latin &&
      other.fourKings == fourKings &&
      identical(other.misprints, misprints);

  @override
  int get hashCode => Object.hash(
      commas, greekPsalms, latin, fourKings, identityHashCode(misprints));
}

/// One citation in a passage: a chapter and the verses named in it.
class ProofText {
  /// Where it stands in the passage's text, in UTF-16 units.
  final int start;
  final int end;

  /// The place as the work numbers it, written out: "Romans 3:28",
  /// "John 16:13, 14", "Psalm 25:5".
  final String label;

  /// The same place as the King James Version numbers it, a run of verses to
  /// each, all in one chapter.
  final List<ScriptureReference> references;

  const ProofText({
    required this.start,
    required this.end,
    required this.label,
    required this.references,
  });

  /// [references] written out. Not [label] where the work numbers the place
  /// another way.
  String get display => ProofTexts.displayOf(references);

  @override
  String toString() => '$start-$end $label';
}

/// The books cited that are outside the 66, as the Bibles here that have them
/// title their chapters ("Sirach 3").
const List<BibleBook> apocryphalBooks = [
  BibleBook('Tobit', null, 14, ['tobit', 'tobias', 'tob']),
  BibleBook('Judith', null, 16, ['judith']),
  BibleBook('Wisdom', null, 19, ['wisdom', 'wisd', 'wis']),
  BibleBook('Sirach', null, 51,
      ['sirach', 'ecclesiasticus', 'ecclus', 'eccli', 'sir']),
  BibleBook('Baruch', null, 6, ['baruch', 'bar']),
  BibleBook('1 Maccabees', 1, 16, ['maccabees', 'macc', 'mac', 'mach']),
  BibleBook('2 Maccabees', 2, 15, ['maccabees', 'macc', 'mac', 'mach']),
];

/// A word that names a book, and the book as the work means it.
typedef _Named = ({BibleBook book, String? cited, int end});

abstract final class ProofTexts {
  /// Spellings in these works that the reference a reader types doesn't need.
  static const Map<String, List<String>> _oldSpellings = {
    'Leviticus': ['levit'],
    'Joshua': ['josue'],
    '1 Samuel': ['samu'],
    '2 Samuel': ['samu'],
    'Psalms': ['psal'],
    'Isaiah': ['isai', 'esa', 'esay', 'isaias'],
    'Jeremiah': ['jerem'],
    'Lamentations': ['lament'],
    'Ezekiel': ['ezech'],
    'Hosea': ['osee'],
    'Zechariah': ['zach', 'zachar'],
    'Malachi': ['malach'],
    'Matthew': ['matth', 'math'],
    'Mark': ['mar'],
    '1 Corinthians': ['corinth'],
    '2 Corinthians': ['corinth'],
    'Galatians': ['galat'],
    'Philippians': ['philip', 'philipp'],
    'Colossians': ['coloss', 'colos'],
    '1 Thessalonians': ['thessal'],
    '2 Thessalonians': ['thessal'],
    'Hebrews': ['hebr'],
    'James': ['jam'],
    'Revelation': ['revel', 'apoc'],
  };

  /// Abbreviations that are also words or initials: a book only with a full
  /// stop and a verse after them ("Is. xxxviii. 15").
  static const Set<String> _needVerse = {
    'is', 'am', 'ex', 'act', 'col', 'tit', 'mar', 'lam', 'jon', 'bar', //
    'sir', 'mic', 'job', 'mark', 'numbers', 'judges', 'wisdom', 'hos', 'pro',
    'song', 'songs', 'mac', 'dan',
  };

  static final Map<(int?, String), BibleBook> _books = {
    for (final book in [...bibleBooks, ...apocryphalBooks]) ...{
      for (final alias in book.aliases)
        if (!alias.contains(' ')) (book.ordinal, alias): book,
      for (final alias in _oldSpellings[book.name] ?? const <String>[])
        (book.ordinal, alias): book,
    },
  };

  /// Names of more than one word, by their first: the rest of each, and the
  /// book.
  static final Map<String, List<(String, BibleBook)>> _longNames = () {
    final names = {
      'song of solomon': 'Song of Solomon',
      'song of songs': 'Song of Solomon',
      'canticle of canticles': 'Song of Solomon',
      'acts of the apostles': 'Acts',
      'wisdom of solomon': 'Wisdom',
    };
    final found = <String, List<(String, BibleBook)>>{};
    for (final MapEntry(key: name, value: book) in names.entries) {
      final space = name.indexOf(' ');
      found.putIfAbsent(name.substring(0, space), () => []).add((
        name.substring(space),
        [...bibleBooks, ...apocryphalBooks].firstWhere((b) => b.name == book)
      ));
    }
    return found;
  }();

  /// The citations in [text], in order, none overlapping another.
  static List<ProofText> find(String text, ProofTextStyle style) =>
      _Reader(text, style).read();

  /// Runs of verses of one chapter, written out: "John 16:13, 16–18". The
  /// first as it is written alone, the rest as their verses.
  static String displayOf(List<ScriptureReference> references) => [
        references.first.display,
        for (final more in references.skip(1))
          more.endVerse == null
              ? '${more.verse}'
              : '${more.verse}\u2013${more.endVerse}',
      ].join(', ');

  /// Psalms of the Greek and Latin Bibles that count the title as a verse, or
  /// as two. (Psalm 9, whose title is one, holds the King James's 9 and 10.)
  static const Set<int> _titleIsOneVerse = {
    3, 4, 5, 6, 7, 8, 10, 11, 17, 18, 19, 20, 21, 29, 30, 33, 35, 37, 38, //
    39, 40, 41, 43, 44, 45, 46, 47, 48, 52, 54, 55, 56, 57, 58, 60, 61, 62,
    63, 64, 66, 67, 68, 69, 74, 75, 76, 79, 80, 82, 83, 84, 87, 88, 91, 101,
    107, 139, 141,
  };
  static const Set<int> _titleIsTwoVerses = {50, 51, 53, 59};

  /// The King James's psalm and verse for [verse] of the Greek [psalm]; the
  /// verse null for a whole psalm. A title is the first verse there.
  static (int, int?) kingJamesPsalm(int psalm, int? verse) {
    (int, int?) at(int chapter, int shift) =>
        (chapter, verse == null ? null : (verse + shift < 1 ? 1 : verse + shift));
    final v = verse ?? 1;
    return switch (psalm) {
      9 => v > 21 ? at(10, -21) : at(9, -1),
      113 => v > 8 ? at(115, -8) : at(114, 0),
      114 => at(116, 0),
      115 => at(116, 9),
      146 => at(147, 0),
      147 => at(147, 11),
      _ => at(
          psalm < 9 || psalm > 147 ? psalm : psalm + 1,
          _titleIsOneVerse.contains(psalm)
              ? -1
              : _titleIsTwoVerses.contains(psalm)
                  ? -2
                  : 0),
    };
  }

  /// The King James's words for the whole of the Greek [psalm], or of [psalm]
  /// to [last]. The Greek 9 and 113 are two psalms there, and the Greek 114,
  /// 115, 146 and 147 are each half of one.
  static ScriptureReference kingJamesWholePsalm(
      BibleBook psalms, int psalm, int? last) {
    final (chapter, verse) = switch (psalm) {
      115 => (116, 10),
      147 => (147, 12),
      _ => (kingJamesPsalm(psalm, null).$1, null),
    };
    final (endChapter, endVerse) = switch (last ?? psalm) {
      9 => (10, null),
      113 => (115, null),
      114 => (116, 9),
      146 => (147, 11),
      final end => (kingJamesPsalm(end, null).$1, null),
    };
    if (chapter != endChapter) {
      // From a second half to another psalm: from the whole of its first.
      return ScriptureReference(psalms, chapter,
          endChapter: endChapter, endVerse: endVerse);
    }
    if (verse == null && endVerse == null) {
      return ScriptureReference(psalms, chapter);
    }
    return ScriptureReference(psalms, chapter,
        verse: verse ?? 1, endVerse: endVerse ?? (chapter == 116 ? 19 : 20));
  }
}

/// A run of verses: [last] is [first] for one alone.
typedef _Run = ({int first, int last});

/// The verses read after a chapter.
typedef _Verses = ({List<_Run> runs, int? endChapter, int end});

class _Reader {
  final String text;
  final ProofTextStyle style;
  final List<int> u;
  final List<ProofText> found = [];

  /// The book and chapter last cited in this paragraph, which "chap. 5" and
  /// "ver. 5" are of, and whether its chapter was in roman numerals.
  _Named? _book;
  int? _chapter;
  bool _roman = false;

  /// Whether this paragraph has cited more than one chapter, or named another
  /// book in passing. A bare "ver. 5" may then be of any of them.
  bool _mixed = false;

  /// Whether the paragraph has since spoken of "this epistle": the one the work
  /// is on, which "chap. 5" is then of, and not the one last cited. "Ver. 5" is
  /// too only after "this very epistle" or "this same letter".
  bool _elsewhere = false;
  bool _wellElsewhere = false;

  /// Where the last citation ended. The further on "chap. 5" is, the likelier
  /// it is of a book named in words ("as our Saviour says"). These are how far
  /// the ones that quote their verse were right, read against the King James
  /// Version (27 December 2026).
  int _last = 0;
  static const int _chapterReach = 300;
  static const int _verseReach = 600;

  _Reader(this.text, this.style) : u = text.codeUnits;

  List<ProofText> read() {
    var i = 0;
    while (i < u.length) {
      if (_isBlankLine(i)) {
        _forget();
        _mixed = false;
      }
      if (!_isWord(u[i]) || (i > 0 && _isWord(u[i - 1]))) {
        i++;
        continue;
      }
      final end = _named(i) ?? _chapterAgain(i) ?? _verseAgain(i);
      if (end == null) _notice(i);
      i = end ?? i + 1;
    }
    return found;
  }

  void _forget() {
    _book = null;
    _chapter = null;
    _elsewhere = false;
    _wellElsewhere = false;
  }

  /// Words that are no citation but say that what follows may be of another
  /// chapter: "in chap. xiv. he describes", "the next chapter", and "xi. xii."
  /// in a list of them. A bare "ver. 5" then stays plain.
  void _notice(int i) {
    final named = _book;
    if (named == null) return;
    final end = _letters(i);
    final word = text.substring(i, end).toLowerCase();
    if (word == 'this') {
      for (final rest in const [' very', ' same', '']) {
        final after = rest.isEmpty ? end : _words(end, rest);
        if (after == null) continue;
        if (_words(after, ' epistle') != null ||
            _words(after, ' letter') != null ||
            _words(after, ' gospel') != null ||
            _words(after, ' book') != null) {
          _elsewhere = true;
          if (rest.isNotEmpty) _wellElsewhere = true;
        }
      }
      return;
    }
    if (_chapterWords.contains(word)) {
      final number = _chapterNumber(_spaces(_skip(end, _stop)));
      if (number != null
          ? number.value != _chapter
          : !_sameChapter.contains(_wordBefore(i))) {
        _mixed = true;
      }
      return;
    }
    if (_roman && end - i > 1 && u[i] >= 0x61) {
      final number = _chapterNumber(i);
      if (number != null &&
          number.value != _chapter &&
          number.value <= named.book.chapters) {
        _mixed = true;
      }
    }
  }

  static const Set<String> _chapterWords = {
    'chap', 'ch', 'chapter', 'chapters', 'chaps', //
  };

  /// "In this chapter", which is the one cited; not "in the next chapter".
  static const Set<String> _sameChapter = {
    'this', 'that', 'the', 'same', 'whole', 'very', 'a', //
  };

  /// The word that ends just before [i], or an empty one.
  String _wordBefore(int i) {
    var end = i;
    while (end > 0 && !_isWord(u[end - 1])) {
      if (u[end - 1] != 0x20 && u[end - 1] != 0x0A) return '';
      end--;
    }
    var start = end;
    while (start > 0 && _isLetter(u[start - 1])) {
      start--;
    }
    return text.substring(start, end).toLowerCase();
  }

  // --------------------------------------------------------------- citations

  /// A book, its chapter and verses, then any more places in it. Null when
  /// none starts at [i]; else where it ends.
  int? _named(int i) {
    final named = _bookAt(i);
    if (named == null) {
      // "As Peter says": what follows may be his.
      if (_isAuthor(i)) _pass(null);
      return null;
    }
    final end = _cited(i, named);
    if (end == null) _pass(named.book);
    return end;
  }

  /// A book named with no place that could be read: unless it is the one last
  /// cited, "chap. 5" may now be of either.
  void _pass(BibleBook? book) {
    if (_book == null || _book!.book.name == book?.name) return;
    _forget();
    _mixed = true;
  }

  int? _cited(int i, _Named named) {
    final book = named.book;
    final stopped = _at(named.end) == _stop;
    var j = _skip(named.end, _stop);
    j = _spaces(_skip(j, _comma));
    if (j == named.end) return null;

    if (book.singleChapter) {
      // "Jude 5", "Jude ver. 5". A chapter and verse ("Jude 1:5") is below.
      final verses = _verses(_verseWord(j) ?? j, 0);
      if (verses != null && _place(j, book) == null) {
        return _add(i, named, 1, verses, roman: false);
      }
    }

    final alias = text.substring(i, named.end).toLowerCase();
    // "Philip II. 3 ships" is a king; the epistle is "Philip. ii. 3".
    if (alias == 'philip' && _at(named.end) == 0x20 && _isCapital(_at(j))) {
      return null;
    }
    final strict = ProofTexts._needVerse.contains(alias);
    final chapterWord = _chapterWord(j);
    j = chapterWord ?? j;
    final place = _place(j, book);
    // "Than I. John iii. 16": the Gospel, or the first epistle.
    if (place != null &&
        book.name == 'John' &&
        place.chapter <= 5 &&
        _afterNumeral(i)) {
      return null;
    }
    if (place != null && (stopped || alias != 'is' && alias != 'am')) {
      final end = _add(i, named, place.chapter, place.verses,
          roman: place.roman);
      return _more(end);
    }
    if (strict && chapterWord == null) return null;
    return _wholeChapter(i, j, named, sure: chapterWord != null);
  }

  /// "Rom. viii.", "Psalm 51", "Matthew 5-7", "John chap. 14": a chapter and
  /// no verse.
  int? _wholeChapter(int start, int j, _Named named, {required bool sure}) {
    final number = _chapterNumber(j);
    if (number == null || number.value > named.book.chapters) return null;
    // "Ruth, 1 Samuel" is two books, and "2 Thessalonians, 1 to Timothy" a
    // list of them.
    if (_bookAt(j) != null) return null;
    if (!sure && _at(_skip(named.end, _stop)) == _comma) return null;
    // "Leo XIII" and "John XXII" are popes; books are cited so in capitals
    // only with a verse, or after "chap.".
    if (number.roman &&
        !sure &&
        u[j] < 0x61 &&
        (named.book.name != 'Psalms' || number.value == 1)) {
      return null;
    }
    // A verse that couldn't be read, "Ps. 1. 19" for "Ps. l. 19": the
    // chapter can't be trusted either.
    var k = _spaces(number.end);
    if (k < u.length &&
        (u[k] == _stop || u[k] == _comma || u[k] == _colon)) {
      k = _spaces(k + 1);
    }
    if (_isDigit(_at(k)) && _bookAt(k) == null) return null;
    if (_verseWord(k) case final word? when _isDigit(_at(word))) return null;
    int? last;
    var end = number.end;
    final dash = _dash(end);
    if (dash != null) {
      final to = _chapterNumber(dash);
      if (to != null) {
        if (to.value <= number.value || to.value > named.book.chapters) {
          return null;
        }
        last = to.value;
        end = to.end;
      }
    }
    _emit(start, end, named, number.value, const [], last);
    _last = end;
    _remember(named, number.value, number.roman);
    return end;
  }

  /// "chap. xiv. 15" and "ch. 3:5": the book last named.
  int? _chapterAgain(int i) {
    final named = _book;
    if (named == null || _elsewhere || i - _last > _chapterReach) return null;
    final j = _chapterWord(i);
    if (j == null) return null;
    final place = _place(j, named.book);
    if (place == null) return null;
    return _more(
        _add(i, named, place.chapter, place.verses, roman: place.roman));
  }

  /// "ver. 5", "verses 5-7": the chapter last named. "v. 5" is the fifth
  /// chapter as often as the fifth verse where chapters are in roman numerals.
  int? _verseAgain(int i) {
    final named = _book;
    final chapter = _chapter;
    if (named == null || chapter == null || _mixed || _wellElsewhere) {
      return null;
    }
    if (i - _last > _verseReach) return null;
    final j = _verseWord(i);
    if (j == null || (_roman && (_at(i + 1) | 0x20) != 0x65)) return null;
    final verses = _verses(j, 0);
    if (verses == null) return null;
    return _add(i, named, chapter, verses, roman: _roman);
  }

  /// More places in the same book: "; 5:1", ", and xiv. 15", ".3.17".
  int _more(int end) {
    final named = _book!;
    while (true) {
      var j = _spaces(end);
      // The stop of "ff.;" ends an abbreviation, not the sentence.
      if (_at(end - 1) == 0x66 && _at(end) == _stop) j = _spaces(end + 1);
      final mark = _at(j);
      final marked = mark == _semicolon || mark == _comma || mark == _stop;
      if (marked) j = _spaces(j + 1);
      final joined = _joiner(j);
      j = joined ?? j;
      final word = _chapterWord(j);
      final start = j;
      j = word ?? j;
      if (word == null) {
        // Nothing between, or a full stop: the next sentence, unless it is
        // set tight, "Gen. 2.17.3.17", or in numerals, "John vi. 69. iii. 18".
        if (!marked && joined == null) return end;
        if (mark == _stop &&
            joined == null &&
            j != end + 1 &&
            !(_roman && _at(j) >= 0x61)) {
          return end;
        }
        // "John 3, 5, 6, 7" goes on in verses.
        if (style.commas && mark != _semicolon && joined == null) return end;
      }
      if (_bookAt(j) != null) return end;
      final place = _place(j, named.book);
      if (place == null) return end;
      end = _add(start, named, place.chapter, place.verses,
          roman: place.roman);
    }
  }

  int _add(int start, _Named named, int chapter, _Verses verses,
      {required bool roman}) {
    _emit(start, verses.end, named, chapter, verses.runs, verses.endChapter);
    _last = verses.end;
    _remember(named, verses.endChapter ?? chapter, roman);
    return verses.end;
  }

  void _remember(_Named named, int chapter, bool roman) {
    if (_book != null &&
        (_book!.book.name != named.book.name || _chapter != chapter)) {
      _mixed = true;
    }
    _book = named;
    _chapter = chapter;
    _roman = roman;
    _elsewhere = false;
    _wellElsewhere = false;
  }

  /// Whether the citation that ends at [end] is one of the work's misprints.
  bool _isMisprint(int end) => style.misprints.any((words) =>
      end >= words.length && text.startsWith(words, end - words.length));

  void _emit(int start, int end, _Named named, int chapter, List<_Run> runs,
      int? endChapter) {
    if (_isMisprint(end)) return;
    final book = named.book;
    List<ScriptureReference> written((int, int?) Function(int, int?) place) {
      if (runs.isEmpty) {
        return [
          ScriptureReference(book, place(chapter, null).$1,
              endChapter:
                  endChapter == null ? null : place(endChapter, null).$1)
        ];
      }
      return [
        for (final run in runs)
          () {
            final (first, verse) = place(chapter, run.first);
            final (last, to) = place(endChapter ?? chapter, run.last);
            return ScriptureReference(book, first,
                verse: verse,
                endChapter: last == first ? null : last,
                endVerse: last == first && to == verse ? null : to);
          }(),
      ];
    }

    final cited = written((c, v) => (c, v));
    final references = !style.greekPsalms || book.name != 'Psalms'
        ? cited
        : runs.isEmpty
            ? [ProofTexts.kingJamesWholePsalm(book, chapter, endChapter)]
            : written(ProofTexts.kingJamesPsalm);
    var label = ProofTexts.displayOf(cited);
    if (named.cited case final name?) {
      label = name + label.substring(book.name.length);
    }
    found.add(ProofText(
        start: start, end: end, label: label, references: references));
  }

  // ------------------------------------------------------------------- books

  /// The book named at [i], with its number if it has one, or null.
  _Named? _bookAt(int i) {
    final ordinal = _ordinalAt(i);
    if (ordinal != null) return _titleAt(ordinal.$2, ordinal.$1);
    return _titleAt(i, null);
  }

  _Named? _titleAt(int i, int? ordinal) {
    // Capitalised: "job 3" and "acts 5" in a sentence aren't books.
    if (_at(i) < 0x41 || _at(i) > 0x5A) return null;
    var end = i;
    while (_isLetter(_at(end))) {
      end++;
    }
    final word = text.substring(i, end).toLowerCase();
    if (ordinal == null) {
      for (final (rest, book) in ProofTexts._longNames[word] ??
          const <(String, BibleBook)>[]) {
        if (_words(end, rest) case final after?) {
          return (book: book, cited: null, end: after);
        }
      }
    }
    if ((style.latin || style.fourKings) &&
        ordinal != null &&
        const {'kings', 'kgs', 'kin', 'ki'}.contains(word)) {
      final name = const ['1 Samuel', '2 Samuel', '1 Kings', '2 Kings']
          .elementAt(ordinal - 1);
      return (
        book: bibleBooks.firstWhere((b) => b.name == name),
        cited: '$ordinal Kings',
        end: end
      );
    }
    final book = ProofTexts._books[(ordinal, word)];
    return book == null ? null : (book: book, cited: null, end: end);
  }

  /// Whether a numbered book's name stands at [i] without its number:
  /// "Peter", "Samuel".
  bool _isAuthor(int i) {
    if (_at(i) < 0x41 || _at(i) > 0x5A) return false;
    var end = i;
    while (_isLetter(_at(end))) {
      end++;
    }
    return end - i > 4 &&
        ProofTexts._books
            .containsKey((1, text.substring(i, end).toLowerCase()));
  }

  /// Whether "I.", "II." or "III." stands just before [i].
  bool _afterNumeral(int i) {
    var end = i - 1;
    while (_at(end) == 0x20) {
      end--;
    }
    if (_at(end) != _stop) return false;
    var start = end;
    while (_at(start - 1) == 0x49) {
      start--;
    }
    return end - start > 0 && end - start < 4 && !_isWord(_at(start - 1));
  }

  /// 1 to 4 before a name, and where the name begins: "1 Cor", "II Tim",
  /// "i Pet" (a scan's 1), "First John", "1 S. John", "(I. Cor".
  (int, int)? _ordinalAt(int i) {
    var end = i;
    while (_isWord(_at(end))) {
      end++;
    }
    if (end == i || end - i > 6) return null;
    final written = text.substring(i, end);
    final number = switch (written) {
      '1' || 'I' || 'i' || '1st' || 'First' || 'first' => 1,
      '2' || 'II' || 'ii' || '2nd' || 'Second' || 'second' => 2,
      '3' || 'III' || 'iii' || '3rd' || 'Third' || 'third' => 3,
      '4' || 'IV' || 'iv' => 4,
      _ => null,
    };
    if (number == null) return null;
    var j = end;
    if (_at(j) == _stop) {
      // "1. John 3:16" at the start of a line is a list's first point.
      final before = i == 0 ? 0x0A : u[i - 1];
      if (before == 0x0A) return null;
      // "He is greater than I. John xiv. 28" is the Gospel.
      if (!_isDigit(u[i]) &&
          before != 0x28 &&
          before != 0x5B &&
          !const {'in', 'see'}.contains(_wordBefore(i))) {
        return null;
      }
      j++;
    }
    j = _spaces(j);
    // "1 S. John" and "1 St. Peter".
    if (_at(j) == 0x53) {
      final saint = _skip(j + 1, 0x74);
      if (_at(saint) == _stop) j = _spaces(saint + 1);
    }
    // "1John", but not "IJohn".
    if (j == end && !_isDigit(u[i])) return null;
    return (number, j);
  }

  // ------------------------------------------------------- chapters and verses

  /// A chapter and its verses at [i]: "3:28", "iii. 28", "8.6", and "14, 23"
  /// in a work that writes so. Null when it isn't one, or [book] hasn't got
  /// the chapter.
  ({int chapter, bool roman, _Verses verses})? _place(int i, BibleBook book) {
    final number = _chapterNumber(i);
    if (number == null || number.value > book.chapters) return null;
    final verse = _verseAfter(number.end, roman: number.roman);
    if (verse == null) return null;
    final verses = _verses(verse, number.value);
    if (verses == null) return null;
    if (verses.endChapter case final end? when end > book.chapters) return null;
    return (chapter: number.value, roman: number.roman, verses: verses);
  }

  /// Where the verse begins after a chapter that ends at [i].
  int? _verseAfter(int i, {required bool roman}) {
    final mark = _at(i);
    final marked = mark == _stop || mark == _comma || mark == _semicolon;
    final after = _spaces(marked ? i + 1 : i);
    if (_verseWord(after) case final word? when _isDigit(_at(word))) {
      return word;
    }
    final colon = _spaces(i);
    if (_at(colon) == _colon) {
      final verse = _spaces(colon + 1);
      return _isDigit(_at(verse)) ? verse : null;
    }
    if (roman) {
      // "ii., 9".
      if (mark == _stop && _at(i + 1) == _comma) {
        final verse = _spaces(i + 2);
        return _isDigit(_at(verse)) ? verse : null;
      }
      if (mark == _semicolon || after == i) return null;
      return _isDigit(_at(after)) ? after : null;
    }
    if (mark == _stop && _isDigit(_at(i + 1))) return i + 1;
    if (style.commas && mark == _comma && _isDigit(_at(after))) return after;
    return null;
  }

  /// The verses at [i], of [chapter] (0 where a run can't leave it).
  _Verses? _verses(int i, int chapter) {
    final first = _verse(i);
    if (first == null) return null;
    final runs = <_Run>[];
    var number = first.value;
    var end = first.end;
    while (true) {
      final dash = _dash(end);
      if (dash != null) {
        // "3:21-4:2" and "iii. 21-iv. 2".
        final to = _chapterNumber(dash);
        if (to != null && chapter > 0 && runs.isEmpty && to.value > chapter) {
          final verse = _verseAfter(to.end, roman: to.roman);
          final last = verse == null ? null : _verse(verse);
          if (last != null && _at(to.end) != _comma) {
            return (
              runs: [(first: number, last: last.value)],
              endChapter: to.value,
              end: last.end
            );
          }
        }
        final last = _verse(dash);
        if (last != null && last.value > number) {
          _join(runs, number, last.value);
          number = last.value;
          end = last.end;
        } else {
          _join(runs, number, number);
        }
      } else {
        _join(runs, number, number);
      }
      // ", 21" and " and 21", and ".21" after "Rom. 3, 20": verses in a list
      // go up.
      var j = _spaces(end);
      final comma = _at(j) == _comma ||
          (style.commas && _at(end) == _stop && _isDigit(_at(end + 1)));
      if (comma) j = _spaces(j + 1);
      final joined = _joiner(j);
      if (!comma && joined == null) break;
      j = joined ?? j;
      final next = _verse(j);
      if (next == null || next.value <= number || _bookAt(j) != null) break;
      number = next.value;
      end = next.end;
    }
    return (runs: runs, endChapter: null, end: end);
  }

  static void _join(List<_Run> runs, int first, int last) {
    if (runs.isNotEmpty && runs.last.last + 1 == first) {
      runs.last = (first: runs.last.first, last: last);
    } else {
      runs.add((first: first, last: last));
    }
  }

  /// A verse's number at [i], and a letter for its half ("5b").
  ({int value, int end})? _verse(int i) {
    var end = i;
    while (_isDigit(_at(end))) {
      end++;
    }
    if (end == i || end - i > 3) return null;
    final value = int.parse(text.substring(i, end));
    if (value < 1 || value > 176) return null;
    // "11ff.", "1 f.": and what follows it.
    final on = _at(end) == 0x20 ? end + 1 : end;
    if (_words(on, 'f') ?? _words(on, 'ff') case final after?) {
      if (_at(after) == _stop || on == end) return (value: value, end: after);
    }
    if (_isLetter(_at(end))) {
      if (_at(end) < 0x61 || _at(end) > 0x63 || _isWord(_at(end + 1))) {
        return null;
      }
      return (value: value, end: end + 1);
    }
    // "5:1" is a chapter; so is "5.1". Not where verses follow a comma.
    if (!style.commas) {
      final colon = _spaces(end);
      if (_at(colon) == _colon && _isDigit(_at(_spaces(colon + 1)))) {
        return null;
      }
      if (_at(end) == _stop && _isDigit(_at(end + 1)) && _endsAt(end + 1)) {
        return null;
      }
    }
    // "James I. 5 February 1603".
    if (_at(end) == 0x20 && _isMonth(end + 1)) return null;
    // A scan's "1 6" is 16, or it isn't: unless a numbered book comes next.
    final space = _spaces(end);
    if (space > end && _isDigit(_at(space)) && _bookAt(space) == null) {
      return null;
    }
    return (value: value, end: end);
  }

  static const Set<String> _months = {
    'January', 'February', 'March', 'April', 'June', 'July', 'August', //
    'September', 'October', 'November', 'December',
  };

  /// Whether a month is named at [i]. May begins sentences too, so it is one
  /// only with its year: "5 May 1603".
  bool _isMonth(int i) {
    final word = _wordAt(i);
    if (word != 'May') return _months.contains(word);
    final year = _spaces(_skip(_letters(i), _comma));
    var end = year;
    while (_isDigit(_at(end))) {
      end++;
    }
    return end - year == 4;
  }

  /// Whether the number at [i] ends there, rather than going on as the chapter
  /// of a place set tight: after "2.17", ".3.17" is another place.
  bool _endsAt(int i) {
    var end = i;
    while (_isDigit(_at(end))) {
      end++;
    }
    return !(_at(end) == _stop && _isDigit(_at(end + 1)));
  }

  /// A chapter's number at [i], arabic or roman (all of one case).
  ({int value, int end, bool roman})? _chapterNumber(int i) {
    var end = i;
    if (_isDigit(_at(i))) {
      while (_isDigit(_at(end))) {
        end++;
      }
      if (end - i > 3 || _isLetter(_at(end))) return null;
      final value = int.parse(text.substring(i, end));
      return value < 1 ? null : (value: value, end: end, roman: false);
    }
    while (_isLetter(_at(end))) {
      end++;
    }
    if (end == i || end - i > 8 || _isWord(_at(end))) return null;
    final written = text.substring(i, end);
    final lower = written.toLowerCase();
    if (written != lower && written != written.toUpperCase()) return null;
    final value = _romanValue(lower);
    return value == null ? null : (value: value, end: end, roman: true);
  }

  static const List<(int, String)> _numerals = [
    (100, 'c'), (90, 'xc'), (50, 'l'), (40, 'xl'), (10, 'x'), //
    (9, 'ix'), (5, 'v'), (4, 'iv'), (1, 'i'),
  ];

  /// What a roman numeral is, or null when it isn't written properly.
  static int? _romanValue(String numeral) {
    var value = 0;
    var i = 0;
    for (final (worth, letters) in _numerals) {
      while (numeral.startsWith(letters, i)) {
        value += worth;
        i += letters.length;
      }
    }
    if (i != numeral.length || value > 199) return null;
    var left = value;
    final proper = StringBuffer();
    for (final (worth, letters) in _numerals) {
      while (left >= worth) {
        proper.write(letters);
        left -= worth;
      }
    }
    return proper.toString() == numeral ? value : null;
  }

  // ------------------------------------------------------------------- pieces

  static const int _stop = 0x2E, _comma = 0x2C, _colon = 0x3A;
  static const int _semicolon = 0x3B;

  int _at(int i) => i >= 0 && i < u.length ? u[i] : 0;

  static bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

  /// ASCII letters, and the accented ones that would make a longer word of
  /// what looks like an abbreviation.
  static bool _isLetter(int unit) =>
      (unit >= 0x41 && unit <= 0x5A) ||
      (unit >= 0x61 && unit <= 0x7A) ||
      (unit >= 0xC0 && unit <= 0x24F && unit != 0xD7 && unit != 0xF7);

  static bool _isCapital(int unit) => unit >= 0x41 && unit <= 0x5A;

  static bool _isWord(int unit) => _isDigit(unit) || _isLetter(unit);

  /// Where the run of letters at [i] ends.
  int _letters(int i) {
    while (_isLetter(_at(i))) {
      i++;
    }
    return i;
  }

  String _wordAt(int i) => text.substring(i, _letters(i));

  int _skip(int i, int unit) => _at(i) == unit ? i + 1 : i;

  /// Past spaces, and at most one line's end.
  int _spaces(int i) {
    var lines = 0;
    while (true) {
      final unit = _at(i);
      if (unit == 0x0A && ++lines > 1) return i;
      if (unit != 0x20 && unit != 0x09 && unit != 0x0A && unit != 0x0D &&
          unit != 0xA0) {
        return i;
      }
      i++;
    }
  }

  /// Whether the text between paragraphs begins at [i].
  bool _isBlankLine(int i) {
    if (u[i] != 0x0A) return false;
    var j = i + 1;
    while (_at(j) == 0x20 || _at(j) == 0x09 || _at(j) == 0x0D) {
      j++;
    }
    return _at(j) == 0x0A;
  }

  /// Past a dash that joins two numbers, "-", "\u2013" and Ridgley's ",\u2014".
  int? _dash(int i) {
    var j = i;
    while (_at(j) == 0x20) {
      j++;
    }
    j = _skip(j, _comma);
    while (_at(j) == 0x20) {
      j++;
    }
    final start = j;
    while (_at(j) == 0x2D || (_at(j) >= 0x2010 && _at(j) <= 0x2014)) {
      j++;
    }
    if (j == start) return null;
    while (_at(j) == 0x20) {
      j++;
    }
    return j;
  }

  /// Past "and" or "&" and the space after.
  int? _joiner(int i) {
    if (_at(i) == 0x26) return _spaces(i + 1);
    final end = _words(i, 'and');
    if (end == null) return null;
    final after = _spaces(end);
    return after == end ? null : after;
  }

  /// Past "chap.", "ch.", "chapter" and the space after.
  int? _chapterWord(int i) => _word(i, _chapterWords);

  /// Past "ver.", "verse", "v." and the space after.
  int? _verseWord(int i) {
    final end = _word(i, const {'ver', 'vers', 'verse', 'verses'});
    if (end != null) return end;
    final short = _word(i, const {'v', 'vv'});
    if (short == null) return null;
    var stop = i;
    while (_isLetter(_at(stop))) {
      stop++;
    }
    return _at(stop) == _stop ? short : null;
  }

  int? _word(int i, Set<String> words) {
    var end = i;
    while (_isLetter(_at(end))) {
      end++;
    }
    if (end == i || end - i > 8) return null;
    if (!words.contains(text.substring(i, end).toLowerCase())) return null;
    final after = _spaces(_skip(end, _stop));
    return after == end ? null : after;
  }

  /// Past [words], whose spaces are any run of them, in any case.
  int? _words(int i, String words) {
    for (final unit in words.codeUnits) {
      if (unit == 0x20) {
        final after = _spaces(i);
        if (after == i) return null;
        i = after;
      } else {
        if ((_at(i) | 0x20) != unit) return null;
        i++;
      }
    }
    return _isWord(_at(i)) ? null : i;
  }
}
