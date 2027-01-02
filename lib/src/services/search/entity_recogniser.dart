import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../scripture_reference.dart';

/// One English Bible, and the ways a question names it.
///
/// A Bible is not found by single words, as an author or a work is. Its
/// credits and title are made of ordinary ones: with Webster's Bible installed,
/// "Why did Noah build the ark?" named Noah Webster and was answered from his
/// Bible alone, and "What should young people do?" named Robert Young. So a
/// question names a Bible by words of its name that stand together in it
/// ("Geneva Bible", "Robert Young", "Young's Literal", "King James"), by the
/// letters it goes by ("KJV"), or by its translator's surname, where that is
/// no ordinary word.
class _Bible {
  static const _titlePrefix = 'The Holy Bible: ';
  static const _septuagint = 'The Septuagint';

  /// Words that name no Bible by themselves.
  static const _ordinary = {'bible', 'version', 'young'};

  /// What may follow the first word of its name: "Darby version".
  static const _kinds = ['bible', 'translation', 'version', 'revision'];

  /// First words that say nothing even then: "the American Bible Society",
  /// "the first king in the Bible".
  static const _vague = {'american', 'king', 'world'};

  /// First words that need the whole of the name after them: "the American
  /// standard of living".
  static const _wholeOnly = {'american', 'world'};

  /// What readers call them besides their titles. Each of these names nothing
  /// else.
  static const _alsoCalled = {
    'King James Version': [
      ['kjv'],
    ],
    'World English Bible': [
      ['web', 'bible'],
    ],
    'American Standard Version': [
      ['asv'],
    ],
    'Berean Standard Bible': [
      ['bsb'],
    ],
    "Young's Literal Translation": [
      ['ylt'],
    ],
    'Geneva Bible (1599)': [
      ['gnv'],
    ],
    'Douay-Rheims (Challoner Revision)': [
      ['dra'],
      ['drb'],
    ],
  };

  /// The King James's other name, which is said of more than a Bible: "is there
  /// an authorised version of the liturgy?".
  static const _authorised = {'authorised', 'authorized'};

  /// What there can be an Authorised Version "of".
  static const _scripture = {'bible', 'holy', 'scripture', 'scriptures'};

  /// Letters that are also a word, and name a Bible only in capitals: "the
  /// WEB".
  static const _inCapitals = {'World English Bible': 'web'};

  /// Places and languages that name a Bible with "the" before them: "the
  /// Geneva has…", but not "the Geneva church".
  static const _places = {'douay', 'geneva'};

  /// What a reader has a translation do: "the Geneva reads".
  static const _rendering = {
    'put', 'puts', 'read', 'reads', 'render', 'renders', 'say', 'says',
    'translate', 'translates', //
  };

  /// What a passage does, or has done to it, in a Bible: "what does John 1:1
  /// say in the LXX?".
  static const _worded = {
    ..._rendering,
    'appear', 'appears', 'mean', 'means', 'rendered', 'translated', 'worded',
    'written', //
  };

  /// What puts a passage in a Bible: "Romans 8:1 in the Berean".
  static const _within = {'from', 'in', 'per', 'using', 'via'};

  /// What may follow the short name of a Bible that is no other thing's: "the
  /// Geneva reading of…", "the Berean on…", but not "the Berean Jews".
  static const _following = {
    ..._rendering,
    'at', 'compare', 'compares', 'differ', 'differs', 'has', 'have', 'in',
    'on', 'reading', 'rendering', 'to', 'versus', 'vs', 'with',
    'wording', //
  };

  /// What sets one Bible beside another: "Geneva or King James", "how does the
  /// Geneva differ from the Berean".
  static const _linking = {
    'against', 'and', 'compare', 'compared', 'compares', 'differ', 'differs',
    'different', 'from', 'in', 'or', 'than', 'the', 'to', 'versus', 'vs',
    'with', //
  };

  /// What says that a passage takes its words from somewhere: "what does
  /// Hebrews 1:6 quote from the Septuagint?".
  static const _quoting = {
    'allude', 'alludes', 'borrow', 'borrowed', 'borrows', 'citation', 'cite', 'cited', 'cites', 'citing',
    'follow', 'followed', 'following', 'follows', 'quotation', 'quotations',
    'quote', 'quoted', 'quotes', 'quoting', 'taken', 'takes', //
  };

  /// What may follow a short name that stands right after the passage, beside
  /// [_following]: "Romans 9:3 in the Septuagint about Israel".
  static const _onward = {
    'about', 'concerning', 'please', 'regarding', 'that', 'when', 'where',
    'which', 'who', //
  };

  /// All that comes before a city that is meant as a Bible, beside the passage:
  /// "Show me Romans 8:1 in Geneva", but not "Calvin's sermons on Romans 8 in
  /// Geneva".
  static final _requesting = {
    ..._linking, ..._worded, ..._within,
    'according', 'are', 'can', 'chapter', 'could', 'do', 'does', 'explain',
    'find', 'give', 'how', 'is', 'it', 'me', 'of', 'on', 'open', 'passage',
    'please', 'quote', 'show', 'tell', 'text', 'verse', 'verses', 'what',
    'would', 'you', //
  };

  final int id;

  /// Runs of words that name it, without a possessive's 's.
  final List<List<String>> names;

  /// Of those, the ones that need the possessive: "Young's Bible" is his, and
  /// "the young Bible reader" isn't.
  final List<List<String>> _owned;

  /// The start of its title that means it by itself where it can mean nothing
  /// else ([_isShort]): "geneva", "webster", "septuagint", "american standard".
  final List<String> _short;

  String get _first => _short.firstOrNull ?? '';

  /// Every word of its title and its translator's name, and what a reader puts
  /// beside them: the rest of "the 1599 Geneva Bible".
  final Set<String> _own;

  final String? _letters;

  const _Bible._(
      this.id, this.names, this._owned, this._short, this._own, this._letters);

  static bool isOne(String? title) =>
      title != null &&
      (title.startsWith(_titlePrefix) || title.startsWith(_septuagint));

  factory _Bible.of(int id, String title, String author,
      {required bool Function(String word) namesAnother}) {
    List<String> words(String text) =>
        EntityRecogniser._tokenise(text).map(EntityRecogniser._plain).toList();
    final isSeptuagint = title.startsWith(_septuagint);
    final called = isSeptuagint
        ? _septuagint
        : title.substring(_titlePrefix.length);
    final edition = words(called);
    final credit = _uncredited(author) ? const <String>[] : words(author);
    final names = <List<String>>[..._alsoCalled[called] ?? const []];
    final owned = <List<String>>[];
    for (final name in [edition, credit]) {
      if (name.length < 2) continue;
      final from = _wholeOnly.contains(name.first) ? name.length : 2;
      for (var length = from; length <= name.length; length++) {
        (_ordinary.contains(name.first) ? owned : names)
            .add(name.sublist(0, length));
      }
    }
    // "Nelson Darby", but not the "English Bible" of the World English.
    if (credit.length > 2 && !_ordinary.contains(credit.last)) {
      names.add(credit.sublist(credit.length - 2));
    }
    final first = edition.firstOrNull ?? '';
    if (edition.isNotEmpty && !_vague.contains(first)) {
      for (final kind in _kinds) {
        (_ordinary.contains(first) ? owned : names).add([first, kind]);
      }
    }
    if (credit.length > 1 &&
        !_ordinary.contains(credit.last) &&
        !namesAnother(credit.last)) {
      names.add([credit.last]);
    }
    return _Bible._(id, names, owned,
        edition.take(_vague.contains(first) ? 2 : 1).toList(),
        {...edition, ...credit, ..._kinds}, _inCapitals[called]);
  }

  /// Where [question] names each of [bibles], in their order.
  ///
  /// A name too short to be sure of by itself is sure beside another Bible's:
  /// "Romans 8:1 in Geneva, Darby and Young".
  static List<(_Bible, List<_Span>)> allNamedIn(
      List<_Bible> bibles, _Typed question) {
    final named = [for (final bible in bibles) (bible, bible._namedIn(question))];
    if (!question.cites) return named;
    for (var isMore = true; isMore;) {
      isMore = false;
      for (final (bible, spans) in named) {
        final beside = [
          for (final (other, theirs) in named)
            if (other != bible) ...[
              ...theirs,
              // "Compare Geneva and Young", but not "the exiles in Geneva and
              // Douay".
              for (final short in other._shortIn(question))
                if (!_places.contains(bible._first) ||
                    !_places.contains(other._first) ||
                    _isOnlyAsked(question, short.start))
                  short,
            ],
        ];
        for (final span in bible._namedIn(question, beside: beside)) {
          if (spans.any((s) => s.start <= span.start && s.end >= span.end)) {
            continue;
          }
          spans.add(span);
          isMore = true;
        }
      }
    }
    return named;
  }

  /// Where a short name of this Bible is, that may mean it.
  List<_Span> _shortIn(_Typed question) => [
        for (var at = 0; at < question.words.length; at++)
          if (_isAuthorisedAt(question, at))
            (start: at, end: at + 2)
          else if (_first != 'king' &&
              _isShortAt(question, at) &&
              !_isQuotedFrom(question, at) &&
              _goesOn(question, at + _short.length, isListed: true))
            (start: at, end: at + _short.length),
      ];

  /// Whether only what sets two Bibles side by side is between [a] and [b].
  static bool _areLinked(_Typed question, _Span a, _Span b) {
    final (from, to) = a.start < b.start ? (a.end, b.start) : (b.end, a.start);
    if (from > to) return false;
    final between = question.words.sublist(from, to);
    return between.length < 5 &&
        between.every(_linking.contains) &&
        (between.any((word) => word != 'the' && word != 'in') ||
            question.breaks.any((at) => at >= from && at <= to));
  }

  /// Where [question] names this Bible: by itself, or by a short name [beside]
  /// where it names others.
  List<_Span> _namedIn(_Typed question, {List<_Span>? beside}) {
    final words = question.words;
    final plain = question.plain;
    String word(int at) => at >= 0 && at < words.length ? words[at] : '';
    bool stand(int start, List<String> name) =>
        start + name.length <= words.length &&
        [
          for (var i = 0; i < name.length; i++)
            plain[start + i] == name[i] &&
                (i == 0 || !question.breaks.contains(start + i)),
        ].every((same) => same);
    final found = <_Span>[];
    void add(int start, int length) {
      // "The New King James Version" is another Bible.
      if (word(start - 1) == 'new' && !question.breaks.contains(start)) return;
      // And Webster is better known for his dictionary.
      if (word(start + length).startsWith('dictionar')) return;
      var from = start;
      var end = start + length;
      while (end < words.length &&
          !question.breaks.contains(end) &&
          _own.contains(plain[end])) {
        end++;
      }
      // "The 1599 Geneva Bible".
      while (from > 0 &&
          !question.breaks.contains(from) &&
          _own.contains(words[from - 1]) &&
          EntityRecogniser._isNumber(words[from - 1])) {
        from--;
      }
      found.add((start: from, end: end));
    }

    if (beside != null) {
      for (final short in _shortIn(question)) {
        if (beside.any((other) => _areLinked(question, short, other))) {
          add(short.start, short.end - short.start);
        }
      }
      return found;
    }
    for (var at = 0; at < words.length; at++) {
      for (final name in names) {
        if (stand(at, name)) add(at, name.length);
      }
      for (final name in _owned) {
        if (stand(at, name) && !EntityRecogniser._isPlain(words[at])) {
          add(at, name.length);
        }
      }
      if (words[at] == _letters && question.capitals.contains(at)) add(at, 1);
      if (_isShort(question, at)) add(at, _short.length);
      if (_isAuthorised(question, at)) add(at, 2);
    }
    return found;
  }

  /// Whether the King James's other name is at [at].
  bool _isAuthorisedAt(_Typed question, int at) =>
      _first == 'king' &&
      _authorised.contains(question.words[at]) &&
      at + 1 < question.words.length &&
      question.plain[at + 1] == 'version' &&
      !question.breaks.contains(at + 1);

  /// Whether it is there and means the King James: "the Authorised Version",
  /// but not "an authorised version" or "the authorised version of the creed".
  bool _isAuthorised(_Typed question, int at) {
    if (!_isAuthorisedAt(question, at)) return false;
    final word = question.word;
    if (word(at + 2) == 'of' && !question.breaks.contains(at + 2)) {
      final what = word(at + 3) == 'the' ? word(at + 4) : word(at + 3);
      if (!_scripture.contains(what) && !_isPassage(what)) return false;
    }
    return at == 0 ||
        word(at - 1) == 'the' ||
        EntityRecogniser._isNumber(word(at - 1)) ||
        question.cites &&
            (_within.contains(word(at - 1)) || _linking.contains(word(at - 1)));
  }

  /// Whether the start of its title is at [at].
  bool _isShortAt(_Typed question, int at) {
    if (_first == 'septuagint' && question.plain[at] == 'lxx') return true;
    return _short.isNotEmpty &&
        at + _short.length <= question.words.length &&
        [
          for (final (i, word) in _short.indexed)
            question.plain[at + i] == word &&
                (i == 0 || !question.breaks.contains(at + i)),
        ].every((same) => same);
  }

  /// Whether a short name that ends before [end] can be a Bible's there, and is
  /// not the start of something else's: "the Geneva church", "young people",
  /// "the American standard of living".
  bool _goesOn(_Typed question, int end, {bool isListed = false}) {
    if (end >= question.words.length || question.breaks.contains(end)) {
      return true;
    }
    final next = question.words[end];
    return _following.contains(next) ||
        const {'for', 'of'}.contains(next) && _isPassage(question.word(end + 1)) ||
        const {'and', 'or'}.contains(next) &&
            (isListed || !_places.contains(_first)) ||
        _isPassage(next);
  }

  /// Whether [word] is one of a passage's: "Romans" or "8".
  static bool _isPassage(String word) =>
      EntityRecogniser._isNumber(word) ||
      EntityRecogniser._bookWords.contains(word);

  /// Whether nothing but a request for a passage comes before the word at [at].
  static bool _isOnlyAsked(_Typed question, int at) => question.words
      .take(at)
      .every((word) => _requesting.contains(word) || _isPassage(word));

  /// Whether the start of its title is at [at] and means this Bible by itself:
  /// "the Geneva" in "what does the Geneva say?", and "Geneva" in "Romans 3:28
  /// Geneva".
  bool _isShort(_Typed question, int at) {
    if (!_isShortAt(question, at) || _first == 'king') return false;
    final word = question.word;
    final words = question.words;
    final end = at + _short.length;
    final isOwner = !EntityRecogniser._isPlain(words[end - 1]);
    final isLast = end == words.length || question.breaks.contains(end);
    final isRendered = !isLast && _rendering.contains(words[end]);
    final hasThe = word(at - 1) == 'the' && !question.breaks.contains(at);
    final link = hasThe ? at - 2 : at - 1;
    // "The young" are not a Bible.
    final isOrdinary = _ordinary.contains(_first) && !isOwner;
    if (isOrdinary && hasThe) return false;
    if (_isQuotedFrom(question, at)) return false;
    // "In world English".
    if (_vague.contains(_first) && !hasThe) {
      return question.cites && isLast && _isPassage(word(at - 1));
    }
    // Right after the passage.
    if (question.cites &&
        (isLast || _onward.contains(words[end])) &&
        EntityRecogniser._isNumber(word(at - 1)) &&
        !isOrdinary) {
      return true;
    }
    // "Romans 8:1 in the Berean", "What does John 1:1 say in the LXX?" and
    // "according to the Geneva".
    final isOnward = !isLast &&
        _onward.contains(words[end]) &&
        EntityRecogniser._isNumber(word(link - 1)) &&
        (hasThe || !_places.contains(_first));
    final isIn = question.cites &&
        (isOnward || _goesOn(question, end)) &&
        (_within.contains(word(link)) &&
                (EntityRecogniser._isNumber(word(link - 1)) ||
                    // "Romans 3 was translated from the Septuagint".
                    word(link) != 'from' && _worded.contains(word(link - 1))) ||
            word(link) == 'to' && word(link - 1) == 'according');
    if (_first == 'septuagint') {
      // It is as often what is asked about ("Who translated the Septuagint?",
      // "Why does Hebrews 10:5 follow the Septuagint?"), so beside a passage of
      // the Old Testament it has to stand where a Bible does. One of the New is
      // asked of it only where nothing is said of quoting it.
      if (!question.citesOld) {
        return (isRendered || isIn) &&
            // "Is Romans 3:10 from the Septuagint?"
            !(word(link) == 'from' &&
                const {'are', 'is', 'was', 'were'}.contains(words.first));
      }
      return isRendered ||
          isIn ||
          const {
            'and', 'between', 'from', 'in', 'or', 'per', 'than', 'to', 'using',
            'versus', 'vs', 'with', //
          }.contains(word(link)) ||
          isOwner ||
          !isLast &&
              (const {'has', 'have'}.contains(words[end]) ||
                  const {'of', 'reading', 'rendering', 'wording'}
                          .contains(words[end]) &&
                      _goesOn(question, end) &&
                      !_isOfQuoting(words));
    }
    if (_places.contains(_first)) {
      if (!hasThe) {
        // Without "the" it is the city, unless nothing else is said.
        return isIn && _isOnlyAsked(question, at);
      }
      return isLast ||
          isRendered ||
          isIn ||
          const {
            'at', 'differ', 'has', 'have', 'on', 'to', 'versus', 'vs', 'with', //
          }.contains(words[end]) ||
          question.cites &&
              const {'reading', 'rendering', 'wording'}.contains(words[end]) ||
          // "The Geneva and the King James", but not "the Geneva and Zurich
          // churches".
          const {'and', 'or'}.contains(words[end]) && word(end + 1) == 'the';
    }
    // "What does the Berean say in Romans 8:1?", "Young's on Romans 8:1".
    return isIn ||
        question.cites &&
            (hasThe || isOwner) &&
            !isLast &&
            _following.contains(words[end]);
  }

  /// What is done to a Bible: "Who translated the Geneva Bible?"
  static const _madeOf = {
    'commissioned', 'made', 'printed', 'produced', 'published', 'translated',
    'wrote', //
  };

  /// What asks after a Bible where [_told] or nothing follows its name: "What
  /// is the Geneva Bible?", but not "What is the King James definition of
  /// charity?"
  static const _asked = {'about', 'are', 'is', 'was', 'were'};

  /// What is told of a Bible: "Is the Geneva Bible older than…", but not "Is
  /// the King James clear on divorce?"
  static const _told = {
    ..._madeOf,
    'a', 'accurate', 'an', 'and', 'based', 'better', 'different', 'first',
    'known', 'newer', 'older', 'or', 'reliable', 'still', 'the', 'used',
    'worse', 'written', //
  };

  /// What a Bible has of its own, beside its words: "the history of the
  /// Douay-Rheims".
  static const _historyOf = {
    'age', 'author', 'authors', 'background', 'date', 'history', 'making',
    'origin', 'origins', 'publication', 'story', 'translation', 'translator',
    'translators', //
  };

  /// What after its name asks for its words: "what is the King James word for
  /// love?".
  static const _wordsOf = {
    ..._following,
    'account', 'teaching', 'text', 'verse', 'verses', 'view', 'word',
    'words', //
  };

  /// Of [spans], where [question] names Bibles, those that it is about and asks
  /// for nothing they say: "What is the Geneva Bible?", "Who translated the
  /// Douay-Rheims?". They are answered from what others say of them. One it
  /// asks as well is not among them: "What is the Geneva Bible, and what does
  /// the King James say about grace?"
  static Set<_Span> askedAbout(_Typed question, List<_Span> spans) {
    if (question.cites) return const {};
    final word = question.word;
    // "Who translated the Geneva Bible, and what does it teach about grace?"
    for (final (at, said) in question.words.indexed) {
      if (_rendering.contains(said) && !spans.any((span) => span.end == at) ||
          said == 'does' && word(at + 1) == 'it') {
        return const {};
      }
    }
    bool isLast(_Span span) =>
        span.end >= question.words.length ||
        question.breaks.contains(span.end);
    bool isAsking(_Span span) =>
        !EntityRecogniser._isPlain(word(span.end - 1)) ||
        !isLast(span) && _wordsOf.contains(word(span.end));
    bool isTold(_Span span) =>
        !isAsking(span) && (isLast(span) || _told.contains(word(span.end)));
    int link(_Span span) =>
        word(span.start - 1) == 'the' ? span.start - 2 : span.start - 1;
    bool isAbout(_Span span) {
      final at = link(span);
      return _asked.contains(word(at)) && isTold(span) ||
          !isAsking(span) &&
              (_madeOf.contains(word(at)) ||
                  word(at) == 'of' && _historyOf.contains(word(at - 1)));
    }

    final about = <_Span>{};
    // One and those set beside it are asked about together, or not at all: "Is
    // the Geneva Bible better than the King James?"
    var together = <_Span>[];
    var isTogether = false;
    void close() {
      if (isTogether) about.addAll(together);
    }

    final inOrder = [...spans]..sort((a, b) =>
        a.start != b.start ? a.start - b.start : b.end - a.end);
    for (final span in inOrder) {
      // The same name again, by the title and by the credits.
      if (together.isNotEmpty && span.start < together.last.end) {
        together.add(span);
        continue;
      }
      final at = link(span);
      final isJoined = const {'and', 'or'}.contains(word(at));
      final isBeside = together.isNotEmpty &&
          !question.breaks.any((stop) =>
              stop >= together.last.end && stop <= span.start) &&
          (isJoined ||
              const {'than', 'versus', 'vs', 'with'}.contains(word(at)) ||
              word(at) == 'from' && word(at - 1) == 'different' ||
              word(at) == 'to' && word(at - 1) != 'according');
      if (isBeside) {
        together.add(span);
        isTogether &= isJoined ? isTold(span) : !isAsking(span);
      } else {
        close();
        together = [span];
        isTogether = isAbout(span);
      }
    }
    close();
    return about;
  }

  /// Whether "not" before the Bible at [span] asks after it rather than leaving
  /// it out: "Is Noah not in the King James?" and "Why not the King James?", but
  /// not "Explain grace, not from the King James".
  static bool isAskedAfter(_Typed question, _Span span) {
    final word = question.word;
    var not = span.start - 1;
    if (word(not) == 'the') not--;
    if (word(not) == 'not' && word(not - 1) == 'why') return true;
    if (const {'from', 'in'}.contains(word(not))) not--;
    // "What is grace, but not from the King James?"
    if (word(not) != 'not' || const {'and', 'but'}.contains(word(not - 1))) {
      return false;
    }
    for (var at = not; at > 0 && !question.breaks.contains(at); at--) {
      if (const {'are', 'is', 'was', 'were', 'why'}.contains(word(at - 1))) {
        return true;
      }
    }
    return false;
  }

  /// Whether the Septuagint at [at] is what a passage of the New Testament is
  /// said to quote, and isn't asked for its own words: "Does Hebrews 1:6 quote
  /// Deuteronomy 32:43 from the Septuagint?", but not "What does the Septuagint
  /// say in Deuteronomy 32:43, which Hebrews 1:6 quotes?".
  bool _isQuotedFrom(_Typed question, int at) {
    if (_first != 'septuagint' ||
        !question.citesNew ||
        !_isOfQuoting(question.words)) {
      return false;
    }
    final link = question.word(at - 1) == 'the' ? at - 2 : at - 1;
    return !(question.citesOld &&
        const {'did', 'does'}.contains(question.word(link)) &&
        _rendering.contains(question.word(at + 1)));
  }

  /// Whether a question about a passage and the Septuagint is about the one
  /// quoting the other, and doesn't ask to have it quoted: "Quote John 1:1 from
  /// the LXX".
  static bool _isOfQuoting(List<String> words) {
    final at = words.indexWhere(_quoting.contains);
    return at >= 0 &&
        !(words[at] == 'quote' &&
            words
                .take(at)
                .every(const {'can', 'could', 'please', 'would', 'you'}.contains));
  }
}

/// The words of a question as they were typed, which is how it names a Bible.
class _Typed {
  _Typed._(this.words, this.breaks, this.capitals, this.at,
      {required this.cites, required this.citesOld, required this.citesNew})
      : plain = [for (final word in words) EntityRecogniser._plain(word)];

  /// [text] of a question that cites [references].
  factory _Typed(String text, List<ScriptureReference> references) {
    final lower = text
        .replaceAll(RegExp('[\u2018\u2019]'), "'")
        .toLowerCase();
    bool isOld(ScriptureReference reference) =>
        bibleBooks.indexWhere((book) => book.name == reference.book.name) < 39;
    // As good as always. Where it isn't, no word is taken to be in capitals.
    final isAligned = lower.length == text.length;
    final words = <String>[];
    final breaks = <int>{};
    final capitals = <int>{};
    final at = <_Span>[];
    var last = 0;
    for (final match in RegExp("[a-z0-9']+").allMatches(lower)) {
      if (lower.substring(last, match.start).contains(_stops)) {
        breaks.add(words.length);
      }
      final typed = isAligned ? text.substring(match.start, match.end) : '';
      if (typed == typed.toUpperCase() && typed != typed.toLowerCase()) {
        capitals.add(words.length);
      }
      words.add(match[0]!);
      at.add((start: match.start, end: match.end));
      last = match.end;
    }
    return _Typed._(words, breaks, capitals, isAligned ? at : const [],
        cites: references.isNotEmpty,
        citesOld: references.any(isOld),
        citesNew: references.any((reference) => !isOld(reference)));
  }

  static final _stops = RegExp('[,.?!;:\n]');

  /// As [EntityRecogniser._questionWords] splits them.
  final List<String> words;

  /// [words] without a possessive's ending.
  final List<String> plain;

  /// Those with a comma or a stop before them, which ends a name.
  final Set<int> breaks;

  /// Those typed in capitals.
  final Set<int> capitals;

  /// Where each is in the text.
  final List<_Span> at;

  /// The word at [at], and nothing past either end.
  String word(int at) => at >= 0 && at < words.length ? words[at] : '';

  /// Whether the question cites a passage of Scripture, one of the Old
  /// Testament and one of the New.
  final bool cites;
  final bool citesOld;
  final bool citesNew;
}

/// Whether [author] is a placeholder rather than somebody's name.
bool _uncredited(String author) =>
    author.isEmpty ||
    author == 'Anonymous' ||
    author == 'Miscellaneous' ||
    author == 'Apocrypha';

/// What a question named, resolved to rows in the database.
class RecognisedEntities {
  final Set<int> sourceIds;
  final Set<int> traditionIds;

  /// Human-readable names of what matched, for showing the user what the app
  /// understood — a scoped search that silently narrows is worse than one that
  /// says "searching within Aquinas".
  final List<String> labels;

  /// The question's own words that named an author or a tradition, as the
  /// recogniser tokenised them (lowercase): "augustine" in "what does
  /// Augustine mean…", "lutherans" in "what do Lutherans believe…".
  ///
  /// Retrieval leaves them out of the words it searches for inside the scope
  /// they set, since the scope already says it: "Augustine" as a search term
  /// inside Augustine's own works matches the letters addressed to him and
  /// the editors' headings, not what he wrote. Words that named a *work* are
  /// not here, because titles are topics ("On Grace and Free Will") and the
  /// question still wants them matched. Those that named a Bible are, unless
  /// the question also has them outside its name: "How does Noah Webster's
  /// Bible tell of Noah?" is about Noah.
  final Set<String> nameWords;

  /// The people the question named as authors, and the works on the device
  /// that are theirs: [sourceIds] without anything a comparison added.
  ///
  /// Naming someone keeps the answer to them, so a question that found nothing
  /// of theirs is not answered from other writers as one that named only a
  /// work or a tradition may be.
  final List<String> authors;
  final Set<int> authorSourceIds;

  /// The Bibles the question names, in its order: where a passage it cites is
  /// taken from. Also one that names nobody's works to answer from, as in "what
  /// did Luther say about Romans 3:28 in the Geneva Bible?", and not one it says
  /// to leave out.
  final List<int> bibles;

  const RecognisedEntities({
    this.sourceIds = const {},
    this.traditionIds = const {},
    this.labels = const [],
    this.nameWords = const {},
    this.authors = const [],
    this.authorSourceIds = const {},
    this.bibles = const [],
  });

  bool get isEmpty => sourceIds.isEmpty && traditionIds.isEmpty;
  bool get isNotEmpty => !isEmpty;
}

/// Words of a question, from [start] up to [end].
typedef _Span = ({int start, int end});

/// The words of a question, or of a part of it, and which of them come right
/// after a comma.
class _Asked {
  _Asked._(this.words, this.commas, {required this.isQuestion});

  /// [isQuestion] where a question mark ends it.
  factory _Asked(String text, {bool isQuestion = false}) {
    final words = <String>[];
    final commas = <int>{};
    for (final piece in text.split(',')) {
      if (words.isNotEmpty) commas.add(words.length);
      words.addAll(EntityRecogniser._questionWords(piece));
    }
    return _Asked._(words, commas, isQuestion: isQuestion);
  }

  final List<String> words;
  final Set<int> commas;
  final bool isQuestion;

  _Asked part(int from, int to) => _Asked._(
        words.sublist(from, to),
        {
          for (final at in commas)
            if (at >= from && at < to) at - from,
        },
        isQuestion: isQuestion,
      );
}

/// One naming of an author in a question: its words from [start] up to [end].
class _Naming {
  final String author;
  final int start;
  final int end;

  /// Whether it names a person, whose answer the question may want, rather
  /// than a church, a council or a translation.
  final bool isPerson;

  /// Whether it names anyone, rather than being a word people also say.
  final bool isAnyone;

  const _Naming(this.author, this.start, this.end,
      {required this.isPerson, required this.isAnyone});
}

/// Somebody or something a sentence names: its words from [start] up to [end].
/// [author] is null for a tradition, a work and a Bible.
class _Name {
  const _Name(this.start, this.end, this.author);
  final int start;
  final int end;
  final String? author;
}

/// One sentence of a question, and whom it wants an answer from.
class _Sentence {
  _Sentence(this.asked, this.names);

  final _Asked asked;

  /// Everyone and everything it names, in its order.
  final List<_Name> names;

  List<String> get words => asked.words;
  Set<int> get commas => asked.commas;

  String word(int at) => at >= 0 && at < words.length ? words[at] : '';

  Iterable<String> wordsOf(_Name name) => [
        for (final word in words.sublist(name.start, name.end)) ...[
          word,
          EntityRecogniser._plain(word),
        ],
      ];

  _Sentence _from(int at) => _Sentence(asked.part(at, words.length), [
        for (final name in names)
          if (name.start >= at)
            _Name(name.start - at, name.end - at, name.author),
      ]);

  // What a whole sentence does.

  /// Whether it only says whom to leave out: "Please don't include Luther's
  /// view.", "Let's leave Luther out."
  bool get leavesOut {
    // "No, what does Luther say?"
    if (names.isEmpty ||
        commas.contains(1) &&
            !EntityRecogniser._politely.contains(words.first)) {
      return false;
    }
    final before = words.sublist(0, names.first.start);
    final after = words.sublist(names.first.end);
    final start = before.join(' ');
    if (_isMore) return false;
    if (before.any(const {'keep', 'leave', 'leaving', 'put', 'set'}.contains) &&
            (words.any(const {'aside', 'out'}.contains) ||
                after.join(' ').startsWith('for ')) ||
        before.contains('save') && after.contains('later') ||
        after.join(' ').endsWith('to one side') ||
        start.contains('hold off') ||
        start.contains('stay away')) {
      return true;
    }
    if (asked.isQuestion &&
        EntityRecogniser._politeness(words) == 0 &&
        !const {'can', "can't", 'could', 'shall'}.contains(words.first)) {
      return false;
    }
    // "Don't Luther and Calvin agree"
    if (before.isNotEmpty && const {"don't", 'dont'}.contains(before.last)) {
      return false;
    }
    // "Without jargon explain Luther's view" wants it.
    if (const {'no', 'without'}.contains(before.firstOrNull) &&
        before.any(EntityRecogniser._requesting.contains)) {
      return false;
    }
    return before.any(EntityRecogniser._leaving.contains) ||
        word(0) == 'do' && before.length > 1 && word(1) == 'not';
  }

  /// Whether it asks for more than the one it names: "Not just Luther", "Don't
  /// only quote Luther" and "Don't forget Calvin", but not "My pastor doesn't
  /// just quote Luther".
  bool get _isMore =>
      !const {'he', 'my', 'our', 'she', 'someone', 'they'}.contains(word(0)) &&
      _isNotAlone(names.first);

  /// Whether what refuses [name] refuses only that they stand alone: "don't
  /// just quote Luther", "let's not stop at Luther", "not Luther alone". Or
  /// refuses to leave them out: "don't skip Luther".
  bool _isNotAlone(_Name name) {
    // From where the words about them start.
    var start = name.start;
    while (start > 0 &&
        !commas.contains(start) &&
        !EntityRecogniser._joiners.contains(word(start - 1)) &&
        (!EntityRecogniser._turning.contains(word(start - 1)) ||
            // "Don't use nothing but Luther".
            word(start - 1) == 'but' &&
                const {'anyone', 'anything', 'nobody', 'nothing', 'one'}
                    .contains(word(start - 2)))) {
      start--;
    }
    var isRefused = false;
    for (var at = start; at < name.start; at++) {
      final next = word(at + 1);
      if (word(at) == 'beyond' || word(at) == 'more' && next == 'than') {
        return true;
      }
      if (!isRefused) {
        // "Just don't quote Luther" refuses him.
        isRefused = _refuses(word(at));
        continue;
      }
      if (EntityRecogniser._alone.contains(word(at)) &&
              !const {'now', 'yet'}.contains(next) ||
          EntityRecogniser._omitting.contains(word(at)) ||
          EntityRecogniser._overlooking.contains(word(at)) ||
          EntityRecogniser._limiting.contains(word(at)) ||
          // "Don't stop at Luther", but not "can't you stop quoting Luther?".
          const {'end', 'finish', 'keep', 'settle', 'stay', 'stop'}
                  .contains(word(at)) &&
              const {'at', 'for', 'on', 'to', 'with'}.contains(next) ||
          const {'all', 'but'}.contains(word(at)) && at == name.start - 1) {
        return true;
      }
    }
    // "Don't quote Luther alone", and "Luther alone isn't enough".
    var isLone = false;
    for (var at = name.end;
        at < words.length &&
            !commas.contains(at) &&
            !EntityRecogniser._joiners.contains(word(at));
        at++) {
      isLone = isLone ||
          const {'alone', 'enough', 'exclusively', 'only', 'solely'}
                  .contains(word(at)) &&
              !const {'because', 'if', 'now', 'to', 'when', 'yet'}
                  .contains(word(at + 1));
      isRefused = isRefused || _refuses(word(at));
    }
    return isRefused && isLone;
  }

  static bool _refuses(String word) =>
      word.endsWith("n't") || EntityRecogniser._refusing.contains(word);

  /// Whether it tells something and asks for nothing: "The pastor cited
  /// Luther's view."
  bool get tells {
    if (const {'did', 'had', 'has', 'have'}.contains(word(0)) &&
        const {'anyone', 'i', 'my', 'our', 'we', 'you'}.contains(word(1))) {
      return true;
    }
    if (asked.isQuestion || names.isEmpty || _isMore) return false;
    final polite = EntityRecogniser._politeness(words);
    if (polite > 0) {
      // "So that's Luther's view." is no request.
      return words.sublist(0, polite).every(const {
            'hello', 'hey', 'hi', 'ok', 'okay', 'so', 'well', //
          }.contains) &&
          _from(polite).tells;
    }
    final first = names.first;
    if (EntityRecogniser._questioning
            .contains(EntityRecogniser._plain(word(0))) ||
        EntityRecogniser._putting.contains(word(0))) {
      return false;
    }
    final isTold = EntityRecogniser._tellers.contains(word(0));
    for (var at = 0; at < first.start && !isTold; at++) {
      if (_requests(at)) return word(at) == 'start' && word(at + 1) == 'by';
    }
    // "To start with, Luther's view of grace."
    final comma =
        commas.where((at) => at <= first.start).fold(0, math.max);
    if (comma > 0 && comma < 5 && !isTold) return _from(comma).tells;
    if (_isOrder) return false;
    if (!words.sublist(0, first.start).every(EntityRecogniser._bare.contains)) {
      return true;
    }
    return _saysOf(first);
  }

  /// Whether the word at [at] asks for something: "explain" in "in simple terms
  /// explain", but not in "the pastor will explain".
  bool _requests(int at) {
    final last = word(at - 1);
    final asks = EntityRecogniser._requesting.contains(word(at)) ||
        EntityRecogniser._setting.contains(word(at)) ||
        const {'begin', 'go', 'look', 'read', 'start', 'talk', 'turn'}
            .contains(word(at)) ||
        // "Let me see Luther's words", but not "Let me tell you, Luther's…"
        word(at) == 'let' &&
            word(at + 1) == 'me' &&
            const {'hear', 'read', 'see'}.contains(word(at + 2));
    return asks &&
        word(at + 1) != 'you' &&
        !(word(at) == 'read' &&
            words.take(at).any(EntityRecogniser._tellers.contains)) &&
        !EntityRecogniser._many.contains(last) &&
        !const {'he', 'i', 'she', 'they', 'we'}.contains(last) &&
        // "As simply as you can explain…"
        (!EntityRecogniser._putting.contains(last) || word(0) == 'as') &&
        !const {'a', 'might', 'must', 'the', 'to', 'who', 'will'}
            .contains(last);
  }

  /// Whether it starts with an order the lists don't know: "Dig into Luther's
  /// view of grace."
  bool get _isOrder {
    final start = names.first.start;
    var at = 0;
    while (EntityRecogniser._leadingUp.contains(word(at))) {
      at++;
    }
    final first = word(at);
    return at < start &&
        only(
            at + 1,
            start,
            (w) =>
                EntityRecogniser._leading.contains(w) &&
                    !EntityRecogniser._putting.contains(w) ||
                EntityRecogniser._leadIns.contains(w) ||
                const {'me', 'through', 'us'}.contains(w)) &&
        !EntityRecogniser._continuing.contains(first) &&
        !EntityRecogniser._tellers.contains(first) &&
        !EntityRecogniser._many.contains(first) &&
        !EntityRecogniser._leading.contains(first) &&
        !EntityRecogniser._leads.contains(first) &&
        !const ['ed', 'ing', 'ly', 's'].any(first.endsWith);
  }

  /// Whether what follows [name] says something of it: "Luther's view of women
  /// upset her", but not "Luther's view of free will".
  bool _saysOf(_Name name) {
    var from = name.end;
    bool goesOn(int at) =>
        at >= words.length ||
        EntityRecogniser._leading.contains(word(at)) ||
        EntityRecogniser._joiners.contains(word(at)) ||
        EntityRecogniser._views.contains(word(at));
    if (isOwner(name)) {
      // "Luther's writings spread quickly."
      if (!goesOn(from) || EntityRecogniser._views.contains(word(from))) from++;
      if (!goesOn(from) &&
          !commas.contains(from) &&
          !const {'instead', 'please', 'then', 'too'}.contains(word(from))) {
        return true;
      }
    } else {
      // "Luther says faith alone saves" puts his words to the question.
      if (EntityRecogniser._doing.contains(word(from))) return false;
      // "Presbyterians hold Calvin's view."
      if (name.author == null && !goesOn(from)) return true;
    }
    for (var at = from; at < words.length; at++) {
      final last = word(at - 1);
      // "Luther on what grace is" asks.
      if (EntityRecogniser._inner.contains(word(at))) return false;
      if (word(at) == 'will' &&
          const {'free', 'human', 'the'}.contains(last)) {
        continue;
      }
      if (EntityRecogniser._finite.contains(word(at)) ||
          EntityRecogniser._told.contains(word(at))) {
        return true;
      }
      if (EntityRecogniser._leading.contains(last)) continue;
      if (const {'her', 'him', 'me', 'them', 'us'}.contains(word(at))) {
        return true;
      }
      if ((at > name.end || !isOwner(name)) &&
          word(at).endsWith('ed') &&
          !EntityRecogniser._notPast.contains(word(at)) &&
          !EntityRecogniser._joiners.contains(last) &&
          !const {'a', 'all', 'an', 'the'}.contains(last)) {
        return true;
      }
    }
    return false;
  }

  /// Whether it asks about somebody and not for what they said: "Who was
  /// Luther?", "Was Calvin right?", "Did he know Aquinas?".
  bool get asksAbout {
    if (names.isEmpty ||
        words.any(EntityRecogniser._comparing.contains) ||
        words.any(EntityRecogniser._views.contains) ||
        words.skip(names.first.end).any(EntityRecogniser._abouts.contains)) {
      return false;
    }
    final first = names.first;
    final before = EntityRecogniser._indexBefore(words, first.start);
    final isAsked = EntityRecogniser._asking.contains(word(before));
    if (names.length == 1) {
      if (const {'are', 'is', 'was', 'were'}.contains(word(before)) &&
          before < 2 &&
          word(0) != 'what' &&
          !isOwner(first)) {
        return true;
      }
      // "Who taught Calvin?" and "Tell me who Luther was."
      if (words.contains('who') && !isAsked) return true;
    }
    return isAsked && EntityRecogniser._living.contains(word(first.end)) ||
        EntityRecogniser._asking.contains(word(0)) &&
            const {'he', 'she', 'they'}.contains(word(1)) ||
        // "And Augustine's friends?"
        names.every((n) =>
            isOwner(n) && EntityRecogniser._life.contains(word(n.end)));
  }

  // How a name stands in it.

  /// Where the word is that puts a name where it is: "does" in "does St
  /// Augustine", "with" in "with that of Calvin".
  int before(_Name name) {
    var at = name.start - 1;
    while (EntityRecogniser._leadIns.contains(word(at)) && word(at) != 'what') {
      at--;
    }
    return at;
  }

  /// "Luther's".
  bool isOwner(_Name name) => !EntityRecogniser._isPlain(word(name.end - 1));

  /// "Luther's view" and "the Catholic view".
  bool has(_Name name) =>
      isOwner(name) && !EntityRecogniser._life.contains(word(name.end)) ||
      name.author == null &&
          (EntityRecogniser._views.contains(word(name.end)) ||
              word(name.end) == 'one');

  /// "Luther says".
  bool speaks(_Name name) =>
      !isOwner(name) &&
      EntityRecogniser._doing.contains(word(name.end)) &&
      !EntityRecogniser._abouts.contains(word(name.end));

  /// Any of those, and "Luther on".
  bool gives(_Name name) =>
      has(name) ||
      speaks(name) ||
      EntityRecogniser._abouts.contains(word(name.end));

  /// "Does Luther".
  bool isAsked(_Name name) =>
      EntityRecogniser._asking.contains(word(before(name)));

  /// "What Luther", "why Luther".
  bool isInner(_Name name) =>
      EntityRecogniser._inner.contains(word(before(name)));

  /// "According to Luther", and "In Luther, what is grace?".
  bool isAccorded(_Name name) {
    final at = before(name);
    if (word(at) == 'to' && word(at - 1) == 'according') return true;
    final next =
        EntityRecogniser._views.contains(word(name.end)) ? name.end + 1 : name.end;
    return const {'for', 'from', 'in'}.contains(word(0)) &&
        only(1, name.start, EntityRecogniser._leadIns.contains) &&
        EntityRecogniser._questioning.contains(word(next)) &&
        !names.any(isAsked);
  }

  /// "Not Luther", "without comparing it to Luther", "instead of Luther".
  bool isExcluded(_Name name) {
    if (_isNotAlone(name)) return false;
    var at = name.start - 1;
    while (EntityRecogniser._leadIns.contains(word(at)) ||
        const {'about', 'by', 'for', 'from'}.contains(word(at)) ||
        // "Rather than quoting Luther".
        word(at).endsWith('ing') &&
            const {'of', 'than', 'without'}.contains(word(at - 1))) {
      at--;
    }
    if (EntityRecogniser._excluding.contains(word(at)) ||
        word(at) == 'instead' && word(at + 1) == 'of' ||
        // "Luther please, no Calvin", but not "no, Calvin".
        word(at) == 'no' && !commas.contains(at + 1) ||
        word(at) == 'than' &&
            const {'other', 'rather'}.contains(word(at - 1)) ||
        // "Leaving out Luther", "setting aside Luther", "apart from Luther".
        const {'apart', 'aside', 'out'}.contains(word(at)) &&
            (word(at + 1) == 'from' ||
                const {'leave', 'leaving', 'setting'}.contains(word(at - 1)))) {
      return true;
    }
    for (; at >= 0; at--) {
      if (word(at) == 'without') return true;
      // "And skip Luther", "and don't quote Luther", but not "don't forget
      // Luther" and "why don't Luther and Calvin".
      final isRefused = const {"don't", 'dont', 'not'}.contains(word(at - 1));
      if (EntityRecogniser._omitting.contains(word(at))) return !isRefused;
      if (isRefused && EntityRecogniser._requesting.contains(word(at))) {
        return true;
      }
      if (EntityRecogniser._joiners.contains(word(at)) ||
          EntityRecogniser._turning.contains(word(at)) ||
          EntityRecogniser._requesting.contains(word(at)) ||
          commas.contains(at + 1)) {
        return false;
      }
    }
    return false;
  }

  /// Whether every word from [from] up to [to] is one [allowed] takes.
  bool only(int from, int to, bool Function(String word) allowed) =>
      from >= to || words.sublist(from, to).every(allowed);

  /// Whether [word] can stand between two names set beside each other.
  static bool _joins(String word) =>
      EntityRecogniser._joiners.contains(word) ||
      EntityRecogniser._leadIns.contains(word) && word != 'what';

  /// Where it starts to compare, or -1.
  late final int compares = words.indexWhere((w) =>
      EntityRecogniser._comparing.contains(w) ||
      const {
        'clash', 'common', 'conflict', 'diverge', 'fit', 'overlap', 'same',
        'square', 'versus', 'vs', //
      }.contains(w));

  /// Whether another side still comes after [at], begun by "with" or "to".
  bool _dividesAfter(int at) => names.any((n) {
        final put = before(n);
        final link = isInner(n) ? put - 1 : put;
        return n.start > at &&
            put >= at &&
            (word(link) == 'with' ||
                word(link) == 'to' && word(link - 1) != 'according');
      });

  /// Whether somebody named after [at] is joined on with words of their own:
  /// "and what Calvin taught".
  bool _joinsAfter(int at, {required bool isInnerOnly}) => names.any((n) =>
      n.start > at &&
      (isInner(n) || !isInnerOnly && has(n)) &&
      EntityRecogniser._joiners
          .contains(word(isInner(n) ? before(n) - 1 : before(n))));

  // Whom it wants an answer from.

  final _kept = <_Name>[];
  final _left = <_Name>[];

  /// The words of everyone it names, but for those it gives a reason to leave
  /// out.
  late final Set<String> kept = {
    for (final name in _keep()) ...wordsOf(name),
  };

  List<_Name> _keep() {
    if (names.isEmpty) return const [];
    final lead = _lead;
    _Name? last;
    for (final name in names) {
      // "Luther's Small Catechism" is his.
      if (name.author == null &&
          last != null &&
          last.end == name.start &&
          isOwner(last)) {
        continue;
      }
      if (isExcluded(name) || name.start < lead && names.last.start >= lead) {
        _left.add(name);
        continue;
      }
      final isLeft = last != null &&
          _kept.isNotEmpty &&
          !isAccorded(name) &&
          isSubject(name, last);
      (isLeft ? _left : _kept).add(name);
      last = name;
    }
    final accorded = _kept.where(isAccorded).toList();
    if (accorded.isNotEmpty) return _accordedWith(accorded);

    // What is asked about before whoever is asked: "What view of Augustine did
    // Luther take?".
    final asks = names.indexWhere(isAsked);
    if (asks > 0 && _kept.length > 1) {
      final first = _kept.first;
      final until = names[asks].start;
      if (!gives(first) &&
          !EntityRecogniser._towards.contains(word(before(first))) &&
          only(
              names[asks - 1].end,
              until,
              (w) =>
                  !EntityRecogniser._joiners.contains(w) &&
                  !EntityRecogniser._comparing.contains(w)) &&
          _kept.any((n) => n.start >= until)) {
        _kept.removeWhere((n) => n.start < until);
      }
    }
    // "How is Luther seen by Catholics?" and "where Augustine is quoted by
    // Calvin".
    final by = words.indexOf('by');
    if (by > 0 &&
        words
            .take(by)
            .any(const {'are', 'been', 'is', 'was', 'were'}.contains) &&
        !words.any(EntityRecogniser._influencing.contains)) {
      final seers = names.where((n) => before(n) == by).toList();
      if (seers.isNotEmpty) {
        if (!isOwner(names.first)) _kept.removeWhere((n) => n.end <= by);
        _kept.addAll(seers.where((n) => !_kept.contains(n)));
      }
    }
    return _kept;
  }

  /// Everyone a question with "according to" wants: whoever that names, whoever
  /// is joined to them, and whoever is asked next: "According to Luther, what
  /// is grace, and what does Calvin say?".
  List<_Name> _accordedWith(List<_Name> accorded) {
    bool isNext(_Name name) {
      if (!isAsked(name) || name.start < accorded.first.start) return false;
      var at = before(name);
      while (EntityRecogniser._putting.contains(word(at)) ||
          EntityRecogniser._questioning.contains(word(at))) {
        at--;
      }
      return EntityRecogniser._joiners.contains(word(at));
    }

    final given = <_Name>[];
    for (final name in names) {
      if (accorded.contains(name) ||
          isNext(name) ||
          given.isNotEmpty && only(given.last.end, name.start, _joins)) {
        given.add(name);
      }
    }
    return given;
  }

  /// Where the words end that only lead up to what it asks: "Since Luther's
  /// view is clear, …", "Having read Luther, …", "On Augustine, …". 0 where it
  /// has none.
  int get _lead {
    final first = words.first;
    if (!EntityRecogniser._leads.contains(first) &&
        !(first.endsWith('ing') &&
            first != 'according' &&
            !EntityRecogniser._setting.contains(first))) {
      return 0;
    }
    if (first == 'now' && word(1) != 'that') return 0;
    for (final comma in commas.toList()..sort()) {
      final next = word(comma);
      if (EntityRecogniser._questioning.contains(next) ||
          EntityRecogniser._putting.contains(next) ||
          EntityRecogniser._requesting.contains(next) ||
          EntityRecogniser._setting.contains(next)) {
        // "When Calvin says 'sacrament', does he mean…?" still asks him.
        return words.skip(comma).any(const {'he', 'his', 'she'}.contains)
            ? 0
            : comma;
      }
    }
    return 0;
  }

  /// Whether the last two kept are asked about the same thing: "Luther and
  /// Calvin on grace".
  bool get _isShared =>
      _kept.length > 1 &&
      only(
          _kept[_kept.length - 2].end,
          _kept.last.start,
          (w) =>
              _joins(w) ||
              EntityRecogniser._towards.contains(w) ||
              EntityRecogniser._comparing.contains(w));

  /// Whether [name] is only what the ones before it are asked about, [previous]
  /// being the last of those.
  bool isSubject(_Name name, _Name previous) {
    if (isAsked(name)) return false;
    // Named on both sides, he is what they are compared on: "where Luther
    // agrees with Augustine and where Calvin agrees with Augustine".
    final author = name.author;
    if (author != null &&
        names.first.author != author &&
        names.where((n) => n.author == author).length > 1 &&
        names.where((n) => n.author != author).length > 1) {
      return true;
    }
    final isKept = _kept.contains(previous);
    final from = previous.end, to = name.start;

    // Beside the one before: "Luther and Calvin", "Luther, Calvin". "On
    // Augustine and Calvin on Pelagius" begins another side.
    if (only(from, to,
        (w) => _joins(w) || const {'also', 'then'}.contains(w))) {
      if (isKept) return false;
      return !gives(name) ||
          // "What does Calvin say about Augustine and Luther on grace?"
          compares < 0 && names.any(isAsked) ||
          from == to && !commas.contains(to) ||
          words.sublist(from, to).contains('of') ||
          isInner(previous) ||
          has(name) && has(previous);
    }
    // "How did Augustine influence Calvin?" is as much about Calvin, and "how
    // was Calvin influenced by Augustine?" about Augustine.
    final put = word(before(name)) == 'by' ? before(name) - 1 : before(name);
    if (isKept && EntityRecogniser._influencing.contains(word(put))) {
      return false;
    }
    // "Why did Luther reject it while Aquinas defended it?", and "Luther's view
    // of grace plus Calvin's".
    if ((isKept || !isInner(previous)) && _actsAlone(name, after: from)) {
      return false;
    }
    // "Tell me what Luther says, include Calvin on grace."
    if (commas.any((at) =>
        at > from &&
        at < to &&
        (EntityRecogniser._requesting.contains(word(at)) ||
            const {'add', 'include'}.contains(word(at))) &&
        only(at + 1, to, EntityRecogniser._leadIns.contains))) {
      return false;
    }
    // "I grew up on Luther but I'd like to see what Calvin says", and "from
    // Augustine through Aquinas to Luther": nobody before is asked anything.
    final earlier = names.where((n) => n.start < name.start);
    // Not "was Luther right about Augustine?".
    final isTopic = EntityRecogniser._abouts.contains(word(before(name))) &&
            !const {'hear', 'learn', 'me', 'read', 'us'}
                .contains(word(before(name) - 1)) ||
        EntityRecogniser._abouts.contains(word(before(name) - 1));
    if (!isTopic &&
        !earlier.any((n) =>
            gives(n) || isAsked(n) || isInner(n) || isAccorded(n))) {
      return false;
    }
    // "Start with Augustine on pride and end with Aquinas": nothing before is a
    // question put to somebody, that this could go on with.
    final turn = words.lastIndexWhere(
        EntityRecogniser._joiners.contains, math.max(to - 1, 0));
    final begins = [turn + 1, ...commas.where((at) => at <= to)].reduce(math.max);
    if (isKept &&
        begins > from &&
        !earlier.any((n) => isAsked(n) || isInner(n) || speaks(n)) &&
        !only(
            begins,
            to,
            (w) =>
                EntityRecogniser._leading.contains(w) ||
                EntityRecogniser._leadIns.contains(w))) {
      return false;
    }
    // "How do I reconcile Luther on works with Aquinas on works?"
    if (isKept &&
        const {'to', 'with'}.contains(word(before(name))) &&
        EntityRecogniser._abouts.contains(word(previous.end)) &&
        EntityRecogniser._abouts.contains(word(name.end))) {
      return false;
    }
    // "Can Augustine be blamed for what Calvin taught?", and "where did Luther
    // learn it, was it Augustine?".
    if (isInner(name) && word(before(name) - 1) == 'for' ||
        word(before(name)) == 'it' &&
            EntityRecogniser._putting.contains(word(before(name) - 1))) {
      return false;
    }
    // "Is Calvin's doctrine of election in Augustine?"
    if (isKept && word(name.start - 1) == 'in' && has(previous)) return false;
    // "How does Luther compare Augustine with Pelagius?" compares for himself.
    if (compares > 0 &&
        name.start > compares &&
        EntityRecogniser._setting.contains(word(compares)) &&
        !EntityRecogniser._towards.contains(word(compares + 1)) &&
        names.any((n) => n.end == compares && isAsked(n))) {
      return true;
    }
    final clause = _clause(from, to);
    final link = word(before(name));
    if (clause != null) {
      if (EntityRecogniser._questioning.contains(link) ||
          EntityRecogniser._inner.contains(link)) {
        return _isInnerSubject(name, previous, isKept: isKept);
      }
      // "…and what does Calvin say?", "…and what about Calvin?", and "Who shaped
      // Luther more, Augustine or Aquinas?".
      if (EntityRecogniser._putting.contains(link) ||
          link == 'about' ||
          commas.contains(clause) &&
              only(
                  to,
                  words.length,
                  (w) =>
                      _joins(w) || names.any((n) => word(n.start) == w))) {
        return false;
      }
      if (has(name)) {
        return _isOwnedSubject(name, previous,
            isKept: isKept, isAfterComma: commas.contains(clause));
      }
      if (gives(name)) return false;
    }

    // One more who says or does something: "and three things Luther says about
    // it", "then the way Augustine does", "noting where Luther differs". Not
    // "and works that Augustine taught".
    if ((speaks(name) ||
            EntityRecogniser._putting.contains(word(name.end)) ||
            EntityRecogniser._comparing.contains(word(name.end))) &&
        !const {'that', 'which', 'whom'}.contains(word(to - 1)) &&
        (!only(from, to, (w) => !EntityRecogniser._joiners.contains(w)) ||
            commas.any((at) => at > from && at <= to)) &&
        !_isShared) {
      return false;
    }
    // "Something by Augustine and something by Aquinas".
    if (const {'by', 'for', 'from', 'in', 'like', 'through', 'to', 'with'}
            .contains(link) &&
        link == word(before(_kept.last)) &&
        !only(from, to, (w) => !EntityRecogniser._joiners.contains(w))) {
      return false;
    }
    // "Does Luther's catechism teach what Calvin's teaches?", and "Can Luther's
    // view stand beside Calvin's?"
    if (isOwner(name) &&
            EntityRecogniser._doing.contains(word(name.end)) &&
            !EntityRecogniser._views.contains(word(name.end)) &&
            !EntityRecogniser._abouts.contains(word(name.end)) ||
        const {'alongside', 'beside'}.contains(link)) {
      return false;
    }
    // ", then bring in Aquinas"
    if (commas.any((at) => at >= from && at < to && word(at) == 'then')) {
      return false;
    }
    // "Where does the Council of Trent part from Calvin?"
    if (isKept &&
        link == 'from' &&
        only(
            from,
            to,
            (w) =>
                w != 'of' && !EntityRecogniser._abouts.contains(w))) {
      return false;
    }
    if (isKept && _isOrigin(name, previous)) return false;
    // "Does what Calvin says fit with what Luther says?"
    if (isKept &&
        isInner(previous) &&
        isInner(name) &&
        speaks(name) &&
        const {'to', 'with'}.contains(word(before(name) - 1))) {
      return false;
    }
    return !_isOtherSide(name, previous, isKept: isKept);
  }

  /// Whether [name] is whom something of the one before it, [previous], is said
  /// to come from: "Can Calvin's teaching on election be traced to Augustine?"
  /// is as much about what Augustine taught. Not "What is Luther's view of the
  /// works taken from Augustine?", nor "Can Calvin's letters be traced to
  /// Luther's house?", which asks for nothing Luther taught.
  bool _isOrigin(_Name name, _Name previous) {
    final at = before(name);
    final coming = EntityRecogniser._coming[word(at)];
    if (coming == null || !has(previous)) return false;
    if (isOwner(name) && !_ownsWords(name)) return false;
    final put = before(previous);
    if (EntityRecogniser._abouts.contains(word(put)) ||
        EntityRecogniser._putting.contains(word(put)) &&
            const {'what', 'which'}.contains(word(put - 1))) {
      return false;
    }
    // Past "back", "directly" and "anything".
    for (var verb = at - 1; verb >= previous.end && verb > at - 4; verb--) {
      if (coming.contains(word(verb))) {
        return !const {'that', 'which'}.contains(word(verb - 1));
      }
    }
    return false;
  }

  /// "Augustine's", "Augustine's teaching", "Luther's Large Catechism", and not
  /// "Luther's house".
  bool _ownsWords(_Name name) =>
      word(name.end).isEmpty ||
      [name.end, name.end + 1].map(word).any((w) =>
          EntityRecogniser._views.contains(w) ||
          EntityRecogniser._kindsOfWork.contains(w));

  /// Whether [name] does something of their own, or is one more beside whoever
  /// came before [after], and so isn't what that one is asked about.
  bool _actsAlone(_Name name, {required int after}) {
    var at = name.start - 1;
    while (EntityRecogniser._titles.contains(word(at))) {
      at--;
    }
    // "But more importantly Calvin".
    while (at > after &&
        (word(at).endsWith('ly') ||
            const {'also', 'even', 'more', 'now', 'then'}.contains(word(at)))) {
      at--;
    }
    if (at < after) return false;
    final link = word(at), last = word(at - 1), next = word(name.end);
    if (link == 'plus' ||
        // "Calvin over Aquinas on free will", and "…, with Luther as a foil".
        link == 'over' && at == after && compares < 0 ||
        link == 'with' && commas.contains(at) ||
        link == 'as' && last == 'well' ||
        link == 'with' && const {'along', 'together'}.contains(last) ||
        link == 'by' && last == 'followed') {
      return true;
    }
    if (EntityRecogniser._turning.contains(link)) {
      // "Does Calvin say when Augustine wrote?" and "on when Augustine wrote".
      return !EntityRecogniser._abouts.contains(last) &&
          !EntityRecogniser._doing.contains(last);
    }
    if (isOwner(name)) return false;
    final isHelped = EntityRecogniser._putting.contains(next) ||
        EntityRecogniser._finite.contains(next) ||
        next.endsWith("n't");
    // "The way Calvin did" and "what does Luther teach that Aquinas doesn't?".
    if (const {'as', 'than', 'that', 'way', 'which'}.contains(link)) {
      return isHelped ||
          link == 'that' &&
              name.end < words.length &&
              !EntityRecogniser._doing.contains(last) &&
              only(after, at,
                  (w) => w != 'of' && !EntityRecogniser._abouts.contains(w));
    }
    // "Why does Luther keep two and the Catholic Church seven?", and "Aquinas
    // needs reason, Luther distrusts it".
    return (EntityRecogniser._joiners.contains(link) ||
            commas.contains(at + 1)) &&
        name.end < words.length &&
        !commas.contains(name.end) &&
        !EntityRecogniser._joiners.contains(next) &&
        !EntityRecogniser._leading.contains(next) &&
        !EntityRecogniser._towards.contains(next) &&
        !EntityRecogniser._abouts.contains(next);
  }

  /// Where one more clause starts that leads up to the name at [to], after
  /// [from]: "and" in "and how Calvin sees it". Null where none does.
  int? _clause(int from, int to) {
    const joining = {'but', 'then', 'whereas', 'while'};
    for (var at = to; at >= from; at--) {
      if (!commas.contains(at) &&
          !(at < to &&
              (EntityRecogniser._joiners.contains(word(at)) ||
                  joining.contains(word(at))))) {
        continue;
      }
      return only(
              at,
              to,
              (w) =>
                  _joins(w) ||
                  joining.contains(w) ||
                  EntityRecogniser._questioning.contains(w) ||
                  EntityRecogniser._inner.contains(w) ||
                  EntityRecogniser._putting.contains(w) ||
                  const {'about', 'also'}.contains(w))
          ? at
          : null;
    }
    return null;
  }

  /// Of a [name] in a clause such as "and how Calvin views it", whether that is
  /// part of what somebody else is asked about.
  bool _isInnerSubject(_Name name, _Name previous, {required bool isKept}) {
    final divides = _dividesAfter(name.end);
    // "What Luther says about Augustine and how Augustine reads Paul".
    if (_isAgain(name) && (divides || compares < 0)) return true;
    // "On how Augustine read Paul and why Aquinas read him differently."
    if (!isKept) {
      return isInner(previous) &&
          (compares < 0 || _kept.length > 1 || divides);
    }
    final isPutSo = isInner(_kept.first);
    if (!isPutSo) {
      // "What does Luther say about grace and what Augustine taught?"
      if (compares < 0) return names.any(isAsked);
      if (_isShared && !divides) return true;
    }
    // "…and why Augustine influenced him, with what Calvin says": the clause
    // looks back at the side it is in.
    return divides &&
        words
            .skip(name.end)
            .takeWhile((w) => w != 'with' && w != 'to')
            .any((w) =>
                const {'her', 'him', 'his'}.contains(w) ||
                w == 'it' && !isPutSo);
  }

  /// Of "and Calvin's view of works", whether it is one more thing somebody
  /// else is asked about.
  bool _isOwnedSubject(_Name name, _Name previous,
      {required bool isKept, required bool isAfterComma}) {
    // "Luther's view of grace and Calvin's view of works", but "Luther on grace
    // and Augustine's view of it".
    if (has(previous)) {
      return isKept
          ? _isShared || _isAgain(name)
          : compares < 0 || _kept.length > 1 || name.end < words.length;
    }
    if (isAfterComma) return false;
    return compares < 0 ||
        _isAgain(name) ||
        _isShared ||
        _dividesAfter(name.end) ||
        // "What Luther taught about grace and Augustine's view of it and what
        // Calvin taught".
        isInner(_kept.first) && _joinsAfter(name.start, isInnerOnly: true);
  }

  /// Whether [name] was what somebody is asked about already.
  bool _isAgain(_Name name) =>
      name.author != null && _left.any((n) => n.author == name.author);

  /// Whether [name] is set against somebody: "differ from Calvin", "with what
  /// Calvin says".
  bool _isOtherSide(_Name name, _Name previous, {required bool isKept}) {
    var link = before(name);
    if (EntityRecogniser._questioning.contains(word(link))) link--;
    // "Did Luther write about Augustine compared with Calvin?"
    if (!isKept &&
        (_kept.length > 1 || names.any(isAsked)) &&
        !gives(name) &&
        const {'compared', 'than', 'versus', 'vs'}
            .contains(word(previous.end)) &&
        link <= previous.end + 1) {
      return false;
    }
    if (const {'than', 'unlike', 'versus', 'vs'}.contains(word(link)) ||
        word(link) == 'as' &&
            words.sublist(previous.end, name.start).contains('same')) {
      return true;
    }
    if (compares < 0 ||
        compares >= name.start ||
        !EntityRecogniser._towards.contains(word(link)) &&
            !EntityRecogniser._joiners.contains(word(link))) {
      return false;
    }
    if (!isKept) {
      // "Whether Calvin agreed with Aquinas".
      if (compares == previous.end &&
          isInner(previous) &&
          !EntityRecogniser._setting.contains(word(compares))) {
        return false;
      }
      // "Augustine's reply to what Pelagius taught".
      if (isOwner(previous) &&
          link == previous.end + 1 &&
          (_kept.length > 1 ||
              _dividesAfter(name.end) ||
              _joinsAfter(name.end, isInnerOnly: false))) {
        return false;
      }
    }
    if (gives(name)) return true;
    // "Closer to Luther or to Aquinas".
    if (isKept && EntityRecogniser._comparing.contains(word(link - 1))) {
      return true;
    }
    return !_dividesAfter(name.end) &&
        (_kept.length < 2 || isKept && !isOwner(previous));
  }
}

/// Recognises authors, works and traditions named in a question.
///
/// Retrieval scores passages on text similarity alone, so a question like
/// "what did Aquinas say about Mary?" treats "Aquinas" as one more word to
/// match rather than as a constraint. The result is passages about Mary from
/// whoever wrote most about her — and, in one observed case, a hit on "the
/// most blessed Thomas", meaning the apostle.
///
/// Matching is on metadata rather than body text, which also disambiguates the
/// opposite failure: "Catholic" in a question means the modern communion,
/// while "Catholic" in Augustine means the universal church against the
/// Donatists. Matching the tradition row cannot confuse the two.
class EntityRecogniser {
  /// Words too common to identify anything on their own.
  static const _stopwords = {
    'the', 'of', 'and', 'on', 'in', 'to', 'a', 'an', 'for', 'from', 'by',
    'with', 'against', 'concerning', 'book', 'books', 'part', 'volume', 'vol',
    'saint', 'st', 'selections', 'fragments', 'epistle', 'epistles', 'letter',
    'letters', 'homily', 'homilies', 'treatise', 'works', 'church', 'holy',
    'christian', 'god', 'first', 'second', 'third', 'new', 'old',
    // The persons of the Trinity, and the names for Christ. These are rare in
    // *titles* and ubiquitous in *questions*, which is the combination the
    // rarity rule below cannot survive: "Is the Son equal to the Father?"
    // supplied two tokens rare enough to look distinctive and scoped the whole
    // question to Owen's *Of Communion with God the Father, Son and Holy
    // Ghost*. That is the "saved"/"virgin"/"topics" failure again — a word can
    // be rare among titles and still identify nothing — arriving through two
    // rare words at once rather than one.
    'father', 'son', 'spirit', 'ghost', 'lord', 'jesus', 'christ',
  };

  /// Words of an author's name that name no person.
  ///
  /// The catalogue's authors include churches and councils, so
  /// "Westminster" and "general" each match exactly one. They can bring that
  /// author in, but don't settle whose answer the question wants: they don't
  /// keep it to that author, and beside a person who *is* named they are the
  /// subject.
  static const _notAPerson = {
    // Churches and councils.
    'anonymous', 'assembly', 'baptists', 'colored', 'councils', 'episcopal',
    'evangelical', 'general', 'liturgies', 'miscellaneous', 'national',
    'other', 'plenary', 'states', 'union', 'westminster',
    // Places.
    'antioch', 'baltimore', 'caesarea', 'cambridge', 'carthage', 'damascus',
    'ireland', 'missouri', 'moscow', 'ohio', 'wales',
  };

  /// Of those, the ones that need another word of the name beside them to name
  /// anyone at all: "other churches" are not the Missouri Synod's "Other
  /// States".
  static const _vague = {
    'anonymous', 'assembly', 'colored', 'evangelical', 'general',
    'miscellaneous', 'national', 'other', 'states', 'union',
  };

  /// As [_vague], but these name a person with another word of the name beside
  /// them: "law" is a subject and "William Law" is a writer.
  static const _notAPersonAlone = {
    // Ordinary words, and the pieces of foreign names.
    'badger', 'ball', 'barber', 'brown', 'gore', 'hook', 'jewel', 'law',
    'ller', 'mar', 'martyr', 'philosopher', 'rainy', 'rins', 'stone', 'strong',
    'stump', 'van', 'vila', 'von', 'young',
    // Names from Scripture, and places in it.
    'amos', 'archelaus', 'augustus', 'barnabas', 'felix', 'hannah', 'jacob',
    'jesse', 'jonathan', 'julius', 'marcus', 'matthew', 'moses', 'noah',
    'peter', 'samuel', 'stephen', 'syrian',
  };

  /// How much of a work's title a question must use before it counts as
  /// naming that work.
  ///
  /// A single rare token is deliberately *not* enough. Tokens like "virgin",
  /// "topics" and "saved" appear in only one or two titles while being
  /// ordinary vocabulary, so treating rarity as identity scoped "how is a
  /// person saved?" to *Who is the Rich Man That Shall Be Saved?* and a
  /// question about the Virgin Mary to *Apocalypse of the Virgin*. Requiring
  /// two matching tokens costs the ability to resolve a bare surname and buys
  /// freedom from that whole class of false positive.
  static const _minTokensNamingWork = 2;
  static const _minTitleFraction = 0.6;

  /// Words of titles that a request uses for what it wants, whoever wrote it.
  /// However rare among titles, one identifies none: "Can you give excerpts
  /// from Clement of Rome?" had "excerpts" and "Clement" of the *Excerpts
  /// (Eclogues)* of Clement of Alexandria. It still counts towards the title.
  static const _askedFor = {'excerpts'};

  /// A token appearing in at most this many works is distinctive enough that
  /// matching it, *alongside at least one other token*, names the work even if
  /// the title is long.
  ///
  /// Without this, renaming "Council of Trent" to "The Canons and Decrees of
  /// the Council of Trent" silently broke scoping: the question supplies
  /// "council" and "trent", which is two of four title tokens and falls under
  /// the fraction. Requiring two tokens still holds, so this does not reopen
  /// the single-rare-token false positives ("saved", "virgin", "topics").
  static const _distinctiveWorkThreshold = 2;

  /// Words that questions are put in, whatever they are about. They say
  /// nothing of a title that has them too: "who" and "rich" of "Who was the
  /// rich young ruler?" are not *Who is the Rich Man That Shall Be Saved?*
  /// Not "will", which is a subject as well.
  static const _ofQuestions = {
    'are', 'can', 'could', 'did', 'does', 'had', 'has', 'have', 'how', 'must',
    'not', 'shall', 'should', 'that', 'this', 'was', 'were', 'what', 'when',
    'where', 'which', 'who', 'whom', 'whose', 'why', 'would',
  };

  /// A question naming more works than this is naming a topic, not a work.
  static const _maxNamedWorks = 6;

  final Map<String, Set<int>> _sourceTokens;
  final Map<int, String> _sourceNames;
  final Map<int, int> _sourceTokenCounts;

  /// Works whose title is itself a question, with the words of their authors.
  /// Such a title shares its words with any question on its subject ("the rich
  /// man and Lazarus"), so a rare one and another don't name it: most of the
  /// title does, or a word of its author's name beside them.
  final Map<int, Set<String>> _askedInTitle;
  final Map<String, int> _traditionTokens;
  final Map<int, String> _traditionNames;

  /// Traditions whose names tokenise to more than one word, by ascending id,
  /// so a question that spells one out in full is matched to it rather than
  /// word by word.
  final Map<int, Set<String>> _traditionPhrases;

  /// Distinctive token -> author name. Authors are a separate axis from works
  /// because they scope differently: Augustine names 45 works, which is a
  /// meaningful constraint even though no single work is meant.
  final Map<String, String> _authorTokens;
  final Map<String, Set<int>> _authorSources;

  final List<_Bible> _bibles;

  EntityRecogniser._(
    this._sourceTokens,
    this._sourceNames,
    this._sourceTokenCounts,
    this._askedInTitle,
    this._traditionTokens,
    this._traditionNames,
    this._traditionPhrases,
    this._authorTokens,
    this._authorSources,
    this._bibles,
  );

  /// Words that say one voice agrees with another or differs from it.
  static const _comparing = {
    'agree', 'agreed', 'agreement', 'agrees', 'closer', 'closest', 'differ',
    'differed', 'different', 'differently', 'differs', 'disagree', 'disagreed',
    'disagrees', 'nearer', 'nearest', 'similar', ..._setting,
  };

  /// Of the first, the ones that set two things side by side, whoever does it:
  /// "compare Luther with Calvin", and "how does Luther compare baptism with
  /// circumcision?".
  static const _setting = {
    'compare', 'compared', 'compares', 'comparing', 'comparison', 'contrast',
    'contrasted', 'contrasting', 'difference', 'differences',
  };

  /// What joins those to what is compared.
  static const _towards = {'with', 'to', 'from', 'than', 'versus', 'vs', 'unlike'};

  static const _joiners = {'and', 'or', 'nor'};

  /// What a question puts before whoever it asks: "what did Luther…".
  static const _asking = {
    'can', 'could', 'did', 'do', 'does', 'had', 'has', 'have', 'might',
    'should', 'would',
  };

  /// Where a voice ends and what it says is about begins.
  static const _abouts = {
    'about', 'concerning', 'on', 'over', 'regard', 'regarding',
  };

  /// What voices do, and so what stands between them and their subject.
  static const _doing = {
    ..._abouts,
    'believe', 'believed', 'believes', 'condemn', 'condemned', 'condemns',
    'define', 'defined', 'defines', 'describe', 'described', 'describes',
    'doctrine', 'explain', 'explained', 'explains', 'held', 'hold', 'holds',
    'interpret', 'interpreted', 'interprets', 'mean', 'means', 'meant', 'said',
    'say', 'saying', 'says', 'taught', 'teach', 'teaches', 'teaching',
    'teachings', 'think', 'thinks', 'thought', 'understand', 'understanding',
    'understands', 'understood', 'view', 'views', 'write', 'writes', 'wrote',
  };

  /// Of those, what a voice has rather than does: "Catholic teaching".
  static const _sayings = {
    'doctrine', 'teaching', 'teachings', 'understanding', 'view', 'views',
  };

  /// Where a clause of a question starts afresh.
  static const _clauses = {
    ..._asking, ..._comparing,
    'are', 'between', 'but', 'how', 'is', 'was', 'were', 'what', 'when',
    'where', 'which', 'while', 'who', 'why',
  };

  /// What a question puts first: "what does", "how is".
  static const _questioning = {
    'how', 'what', 'when', 'where', 'which', 'who', 'why',
  };
  static const _putting = {..._asking, 'are', 'is', 'was', 'were'};

  /// Those that put one question inside another: "compare why Luther…".
  static const _inner = {'how', 'what', 'when', 'where', 'whether', 'why'};

  /// What a part of a question may put before the name it goes on with: "And
  /// Calvin?", "Then the same for Calvin."
  static const _continuing = {
    ..._leadIns, ..._joiners,
    'again', 'also', 'but', 'for', 'from', 'now', 'same', 'something', 'then',
    'with',
  };

  /// What asks for something to be shown or told, where a sentence starts with
  /// it: "Summarise Luther's view of grace."
  static const _requesting = {
    'analyse', 'analyze', 'assess', 'break', 'cite', 'clarify', 'condense',
    'define', 'describe', 'detail', 'discuss', 'elaborate', 'evaluate',
    'examine', 'expand', 'explain', 'explore', 'expound', 'find', 'gather',
    'get', 'give', 'identify', 'illustrate', 'interpret', 'lay', "let's",
    'list', 'name', 'offer', 'outline', 'paraphrase', 'point', 'present',
    'provide', 'put', 'quote', 'recap', 'remind', 'rephrase',
    'restate', 'review', 'share', 'show', 'simplify', 'sketch', 'state', 'sum',
    'summarise', 'summarize', 'teach', 'tell', 'trace', 'translate', 'unpack',
    'walk',
  };

  /// What a request may put before that, or have in its place: "Now explain…",
  /// "A quick summary of…".
  static const _leadingUp = {
    ..._joiners,
    'a', 'again', 'also', 'an', 'brief', 'briefly', 'finally', 'first', 'next',
    'now', 'quick', 'quickly', 'short', 'simply', 'the', 'then',
  };
  static const _requested = {'explanation', 'overview', 'recap', 'summary'};

  /// What leaves out whoever is named after it: "not Luther", "without Luther's
  /// view", "instead of Luther".
  static const _excluding = {
    'except', 'excluding', 'ignoring', 'not', 'omitting', 'skipping', 'without',
  };

  /// What a sentence that says what not to bring starts with.
  static const _declining = {
    ..._excluding, ..._omitting,
    'never', 'no', 'nothing', 'stop',
  };
  static const _omitting = {
    'avoid', 'cut', 'disregard', 'drop', 'exclude', 'forget', 'ignore', 'omit',
    'remove', 'skip',
  };

  /// Words that only a statement has after what it is about: "Luther's position
  /// on the Supper is well known".
  static const _finite = {
    'are', "aren't", 'came', 'can', "can't", 'could', 'did', "didn't", 'does',
    "doesn't", 'had', 'has', 'have', 'is', "isn't", 'led', 'made', 'makes',
    'may', 'should', 'was', "wasn't", 'were', "weren't", 'will', "won't",
    'would',
  };

  /// Words that end as a verb does in the past and aren't one.
  static const _notPast = {
    'blessed', 'creed', 'creeds', 'deed', 'hundred', 'indeed', 'need', 'sacred',
    'seed', 'speed',
  };

  /// What one person does to another that is as much about the other.
  static const _influencing = {
    'affect', 'affected', 'change', 'changed', 'convert', 'converted',
    'debate', 'debated', 'influence', 'influenced',
    'influences', 'inspire', 'inspired', 'meet', 'met', 'shape', 'shaped',
    'shapes',
  };

  /// What something does that has its beginning in somebody, by the word that
  /// leads on to them.
  static const _coming = {
    'from': {
      'borrow', 'borrowed', 'borrows', 'came', 'come', 'comes', 'derive',
      'derived', 'derives', 'descend', 'descended', 'descends', 'draw',
      'drawn', 'draws', 'inherited', 'learned', 'learnt', 'originate',
      'originated', 'originates', 'stem', 'stemmed', 'stems', 'taken',
    },
    'in': {
      'begin', 'begins', 'grounded', 'originate', 'originated', 'originates',
      'rooted',
    },
    'on': {
      'based', 'build', 'builds', 'built', 'depend', 'depended', 'dependent',
      'depends', 'draw', 'draws', 'drew', 'relied', 'relies', 'rely',
    },
    'to': {
      'due', 'go', 'goes', 'indebted', 'owe', 'owed', 'owes', 'trace',
      'traceable', 'traced', 'traces',
    },
  };

  /// Words that ask politely, and those of "I would like to know".
  static const _politely = {
    'hello', 'help', 'hey', 'hi', 'just', 'kindly', 'ok', 'okay', 'please',
    'so', 'well',
  };
  static const _wishes = {
    'curious', 'hoping', 'interested', 'looking', 'need', 'trying', 'want',
    'wish', 'wondering',
  };
  static const _wishing = {
    ..._wishes,
    'about', 'also', 'am', 'appreciate', 'for', 'get', 'hear', 'if', 'in',
    'just', 'know', 'learn', 'like', 'love', 'me', 'more', 'only', 'see', 'to',
    'understand', 'whether', 'would', 'you',
  };

  /// What somebody has whose words are wanted.
  static const _views = {
    ..._sayings,
    'account', 'answer', 'approach', 'argument', 'arguments', 'attitude',
    'belief', 'beliefs', 'case', 'commentary', 'conception', 'concept',
    'criticism', 'critique', 'defence', 'defense', 'definition', 'exposition',
    'explanation', 'idea', 'ideas', 'interpretation', 'notion', 'objection',
    'objections', 'opinion', 'opinions', 'perspective', 'position',
    'positions', 'reaction', 'reading', 'reasoning', 'response', 'sermon',
    'sermons', 'stance', 'take', 'theology', 'thinking', 'thought', 'thoughts',
    'treatment', 'use', 'words', 'work', 'works', 'writing',
    'writings',
  };

  static const _living = {'die', 'grow', 'live', 'marry', 'study', 'travel'};

  /// What somebody has that says nothing of what they taught.
  static const _life = {
    'birth', 'birthplace', 'brother', 'children', 'death', 'enemies', 'family',
    'father', 'friend', 'friends', 'home', 'life', 'mother', 'parents',
    'parish', 'sister', 'son', 'sons', 'student', 'students', 'teacher',
    'tomb', 'wife',
  };

  /// Words a full stop shortens and doesn't end.
  static const _shortened = {
    'abp', 'bp', 'cf', 'ch', 'chas', 'cor', 'dr', 'eph', 'etc', 'fr',
    'gal', 'gen', 'geo', 'heb', 'jas', 'jno', 'jr', 'matt', 'mr', 'mrs', 'mt',
    'pp', 'prof', 'ps', 'q', 'rev', 'rom', 'sr', 'st', 'sts', 'thos',
    'tim', 'vol', 'vs', 'wm',
  };

  /// What leads on to the word after it: "Augustine's view of what…".
  static const _leading = {
    ..._abouts, ..._clauses, ..._towards,
    'against', 'at', 'by', 'for', 'in', 'into', 'of', 'upon',
  };

  /// Where a name in a question must have ended.
  static const _breaks = {..._clauses, ..._doing, ..._joiners, ..._towards};

  /// Words before a name that aren't part of it: "with that of St Augustine".
  static const _leadIns = {
    ..._titles,
    'between', 'both', 'either', 'in', 'of', 'that', 'those', 'what',
  };

  static const _titles = {'bishop', 'father', 'pope', 'saint', 'st', 'the'};

  /// Words of a name that don't start or end one.
  static const _joining = {'of', 'the'};

  /// What a tradition's name goes with where the tradition is what is meant,
  /// not something it does: "the Catholic church", but not "the Catholic mass".
  static const _ofTradition = {
    'christians', 'church', 'churches', 'confessions', 'position',
    'theologians', 'theology', 'tradition', 'writers',
  };

  /// Words that say a title is meant as a work: "the Westminster Confession".
  static const _kindsOfWork = {
    'articles', 'bible', 'book', 'canons', 'catechism', 'confession',
    'confessions', 'council', 'councils', 'creed', 'decrees', 'directory',
    'synod', 'westminster',
  };

  /// Where [question] names an author, in the order it does.
  ///
  /// A naming runs over every word of the name beside the one that gives it
  /// away, "of" and initials included: all of "Ignatius of Antioch", and
  /// "Hannah Whitall Smith's". Who it names depends on that. "Hannah" by
  /// itself is a woman in Samuel, and "young" is how old the rich ruler was.
  List<_Naming> _namings(List<String> question) {
    final found = <_Naming>[];
    for (var i = 0; i < question.length; i++) {
      final author = _authorNamed(question[i]);
      if (author == null) continue;
      final name = _words(author).toSet();
      bool isPart(int at) =>
          at >= 0 && at < question.length && name.contains(_plain(question[at]));

      var start = i, end = i + 1;
      final after = found.isEmpty ? 0 : found.last.end;
      while (start > after && isPart(start - 1) && _isPlain(question[start - 1])) {
        start--;
      }
      while (isPart(end) && _isPlain(question[end - 1])) {
        end++;
      }
      while (_joining.contains(question[start])) {
        start++;
      }
      while (_joining.contains(question[end - 1])) {
        end--;
      }

      final parts = {
        for (final word in question.sublist(start, end)) _plain(word),
      };
      final own = _tokenise(author);
      // "A. H. Strong" is as good as his name in full.
      final initials = [
        for (var at = start - 1;
            at >= 0 &&
                question[at].length == 1 &&
                name.any((word) => word.startsWith(question[at]));
            at--)
          question[at],
      ];
      final spelled = own.where(parts.contains).toSet().length > 1 ||
          initials.length > 1;
      final telling = [
        for (final part in parts)
          if (_authorTokens[part] == author) part,
      ];
      final isPerson = telling.any((word) =>
          !_notAPerson.contains(word) &&
          !_traditionTokens.containsKey(word) &&
          (spelled || !_notAPersonAlone.contains(word)));
      // "What does Strong say…" is asked of Augustus Strong, though "strong"
      // is a word. A forename doesn't do that, and nor do "the law" and "what
      // does law mean".
      final isSurname = own.isNotEmpty &&
          own.last == parts.last &&
          start > 0 &&
          _asking.contains(question[start - 1]) &&
          end < question.length &&
          _doing.contains(question[end]) &&
          !_abouts.contains(question[end]) &&
          question[end] != 'mean';
      found.add(_Naming(
        author,
        start,
        end,
        isPerson: isPerson,
        isAnyone: isPerson ||
            spelled ||
            isSurname ||
            telling.any((word) =>
                !_notAPersonAlone.contains(word) && !_vague.contains(word)),
      ));
      i = end - 1;
    }
    return found;
  }

  /// Where the word before [at] is, past a title: "does" in "what does St
  /// Augustine…".
  static int _indexBefore(List<String> question, int at) {
    var i = at - 1;
    while (i >= 0 && _titles.contains(question[i])) {
      i--;
    }
    return i;
  }

  /// How many words of [question] only ask it politely: "Could you please",
  /// "I'd like to know".
  static int _politeness(List<String> question) {
    var at = 0;
    String word(int i) => i < question.length ? question[i] : '';
    while (at < question.length) {
      if (_politely.contains(word(at))) {
        at++;
      } else if (const {'can', 'could', 'will', 'would'}.contains(word(at)) &&
          const {'someone', 'we', 'you'}.contains(word(at + 1))) {
        at += 2;
        if (word(at) == 'mind') at++;
      } else if (const {'i', "i'd", "i'm"}.contains(word(at))) {
        var i = at + 1;
        while (_wishing.contains(word(i))) {
          i++;
        }
        final wish = question.sublist(at, i);
        final isWish = wish.any(_wishes.contains) ||
            wish.any(const {'appreciate', 'like', 'love'}.contains) &&
                (word(at) == "i'd" || wish.contains('would'));
        if (!isWish) break;
        at = i;
      } else {
        break;
      }
    }
    // Nothing but politeness is no politeness at all.
    return at < question.length ? at : 0;
  }

  /// The words of everyone a question names, but for those it gives a reason
  /// to leave out, and null when it names no person and every name in it
  /// counts.
  ///
  /// Leaving out somebody the reader asked for is the worse mistake: the answer
  /// is then missing half of what they wanted, and nothing on the screen looks
  /// wrong. Taking in somebody they only mentioned costs a passage or two. So
  /// whoever is named stays, and is left out only for one of these reasons:
  ///
  ///  * a sentence says to leave them out ("Please don't include Luther's
  ///    view"), only tells something ("My pastor quoted Luther") or asks about
  ///    the person ("Who was Luther?"), while another sentence asks somebody;
  ///  * inside a sentence, they are what somebody else is asked about
  ///    ([_Sentence.isSubject]): Augustine in "what does Luther say about
  ///    Augustine?".
  ///
  /// Where a sentence can be read both ways, it is read as naming one more.
  Set<String>? _voices(List<_Sentence> sentences) {
    if (!sentences.any((s) => s.names.any((n) => n.author != null))) {
      return null;
    }
    final words = <String>{};
    // Those that ask about somebody, and not for what they said.
    final abouts = <_Sentence>[];
    for (final sentence in sentences) {
      if (sentences.length > 1) {
        if (sentence.leavesOut || sentence.tells) continue;
        if (sentence.asksAbout) {
          abouts.add(sentence);
          continue;
        }
        // "Who was Luther? And Calvin?" goes on about the one before it.
        if (words.isEmpty &&
            abouts.isNotEmpty &&
            _followsOn(sentence.words)) {
          words.addAll(abouts.last.kept);
        }
      }
      words.addAll(sentence.kept);
    }
    if (words.isNotEmpty) return words;
    // "Calvin was a lawyer. What did Luther study?" is about Luther.
    if (abouts.isNotEmpty) return {for (final one in abouts) ...one.kept};
    return {
      for (final sentence in sentences)
        for (final name in sentence.names) ...sentence.wordsOf(name),
    };
  }

  /// The words of a question, by their places in it, that name whom it says to
  /// leave out: "the Geneva Bible, not the King James".
  static Set<int> _refused(List<_Sentence> sentences) {
    final refused = <int>{};
    var from = 0;
    for (final sentence in sentences) {
      final isLeft = sentences.length > 1 && sentence.leavesOut;
      for (final name in sentence.names) {
        if (!isLeft && !sentence.isExcluded(name)) continue;
        for (var at = name.start; at < name.end; at++) {
          refused.add(from + at);
        }
      }
      from += sentence.words.length;
    }
    return refused;
  }

  /// The sentences of [query], with whom each of them names.
  List<_Sentence> _sentences(
      String query, List<ScriptureReference> references) {
    final sentences = <_Sentence>[];
    var from = 0;
    void add(int to, {bool isQuestion = false}) {
      final text = query.substring(from, to);
      final asked = _Asked(text, isQuestion: isQuestion);
      if (asked.words.isEmpty) return;
      sentences.add(_Sentence(asked, _namedIn(_Typed(text, references))));
    }

    for (var at = 0; at < query.length; at++) {
      final mark = query[at];
      final ends = '?!;\n'.contains(mark) ||
          mark == '.' &&
              (at + 1 == query.length || query[at + 1].trim().isEmpty) &&
              !_isShortened(query.substring(from, at));
      if (!ends) continue;
      add(at, isQuestion: mark == '?');
      from = at + 1;
    }
    add(query.length);
    return sentences;
  }

  /// Those of [question] that aren't part of the name of one of [bibles]:
  /// "Darby's Bible" asks for his Bible, and not for the rest of his works, and
  /// "the John Nelson Darby translation" for no other John. Nor is "John 3:16"
  /// any John's, where the library has only one.
  List<_Naming> _namingsBeside(List<_Span> bibles, List<String> question) => [
        for (final naming in _namings(question))
          if (!(naming.end - naming.start == 1 &&
                  naming.end < question.length &&
                  _isNumber(question[naming.end]) &&
                  _books.contains(question[naming.start])) &&
              !bibles.any((span) =>
              span.start <= naming.start &&
              naming.end <= span.end &&
              span.end - span.start > naming.end - naming.start))
            naming,
      ];

  /// The people, churches, works and Bibles [question] names, in its order.
  List<_Name> _namedIn(_Typed typed) {
    final question = typed.words;
    final bibles = [
      for (final (_, spans) in _Bible.allNamedIn(_bibles, typed)) ...spans,
    ];
    final namings = _namingsBeside(bibles, question);
    final people = [for (final n in namings) if (n.isPerson) n];
    final found = <_Name>[];
    for (var at = 0; at < question.length;) {
      final person = people.where((n) => n.start == at).firstOrNull;
      // Nothing else is named across a person: "the Council of Trent and
      // Luther".
      final next = people
          .where((n) => n.start > at)
          .map((n) => n.start)
          .fold(question.length, math.min);
      final end = person?.end ??
          (_titles.contains(question[at])
              ? null
              : _sourceAt(question.sublist(0, next), at, namings, bibles));
      if (end != null) found.add(_Name(at, end, person?.author));
      at = end ?? at + 1;
    }
    return found;
  }

  /// Where the tradition, work or Bible named at [at] ends, and null when the
  /// words there name none of them. A work has to be named as one, by a word
  /// such as "confession" or "council", since the title of a treatise is its
  /// topic.
  int? _sourceAt(List<String> question, int at, List<_Naming> namings,
      List<_Span> bibles) {
    String word(int at) => at < question.length ? question[at] : '';
    final bible = [
      for (final named in bibles)
        if (named.start == at) named.end,
    ];
    if (bible.isNotEmpty) return bible.reduce(math.max);
    var end = at;
    // "Catholic", of "the Catholic Church", also where another church has
    // "Church" in its name.
    bool isOfOne(int at) => _ofTradition.contains(_plain(word(at)));
    while (_traditionTokens.containsKey(_plain(word(end))) &&
        (end == at || !isOfOne(end))) {
      end++;
    }
    if (end > at) {
      if (isOfOne(end)) return end + 1;
      if (end == question.length ||
          word(end - 1).endsWith('s') ||
          word(end) == 'one' ||
          _views.contains(word(end)) ||
          _breaks.contains(word(end))) {
        return end;
      }
    }
    bool isNamed(int end) =>
        _worksNamedBy(_asTitled(question.sublist(at, end).join(' ')))
            .isNotEmpty;
    // Past "and" too, for "the Canons and Decrees of the Council of Trent".
    for (var part = at;; part = end + 1) {
      end = part;
      while (end < question.length && !_breaks.contains(word(end))) {
        end++;
      }
      if (!question.sublist(part, end).any(_kindsOfWork.contains)) return null;
      if (isNamed(end) ||
          namings.any((n) =>
              !n.isPerson && n.isAnyone && n.start >= at && n.end <= end)) {
        // Only as far as its name goes.
        while (end - 1 > at && isNamed(end - 1)) {
          end--;
        }
        return end;
      }
      if (!_joiners.contains(word(end))) return null;
    }
  }

  /// What says no to what comes after it, beside "don't" and the like.
  static const _refusing = {
    'avoid', 'cannot', 'dont', 'enough', 'never', 'not', 'sick', 'stop', 'tired',
    'without',
  };

  /// After one of those, what says that somebody shouldn't stand alone: "don't
  /// just quote Luther", "don't limit it to Luther".
  static const _alone = {
    'always', 'enough', 'entirely', 'exclusively', 'just', 'mainly', 'merely',
    'mostly', 'only', 'purely', 'simply', 'solely',
  };
  static const _limiting = {
    'confine', 'confining', 'limit', 'limited', 'limiting', 'restrict',
    'restricting', 'stick', 'sticking',
  };

  /// After one of those, what says that somebody shouldn't be left out, beside
  /// [_omitting].
  static const _overlooking = {
    'avoiding', 'dropping', 'excluding', 'forgetting', 'ignoring', 'leave',
    'leaving', 'miss', 'missing', 'neglect', 'neglecting', 'omitting',
    'overlook', 'overlooking', 'skipping',
  };

  /// What turns from what one person does to what another does: "but Aquinas
  /// defended it".
  static const _turning = {
    'although', 'because', 'but', 'if', 'once', 'since', 'so', 'though', 'unless',
    'until', 'when', 'whereas', 'while', 'whilst', 'yet',
  };

  /// What a sentence that says whom to leave out has before the name.
  static final _leaving = {
    ..._declining,
    'dispense', 'dont', "don't", 'enough', 'later', 'minus', 'sick', 'spare',
    'tired',
  };

  /// Who or what a sentence is told by: "I", "my pastor".
  static const _tellers = {
    'he', 'i', "i'll", "i'm", "i've", 'it', "it's", 'my', 'our', 'she',
    'someone', 'that', "that's", 'there', 'they', 'this', 'we', "we're",
    "we've", 'you',
  };
  static const _many = {
    'everybody', 'everyone', 'few', 'many', 'most', 'nobody', 'people',
    'scholars',
  };

  /// Words that only a sentence that tells something has after a name, beside
  /// verbs in "ed".
  static const _told = {
    'always', 'became', 'began', 'brought', 'gave', 'grew', 'kept', 'knew',
    'met', 'said', 'saw', 'says', 'split', 'spoke', 'still', 'taught', 'told',
    'took', 'went', 'wrote',
  };

  /// What a sentence may have before a name and still be no more than the name
  /// and what goes with it: "And now Luther's view of grace."
  static final _bare = {
    ..._abouts, ..._continuing, ..._leadingUp, ..._requested, ..._views,
    'according', 'any', 'anything', 'do', 'just', 'more', 'please', 'question',
    'same', 'some', 'to',
  };

  /// What starts words that only lead up to a question: "Since Luther's view is
  /// clear, …", "On Augustine, …".
  static const _leads = {
    ..._abouts,
    'after', 'although', 'as', 'because', 'before', 'despite', 'given', 'if',
    'now', 'once', 'since', 'though', 'when', 'while', 'with',
  };

  /// Whether a part of a question only makes sense after the one before it:
  /// "And Calvin?", "What about Calvin?", "Is Calvin different?".
  bool _followsOn(List<String> part) {
    final people = _namings(part).where((n) => n.isPerson).toList();
    if (people.length != 1) return false;
    final (start, end) = (people.single.start, people.single.end);
    String word(int at) => at >= 0 && at < part.length ? part[at] : '';
    // "Is Calvin different?" and "Does Calvin agree?", but not "What does Calvin
    // say of the difference between them?"
    if (_comparing.contains(word(end))) return true;
    final before = part.sublist(0, start);
    return (_joiners.contains(part.first) ||
            before.contains('about') ||
            const {'but', 'now', 'same', 'then'}.contains(part.first)) &&
        before.every((w) =>
            w == 'about' ||
            const {'how', 'what'}.contains(w) ||
            _continuing.contains(w)) &&
        (end == part.length || _views.contains(part[end]));
  }

  /// Whether the full stop after [text] only shortens a word: "St. Augustine".
  static bool _isShortened(String text) {
    final word = _words(text.length > 12 ? text.substring(text.length - 12) : text)
        .lastOrNull;
    return word == null ||
        _shortened.contains(word) ||
        word.length == 1 && !'0123456789'.contains(word);
  }

  /// The words of a question, "Luther’s" one of them however the reader's
  /// phone types the apostrophe.
  static List<String> _questionWords(String query) =>
      _words(query.replaceAll(RegExp('[\u2018\u2019]'), "'"));

  static List<String> _words(String text) => text
      .toLowerCase()
      .split(RegExp(r"[^a-z0-9']+"))
      .where((w) => w.isNotEmpty)
      .toList();

  /// The author [word] names, whether or not it is a possessive: "Luther's"
  /// as well as "Luther".
  String? _authorNamed(String word) =>
      _authorTokens[word] ?? _authorTokens[_plain(word)];

  /// [word] without the ending of a possessive: "luther" of "luther's".
  static String _plain(String word) => word.endsWith("'s")
      ? word.substring(0, word.length - 2)
      : word.endsWith("'")
          ? word.substring(0, word.length - 1)
          : word;

  static bool _isPlain(String word) => _plain(word) == word;

  /// The books of the Bible, and what readers shorten them to.
  static final _books = {for (final book in bibleBooks) ...book.aliases};

  /// The words of those: "song" of "Song of Songs".
  static final _bookWords = {
    for (final book in _books)
      for (final word in book.split(' '))
        if (word != 'the' && word != 'of') word,
  };

  static bool _isNumber(String word) =>
      word.isNotEmpty && word.codeUnits.every((c) => c >= 0x30 && c <= 0x39);

  /// Whether a work with this [title] is a Bible.
  static bool isBible(String? title) => _Bible.isOne(title);

  /// The Bible with this [title] as a sentence names it: "the Darby
  /// Translation", "Young's Literal Translation".
  static String bibleName(String title) {
    if (title.startsWith('The ') && !title.startsWith(_Bible._titlePrefix)) {
      return 'the ${title.substring(4)}';
    }
    final name = title.startsWith(_Bible._titlePrefix)
        ? title.substring(_Bible._titlePrefix.length)
        : title;
    // Its owner stands in place of the article.
    return RegExp("^\\S+['\u2019]s ").hasMatch(name) ? name : 'the $name';
  }

  static List<String> _tokenise(String text) => text
      .toLowerCase()
      .split(RegExp(r"[^a-z0-9']+"))
      .where(_isTelling)
      .toList();

  static bool _isTelling(String word) =>
      word.length > 2 && !_stopwords.contains(word);

  static Future<EntityRecogniser> load(Database db) async {
    return build(
      // Ordered, so nothing below depends on the query plan. Unordered, SQLite
      // answers the traditions query from the UNIQUE index on `name`, and the
      // order of work labels follows the order sources are read in.
      sources: await db.query('sources',
          columns: ['id', 'title', 'author'], orderBy: 'id'),
      traditions:
          await db.query('traditions', columns: ['id', 'name'], orderBy: 'id'),
    );
  }

  /// Build from plain rows, so the matching rules can be tested against
  /// fixtures without a database.
  static EntityRecogniser build({
    required List<Map<String, Object?>> sources,
    required List<Map<String, Object?>> traditions,
  }) {

    final sourceTokens = <String, Set<int>>{};
    final sourceNames = <int, String>{};
    final sourceTokenCounts = <int, int>{};
    final askedInTitle = <int, Set<String>>{};

    for (final row in sources) {
      final id = row['id'] as int;
      final title = row['title'] as String? ?? '';
      final author = row['author'] as String? ?? '';

      sourceNames[id] = title;
      if (_Bible.isOne(title)) continue;
      if (title.trimRight().endsWith('?')) {
        askedInTitle[id] = _tokenise(author).toSet();
      }
      final tokens = {..._tokenise(title), ..._tokenise(author)};
      sourceTokenCounts[id] = tokens.length;
      for (final token in tokens) {
        sourceTokens.putIfAbsent(token, () => <int>{}).add(id);
      }
    }

    // Author index, keyed on tokens distinctive among authors rather than
    // among works: "john" names three authors and identifies none of them,
    // while "chrysostom" names exactly one.
    final authorSources = <String, Set<int>>{};
    for (final row in sources) {
      if (_Bible.isOne(row['title'] as String?)) continue;
      final author = (row['author'] as String? ?? '').trim();
      if (author.isEmpty || author == 'Miscellaneous' || author == 'Apocrypha') {
        continue;
      }
      authorSources
          .putIfAbsent(author, () => <int>{})
          .add(row['id'] as int);
    }

    final tokenAuthors = <String, Set<String>>{};
    for (final author in authorSources.keys) {
      for (final token in _tokenise(author)) {
        tokenAuthors.putIfAbsent(token, () => <String>{}).add(author);
      }
    }
    final authorTokens = <String, String>{
      for (final entry in tokenAuthors.entries)
        if (entry.value.length == 1) entry.key: entry.value.first,
    };

    final bibles = [
      for (final row in sources)
        if (_Bible.isOne(row['title'] as String?))
          () {
            final author = (row['author'] as String? ?? '').trim();
            return _Bible.of(
              row['id'] as int,
              row['title'] as String,
              author,
              namesAnother: (word) =>
                  tokenAuthors[word]?.any((other) => other != author) ?? false,
            );
          }(),
    ];

    final traditionTokens = <String, int>{};
    final traditionNames = <int, String>{};

    // A word several traditions share goes to the one with the shortest name,
    // then the lowest id. "Catholic" is in five names, and the reader who types
    // it means Catholic, not Polish National Catholic. This used to be
    // last-write-wins over the row order, which SQLite took from the name
    // index, so "catholic" went to Polish National Catholic and "orthodox" to
    // Oriental Orthodox.
    bool beats(int id, int other) {
      final a = traditionNames[id]!, b = traditionNames[other]!;
      final words = a.split(' ').length.compareTo(b.split(' ').length);
      if (words != 0) return words < 0;
      if (a.length != b.length) return a.length < b.length;
      return id < other;
    }

    void claim(String token, int id) {
      final held = traditionTokens[token];
      if (held == null || beats(id, held)) traditionTokens[token] = id;
    }

    for (final row in traditions) {
      traditionNames[row['id'] as int] = row['name'] as String;
    }
    for (final row in traditions) {
      final id = row['id'] as int;
      final name = row['name'] as String;
      for (final token in _tokenise(name)) {
        claim(token, id);
      }
      // Traditions are named in questions adjectivally far more often than by
      // their row name: "what do Lutherans believe", not "Lutheran tradition".
      for (final form in _adjectivalForms(name)) {
        claim(form, id);
      }
    }

    final traditionPhrases = <int, Set<String>>{};
    for (final id in traditionNames.keys.toList()..sort()) {
      final words = _tokenise(traditionNames[id]!).toSet();
      if (words.length > 1) traditionPhrases[id] = words;
    }

    return EntityRecogniser._(
      sourceTokens,
      sourceNames,
      sourceTokenCounts,
      askedInTitle,
      traditionTokens,
      traditionNames,
      traditionPhrases,
      authorTokens,
      authorSources,
      bibles,
    );
  }

  static Iterable<String> _adjectivalForms(String name) sync* {
    final base = name.toLowerCase().split(' ').last;
    yield base;
    yield '${base}s';
    if (base.endsWith('an')) yield '${base}s';
    if (base == 'orthodoxy') yield 'orthodox';
    if (base == 'reformed') yield 'calvinist';
    if (base == 'catholic') yield 'roman';
  }

  /// The works whose titles and authors [tokens] use enough of.
  Set<int> _worksNamedBy(Iterable<String> tokens) {
    final hits = <int, int>{};
    final telling = <int, int>{};
    final withDistinctive = <int>{};
    for (final token in tokens) {
      final candidates = _sourceTokens[token];
      if (candidates == null) continue;
      if (candidates.length <= _distinctiveWorkThreshold && !_askedFor.contains(token)) {
        withDistinctive.addAll(candidates);
      }
      final isTelling = !_ofQuestions.contains(token);
      for (final id in candidates) {
        hits[id] = (hits[id] ?? 0) + 1;
        if (isTelling) telling[id] = (telling[id] ?? 0) + 1;
      }
    }

    final named = <int>{};
    for (final entry in hits.entries) {
      final total = _sourceTokenCounts[entry.key] ?? 0;
      if (total == 0 || (telling[entry.key] ?? 0) < _minTokensNamingWork) {
        continue;
      }
      if (entry.value >= total * _minTitleFraction ||
          withDistinctive.contains(entry.key) &&
              (_askedInTitle[entry.key]?.any(tokens.contains) ?? true)) {
        named.add(entry.key);
      }
    }
    return named;
  }

  /// The telling words of [text] as the titles have them: "luther's" of
  /// "Luther's Small Catechism", and "trent" of "the Council of Trent's view",
  /// however the reader's phone types the apostrophe.
  Set<String> _asTitled(String text) => {
        for (final token
            in _tokenise(text.replaceAll(RegExp('[\u2018\u2019]'), "'")))
          _sourceTokens.containsKey(token) ? token : _plain(token),
      };

  /// [query] without the Bible it names and the words that joined them, so that
  /// "Romans 3:28 in the Geneva Bible" is left as "Romans 3:28". Null where it
  /// names none.
  String? withoutBible(String query) {
    final typed = _Typed(query, ScriptureReference.findAll(query));
    final spans = [
      for (final (_, spans) in _Bible.allNamedIn(_bibles, typed)) ...spans,
    ];
    if (spans.isEmpty || typed.at.isEmpty) return null;
    final kept = StringBuffer();
    var from = 0;
    for (var at = 0; at < typed.words.length; at++) {
      if (!spans.any((span) => span.start <= at && at < span.end)) continue;
      kept
        ..write(query.substring(from, typed.at[at].start))
        ..write(' ');
      from = typed.at[at].end;
    }
    kept.write(query.substring(from));
    return kept.toString().replaceAll(_besideBible, '');
  }

  static final _besideBible = RegExp(
      '^(?:[\\s,;:()\\[\\]\u2013\u2014-]|(?:according to|and|from|in|the)\\b)+|'
      '(?:[\\s,;:()\\[\\]\u2013\u2014-]|\\b(?:according to|and|from|in|the))+\$',
      caseSensitive: false);

  /// How many words the whole of a title has when it is no ordinary phrase, as
  /// "all of grace" may be.
  static const _wholeTitle = 4;

  /// What comes between a title and what explains it: "The Institutes of the
  /// Christian Religion (1559)".
  static final _explaining = RegExp('[:;(\\[]');

  /// The words of the traditions and works that a question names as such, "the
  /// eastern orthodox tradition" and "the second helvetic confession", and not
  /// of those whose words only stand here and there in it. [tokens] are the
  /// telling ones of its [words].
  Set<String> _namedAsSuch(
      List<_Sentence> sentences, List<String> words, Set<String> tokens) {
    final found = <String>{};
    for (final sentence in sentences) {
      for (final name in sentence.names) {
        final own = sentence.words.sublist(name.start, name.end).map(_plain);
        if (own.every((word) =>
            _traditionTokens.containsKey(word) || _ofTradition.contains(word))) {
          found.addAll(own);
        }
      }
    }
    for (final id in _worksNamedBy(tokens)) {
      final title = _questionWords(_sourceNames[id]!);
      // The whole of it, without its article and what explains it.
      final first = const {'a', 'an', 'the'}.contains(title.firstOrNull) ? 1 : 0;
      final last = _questionWords(_sourceNames[id]!.split(_explaining).first).length;
      for (var at = 0; at < words.length; at++) {
        for (var from = 0; from < title.length; from++) {
          bool isSame(int i) =>
              at + i < words.length &&
              from + i < title.length &&
              _plain(words[at + i]) == _plain(title[from + i]);
          if (at > 0 && from > 0 && isSame(-1)) continue;
          var length = 0;
          while (isSame(length)) {
            length++;
          }
          if (length < 2) continue;
          final run = words.sublist(at, at + length);
          final isWhole = last - first >= _wholeTitle &&
              from <= first &&
              from + length >= last;
          if (!isWhole && !run.any(_kindsOfWork.contains)) continue;
          final own = _asTitled(run.join(' '));
          if (_worksNamedBy(own).contains(id)) found.addAll(own);
        }
      }
    }
    return found;
  }

  /// Resolve whatever [query] names. Returns empty when it names nothing,
  /// which is the common case and must stay cheap.
  ///
  /// [own] is [query] without what may only be quoted in it ([PastedText]).
  /// Outside it a tradition or a work has to be named as such, since enough
  /// words of anything have most of some title among them.
  RecognisedEntities recognise(String query, {String? own}) {
    final tokens = _asTitled(query);
    if (tokens.isEmpty) return const RecognisedEntities();

    final traditionIds = <int>{};
    final labels = <String>[];
    final nameWords = <String>{};

    // Whose answer the question wants, when it names a person. Everything else
    // it seems to name is then its subject, and brings nobody else's works in.
    final references = ScriptureReference.findAll(query);
    final typed = _Typed(query, references);
    final words = typed.words;
    final sentences = _sentences(query, references);
    final voices = _voices(sentences);
    final bibles = _Bible.allNamedIn(_bibles, typed);
    final namings =
        _namingsBeside([for (final (_, spans) in bibles) ...spans], words);
    final about = _Bible.askedAbout(
        typed, [for (final (_, spans) in bibles) ...spans]);
    // Those it says to leave out. Where that is every one it names, "not" may
    // only ask after them.
    final refusedWords = _refused(sentences);
    bool isRefused(_Span span) => [
          for (var at = span.start; at < span.end; at++) at,
        ].any(refusedWords.contains);
    final refusesAll = bibles.every((named) => named.$2.every(isRefused));
    bool isKept(_Span span) =>
        !isRefused(span) || refusesAll && _Bible.isAskedAfter(typed, span);
    bool isVoice(String token) => voices == null || voices.contains(token);

    // A name given in full wins its words: "Eastern Catholic" is one
    // tradition, not Eastern Orthodox plus Catholic.
    final titling = own == null || own == query
        ? tokens
        : tokens.intersection(
            {..._asTitled(own), ..._namedAsSuch(sentences, words, tokens)});
    final unclaimed = {...titling};
    for (final MapEntry(key: id, value: phrase) in _traditionPhrases.entries) {
      if (titling.containsAll(phrase) && phrase.every(isVoice)) {
        unclaimed.removeAll(phrase);
        nameWords.addAll(phrase);
        if (traditionIds.add(id)) labels.add(_traditionNames[id]!);
      }
    }

    for (final token in unclaimed) {
      final id = _traditionTokens[token];
      if (id != null && isVoice(token)) {
        nameWords.add(token);
        if (traditionIds.add(id)) labels.add(_traditionNames[id]!);
      }
    }

    // Authors first: naming one scopes to everything they wrote.
    final sourceIds = <int>{};
    final authors = <String>[];
    final authorSourceIds = <int>{};
    for (final naming in namings) {
      if (!naming.isAnyone) continue;
      final own = words.sublist(naming.start, naming.end);
      if (!own.every((word) =>
          isVoice(word) ||
          !tokens.contains(word) && !tokens.contains(_plain(word)))) {
        continue;
      }
      final author = naming.author;
      for (final token in own) {
        if (_authorNamed(token) != author) continue;
        nameWords.addAll([token, _plain(token)]);
      }
      if (!labels.contains(author)) {
        sourceIds.addAll(_authorSources[author]!);
        labels.add(author);
      }
      if (naming.isPerson && !authors.contains(author)) {
        authors.add(author);
        authorSourceIds.addAll(_authorSources[author]!);
      }
    }
    // The words of a Bible's name have done their work, but not where they are
    // said of something else as well.
    final outside = {
      for (var i = 0; i < words.length; i++)
        if (!bibles.any((named) =>
            named.$2.any((span) => span.start <= i && i < span.end)))
          typed.plain[i],
    };
    final cited = <(int, int)>[];
    for (final (bible, named) in bibles) {
      final spans = [
        for (final span in named)
          if (!about.contains(span)) span,
      ];
      final kept = [
        for (final span in spans)
          if (isKept(span)) span,
      ];
      final answering = [
        for (final span in kept)
          if (words.sublist(span.start, span.end).every(isVoice)) span,
      ];
      for (final span in spans) {
        if (kept.contains(span) && !answering.contains(span)) continue;
        for (var at = span.start; at < span.end; at++) {
          if (outside.contains(typed.plain[at])) continue;
          nameWords.addAll([words[at], typed.plain[at]]);
        }
      }
      if (kept.isNotEmpty) cited.add((kept.first.start, bible.id));
      if (answering.isEmpty) continue;
      sourceIds.add(bible.id);
      labels.add(_sourceNames[bible.id]!);
    }
    cited.sort((a, b) =>
        a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    final cites = [for (final (_, id) in cited) id];
    final namedAuthor = sourceIds.isNotEmpty;

    // Then individual works. Score each candidate by how much of its identity
    // the question used, so "On the Trinity" does not match every work with
    // "trinity" in the title — except where a token is rare enough to identify
    // its work by itself.
    //
    // Beside a named author a title has to be named as a voice too. Titles are
    // topics: "infant baptism" and "free will" are each most of one, and asked
    // of Luther they brought Augustine's and Methodius's works in with his.
    //
    // The words that name an edition of the Bible have done their work: "Robert
    // Young" doesn't also ask for a "Letter to a Young Widow".
    final others = {
      for (var i = 0; i < words.length; i++)
        if (!bibles.any((named) =>
            named.$2.any((span) => span.start <= i && i < span.end)))
          ...[words[i], _plain(words[i])],
    };
    bool isOfEdition(String token) =>
        !others.contains(token) &&
        words.any((word) => word == token || _plain(word) == token);
    final namedWorks = _worksNamedBy(
        titling.where((token) => isVoice(token) && !isOfEdition(token)));

    // Naming many works at once is naming a topic. An author scope is exempt:
    // it legitimately covers dozens of works.
    if (namedWorks.length > _maxNamedWorks) {
      return RecognisedEntities(
        sourceIds: namedAuthor ? sourceIds : const {},
        traditionIds: traditionIds,
        labels: labels,
        nameWords: nameWords,
        authors: authors,
        authorSourceIds: authorSourceIds,
        bibles: cites,
      );
    }

    for (final id in namedWorks) {
      sourceIds.add(id);
      labels.add(_sourceNames[id]!);
    }

    return RecognisedEntities(
      sourceIds: sourceIds,
      traditionIds: traditionIds,
      labels: labels,
      nameWords: nameWords,
      authors: authors,
      authorSourceIds: authorSourceIds,
      bibles: cites,
    );
  }
}
