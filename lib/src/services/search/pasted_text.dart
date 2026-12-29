import 'entity_recogniser.dart';
import 'quote_check.dart';

/// Where a passage holds words of a question ([PastedText.cover]).
class PastedCover {
  /// Which words of the question it holds, by position, ascending.
  final List<int> words;

  /// Of those, the ones that say how much of the question it is: each at a place
  /// of its own in the passage, and in the order they have there. A line written
  /// out four times isn't a long passage.
  final List<int> counted;

  /// From the first of them to the last in the passage, as UTF-16 offsets
  /// into its content.
  final int start;
  final int end;

  const PastedCover(this.words, this.counted,
      {required this.start, required this.end});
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
/// whatever is written there as a name still counts, and so does whoever or
/// whatever is named as such, however it is written.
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
  /// phrases, and none for a question shorter than [minWords]. There are at most
  /// [maxProbes] different ones, evenly spread. Half of them are kept for what is
  /// in quote marks, which would be missed among many words of other things.
  static List<String> probes(String question) {
    final words = QuoteCheck.words(question);
    if (words.length < minWords) return const [];
    Set<String> runs(int from, int to) => {
          for (var i = from; i + runWords <= to; i += runWords)
            '"${[for (final word in words.sublist(i, i + runWords)) word.$1].join(' ')}"',
        };
    final quoted = <String>{}, others = <String>{};
    var from = 0;
    for (final (first, last) in _quotedWords(question, words)) {
      others.addAll(runs(from, first));
      quoted.addAll(runs(first, last + 1));
      from = last + 1;
    }
    others.addAll(runs(from, words.length));
    others.removeAll(quoted);

    Iterable<String> spread(Set<String> runs, int most) {
      final count = runs.length < most ? runs.length : most;
      final all = runs.toList();
      return [for (var i = 0; i < count; i++) all[i * all.length ~/ count]];
    }

    const half = maxProbes ~/ 2;
    final spare = others.length < half ? half - others.length : 0;
    final first = spread(quoted, quoted.isEmpty ? 0 : half + spare);
    return [...first, ...spread(others, maxProbes - first.length)];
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
    final counted = <int>{};
    // Which word of the question each place in the passage is taken by.
    final taken = <int, int>{};
    for (var i = 0; i + runWords <= asked.length; i++) {
      int distance(int j) => (j - i - shift).abs();
      int? nearest;
      for (final j in places[run(asked, i)] ?? const <int>[]) {
        // A few words more or fewer than the question has.
        if (distance(j) > asked.length ~/ 4) continue;
        if (first == null || j < first) first = j;
        if (last == null || j > last) last = j;
        final isFree = [
          for (var k = 0; k < runWords; k++) (taken[j + k] ?? i + k) == i + k,
        ].every((free) => free);
        if (isFree && (nearest == null || distance(j) < distance(nearest))) {
          nearest = j;
        }
      }
      if (nearest == null) continue;
      for (var k = 0; k < runWords; k++) {
        taken[nearest + k] = i + k;
        counted.add(i + k);
      }
    }
    return PastedCover(
      covered.toList()..sort(),
      counted.toList()..sort(),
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
        final adds =
            each.cover.counted.where((at) => !held.contains(at)).length;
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
    for (final (first, last) in _quotedWords(question, words)) {
      mark(first, last);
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
  /// An author or a Bible is named wherever they are in what wasn't certainly
  /// pasted: "luther wrote that… Was he right?" A work or a tradition only in the
  /// reader's own words, unless it is named as such, since ordinary words are
  /// enough to seem to name one.
  static RecognisedEntities named(
          EntityRecogniser recogniser, ({String own, String all}) words) =>
      recogniser.recognise(words.all, own: words.own);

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

  /// The first and last word of each part of [text] in quote marks that is long
  /// enough to be a passage.
  static List<(int, int)> _quotedWords(
      String text, List<(String, int, int)> words) {
    final found = <(int, int)>[];
    for (final (start, end) in _quoted(text)) {
      final first = words.indexWhere((word) => word.$2 >= start);
      final last = words.lastIndexWhere((word) => word.$3 <= end);
      if (first >= 0 && last - first + 1 >= minWords) found.add((first, last));
    }
    return found;
  }

  /// The parts of [text] in quote marks: of a quotation with others in it, the
  /// outer one. A mark is closed by one of its own kind, or by the next of any
  /// kind when there is none.
  static List<(int, int)> _quoted(String text) {
    final marks = [
      for (var i = 0; i < text.length; i++)
        if (const {0x22, 0x201C, 0x201D, 0x201E}.contains(text.codeUnitAt(i))) i,
    ];
    final parts = <(int, int)>[];
    for (var i = 0; i + 1 < marks.length; i++) {
      final close = _closing(text, marks, i) ?? i + 1;
      parts.add((marks[i], marks[close]));
      i = close;
    }
    return parts;
  }

  /// Which of [marks] closes the one numbered [open].
  static int? _closing(String text, List<int> marks, int open) {
    final kind = text.codeUnitAt(marks[open]);
    var depth = 1;
    for (var i = open + 1; i < marks.length; i++) {
      final at = marks[i];
      final mark = text.codeUnitAt(at);
      final before = text.codeUnitAt(at - 1);
      switch (kind) {
        case 0x22 when mark == 0x22:
          final opens = at + 1 < text.length &&
              const {0x20, 0x0A, 0x28, 0x5B, 0x2014}.contains(before) &&
              !const {0x20, 0x0A}.contains(text.codeUnitAt(at + 1));
          // Each paragraph of one quotation may open with a mark.
          if (!opens) {
            depth--;
          } else if (before != 0x0A) {
            depth++;
          }
        case 0x201C when mark == 0x201C:
          if (before != 0x0A) depth++;
        case 0x201C when mark == 0x201D:
        case 0x201D when mark == 0x201D:
        case 0x201E when mark == 0x201C || mark == 0x201D:
          depth--;
      }
      if (depth == 0) return i;
    }
    return null;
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
