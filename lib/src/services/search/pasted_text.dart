import 'entity_recogniser.dart';
import 'quote_check.dart';

/// Where a passage holds words of a question ([PastedText.cover]).
class PastedCover {
  /// Which words of the question it holds, by position, ascending.
  final List<int> words;

  /// From the first of them to the last in the passage, as UTF-16 offsets
  /// into its content.
  final int start;
  final int end;

  const PastedCover(this.words, {required this.start, required this.end});
}

/// Tells a passage that a reader pasted into a question from what they ask
/// about it.
///
/// A question names whoever is to answer it ("What did Luther say about…"),
/// and Ask keeps to them (`EntityRecogniser`). A pasted paragraph has enough
/// ordinary words to seem to name somebody too. A canon of the Council of
/// Trent that begins "If any one saith…" goes on to say "no one", "does not"
/// and "himself", which are most of Chrysostom's *No One Can Harm the Man Who
/// Does Not Injure Himself*, so Ask answered it from Chrysostom alone and
/// never looked at Trent.
///
/// So only the reader's own words name anybody ([ownWords], [named]). The rest
/// is told by finding it: short runs of the question are looked for word for
/// word ([probes]), and a passage that holds enough of it ([cover]) is what was
/// pasted. Ask puts that passage first. What isn't in the library is told by
/// its quote marks. Without them it can only be guessed at, from how much there
/// is in one go that neither asks anything nor speaks of the reader, and so
/// whatever is written there as a name still counts, and so does an author or a
/// Bible however it is written.
///
/// The Apple app's `PastedText` (apple/CouncilCore/.../Search/PastedText.swift)
/// has the same rules, held to the same answers by `shared/golden/pasted`.
class PastedText {
  PastedText._();

  /// The fewest words that are a passage and not a line. A question seldom has
  /// so many in the order that a work has them, unless they were taken from
  /// it. A shorter line in quote marks is `AskQuoteCheck`'s.
  static const int minWords = 20;

  /// How many words in a row have to be the same to count as taken from a
  /// passage.
  static const int runWords = 6;

  /// How many words between two such runs still belong to what was pasted: a
  /// word changed, or a note's number left out.
  static const int maxGap = 5;

  /// How many words in a row, of sentences that aren't the reader's
  /// ([_isReaders]), are taken for a passage that isn't in the library. Twice
  /// [minWords], because nothing else shows that it is one.
  static const int statedWords = 40;

  /// The most runs of a question to look for.
  static const int maxProbes = 12;

  /// The most passages looked at for what was pasted, and the most of them put
  /// first: a reader may paste two to compare them, or one that runs on from
  /// one chapter into the next.
  static const int maxCandidates = 8;
  static const int maxPassages = 3;

  /// Runs of [runWords] words of [question], one after the other, as FTS5
  /// phrases. Evenly spread when there are more than [maxProbes], and none for
  /// a question shorter than [minWords].
  static List<String> probes(String question) {
    final words = [for (final word in QuoteCheck.words(question)) word.$1];
    if (words.length < minWords) return const [];
    final runs = words.length ~/ runWords;
    final count = runs < maxProbes ? runs : maxProbes;
    return {
      for (var i = 0; i < count; i++)
        '"${words.skip(i * runs ~/ count * runWords).take(runWords).join(' ')}"',
    }.toList();
  }

  /// The words of [question] that [content] holds in runs of [runWords] or
  /// more, or null when it holds none.
  static PastedCover? cover(String question, String content) {
    // The question's words as numbers, so that comparing runs is quick: a
    // chapter can have thirty thousand words.
    final numbers = <String, int>{};
    final asked = [
      for (final word in QuoteCheck.words(question))
        numbers.putIfAbsent(word.$1, () => numbers.length),
    ];
    final words = QuoteCheck.words(content);
    final held = [for (final word in words) numbers[word.$1] ?? -1];

    // Where each run of the question's words starts in the passage.
    String run(List<int> from, int at) =>
        from.sublist(at, at + runWords).join(' ');
    final wanted = {
      for (var i = 0; i + runWords <= asked.length; i++) run(asked, i),
    };
    final places = <String, List<int>>{};
    var known = 0;
    for (var j = 0; j < held.length; j++) {
      known = held[j] < 0 ? 0 : known + 1;
      if (known < runWords) continue;
      final key = run(held, j - runWords + 1);
      if (wanted.contains(key)) {
        places.putIfAbsent(key, () => []).add(j - runWords + 1);
      }
    }
    if (places.isEmpty) return null;

    final covered = <int>{};
    // How far along the passage the question's words are, by how many runs say
    // so: a phrase that the passage repeats is taken where the rest of it is.
    final shifts = <int, int>{};
    for (var i = 0; i + runWords <= asked.length; i++) {
      final at = places[run(asked, i)];
      if (at == null) continue;
      covered.addAll([for (var k = 0; k < runWords; k++) i + k]);
      for (final j in at) {
        shifts.update(j - i, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final shift = shifts.entries.reduce((a, b) =>
        b.value > a.value || b.value == a.value && b.key < a.key ? b : a).key;
    int? first, last;
    for (var i = 0; i + runWords <= asked.length; i++) {
      for (final j in places[run(asked, i)] ?? const <int>[]) {
        // A few words more or fewer than the question has.
        if ((j - i - shift).abs() > asked.length ~/ 4) continue;
        if (first == null || j < first) first = j;
        if (last == null || j > last) last = j;
      }
    }
    return PastedCover(
      covered.toList()..sort(),
      start: words[first!].$2,
      end: words[last! + runWords - 1].$3,
    );
  }

  /// Which of [covers] hold what was pasted, best first: each has [minWords] or
  /// more words of the question that the ones before it don't. Of two that hold
  /// as much, the work that was written first, as [QuoteCheck.judge] has it, and
  /// then the lower id.
  static List<int> choose(
      List<({int id, String? date, PastedCover cover})> covers) {
    final chosen = <int>[];
    final held = <int>{};
    while (chosen.length < maxPassages) {
      ({int id, String? date, PastedCover cover})? best;
      var most = minWords - 1;
      for (final each in covers) {
        if (chosen.contains(each.id)) continue;
        final adds = each.cover.words.where((at) => !held.contains(at)).length;
        if (adds < most || adds < minWords) continue;
        if (adds == most && best != null) {
          final year = QuoteCheck.yearOf(each.date);
          final than = QuoteCheck.yearOf(best.date);
          if (year > than || year == than && each.id > best.id) continue;
        }
        best = each;
        most = adds;
      }
      if (best == null) break;
      chosen.add(best.id);
      held.addAll(best.cover.words);
    }
    return chosen;
  }

  /// [question] without what was pasted into it. `all` leaves out what was
  /// certainly pasted: the words that [covers] hold, and [minWords] or more in
  /// quote marks. `own` also leaves out what only looks it: [statedWords] or
  /// more in a row that aren't the reader's sentences. A question is never left
  /// out, wherever it stands.
  ///
  /// Both are the question itself when nothing was pasted, which is every
  /// question shorter than [minWords].
  static ({String own, String all}) ownWords(String question,
      [List<PastedCover> covers = const []]) {
    final words = QuoteCheck.words(question);
    if (words.length < minWords) return (own: question, all: question);

    final pasted = List<bool>.filled(words.length, false);
    void mark(int from, int to) => pasted.fillRange(from, to + 1, true);
    for (final cover in covers) {
      var last = -1;
      for (final at in cover.words) {
        mark(last >= 0 && at - last - 1 <= maxGap ? last : at, at);
        last = at;
      }
    }
    for (final (start, end) in _quoted(question)) {
      final inside = [
        for (var i = 0; i < words.length; i++)
          if (words[i].$2 >= start && words[i].$3 <= end) i,
      ];
      if (inside.length >= minWords) mark(inside.first, inside.last);
    }
    final all = _without(question, words, pasted);

    var stated = <int>[];
    void leaveOut() {
      if (stated.length >= statedWords) {
        for (final at in stated) {
          if (!_isNameLike(question, words[at])) mark(at, at);
        }
      }
      stated = [];
    }

    for (final (from, to) in _sentences(question, words)) {
      final left = [
        for (var i = from; i <= to; i++)
          if (!pasted[i]) i,
      ];
      if (left.isEmpty) continue;
      if (_isReaders(question, words, left, to)) {
        leaveOut();
      } else {
        stated.addAll(left);
      }
    }
    leaveOut();
    return (own: _without(question, words, pasted), all: all);
  }

  /// Whether a word is written as names are: "Heidelberg", and not "no one" or
  /// a heading in capitals.
  static bool _isNameLike(String text, (String, int, int) word) {
    final letters = text.substring(word.$2, word.$3).runes.take(2).toList();
    return _isCapital(letters.first) &&
        (letters.length < 2 || !_isCapital(letters.last));
  }

  static bool _isCapital(int rune) {
    final letter = String.fromCharCode(rune);
    return letter != letter.toLowerCase();
  }

  /// Whom [words] name, as [ownWords] gave them.
  ///
  /// Where the reader's own words name no author and no Bible, one named in what
  /// only looks pasted is still who is asked: "luther wrote that… Was he right?"
  /// Not a work or a tradition, which ordinary words are enough to name.
  static RecognisedEntities named(
      EntityRecogniser recogniser, ({String own, String all}) words) {
    bool namesOne(RecognisedEntities named) =>
        named.authors.isNotEmpty ||
        named.labels.any((label) => label.startsWith(_bibleTitle));
    final own = recogniser.recognise(words.own);
    if (words.own == words.all || namesOne(own)) return own;
    final all = recogniser.recognise(words.all);
    return namesOne(all) ? all : own;
  }

  static const _bibleTitle = 'The Holy Bible: ';

  /// [text] without the words that are [pasted].
  static String _without(
      String text, List<(String, int, int)> words, List<bool> pasted) {
    if (!pasted.contains(true)) return text;
    final left = StringBuffer();
    var from = 0;
    for (var i = 0; i < words.length; i++) {
      if (!pasted[i]) continue;
      if (words[i].$2 > from) left.write(text.substring(from, words[i].$2));
      while (i + 1 < words.length && pasted[i + 1]) {
        i++;
      }
      left.write(' ');
      from = words[i].$3;
    }
    left.write(text.substring(from));
    return left.toString();
  }

  /// The parts of [text] in quote marks, as [QuoteCheck.quotations] pairs them.
  static List<(int, int)> _quoted(String text) {
    final parts = <(int, int)>[];
    int? open;
    for (var i = 0; i < text.length; i++) {
      if (!const {0x22, 0x201C, 0x201D, 0x201E}.contains(text.codeUnitAt(i))) {
        continue;
      }
      if (open == null) {
        open = i;
      } else {
        parts.add((open, i));
        open = null;
      }
    }
    return parts;
  }

  /// The first and last word of each sentence of [text]. A colon ends one, as
  /// in "What does this mean: …". A full stop after one or two letters doesn't:
  /// "St. Augustine", "J. C. Ryle".
  static List<(int, int)> _sentences(
      String text, List<(String, int, int)> words) {
    final found = <(int, int)>[];
    var from = 0;
    for (var i = 0; i < words.length; i++) {
      final isLast = i + 1 == words.length;
      if (!isLast &&
          !_ends(text.substring(words[i].$3, words[i + 1].$2), words[i].$1)) {
        continue;
      }
      found.add((from, i));
      from = i + 1;
    }
    return found;
  }

  static bool _ends(String between, String word) =>
      const ['?', '!', '\n'].any(between.contains) ||
      // Not the colon of "Psalm 22:1".
      between.contains(':') && between.length > 1 ||
      between.contains('.') && word.length > 2;

  /// Whether a sentence is the reader's own: of its words, the ones [left] when
  /// what was pasted is taken out, and [to] its last.
  ///
  /// It is when it asks for something, or when it isn't long and speaks of the
  /// reader: "My new pastor is Reformed." One that asks without a question mark
  /// is short: "Tell me who wrote this", and not a relative clause that a
  /// passage was cut at.
  static bool _isReaders(String text, List<(String, int, int)> words,
      List<int> left, int to) {
    final after = to + 1 < words.length ? words[to + 1].$2 : text.length;
    if (text.substring(words[to].$3, after).contains('?')) return true;
    if (left.length < minWords && _asking.contains(words[left.first].$1)) {
      return true;
    }
    return left.length < statedWords &&
        left.any((at) => _reader.contains(words[at].$1));
  }

  /// What a sentence that asks starts with.
  static const _asking = {
    'answer', 'are', 'can', 'cite', 'compare', 'could', 'define', 'describe',
    'did', 'discuss', 'do', 'does', 'explain', 'find', 'give', 'help', 'how',
    'identify', 'is', 'list', 'please', 'should', 'show', 'summarise',
    'summarize', 'tell', 'was', 'were', 'what', 'when', 'where', 'which',
    'who', 'whom', 'whose', 'why', 'would', //
  };
  static const _reader = {'i', 'me', 'mine', 'my', 'myself'};
}
