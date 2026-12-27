/// Reading a Bible reference out of what a reader typed: "Romans 3:28",
/// "Ps 23", "1 Cor 13:4-7", "jn 3:16".
///
/// The native Apple app has the same parser (`ScriptureReference` in
/// apple/CouncilCore/Sources/CouncilCore/Reading/ScriptureReference.swift),
/// and both are held to shared/golden/references/references.json: the book
/// table, what each test string parses to, and what each sentence holds.
/// Change one, change the other and the fixture with them.
///
/// The book names are the ones the bundled King James Version titles its
/// chapters with ("Song of Solomon 2", "Psalms 23"), so a reference finds its
/// chapter by title. Nothing here reads the corpus: whether a verse exists is
/// for the lookup to find out (`DatabaseService.scripturePassage`).
library;

/// One book of the Protestant canon, as the bundled KJV names it.
class BibleBook {
  /// "Genesis", "1 Samuel", "Song of Solomon": the chapter titles' stem.
  final String name;

  /// 1, 2 or 3 for "1 Samuel", "2 Kings", "3 John"; null for the rest.
  final int? ordinal;

  /// The name without its number, lowercased, then the abbreviations a
  /// reader might type, lowercased and without a full stop. A numbered book's
  /// aliases are its stem's ("samuel", "sam"), and need the number in front.
  final List<String> aliases;

  final int chapters;

  const BibleBook(this.name, this.ordinal, this.chapters, this.aliases);

  /// Obadiah, Philemon, 2 and 3 John, Jude: a lone number after the name is
  /// a verse ("Jude 5"), as it is usually written.
  bool get singleChapter => chapters == 1;
}

/// The 66 books in canonical order.
///
/// Two-letter forms that are also common words or abbreviations ("re",
/// "pr", "pp", "mr", "na") are left out on purpose: "pp 23" is pages, not
/// Philippians.
const List<BibleBook> bibleBooks = [
  BibleBook('Genesis', null, 50, ['genesis', 'gen', 'gn']),
  BibleBook('Exodus', null, 40, ['exodus', 'exod', 'exo', 'ex']),
  BibleBook('Leviticus', null, 27, ['leviticus', 'lev', 'lv']),
  BibleBook('Numbers', null, 36, ['numbers', 'num', 'numb', 'nm']),
  BibleBook('Deuteronomy', null, 34, ['deuteronomy', 'deut', 'deu', 'dt']),
  BibleBook('Joshua', null, 24, ['joshua', 'josh', 'jos', 'jsh']),
  BibleBook('Judges', null, 21, ['judges', 'judg', 'jdg', 'jdgs', 'jg']),
  BibleBook('Ruth', null, 4, ['ruth', 'rth']),
  BibleBook('1 Samuel', 1, 31, ['samuel', 'sam', 'sa', 'sm']),
  BibleBook('2 Samuel', 2, 24, ['samuel', 'sam', 'sa', 'sm']),
  BibleBook('1 Kings', 1, 22, ['kings', 'kgs', 'kin', 'ki']),
  BibleBook('2 Kings', 2, 25, ['kings', 'kgs', 'kin', 'ki']),
  BibleBook('1 Chronicles', 1, 29, ['chronicles', 'chron', 'chr', 'ch']),
  BibleBook('2 Chronicles', 2, 36, ['chronicles', 'chron', 'chr', 'ch']),
  BibleBook('Ezra', null, 10, ['ezra', 'ezr']),
  BibleBook('Nehemiah', null, 13, ['nehemiah', 'neh']),
  BibleBook('Esther', null, 10, ['esther', 'esth', 'est']),
  BibleBook('Job', null, 42, ['job', 'jb']),
  BibleBook(
      'Psalms', null, 150, ['psalms', 'psalm', 'ps', 'psa', 'pss', 'psm', 'pslm']),
  BibleBook('Proverbs', null, 31, ['proverbs', 'prov', 'prv', 'pro']),
  BibleBook('Ecclesiastes', null, 12,
      ['ecclesiastes', 'eccl', 'eccles', 'ecc', 'ec', 'qoh', 'qoheleth']),
  BibleBook('Song of Solomon', null, 8, [
    'song of solomon',
    'song of songs',
    'song of sol',
    'canticle of canticles',
    'canticles',
    'cant',
    'songs',
    'song',
    'sos',
  ]),
  BibleBook('Isaiah', null, 66, ['isaiah', 'isa', 'is']),
  BibleBook('Jeremiah', null, 52, ['jeremiah', 'jer', 'jr']),
  BibleBook('Lamentations', null, 5, ['lamentations', 'lam']),
  BibleBook('Ezekiel', null, 48, ['ezekiel', 'ezek', 'eze', 'ezk']),
  BibleBook('Daniel', null, 12, ['daniel', 'dan', 'dn']),
  BibleBook('Hosea', null, 14, ['hosea', 'hos']),
  BibleBook('Joel', null, 3, ['joel', 'jl']),
  BibleBook('Amos', null, 9, ['amos', 'am']),
  BibleBook('Obadiah', null, 1, ['obadiah', 'obad', 'ob']),
  BibleBook('Jonah', null, 4, ['jonah', 'jon', 'jnh']),
  BibleBook('Micah', null, 7, ['micah', 'mic', 'mc']),
  BibleBook('Nahum', null, 3, ['nahum', 'nah']),
  BibleBook('Habakkuk', null, 3, ['habakkuk', 'hab', 'hb']),
  BibleBook('Zephaniah', null, 3, ['zephaniah', 'zeph', 'zep', 'zp']),
  BibleBook('Haggai', null, 2, ['haggai', 'hag', 'hg']),
  BibleBook('Zechariah', null, 14, ['zechariah', 'zech', 'zec', 'zc']),
  BibleBook('Malachi', null, 4, ['malachi', 'mal', 'ml']),
  BibleBook('Matthew', null, 28, ['matthew', 'matt', 'mat', 'mt']),
  BibleBook('Mark', null, 16, ['mark', 'mrk', 'mk']),
  BibleBook('Luke', null, 24, ['luke', 'luk', 'lk']),
  BibleBook('John', null, 21, ['john', 'jn', 'jhn', 'joh']),
  BibleBook('Acts', null, 28, ['acts of the apostles', 'acts', 'act']),
  BibleBook('Romans', null, 16, ['romans', 'rom', 'rm']),
  BibleBook('1 Corinthians', 1, 16, ['corinthians', 'cor']),
  BibleBook('2 Corinthians', 2, 13, ['corinthians', 'cor']),
  BibleBook('Galatians', null, 6, ['galatians', 'gal']),
  BibleBook('Ephesians', null, 6, ['ephesians', 'ephes', 'eph']),
  BibleBook('Philippians', null, 4, ['philippians', 'phil', 'php']),
  BibleBook('Colossians', null, 4, ['colossians', 'col']),
  BibleBook('1 Thessalonians', 1, 5, ['thessalonians', 'thess', 'thes', 'th']),
  BibleBook('2 Thessalonians', 2, 3, ['thessalonians', 'thess', 'thes', 'th']),
  BibleBook('1 Timothy', 1, 6, ['timothy', 'tim', 'tm']),
  BibleBook('2 Timothy', 2, 4, ['timothy', 'tim', 'tm']),
  BibleBook('Titus', null, 3, ['titus', 'tit']),
  BibleBook('Philemon', null, 1, ['philemon', 'philem', 'phm', 'phlm']),
  BibleBook('Hebrews', null, 13, ['hebrews', 'heb']),
  BibleBook('James', null, 5, ['james', 'jas', 'jm']),
  BibleBook('1 Peter', 1, 5, ['peter', 'pet', 'pt']),
  BibleBook('2 Peter', 2, 3, ['peter', 'pet', 'pt']),
  BibleBook('1 John', 1, 5, ['john', 'jn', 'jhn', 'joh']),
  BibleBook('2 John', 2, 1, ['john', 'jn', 'jhn', 'joh']),
  BibleBook('3 John', 3, 1, ['john', 'jn', 'jhn', 'joh']),
  BibleBook('Jude', null, 1, ['jude', 'jde']),
  BibleBook('Revelation', null, 22,
      ['revelation', 'revelations', 'apocalypse', 'rev', 'rv']),
];

/// A place in the Bible: a chapter, a verse, or a run of either.
///
/// [verse] null is the whole chapter (or, with [endChapter], chapters
/// [chapter] to [endChapter]). [endChapter] is set only when the run crosses
/// into a later chapter, and [endVerse] only when the run ends somewhere
/// other than where it starts.
class ScriptureReference {
  final BibleBook book;
  final int chapter;
  final int? verse;
  final int? endChapter;
  final int? endVerse;

  const ScriptureReference(
    this.book,
    this.chapter, {
    this.verse,
    this.endChapter,
    this.endVerse,
  });

  /// The chapter's title in the bundled KJV, which is how it is found:
  /// "Romans 3", "Song of Solomon 2", "Jude 1".
  String get chapterTitle => '${book.name} $chapter';

  /// The same place where its chapter counts [verses] more verses before it.
  ScriptureReference shifted(int verses) => ScriptureReference(book, chapter,
      verse: verse == null ? null : verse! + verses,
      endChapter: endChapter,
      endVerse: endVerse == null ? null : endVerse! + verses);

  /// The verses to mark in the first chapter, first and last; null for a
  /// whole chapter. A run into a later chapter marks to the end of the
  /// first ([last] null).
  ({int first, int? last})? get versesInFirstChapter {
    final verse = this.verse;
    if (verse == null) return null;
    if (endChapter != null) return (first: verse, last: null);
    return (first: verse, last: endVerse ?? verse);
  }

  /// As it is usually written: "Romans 3:28", "John 3:16–18", "Psalm 23",
  /// "Psalms 1–3", "Romans 3:21–4:2", "Jude 5", "Jude". The range dash is an
  /// en dash.
  String get display {
    final verse = this.verse;
    final endChapter = this.endChapter;
    final endVerse = this.endVerse;
    // One psalm is "Psalm 23"; the book, or several, is "Psalms".
    final name =
        book.name == 'Psalms' && endChapter == null ? 'Psalm' : book.name;
    if (book.singleChapter) {
      if (verse == null) return name;
      return endVerse == null ? '$name $verse' : '$name $verse–$endVerse';
    }
    if (verse == null) {
      if (endChapter == null) return '$name $chapter';
      return endVerse == null
          ? '$name $chapter–$endChapter'
          : '$name $chapter–$endChapter:$endVerse';
    }
    if (endChapter != null) {
      return '$name $chapter:$verse–$endChapter:$endVerse';
    }
    return endVerse == null
        ? '$name $chapter:$verse'
        : '$name $chapter:$verse–$endVerse';
  }

  @override
  String toString() => display;

  @override
  bool operator ==(Object other) =>
      other is ScriptureReference &&
      other.book.name == book.name &&
      other.chapter == chapter &&
      other.verse == verse &&
      other.endChapter == endChapter &&
      other.endVerse == endVerse;

  @override
  int get hashCode =>
      Object.hash(book.name, chapter, verse, endChapter, endVerse);

  // ------------------------------------------------------------------ parsing

  /// [text] as one reference, the whole of it give or take surrounding space
  /// and a closing full stop or question mark, or null when it is anything
  /// more or less: "Romans 3:28" is a reference, "Romans 3:28 and grace" is
  /// not. What Search uses, so that only a query that *is* a reference goes
  /// straight to the verse.
  static ScriptureReference? parse(String text) {
    final match = _whole.firstMatch(text);
    if (match == null) return null;
    return _resolve(match, prose: false);
  }

  /// Every reference in [text], in order: "What does Paul mean in Rom 3:28
  /// and Jas 2:24?" holds Romans 3:28 and James 2:24. What Ask uses.
  ///
  /// Stricter than [parse] about words that are also ordinary English
  /// ("mark 2", "job 3"): in a sentence they need a capital letter or a verse
  /// to count. "Is" and "Am" (Isaiah, Amos) need both, so "it is 3:30" is a
  /// time and not Isaiah.
  static List<ScriptureReference> findAll(String text) => [
        for (final match in _anywhere.allMatches(text))
          if (_resolve(match, prose: true) case final reference?) reference,
      ];

  /// Group 1 the number in front, 2 the book, 3 the chapter, 4 the verse,
  /// 5 and 6 the end of a run ("-18", "-4:2"). Digits are `[0-9]`, not
  /// `\d`, which in the Apple app's ICU takes every script's digits.
  static final String _core = '(?:($_ordinals)\\s*)?($_aliasPattern)\\.?\\s*'
      '([0-9]{1,3})'
      '(?:\\s*[:.]\\s*([0-9]{1,3})[ab]?)?'
      '(?:\\s*[-\u2010\u2011\u2013\u2014]\\s*([0-9]{1,3})'
      '(?:\\s*[:.]\\s*([0-9]{1,3}))?[ab]?)?';

  /// The pattern text both apps build, exposed for the shared fixture's
  /// test, which checks the Swift side builds the same string.
  static String get pattern => _core;

  static const String _ordinals = '[123]|iii|ii|i|1st|2nd|3rd|first|second|third';

  static final RegExp _anywhere = RegExp(
    '(?<![\\p{L}\\p{N}])$_core(?![\\p{L}\\p{N}])',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _whole = RegExp(
    '^\\s*$_core[.?!]?\\s*\$',
    caseSensitive: false,
    unicode: true,
  );

  /// Every alias, longest first so "song of songs" is tried before "song",
  /// then alphabetically, with its spaces matching any run of whitespace.
  static final String _aliasPattern = () {
    final aliases = {
      for (final book in bibleBooks) ...book.aliases,
    }.toList()
      ..sort((a, b) {
        final byLength = b.length.compareTo(a.length);
        return byLength != 0 ? byLength : a.compareTo(b);
      });
    return aliases.map((a) => a.replaceAll(' ', '\\s+')).join('|');
  }();

  /// Books by number and alias: (null, "romans"), (1, "cor").
  static final Map<(int?, String), BibleBook> _byAlias = {
    for (final book in bibleBooks)
      for (final alias in book.aliases) (book.ordinal, alias): book,
  };

  /// Words that are also ordinary English, which in a sentence need a
  /// capital or a verse to be read as a book.
  static const Set<String> _ordinaryWords = {
    'act', 'acts', 'col', 'ex', 'hos', 'job', 'jon', 'judges', 'lam', //
    'mark', 'numbers', 'pro', 'song', 'songs',
  };

  /// Words that are a book only with a verse, everywhere, and in a sentence
  /// only with a capital as well.
  static const Set<String> _strictWords = {'is', 'am'};

  static int? _ordinal(String? text) => switch (text?.toLowerCase()) {
        null => null,
        '1' || 'i' || '1st' || 'first' => 1,
        '2' || 'ii' || '2nd' || 'second' => 2,
        '3' || 'iii' || '3rd' || 'third' => 3,
        _ => null,
      };

  static ScriptureReference? _resolve(RegExpMatch match,
      {required bool prose}) {
    final typed = match.group(2)!;
    final alias = typed.toLowerCase().split(RegExp(r'\s+')).join(' ');
    final ordinal = _ordinal(match.group(1));
    // A number in front of a book that has none ("read 2 Romans 8") is not
    // part of the reference in a sentence; on its own it makes no reference.
    final book = _byAlias[(ordinal, alias)] ??
        (ordinal == null || !prose ? null : _byAlias[(null, alias)]);
    if (book == null) return null;

    final chapter = int.parse(match.group(3)!);
    final verse = _int(match.group(4));
    final end1 = _int(match.group(5));
    final end2 = _int(match.group(6));

    final capital = typed[0] != typed[0].toLowerCase();
    if (_strictWords.contains(alias) &&
        (verse == null || (prose && !capital))) {
      return null;
    }
    if (prose &&
        book.ordinal == null &&
        _ordinaryWords.contains(alias) &&
        verse == null &&
        !capital) {
      return null;
    }

    return _build(book, chapter, verse, end1, end2);
  }

  static int? _int(String? text) => text == null ? null : int.parse(text);

  /// The reference the numbers make in [book], or null when they don't make
  /// one: a chapter the book doesn't have, a verse 0, a run that ends before
  /// it starts.
  static ScriptureReference? _build(
      BibleBook book, int chapter, int? verse, int? end1, int? end2) {
    if (book.singleChapter && verse == null) {
      // "Jude 5", "Jude 5-7": the number is a verse.
      if (end2 != null) return null;
      return _checked(book, 1, chapter, null, end1);
    }
    if (verse == null) {
      if (end1 == null) return _checked(book, chapter, null, null, null);
      if (end2 == null) {
        // "Romans 1-3": chapters.
        if (end1 == chapter) return _checked(book, chapter, null, null, null);
        return _checked(book, chapter, null, end1, null);
      }
      // "Romans 1-3:5"
      return _checked(book, chapter, null, end1, end2);
    }
    if (end1 == null) return _checked(book, chapter, verse, null, null);
    if (end2 == null) {
      // "John 3:16-18": verses of one chapter.
      return _checked(book, chapter, verse, null, end1 == verse ? null : end1);
    }
    // "Romans 3:21-4:2", or "John 3:16-3:18" within one chapter.
    if (end1 == chapter) {
      return _checked(book, chapter, verse, null, end2 == verse ? null : end2);
    }
    return _checked(book, chapter, verse, end1, end2);
  }

  static ScriptureReference? _checked(BibleBook book, int chapter, int? verse,
      int? endChapter, int? endVerse) {
    if (chapter < 1 || chapter > book.chapters) return null;
    if (verse != null && verse < 1) return null;
    if (endChapter != null &&
        (endChapter <= chapter || endChapter > book.chapters)) {
      return null;
    }
    if (endVerse != null) {
      if (endVerse < 1) return null;
      if (endChapter == null && (verse == null || endVerse <= verse)) {
        return null;
      }
    }
    return ScriptureReference(book, chapter,
        verse: verse, endChapter: endChapter, endVerse: endVerse);
  }
}

/// The bundled King James Version, where a reference is looked up unless
/// another Bible is named or chosen: it is in the core corpus, so every install
/// has it.
const String kjvSourceSlug = 'the-holy-bible-king-james-version';

/// The lines of a Bible chapter's [content] that hold verses [first] to [last]
/// (null: to the end of the chapter), as stored ("28. Therefore we
/// conclude…"), joined by newlines. Empty when the chapter has none of them.
///
/// A line's verse is the run of ASCII digits it starts with, after any
/// spaces or tabs, when a full stop follows. A line with no such number, like
/// the Septuagint's extra verses ("4a. I will pay…"), belongs to the verse
/// before it, as it does on the page. The Apple app's
/// `ScripturePassage.verseLines` reads lines the same way.
String scriptureVerseLines(String content, int first, int? last) {
  final kept = <String>[];
  int? verse;
  for (final line in content.split('\n')) {
    if (line.trim().isEmpty) continue;
    verse = _verseNumber(line) ?? verse;
    if (verse == null || verse < first) continue;
    if (last != null && verse > last) continue;
    kept.add(line);
  }
  return kept.join('\n');
}

/// How many numbered verses a chapter's [content] has.
int scriptureVerseCount(String content) =>
    content.split('\n').where((line) => _verseNumber(line) != null).length;

int? _verseNumber(String line) {
  var i = 0;
  while (i < line.length && (line[i] == ' ' || line[i] == '\t')) {
    i++;
  }
  final start = i;
  while (i < line.length &&
      line.codeUnitAt(i) >= 0x30 &&
      line.codeUnitAt(i) <= 0x39) {
    i++;
  }
  if (i == start || i - start > 3 || i >= line.length || line[i] != '.') {
    return null;
  }
  return int.parse(line.substring(start, i));
}

/// A reference found in the library: the row of its chapter in one Bible (the
/// columns every passage query returns) and, for a reference to verses, their lines.
class ScripturePassage {
  final ScriptureReference reference;
  final Map<String, dynamic> row;

  /// [scriptureVerseLines] for the verses cited in the first chapter; null
  /// for a whole chapter.
  final String? verseLines;

  const ScripturePassage(this.reference, this.row, this.verseLines);

  int get unitId => row['id'] as int;
  int get sourceId => row['source_id'] as int;
  String get sourceTitle => row['source_title'] as String? ?? 'The Holy Bible';
  String get content => row['content'] as String? ?? '';

  /// The words cited, without verse numbers, on one line: what Search shows
  /// under the reference (cut near [maxLength] characters) and, uncut, what
  /// pinning it in Ask quotes. For a whole chapter, the whole chapter.
  String quote({int? maxLength}) {
    final lines = verseLines ?? content;
    final words = [
      for (final line in lines.split('\n'))
        if (_verseNumber(line) != null)
          line.substring(line.indexOf('.') + 1).trim()
        else if (line.trim().isNotEmpty)
          line.trim(),
    ].join(' ');
    if (maxLength == null || words.length <= maxLength) return words;
    final cut = words.lastIndexOf(' ', maxLength);
    return '${words.substring(0, cut > 0 ? cut : maxLength)}…';
  }
}
