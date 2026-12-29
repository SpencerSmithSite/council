import 'package:unorm_dart/unorm_dart.dart' as unorm;
import 'search_spelling.dart';

/// How closely a passage holds the words a reader typed.
///
/// Ordered best first, so `index` compares them.
enum QuoteMatchKind {
  /// Every word, in order, with nothing between: word for word.
  exact,

  /// All but a word or so, or every word with a letter different (an old
  /// spelling, a typo): what a line quoted from memory looks like.
  near,

  /// Three in five of the words or more, in order, in one place, with others
  /// missing:
  /// a line cut down, or two sentences run together.
  partial,

  /// Not in this passage in any of those senses.
  none,
}

/// Where and how well one passage holds a quotation.
class QuoteMatch {
  final QuoteMatchKind kind;

  /// The matched words in the passage, as UTF-16 offsets into its content:
  /// from the first matched word's start to the last one's end. Both 0 when
  /// [kind] is [QuoteMatchKind.none].
  final int start;
  final int end;

  /// Which of the quotations given to [QuoteCheck.matchAny] this is, by
  /// position.
  final int quote;

  const QuoteMatch(this.kind, {this.start = 0, this.end = 0, this.quote = 0});

  static const nothing = QuoteMatch(QuoteMatchKind.none);

  @override
  bool operator ==(Object other) =>
      other is QuoteMatch &&
      other.kind == kind &&
      other.start == start &&
      other.end == end &&
      other.quote == quote;

  @override
  int get hashCode => Object.hash(kind, start, end, quote);

  @override
  String toString() => 'QuoteMatch($kind, $start..$end, quote: $quote)';
}

/// What Search says about a quotation: the passage that holds it best, and
/// how well.
class QuoteVerdict {
  final QuoteMatchKind kind;

  /// The quotation checked: the part of the query in quote marks, or all of
  /// it.
  final String quote;

  /// Which of the passages it was given holds the quotation best, or null
  /// when none does.
  final int? index;
  final QuoteMatch match;

  /// How many works hold it as well as [index] does, its own included
  /// (passages, when no works were given): "word for word in 3 works" says
  /// it was quoted.
  final int alsoIn;

  /// The installed author the reader named beside the quotation, when they
  /// named one ("… — Luther").
  final String? namedAuthor;

  const QuoteVerdict({
    required this.kind,
    required this.quote,
    this.index,
    this.match = QuoteMatch.nothing,
    this.alsoIn = 0,
    this.namedAuthor,
  });

  /// The verdict in a few words. [within] is the author or work the search
  /// was kept inside, if any.
  String headline({String? within}) => switch (kind) {
        QuoteMatchKind.exact => 'Word for word',
        QuoteMatchKind.near => 'Nearly word for word',
        QuoteMatchKind.partial => 'Only in part',
        QuoteMatchKind.none => 'No match found',
      };

  /// What the headline means, in a sentence.
  String explanation({String? within}) => switch (kind) {
        QuoteMatchKind.exact => 'These words are in your library as you '
            'have them.',
        QuoteMatchKind.near => 'The source has a word or a spelling '
            'different.',
        QuoteMatchKind.partial => 'The search matched only part of this quotation.',
        QuoteMatchKind.none => within == null
            ? 'The search did not find these words in the passages it checked.'
            : 'The search did not find these words in $within.',
      };

  /// Who the line was found under, when the reader pinned it on someone
  /// else: "Found in John Calvin, not Martin Luther." Found only in part (a
  /// line remembered in another translation, say), the closest words are
  /// still named: "Closest found in John Calvin, not Martin Luther." Null
  /// when they named no one, when it is theirs, and when it wasn't found at
  /// all.
  String? attributionNote(String? foundAuthor) {
    final named = namedAuthor;
    if (named == null || kind == QuoteMatchKind.none) return null;
    final found = foundAuthor?.trim() ?? '';
    if (found.isNotEmpty && QuoteCheck.sameAuthor(named, found)) return null;
    if (kind == QuoteMatchKind.partial) {
      return found.isEmpty ? null : 'Closest found in $found, not $named.';
    }
    return found.isEmpty
        ? 'Not found under $named.'
        : 'Found in $found, not $named.';
  }

  /// "Also in 2 other works." when more than one holds it as closely.
  String? get alsoNote => alsoIn < 2
      ? null
      : alsoIn == 2
          ? 'Also in 1 other work.'
          : 'Also in ${alsoIn - 1} other works.';
}

/// Checks a quotation against passages: word for word, nearly, only in part,
/// or not at all.
///
/// Misattributed quotations are everywhere in this field, and a library that
/// holds the text is what can settle them. Search runs a reader's words as an
/// exact phrase first, then with every word close together, then any word
/// (`DatabaseService.search`); this looks at what came back and says how
/// closely each passage holds the words, so a passage that is merely on the
/// topic is never read as the source of a line.
///
/// Words are compared the way full-text search compares them: case folded and
/// accents removed, punctuation ignored. Two words of four letters or more
/// that differ by one letter (two, from eight letters) count as the same word
/// spelled differently: *Saviour* and *Savior*, *heauen* and *heaven*. A
/// match with any such word is [QuoteMatchKind.near], never exact.
///
/// The Apple app's `QuoteCheck` (apple/CouncilCore/.../Search/QuoteCheck.swift)
/// has the same rules and test cases.
class QuoteCheck {
  QuoteCheck._();

  /// The fewest words worth checking as a quotation. One word is a search.
  static const int minWords = 2;

  /// The most words of a quotation compared; longer ones are checked on their
  /// first [maxWords]. As Search's phrase limit.
  static const int maxWords = 64;

  /// Characters that open or close a quotation, as Search reads them.
  static const Set<int> _quoteMarks = {0x22, 0x201C, 0x201D, 0x201E};

  static final RegExp _word = RegExp(r'[\p{L}\p{N}\p{M}]+', unicode: true);
  static final RegExp _mark = RegExp(r'\p{M}', unicode: true);

  // Alignment scores. A word matched outweighs a word missing on either side,
  // so the alignment bridges a word or two left out; a different word costs
  // more than one missing, so it is never taken for two.
  static const int _exactScore = 4;
  static const int _spellingScore = 3;
  static const int _otherWordCost = 3;
  static const int _missingCost = 2;

  /// The quotations in [query]: each part in quote marks ("…" or “…”), or,
  /// when nothing is quoted, the whole query. Only those of [minWords] words
  /// or more.
  static List<String> quotations(String query) {
    final quoted = <String>[];
    final buffer = StringBuffer();
    var inQuote = false;
    for (final rune in query.runes) {
      if (_quoteMarks.contains(rune)) {
        if (inQuote) quoted.add(buffer.toString().trim());
        buffer.clear();
        inQuote = !inQuote;
      } else if (inQuote) {
        buffer.writeCharCode(rune);
      }
    }
    final candidates = quoted.isEmpty ? [query.trim()] : quoted;
    return [
      for (final q in candidates)
        if (_word.allMatches(q).length >= minWords) q,
    ];
  }

  /// Whether [query] puts a quotation in quote marks: a reader asking
  /// whether these words are real, not searching a topic.
  static bool isQuoted(String query) {
    var marks = 0;
    for (final rune in query.runes) {
      if (_quoteMarks.contains(rune)) marks++;
    }
    return marks >= 2 && quotations(query).isNotEmpty;
  }

  /// How many words an unquoted query needs before Search treats it as a
  /// pasted line and says where it was found.
  static const int pastedLineWords = 6;

  /// Whether Search should say what it found of [query] as a quotation.
  ///
  /// Always when the reader put it in quote marks: they are asking. Without
  /// them, only for a line of [pastedLineWords] words or more that was found
  /// word for word or nearly, so a search for a topic is never told it
  /// "isn't in your library".
  static bool offersVerdict(String query, QuoteMatchKind kind) {
    if (isQuoted(query)) return true;
    if (kind != QuoteMatchKind.exact && kind != QuoteMatchKind.near) {
      return false;
    }
    return _word.allMatches(query).length >= pastedLineWords;
  }

  /// What [query] says outside its quote marks: where a reader names who the
  /// line is pinned on. Empty when nothing is quoted.
  static String attribution(String query) {
    if (!isQuoted(query)) return '';
    final out = StringBuffer();
    var inQuote = false;
    for (final rune in query.runes) {
      if (_quoteMarks.contains(rune)) {
        inQuote = !inQuote;
        out.write(' ');
      } else if (!inQuote) {
        out.writeCharCode(rune);
      }
    }
    return out.toString().trim();
  }

  /// Words that name nobody on their own.
  static const _nameStopwords = {
    'the',
    'of',
    'and',
    'saint',
    'st',
    'st.',
    'pope',
    'bishop',
    'john',
    'gregory',
    'thomas',
    'de',
    'von',
    'van',
    'a',
    'an',
  };

  /// The one author in [authors] that [text] names, or null when it names
  /// none of them or several equally.
  ///
  /// An author is named by a word of their name that tells them apart:
  /// three letters or more, not a title or a common first name ("Saint",
  /// "John"), compared folded. Naming more of a name wins ("Jonathan
  /// Edwards" over "Edwards" alone), and a tie names no one.
  static String? namedAuthor(String text, Iterable<String> authors) {
    final said = words(text).map((w) => w.$1).toSet();
    if (said.isEmpty) return null;
    String? best;
    var bestCount = 0;
    var tied = false;
    for (final author in authors.toSet()) {
      final count = words(author)
          .map((w) => w.$1)
          .where((w) => w.length >= 3 && !_nameStopwords.contains(w))
          .toSet()
          .where(said.contains)
          .length;
      if (count == 0) continue;
      if (count > bestCount) {
        best = author;
        bestCount = count;
        tied = false;
      } else if (count == bestCount) {
        tied = true;
      }
    }
    return tied ? null : best;
  }

  /// Whether [a] and [b] name the same person: one's distinguishing words all
  /// in the other ("Calvin" and "John Calvin").
  static bool sameAuthor(String a, String b) {
    Set<String> key(String s) => words(s)
        .map((w) => w.$1)
        .where((w) => w.length >= 3 && !_nameStopwords.contains(w))
        .toSet();
    final ka = key(a), kb = key(b);
    if (ka.isEmpty || kb.isEmpty) return fold(a.trim()) == fold(b.trim());
    return ka.every(kb.contains) || kb.every(ka.contains);
  }

  /// Checks [query]'s quotations against [contents], in search order, and
  /// says which holds them best.
  ///
  /// [matches] are [matchAny]'s answers for [contents], when the caller has
  /// them already (Search labels every row with them).
  ///
  /// [works] names each passage's work (its source id), so [QuoteVerdict.alsoIn]
  /// counts works rather than passages.
  ///
  /// The best kind wins; among passages that hold the quotation equally well
  /// the earliest work does ([years], as [yearOf] reads `date_composed`), so
  /// a line found in Augustine and in a sermon quoting him is Augustine's.
  /// Then search order.
  static QuoteVerdict judge(String query, List<String> contents,
      {List<QuoteMatch>? matches,
      List<String?>? years,
      List<Object?>? works,
      Iterable<String>? known}) {
    final quotes = quotations(query);
    final quote = quotes.isEmpty ? query.trim() : quotes.first;
    final named = known == null ? null : namedAuthor(attribution(query), known);
    if (quotes.isEmpty) {
      return QuoteVerdict(
          kind: QuoteMatchKind.none, quote: quote, namedAuthor: named);
    }
    int? bestIndex;
    var bestMatch = QuoteMatch.nothing;
    var bestYear = _noYear;
    final holding = <Object?>{};
    for (var i = 0; i < contents.length; i++) {
      final match =
          matches == null ? matchAny(quotes, contents[i]) : matches[i];
      if (match.kind == QuoteMatchKind.none) continue;
      final year = yearOf(years == null ? null : years[i]);
      if (match.kind.index < bestMatch.kind.index) {
        bestIndex = i;
        bestMatch = match;
        bestYear = year;
        holding
          ..clear()
          ..add(works == null ? i : works[i]);
      } else if (match.kind == bestMatch.kind) {
        holding.add(works == null ? i : works[i]);
        if (year < bestYear) {
          bestIndex = i;
          bestMatch = match;
          bestYear = year;
        }
      }
    }
    return QuoteVerdict(
      kind: bestMatch.kind,
      quote: bestIndex == null ? quote : quotes[bestMatch.quote],
      index: bestIndex,
      match: bestMatch,
      alsoIn: holding.length,
      namedAuthor: named,
    );
  }

  static const int _noYear = 1 << 30;

  /// The year a `date_composed` names, for putting works in order: the first
  /// number in it ("c. 397", "1536–1559"), negative before Christ ("150 BC"),
  /// the middle of a century ("4th century" is 350). Unknown sorts last.
  static int yearOf(String? date) {
    if (date == null) return _noYear;
    final m = RegExp(r'(\d{1,4})\s*(st|nd|rd|th)?\s*(century|cent\.?)?',
            caseSensitive: false)
        .firstMatch(date);
    if (m == null) return _noYear;
    var year = int.parse(m.group(1)!);
    if (m.group(3) != null) year = (year - 1) * 100 + 50;
    final lower = date.toLowerCase();
    if (lower.contains('bc') || lower.contains('b.c')) year = -year;
    return year;
  }

  /// How closely [content] holds the best of [quotes], with which one it
  /// was: the first of the best kind.
  static QuoteMatch matchAny(List<String> quotes, String content) {
    var best = QuoteMatch.nothing;
    for (var k = 0; k < quotes.length; k++) {
      final m = match(quotes[k], content);
      if (m.kind.index < best.kind.index) {
        best = QuoteMatch(m.kind, start: m.start, end: m.end, quote: k);
        if (m.kind == QuoteMatchKind.exact) break;
      }
    }
    return best;
  }

  /// How closely [content] holds [quote].
  ///
  /// The best local alignment of the quotation's words with the passage's
  /// (Smith–Waterman over words), then counted: every word matched with none
  /// between is exact; up to one word in six different, missing or extra
  /// (from four words; none below that), or a spelling different, is near;
  /// three words in five or more, and at least four, matched in order is
  /// partial.
  static QuoteMatch match(String quote, String content) {
    var q = [for (final w in words(quote)) w.$1];
    if (q.isEmpty) return QuoteMatch.nothing;
    final capped = q.length > maxWords;
    if (capped) q = q.sublist(0, maxWords);
    final p = words(content);
    if (p.isEmpty) return QuoteMatch.nothing;
    final n = q.length;
    final allowance = n < 4 ? 0 : (n ~/ 6 < 1 ? 1 : n ~/ 6);
    final threeFifths = (n * 3 + 4) ~/ 5;
    final partialMin = n < 4 ? n + 1 : (threeFifths < 4 ? 4 : threeFifths);
    // Four-word quotes may be near with three matches, one below partialMin.
    final needed = n < 4 ? n : (n == 4 ? 3 : partialMin);

    // How each distinct passage word compares with each quotation word:
    // 2 the same, 1 spelled differently, 0 neither.
    final qIndex = <String, int>{};
    final distinct = <String>[];
    for (final w in q) {
      qIndex.putIfAbsent(w, () {
        distinct.add(w);
        return distinct.length - 1;
      });
    }
    final qIds = [for (final w in q) qIndex[w]!];
    final table = <String, List<int>?>{};
    final present = List<bool>.filled(distinct.length, false);
    final pRows = List<List<int>?>.filled(p.length, null);
    for (var j = 0; j < p.length; j++) {
      final w = p[j].$1;
      final row = table.putIfAbsent(w, () {
        List<int>? r;
        for (var k = 0; k < distinct.length; k++) {
          final s = w == distinct[k]
              ? 2
              : _sameWordSpeltDifferently(w, distinct[k])
                  ? 1
                  : 0;
          if (s > 0) {
            (r ??= List<int>.filled(distinct.length, 0))[k] = s;
            present[k] = true;
          }
        }
        return r;
      });
      pRows[j] = row;
    }
    var found = 0;
    for (final id in qIds) {
      if (present[id]) found++;
    }
    if (found < needed) return QuoteMatch.nothing;

    // One column per passage word, rolling; each cell the best alignment
    // ending at quote word i and passage word j, with its tallies.
    final size = n + 1;
    var score = List<int>.filled(size, 0),
        prevScore = List<int>.filled(size, 0);
    var matched = List<int>.filled(size, 0),
        prevMatched = List<int>.filled(size, 0);
    var spelt = List<int>.filled(size, 0),
        prevSpelt = List<int>.filled(size, 0);
    var edits = List<int>.filled(size, 0),
        prevEdits = List<int>.filled(size, 0);
    var qStart = List<int>.filled(size, 0),
        prevQStart = List<int>.filled(size, 0);
    var pStart = List<int>.filled(size, 0),
        prevPStart = List<int>.filled(size, 0);

    var best = 0, bestI = 0, bestJ = 0;
    var bestMatched = 0,
        bestSpelt = 0,
        bestEdits = 0,
        bestQStart = 0,
        bestPStart = 0;

    // Whether any alignment is still running into the next column. A column
    // of a word the quotation doesn't have, after one where nothing was
    // running, stays all zero, so it is skipped: most of a long passage.
    var running = false;
    for (var j = 1; j <= p.length; j++) {
      final row = pRows[j - 1];
      if (row == null && !running) continue;
      running = false;
      score[0] = 0;
      for (var i = 1; i <= n; i++) {
        final s = row == null ? 0 : row[qIds[i - 1]];
        // Diagonal: the two words aligned.
        final diag = prevScore[i - 1] +
            (s == 2
                ? _exactScore
                : s == 1
                    ? _spellingScore
                    : -_otherWordCost);
        // Up: quote word i missing from the passage.
        final up = score[i - 1] - _missingCost;
        // Left: passage word j not in the quotation.
        final left = prevScore[i] - _missingCost;
        var h = 0;
        if (diag > 0 && diag >= up && diag >= left) {
          h = diag;
          final fresh = prevScore[i - 1] == 0;
          matched[i] = (fresh ? 0 : prevMatched[i - 1]) + (s > 0 ? 1 : 0);
          spelt[i] = (fresh ? 0 : prevSpelt[i - 1]) + (s == 1 ? 1 : 0);
          edits[i] = (fresh ? 0 : prevEdits[i - 1]) + (s == 0 ? 1 : 0);
          qStart[i] = fresh ? i : prevQStart[i - 1];
          pStart[i] = fresh ? j : prevPStart[i - 1];
        } else if (up > 0 && up >= left) {
          h = up;
          matched[i] = matched[i - 1];
          spelt[i] = spelt[i - 1];
          edits[i] = edits[i - 1] + 1;
          qStart[i] = qStart[i - 1];
          pStart[i] = pStart[i - 1];
        } else if (left > 0) {
          h = left;
          matched[i] = prevMatched[i];
          spelt[i] = prevSpelt[i];
          edits[i] = prevEdits[i] + 1;
          qStart[i] = prevQStart[i];
          pStart[i] = prevPStart[i];
        }
        score[i] = h;
        if (h > 0) running = true;
        if (h > best) {
          best = h;
          bestI = i;
          bestJ = j;
          bestMatched = matched[i];
          bestSpelt = spelt[i];
          bestEdits = edits[i];
          bestQStart = qStart[i];
          bestPStart = pStart[i];
        }
      }
      var t = prevScore;
      prevScore = score;
      score = t;
      t = prevMatched;
      prevMatched = matched;
      matched = t;
      t = prevSpelt;
      prevSpelt = spelt;
      spelt = t;
      t = prevEdits;
      prevEdits = edits;
      edits = t;
      t = prevQStart;
      prevQStart = qStart;
      qStart = t;
      t = prevPStart;
      prevPStart = pStart;
      pStart = t;
    }
    if (best == 0) return QuoteMatch.nothing;

    // Quote words before the alignment began or after it ended are missing
    // too.
    final missingAtEnds = (bestQStart - 1) + (n - bestI);
    final allEdits = bestEdits + missingAtEnds;
    final QuoteMatchKind kind;
    if (bestMatched == n && allEdits == 0 && bestSpelt == 0) {
      kind = capped ? QuoteMatchKind.partial : QuoteMatchKind.exact;
    } else if (allEdits <= allowance && bestMatched >= minWords.clamp(1, n)) {
      kind = capped ? QuoteMatchKind.partial : QuoteMatchKind.near;
    } else if (bestMatched >= partialMin) {
      kind = QuoteMatchKind.partial;
    } else {
      return QuoteMatch.nothing;
    }
    return QuoteMatch(kind, start: p[bestPStart - 1].$2, end: p[bestJ - 1].$3);
  }

  /// Whether two different words are one word spelled two ways: both four
  /// letters or more, one letter apart (two, when both have eight or more).
  static bool _sameWordSpeltDifferently(String a, String b) {
    if (SearchSpelling.word(a) == SearchSpelling.word(b)) return true;
    final ra = a.runes.toList(), rb = b.runes.toList();
    final shorter = ra.length < rb.length ? ra.length : rb.length;
    if (shorter < 4) return false;
    final limit = shorter >= 8 ? 2 : 1;
    if ((ra.length - rb.length).abs() > limit) return false;
    // Levenshtein, stopping once every way is past the limit.
    var prev = List<int>.generate(rb.length + 1, (k) => k);
    var cur = List<int>.filled(rb.length + 1, 0);
    for (var x = 1; x <= ra.length; x++) {
      cur[0] = x;
      var rowMin = cur[0];
      for (var y = 1; y <= rb.length; y++) {
        final sub = prev[y - 1] + (ra[x - 1] == rb[y - 1] ? 0 : 1);
        final del = prev[y] + 1;
        final ins = cur[y - 1] + 1;
        var v = sub < del ? sub : del;
        if (ins < v) v = ins;
        cur[y] = v;
        if (v < rowMin) rowMin = v;
      }
      if (rowMin > limit) return false;
      final t = prev;
      prev = cur;
      cur = t;
    }
    return prev[rb.length] <= limit;
  }

  /// The words of [text], each folded, with its UTF-16 start and end: runs
  /// of letters, numbers and combining marks, as full-text search splits.
  static List<(String, int, int)> words(String text) => [
        for (final m in _word.allMatches(text))
          (fold(m.group(0)!), m.start, m.end),
      ];

  /// Case folded and accents removed, as full-text search compares words.
  static String fold(String word) {
    // Most words are plain ASCII, which decomposes to itself.
    for (var k = 0; k < word.length; k++) {
      if (word.codeUnitAt(k) > 0x7F) {
        return unorm.nfd(word).replaceAll(_mark, '').toLowerCase();
      }
    }
    return word.toLowerCase();
  }

  /// How many words [sourceWords] reaches past a close match, to the end of
  /// its sentence, to show what the source has where the reader's words
  /// differ.
  static const int contextWords = 6;

  /// The source's own words for [match] in [content], on one line, as a
  /// verdict shows them: cut to 280 code units, with "…" where they stop
  /// short of their sentence.
  ///
  /// A close match (near or partial) reaches on to the start and end of its
  /// sentence when that is no more than [contextWords] words away, so a line
  /// remembered as "…rests in thee" shows the source's "…rest in You."
  /// rather than stopping at "in". A full stop (or ? ! ; :) straight after
  /// the words is kept.
  static String sourceWords(String content, QuoteMatch match) {
    final n = content.length;
    if (match.kind == QuoteMatchKind.none ||
        match.start < 0 ||
        match.end > n ||
        match.start >= match.end) {
      return '';
    }
    var from = match.start, to = match.end;
    if (match.kind != QuoteMatchKind.exact) {
      // Forward to the end of the sentence.
      var words = 0, inWord = false, reached = false, end = to, i = to;
      for (; i < n; i++) {
        final c = content.codeUnitAt(i);
        if (c == 0x0A) {
          reached = true;
          break;
        }
        if (_isTerminator(c)) {
          end = i + 1;
          reached = true;
          break;
        }
        if (_isSpaceUnit(c)) {
          inWord = false;
        } else {
          if (!inWord && ++words > contextWords) break;
          inWord = true;
          end = i + 1;
        }
      }
      if (i >= n) reached = true;
      if (reached) to = end;
      // Back to its start.
      words = 0;
      inWord = false;
      reached = false;
      var start = from;
      i = from - 1;
      for (; i >= 0; i--) {
        final c = content.codeUnitAt(i);
        if (c == 0x0A || _isTerminator(c)) {
          reached = true;
          break;
        }
        if (_isSpaceUnit(c)) {
          inWord = false;
        } else {
          if (!inWord && ++words > contextWords) break;
          inWord = true;
          start = i;
        }
      }
      if (i < 0) reached = true;
      if (reached) from = start;
    }
    if (to < n && _isTerminator(content.codeUnitAt(to))) to++;
    var before = from - 1;
    while (before >= 0 && _isSpaceUnit(content.codeUnitAt(before))) {
      before--;
    }
    final opens = before < 0 ||
        content.codeUnitAt(before) == 0x0A ||
        _isTerminator(content.codeUnitAt(before));
    var after = to;
    while (after < n &&
        _isSpaceUnit(content.codeUnitAt(after)) &&
        content.codeUnitAt(after) != 0x0A) {
      after++;
    }
    final closes = (to > 0 && _isTerminator(content.codeUnitAt(to - 1))) ||
        after >= n ||
        content.codeUnitAt(after) == 0x0A;
    var text = content
        .substring(from, to)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    var cut = !closes;
    if (text.length > 280) {
      var end = 280;
      final unit = text.codeUnitAt(end - 1);
      if (unit >= 0xD800 && unit <= 0xDBFF) end--;
      text = text.substring(0, end).trimRight();
      cut = true;
    }
    return '${opens ? '' : '…'}$text${cut ? '…' : ''}';
  }

  static bool _isTerminator(int c) =>
      c == 0x2E || c == 0x3F || c == 0x21 || c == 0x3B || c == 0x3A;

  static bool _isSpaceUnit(int c) =>
      c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0;
}
