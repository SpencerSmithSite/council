import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

/// One English Bible, and the ways a question names it.
///
/// A Bible is not found by single words, as an author or a work is. Its
/// credits and title are made of ordinary ones: with Webster's Bible installed,
/// "Why did Noah build the ark?" named Noah Webster and was answered from his
/// Bible alone, and "What should young people do?" named Robert Young. So a
/// question names a Bible by consecutive words of its name ("Geneva Bible",
/// "Robert Young", "Young's Literal", "King James"), or by its translator's
/// surname, where that is no ordinary word.
class _Bible {
  static const _titlePrefix = 'The Holy Bible: ';

  /// Words that name no Bible by themselves.
  static const _ordinary = {'bible', 'version', 'young'};

  /// What may follow the first word of its name: "Darby version".
  static const _kinds = ['bible', 'translation', 'version', 'revision'];

  /// First words that say nothing even then: "the American Bible Society".
  static const _vague = {'american', 'world'};

  final int id;

  /// Whether the question's words for it are left out of the search, as an
  /// author's name is. Not for the King James, which credits nobody: it is
  /// named by its title alone, and a title's words stay.
  final bool credited;

  /// Runs of words that name it, without a possessive's 's.
  final List<List<String>> names;

  const _Bible(this.id, this.credited, this.names);

  static bool isOne(String? title) => title?.startsWith(_titlePrefix) ?? false;

  static String _plain(String word) =>
      word.endsWith("'s") ? word.substring(0, word.length - 2) : word;

  factory _Bible.of(int id, String title, String author,
      {required bool Function(String word) namesAnother}) {
    List<String> words(String text) =>
        EntityRecogniser._tokenise(text).map(_plain).toList();
    final edition = words(title.substring(_titlePrefix.length));
    final credited = !_uncredited(author);
    final credit = credited ? words(author) : const <String>[];
    final names = <List<String>>[
      for (final name in [edition, credit])
        for (var length = 2; length <= name.length; length++)
          name.sublist(0, length),
      // "Nelson Darby", but not the "English Bible" of the World English.
      if (credit.length > 2 && !_ordinary.contains(credit.last))
        credit.sublist(credit.length - 2),
    ];
    if (edition.isNotEmpty && !_vague.contains(edition.first)) {
      for (final kind in _kinds) {
        // "Young Bible readers" are not reading Robert Young's.
        if (kind == 'bible' && _ordinary.contains(edition.first)) continue;
        names.add([edition.first, kind]);
      }
    }
    if (credit.length > 1 &&
        !_ordinary.contains(credit.last) &&
        !namesAnother(credit.last)) {
      names.add([credit.last]);
    }
    return _Bible(id, credited, names);
  }

  /// Where [question], as every word of it, names this Bible. The words of a
  /// name follow one another but for those that names leave out ("the", "of").
  List<_Span> namedIn(List<String> question) {
    final at = [
      for (var i = 0; i < question.length; i++)
        if (EntityRecogniser._isTelling(question[i])) i,
    ];
    return [
      for (final name in names)
        for (var first = 0; first + name.length <= at.length; first++)
          if ([
            for (var i = 0; i < name.length; i++)
              _plain(question[at[first + i]]) == name[i],
          ].every((same) => same))
            (start: at[first], end: at[first + name.length - 1] + 1),
    ];
  }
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
  /// question still wants them matched.
  final Set<String> nameWords;

  /// The people the question named as authors, and the works on the device
  /// that are theirs: [sourceIds] without anything a comparison added.
  ///
  /// Naming someone keeps the answer to them, so a question that found nothing
  /// of theirs is not answered from other writers as one that named only a
  /// work or a tradition may be.
  final List<String> authors;
  final Set<int> authorSourceIds;

  const RecognisedEntities({
    this.sourceIds = const {},
    this.traditionIds = const {},
    this.labels = const [],
    this.nameWords = const {},
    this.authors = const [],
    this.authorSourceIds = const {},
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

  /// A question naming more works than this is naming a topic, not a work.
  static const _maxNamedWorks = 6;

  final Map<String, Set<int>> _sourceTokens;
  final Map<int, String> _sourceNames;
  final Map<int, int> _sourceTokenCounts;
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
    this._traditionTokens,
    this._traditionNames,
    this._traditionPhrases,
    this._authorTokens,
    this._authorSources,
    this._bibles,
  );

  /// Words that say one voice agrees with another or differs from it.
  static const _comparing = {
    'agree', 'agreed', 'agreement', 'agrees', 'closer', 'differ', 'differed',
    'different', 'differently', 'differs',
    'disagree', 'disagreed', 'disagrees', 'similar', ..._setting,
  };

  /// Of those, the ones that are what a voice does itself where the question
  /// asks it: "does Luther agree with…".
  static const _ownVerbs = {'agree', 'compare', 'differ', 'disagree'};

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

  /// What puts a question, or what somebody said, inside something else: "on
  /// what Augustine taught".
  static const _telling = {..._questioning, 'that', 'whether'};

  /// What stands for something said before: "how does that differ from…".
  static const _pronouns = {
    'he', 'her', 'him', 'his', 'it', 'she', 'that', 'their', 'them', 'these',
    'they', 'this', 'those',
  };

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

  /// What a request may have between its start and the name.
  static final _opening = {
    ..._continuing, ..._putting, ..._requesting, ..._leadingUp, ..._requested,
    'how', 'main', 'me', 'please', 'points', 'talk', 'through', 'understand',
    'up', 'us',
  };

  /// What leaves out whoever is named after it: "not Luther", "without Luther's
  /// view", "instead of Luther".
  static const _excluding = {
    'except', 'excluding', 'ignoring', 'not', 'omitting', 'skipping', 'without',
  };

  /// What a sentence that says what not to bring starts with.
  static const _declining = {
    ..._excluding,
    'avoid', 'cut', 'disregard', 'drop', 'exclude', 'forget', 'ignore', 'never',
    'no', 'nothing', 'omit', 'remove', 'skip', 'stop',
  };

  /// Words that only a statement has after what it is about: "Luther's position
  /// on the Supper is well known".
  static const _finite = {
    'are', 'came', 'can', 'could', 'did', 'does', 'had', 'has', 'have', 'is',
    'led', 'made', 'makes', 'may', 'should', 'was', 'were', 'will', 'would',
  };

  /// Words that end as a verb does in the past and aren't one.
  static const _notPast = {
    'blessed', 'creed', 'creeds', 'deed', 'hundred', 'indeed', 'need', 'sacred',
    'seed', 'speed',
  };

  /// What one person does to another that is as much about the other.
  static const _influencing = {
    'affect', 'affected', 'change', 'changed', 'influence', 'influenced',
    'influences', 'inspire', 'inspired', 'shape', 'shaped', 'shapes',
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
    'know', 'learn', 'like', 'love', 'me', 'more', 'see', 'to', 'understand',
    'whether', 'would', 'you',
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
      final spelled = own.where(parts.contains).toSet().length > 1;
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

  /// The word before [at], past a title: "does" in "what does St Augustine…".
  static String _wordBefore(List<String> question, int at) {
    final i = _indexBefore(question, at);
    return i < 0 ? '' : question[i];
  }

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

  /// Whom a part of a question that puts nothing to anybody outright still
  /// wants the words of: "Summarise Luther's view of grace.", "Luther on
  /// grace.", "And Calvin?", "What is grace in Luther?". Anybody else named in
  /// it is only spoken of: "Who was Augustine?", "I've been reading Augustine."
  ///
  /// A name and a view beside each other don't show that anybody wants them:
  /// "The pastor cited Luther's view." So it has to be a request or a question
  /// ([isAsked]), or no more than the name and what goes with it.
  static List<_Naming> _givenIn(List<String> question, List<_Naming> people,
      bool Function(int at) isSpeaking,
      {required bool isAsked, required bool goesOn}) {
    if (people.isEmpty) return const [];
    final first = people.first;
    // "Tell me without using Luther's view."
    if (question.sublist(0, first.start).any(_declining.contains)) {
      return const [];
    }
    String word(int at) =>
        at >= 0 && at < question.length ? question[at] : '';
    final before = _wordBefore(question, first.start);
    final isPossessive = !_isPlain(word(first.end - 1));
    final after = question.sublist(first.end);

    final listed = [first];
    var end = first.end;
    while (true) {
      while (_joiners.contains(word(end)) ||
          _towards.contains(word(end)) ||
          _titles.contains(word(end))) {
        end++;
      }
      final next = people.where((n) => n.start == end).firstOrNull;
      if (next == null || next == listed.last) break;
      listed.add(next);
      end = next.end;
    }

    // Wherever they are named in it.
    if (!isAsked) {
      // Only at its start, and only by themselves: "Luther's view of grace.",
      // but not "Luther's view of the Mass caused an uproar."
      final starts = [for (var at = 0; at < first.start; at++) at].every((at) =>
          _continuing.contains(word(at)) ||
          word(at) == 'about' &&
              const {'how', 'what'}.contains(word(at - 1)));
      if (!starts || _isStated(question, end)) return const [];
    } else if (isPossessive
        // "Where can I find Luther's view of grace?"
        ? _views.contains(word(first.end)) ||
            // "What is distinctive about Luther's theology? And what is about
            // Calvin's?"
            goesOn && first.end == question.length
        // "What can you tell me about Luther on grace?"
        : _abouts.contains(word(end)) ||
            isSpeaking(end) ||
            // "Explain how Luther saw grace."
            _telling.contains(before) &&
                end < question.length &&
                !_putting.contains(word(end)) ||
            // "The main points Luther makes about grace.", and "Was Luther right
            // about grace?"
            after.any(_abouts.contains) &&
                (!_leading.contains(before) || _putting.contains(before)) ||
            // "The position of Luther."
            before == 'of' &&
                _views.contains(_wordBefore(
                    question, _indexBefore(question, first.start))) ||
            // "What is grace in Luther?", and "In Luther, what is grace?"
            const {'for', 'from', 'in'}.contains(before) &&
                (end == question.length || _questioning.contains(word(end))) ||
            // "How is Calvin different?"
            after.any(_comparing.contains)) {
      return listed;
    }
    // Or at its start: "Summarise Luther.", "And Calvin's?", "What about
    // Calvin?", but not "And about Calvin?"
    for (var at = 0; at < first.start; at++) {
      if (!_opening.contains(word(at)) &&
          !(word(at) == 'about' &&
              (isPossessive || const {'how', 'what'}.contains(word(at - 1))))) {
        return const [];
      }
    }
    final isTheirs = end == question.length ||
        const {'instead', 'please', 'then', 'too'}.contains(word(end)) ||
        (isAsked
            ? _questioning.contains(word(end)) ||
                isPossessive && !_life.contains(word(end))
            : isPossessive
                // With no sign that it is asked for, only what nobody has
                // without its being words.
                ? _sayings.contains(word(end)) &&
                    (end + 1 == question.length ||
                        _leading.contains(word(end + 1)) &&
                            question
                                    .skip(end + 2)
                                    .where((w) => !_titles.contains(w))
                                    .length <
                                2)
                : _abouts.contains(word(end)) || isSpeaking(end));
    return isTheirs ? listed : const [];
  }

  /// Whether [question] says something, from [at] on, of what it has named.
  static bool _isStated(List<String> question, int at) {
    for (var i = at; i < question.length; i++) {
      final word = question[i], last = i == 0 ? '' : question[i - 1];
      // "Luther on what grace is" asks.
      if (_inner.contains(word)) return false;
      if (_finite.contains(word)) return true;
      // "Haunts me."
      if (const {'him', 'me', 'them', 'us'}.contains(word) &&
          !_leading.contains(last)) {
        return true;
      }
      if (i > at &&
          word.endsWith('ed') &&
          !_notPast.contains(word) &&
          !_leading.contains(last) &&
          !_joiners.contains(last) &&
          !const {'a', 'all', 'an', 'the'}.contains(last)) {
        return true;
      }
    }
    return false;
  }

  /// Whether a part of a question asks for something: it is a question, or
  /// starts as a request does. A wish ("I'd like to know") was one already.
  static bool _isRequest(_Asked part, {required bool isWish}) {
    if (isWish) return true;
    final words = part.words;
    // "Have you read Luther's sermon?" tells more than it asks.
    if (words.length > 1 &&
        const {'did', 'had', 'has', 'have'}.contains(words.first) &&
        const {'anyone', 'he', 'i', 'my', 'our', 'she', 'they', 'we', 'you'}
            .contains(words[1])) {
      return false;
    }
    if (part.isQuestion) return true;
    var at = 0;
    while (at < words.length && _leadingUp.contains(words[at])) {
      at++;
    }
    if (at == words.length) return false;
    final first = words[at];
    final second = at + 1 < words.length ? words[at + 1] : '';
    return _requesting.contains(first) ||
        first == 'read' && const {'me', 'us'}.contains(second) ||
        // "Let me see Luther's words", but not "Let me tell you, Luther's…"
        first == 'let' &&
            at + 2 < words.length &&
            const {'hear', 'read', 'see', 'think'}.contains(words[at + 2]) ||
        const {'dig', 'go', 'look'}.contains(first) &&
            const {'at', 'into', 'over', 'through'}.contains(second) ||
        // "For a sermon, summarise…"
        part.commas.any((at) => _requesting.contains(words[at])) ||
        _requested.contains(first) ||
        _setting.contains(first) ||
        _questioning.contains(first) ||
        _questioning.contains(_plain(first)) ||
        _putting.contains(first);
  }

  /// Whether a part of a question only says what to leave out: "Please don't
  /// include Luther's view.", "Skip Luther."
  bool _declines(_Asked whole) {
    final polite = _politeness(whole.words);
    final part = whole.part(polite, whole.words.length);
    final words = part.words;
    // "Could you leave Luther out?" is no question.
    if (part.isQuestion && polite == 0 || words.isEmpty) return false;
    // "No, what does Luther say?"
    if (part.commas.contains(1)) return false;
    final first = words.first;
    if (_declining.contains(first)) return true;
    if (first == 'leave') return words.any(const {'aside', 'out'}.contains);
    if (first != "don't" &&
        first != 'dont' &&
        !(first == 'do' && words.length > 1 && words[1] == 'not')) {
      return false;
    }
    // "Don't Luther and Calvin agree"
    final next = first == 'do' ? 2 : 1;
    return !_namings(words).any((n) => n.start == next);
  }

  /// Finds whose answer a question wants among the people and the works it
  /// names, and leaves the rest as what it is about.
  ///
  /// Titles and surnames are made of ordinary words, so naming somebody is not
  /// enough. What Luther is asked about ("Noah", "grace versus free will",
  /// "the rich young ruler") is never a second voice. A voice is
  ///
  ///  * a person the question puts the words to: "did Luther…", "Luther
  ///    says", "according to Luther". Where nobody is given them, it is whoever
  ///    is named, unless they are only spoken about: Luther in "Luther on
  ///    Augustine";
  ///  * whoever is joined to a voice: "Luther and Calvin";
  ///  * whoever a voice is set against: "differ from", "compared with". What
  ///    a voice speaks about can be compared too, and then brings in nobody;
  ///  * a tradition or a work that speaks for itself: "what do Catholics say
  ///    about Luther?".
  ///
  /// A joined or compared work has to be named as one, by a word such as
  /// "confession" or "council", since the title of a treatise is its topic. A
  /// Bible is named as one wherever [_Bible] finds it, in [bibles].
  /// Anything this doesn't follow stays with the voices it has found.
  ///
  /// The answer holds the words of the voices, and null when the question
  /// names no person and every name in it counts.
  ///
  /// A question of more than one [_parts] is asked part by part: "According to
  /// Luther, what is grace? And what does Calvin say?" gives Luther the first
  /// and not the second. Where no part says whose answer it wants, the whole of
  /// it is read as one.
  Set<String>? _voices(String query) {
    final whole = _Asked(query);
    if (!_namings(whole.words).any((n) => n.isPerson)) return null;
    final parts = _parts(query);
    final words = <String>{};
    // A part that names somebody without saying that it asks them.
    _Asked? unsure;
    // Those that may be all there is to it: "Luther's view of free will."
    final fragments = <_Asked>[];
    for (final part in parts.length > 1 ? parts : const <_Asked>[]) {
      if (_declines(part)) continue;
      final given = _voicesIn(part, isPart: true, goesOn: words.isNotEmpty);
      if (given.isEmpty && _isFragment(part)) {
        fragments.add(part);
        unsure = part;
        continue;
      }
      if (given.isEmpty) {
        // "Who was Luther?", but not "My pastor quoted Luther."
        if (_isRequest(part, isWish: false) &&
            _namings(part.words).any((n) => n.isPerson)) {
          unsure = part;
        }
        continue;
      }
      // "Who was Luther? And Calvin?" goes on about the one before it.
      if (words.isEmpty && unsure != null && _followsOn(part.words)) {
        words.addAll(_voicesIn(unsure));
      }
      words.addAll(given);
    }
    if (words.isEmpty) {
      for (final part in fragments) {
        words.addAll(_voicesIn(part));
      }
    }
    return words.isEmpty ? _voicesIn(whole) : words;
  }

  /// Whether a part of a question is somebody's view of something and no more
  /// than that, as far as can be told: "Luther's view of free will.", though
  /// "Luther's view of women upset her." looks the same.
  bool _isFragment(_Asked part) {
    final words = part.words;
    final first = _namings(words).where((n) => n.isPerson).firstOrNull;
    return first != null &&
        first.end < words.length &&
        !_isPlain(words[first.end - 1]) &&
        _views.contains(words[first.end]) &&
        words.sublist(0, first.start).every(_continuing.contains) &&
        !_isStated(words, first.end);
  }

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

  /// What a question asks, one thing after another: its sentences, and "and
  /// what does Calvin say?" by itself where it follows something else.
  static List<_Asked> _parts(String query) {
    final sentences = <(String, bool)>[];
    var from = 0;
    for (var at = 0; at < query.length; at++) {
      final mark = query[at];
      final ends = '?!;\n'.contains(mark) ||
          mark == '.' &&
              (at + 1 == query.length || query[at + 1].trim().isEmpty) &&
              !_isShortened(query.substring(from, at));
      if (!ends) continue;
      sentences.add((query.substring(from, at), mark == '?'));
      from = at + 1;
    }
    sentences.add((query.substring(from), false));

    final parts = <_Asked>[];
    for (final (sentence, isQuestion) in sentences) {
      final asked = _Asked(sentence, isQuestion: isQuestion);
      final words = asked.words;
      String word(int at) => at < words.length ? words[at] : '';
      var start = 0;
      for (var at = 1; at < words.length; at++) {
        if (!_joiners.contains(words[at]) && words[at] != 'but') continue;
        final next = word(at + 1);
        if (_putting.contains(next) ||
            _questioning.contains(next) &&
                (_putting.contains(word(at + 2)) || word(at + 2) == 'about')) {
          parts.add(asked.part(start, at));
          start = at;
        }
      }
      if (start < words.length) parts.add(asked.part(start, words.length));
    }
    return parts;
  }

  /// Whether the full stop after [text] only shortens a word: "St. Augustine".
  static bool _isShortened(String text) {
    final word = _words(text.length > 12 ? text.substring(text.length - 12) : text)
        .lastOrNull;
    return word == null ||
        _shortened.contains(word) ||
        word.length == 1 && !'0123456789'.contains(word);
  }

  /// The words of one part of a question ([isPart]), or of the whole of it, that
  /// say whose answer it wants. [goesOn] where a part before it said so too.
  Set<String> _voicesIn(_Asked asked,
      {bool isPart = false, bool goesOn = false}) {
    // "Could you please" says nothing of whom it asks, unless it names one:
    // "I'd like more" and "I'd like More".
    final polite = _politeness(asked.words);
    final request = _namings(asked.words).any((n) => n.start < polite)
        ? asked
        : asked.part(polite, asked.words.length);
    final isWish = asked.words.sublist(0, polite).any((word) =>
        _wishes.contains(word) ||
        const {'appreciate', 'help', 'like', 'love'}.contains(word));
    final isAsked = _isRequest(request, isWish: isWish);
    final question = request.words;
    final commas = request.commas;
    final namings = _namings(question);
    final bibles = [for (final bible in _bibles) ...bible.namedIn(question)];
    final people = [
      for (final naming in namings)
        if (naming.isPerson) naming,
    ];
    // Where the first of them is named, or the end of a part that names nobody.
    var firstStart = people.isEmpty ? question.length : people.first.start;

    String word(int at) =>
        at >= 0 && at < question.length ? question[at] : '';
    final words = <String>{};
    final voices = <_Naming>[];

    /// Where the question says what is compared is about. Whoever or whatever
    /// is named there is never a voice.
    final subjects = <int>{};

    void addWords(int start, int end) {
      for (final word in question.sublist(start, end)) {
        words.addAll([word, _plain(word)]);
      }
    }
    void addVoice(_Naming naming) {
      if (voices.contains(naming) || subjects.contains(naming.start)) return;
      voices.add(naming);
      addWords(naming.start, naming.end);
    }

    bool isTradition(int at) => _traditionTokens.containsKey(_plain(word(at)));

    /// Where the tradition or work named at [at] ends, and null when the words
    /// there name neither. [anyTitle] takes a work by its title alone.
    int? source(int at, {bool anyTitle = false}) {
      final bible = [
        for (final named in bibles)
          if (named.start == at) named.end,
      ];
      if (bible.isNotEmpty) return bible.reduce(math.max);
      var end = at;
      // "Catholic", of "the Catholic Church", also where another church has
      // "Church" in its name.
      while (isTradition(end) &&
          (end == at || !_ofTradition.contains(word(end)))) {
        end++;
      }
      if (end > at &&
          (end == question.length ||
              word(end - 1).endsWith('s') ||
              _ofTradition.contains(word(end)) ||
              _breaks.contains(word(end)))) {
        return end;
      }
      // Past "and" too, for "the Canons and Decrees of the Council of Trent".
      for (var part = at;; part = end + 1) {
        end = part;
        while (end < question.length && !_breaks.contains(word(end))) {
          end++;
        }
        final isWork =
            question.sublist(part, end).any(_kindsOfWork.contains);
        if (end == part || !isWork && (!anyTitle || part > at)) return null;
        final phrase = question.sublist(at, end).join(' ');
        if (_worksNamedBy(_tokenise(phrase).toSet()).isNotEmpty ||
            namings.any((n) =>
                !n.isPerson && n.isAnyone && n.start >= at && n.end <= end)) {
          return end;
        }
        if (!_joiners.contains(word(end))) return null;
      }
    }

    /// Takes in whoever is named at [at], if anyone is, and whoever is joined
    /// to them after that.
    void operand(int at, {bool anyTitle = false}) {
      var i = at;
      while (_leadIns.contains(word(i))) {
        i++;
      }
      if (subjects.contains(i)) return;
      final person = people.where((n) => n.start == i).firstOrNull;
      if (person != null) {
        addVoice(person);
        return; // What is joined to it is found with the other voices'.
      }
      final end = source(i, anyTitle: anyTitle);
      if (end == null) return;
      addWords(i, end);
      if (_joiners.contains(word(end))) operand(end + 1);
    }

    /// Where the clause that [at] is in starts.
    int clause(int at) {
      var i = at;
      while (i > 0 && !_clauses.contains(word(i - 1))) {
        i--;
      }
      return i;
    }

    /// Whether the word at [at] is said of somebody: "taught", and not the
    /// noun in "Luther's teaching" or "Catholic teaching".
    bool isSpeaking(int at) =>
        _doing.contains(word(at)) &&
        !_abouts.contains(word(at)) &&
        _isPlain(word(at - 1)) &&
        !(_sayings.contains(word(at)) && isTradition(at - 1));

    /// Whether what is spoken about begins at [at]: at "about", at "of" in
    /// "think of", and at the "of" or "to" in "Luther's view of", "Luther's use
    /// of" and "Luther's debt to". Everything named from there on is what
    /// somebody says something of, however long the list.
    bool opensSubject(int at) {
      if (_abouts.contains(word(at))) return true;
      final last = word(at - 1);
      if (word(at) == 'of' && _doing.contains(last)) return true;
      return const {'against', 'of', 'to', 'with'}.contains(word(at)) &&
          !_doing.contains(last) &&
          !_comparing.contains(last) &&
          !const {'according', 'that', 'those'}.contains(last) &&
          people
              .where((n) => n.end < at)
              .any((n) => !_isPlain(word(n.end - 1)));
    }

    /// Where what is spoken about begins, looking from [at] on.
    int subject(int at) {
      var i = at;
      while (i < question.length && !opensSubject(i)) {
        i++;
      }
      return i;
    }

    /// Where the tradition or work ends that says something before anybody is
    /// named: "Catholics" in "what do Catholics say about Luther?".
    var spoken = 0;
    var isSpokenAsked = false;

    /// Where the last voice before [at] ends, if there is one.
    int? lastVoice(int at) {
      final ends = [
        if (spoken > 0 && spoken <= at) spoken,
        for (final voice in voices)
          if (voice.end <= at) voice.end,
      ];
      return ends.isEmpty ? null : ends.reduce(math.max);
    }

    /// Whether anything between a voice and [at] is named and isn't a voice:
    /// "Zwingli" in "what did Luther say about Zwingli compared with Calvin?".
    /// The comparison is then theirs. Null when no voice comes before it.
    bool? isInterrupted(int at) {
      final from = lastVoice(at);
      if (from == null) return null;
      return people.any((n) =>
              n.start >= from && n.end <= at && !voices.contains(n)) ||
          bibles.any((n) =>
              n.start >= from &&
              n.end <= at &&
              !words.contains(word(n.start))) ||
          [for (var i = from; i < at; i++) i]
              .any((i) => isTradition(i) && !words.contains(word(i)));
    }

    /// Whether the comparison at [at] sets a voice against something, and not
    /// two of the things a voice speaks about: "grace versus Catholic merit".
    /// [against] is where the other side starts. Null when no voice comes
    /// before it.
    bool? isOfVoice(int at, int against) {
      // "How does Luther's view of Augustine differ from Calvin's?" The verb is
      // the asked voice's own, whoever else is named before it.
      final asked = [
        if (isSpokenAsked && spoken <= at) spoken,
        for (final voice in voices)
          if (voice.end <= at &&
              _asking.contains(_wordBefore(question, voice.start)))
            voice.end,
      ];
      if (asked.isNotEmpty && _ownVerbs.contains(word(at))) {
        final from = asked.reduce(math.max);
        final between = [for (var i = from; i < at; i++) i];
        // "How does Luther's view of what Augustine taught differ" is too.
        final isView = _sayings.contains(word(from));
        if (!between.any((i) => isView
            ? _asking.contains(word(i)) || _comparing.contains(word(i))
            : _clauses.contains(word(i)) || isSpeaking(i))) {
          return true;
        }
      }
      // "How does what Luther says about Augustine compare with…"
      if (_ownVerbs.contains(word(at)) &&
          voices.any((voice) {
            final before = _indexBefore(question, voice.start);
            return voice.end <= at &&
                _inner.contains(word(before)) &&
                _asking.contains(word(before - 1));
          })) {
        return true;
      }
      final interrupted = isInterrupted(at);
      if (interrupted == null) return null;
      if (interrupted) return false;
      final from = lastVoice(at)!;
      final between = [for (var i = from; i < at; i++) i];
      if (between.any(isSpeaking)) return false;
      // "Luther's view of grace differs from", but in "Luther on grace versus"
      // the nearer word is what is compared, unless the other is somebody's.
      if (_comparing.contains(word(at)) && word(at) != 'compared') return true;
      if (!between.any((i) => _abouts.contains(word(i)) || word(i) == 'of') ||
          people.any((n) => n.start == against && !_isPlain(word(n.end - 1)))) {
        return true;
      }
      // "Luther's view of grace versus the Catholic view."
      final end = source(against);
      return end != null &&
          _doing.contains(word(end)) &&
          _doing.contains(word(from)) &&
          !_isPlain(word(from - 1));
    }

    /// Whether somebody named before [at] is given what follows: "Luther's",
    /// "Luther says" and "Luther on".
    bool givesWords(_Naming naming) =>
        !_isPlain(word(naming.end - 1)) ||
        isSpeaking(naming.end) ||
        _abouts.contains(word(naming.end));

    /// Takes in what is compared from [start] on, each side with its own
    /// subject: "compare what Luther says about Augustine with what Calvin says
    /// about him". A side is whoever is named before its "on", "about" or "view
    /// of". Whoever is named after that is what it is about, until the other
    /// side begins. Returns where that is, wherever it does.
    List<int> compare(int start) {
      final begins = <int>[];
      var sources = 0;
      var about = false;
      // Of the people the side is about.
      _Naming? discussed;
      // How many are named for one subject: two in "Luther and Calvin on grace",
      // and one at a time in "Luther on grace, Calvin on works".
      var sharing = 0;
      // Whether the sides are a list, with commas.
      var isListed = false;
      // "View" in "Luther's view of grace, Calvin's view of works and…".
      String? noun;
      var opened = start;
      // Whether the side is what somebody says or how they do something: "how
      // Luther reads".
      String? asks;
      // Where a question first stands in what the side is about: "Luther on
      // what Augustine taught". Whoever it asks is discussed.
      int? nested;

      /// The "what", "how" or "why" that whoever is named at [at] comes after.
      int? askedAt(int at) {
        var i = at - 1;
        while (i >= start && _titles.contains(word(i))) {
          i--;
        }
        return i >= start && _inner.contains(word(i)) ? i : null;
      }

      int past(int at) {
        var i = at;
        while (_leadIns.contains(word(i))) {
          i++;
        }
        return i;
      }

      /// Whether whoever comes after the word at [at] is given what follows.
      bool leadsToWords(int at) {
        var next = past(at + 1);
        // "What" is among the words that [past] goes by.
        final isAsked = _inner.contains(word(next));
        if (isAsked) next = past(next + 1);
        final isGiven = isAsked || word(next - 1) == 'what';
        final person = people.where((n) => n.start == next).firstOrNull;
        if (person != null) return isGiven || givesWords(person);
        final end = source(next);
        return end != null &&
            (isGiven || _doing.contains(word(end)) || !_isPlain(word(end - 1)));
      }

      bool leadsToSource(int at) =>
          people.any((n) => n.start == past(at + 1)) ||
          source(past(at + 1)) != null;

      /// Whether whoever is named up to [end] is given what follows, as in
      /// "Luther says", "Luther on" and "does Luther".
      bool says(int end) =>
          isSpeaking(end) ||
          _abouts.contains(word(end)) ||
          _asking.contains(word(end));

      /// Whether somebody or something named after [at] begins a side, joined
      /// to this one: "and Calvin on".
      bool isJoinedLater(int at) {
        for (var i = at + 1; i < question.length; i++) {
          if (!_joiners.contains(word(i))) continue;
          var next = past(i + 1);
          final isInner = _inner.contains(word(next));
          if (isInner) next = past(next + 1);
          final person = people.where((n) => n.start == next).firstOrNull;
          final end = person?.end ?? source(next);
          if (end != null && (isInner || says(end))) return true;
        }
        return false;
      }

      /// Whether a "with" or a "to" after [at] begins the other side outright.
      bool isDividedLater(int at) {
        for (var i = at; i < question.length; i++) {
          // "And where Calvin agrees with Augustine", though not "differs, with
          // how Calvin…".
          if (_comparing.contains(word(i - 1)) &&
              !_inner.contains(word(i + 1))) {
            continue;
          }
          if (word(i) == 'with' && (leadsToWords(i) || leadsToSource(i)) ||
              word(i) == 'to' && leadsToWords(i)) {
            return true;
          }
        }
        return false;
      }

      /// Whether the other side still comes after [at].
      bool leadsOnLater(int at) {
        if (isDividedLater(at + 1)) return true;
        // "…and Calvin's?"
        final last = people.last;
        return isJoinedLater(at) ||
            last.start > at &&
                last.end == question.length &&
                !_isPlain(word(last.end - 1)) &&
                _joiners.contains(_wordBefore(question, last.start));
      }

      /// Whether the other side begins after the word at [at].
      bool divides(int at) {
        if (!const {'with', 'to'}.contains(word(at))) return false;
        // "Compare Luther and Calvin on Augustine's reply to what Pelagius
        // taught."
        if (discussed != null &&
            discussed.end == at - 1 &&
            !_isPlain(word(discussed.end - 1)) &&
            (sources + begins.length > 1 || leadsOnLater(at))) {
          return false;
        }
        // "Where Luther agrees with Augustine and where Calvin does."
        if (asks != '' &&
            _comparing.contains(word(at - 1)) &&
            leadsOnLater(at)) {
          return false;
        }
        if (leadsToWords(at)) return true;
        // "The difference between Luther's debt to Augustine and Calvin's",
        // "what Luther taught about Augustine's letters to Jerome and what
        // Calvin taught" and "Luther's debt to Augustine with Calvin's".
        if (word(at) == 'to' && !word(start - 1).startsWith('compar') ||
            sources == 1 && isJoinedLater(at)) {
          return false;
        }
        for (var i = at + 1; i < question.length; i++) {
          if (!const {'with', 'to'}.contains(word(i))) continue;
          if (leadsToWords(i) ||
              word(i) == 'with' &&
                  (word(at) == 'to' || discussed != null && leadsToSource(i))) {
            return false;
          }
        }
        // "Compare Luther and Calvin on Augustine's dispute with Pelagius" and
        // "Luther's and Calvin's debt to Augustine" have their two sides
        // already.
        return sources + begins.length < 2 ||
            discussed == null && (word(at) == 'with' || !about) &&
                !opensSubject(at);
      }

      /// Whether whoever is joined on at [joiner] only makes a list of whom a
      /// question in the subject asks: "on what Augustine and Pelagius taught".
      /// Two sides that are there already need no other either.
      bool isDiscussed(int joiner) =>
          nested != null && nested < joiner && discussed?.end == joiner;

      /// Whether whoever is named at [at] is what an earlier side is about.
      bool isSpokenOf(int at) => people.any((n) =>
          subjects.contains(n.start) &&
          people.any((other) => other.start == at && other.author == n.author));

      /// Whether whoever is named from [at] to [end] is only part of the side
      /// before them, because the other side is still to come: "what Luther says
      /// about Augustine and how Augustine reads Paul with what Calvin says".
      /// Not where they say something of their own, put as that side was: "what
      /// Luther says about grace and what Augustine says about it with…".
      bool belongsToSide(int at, int end) {
        if (begins.isNotEmpty || !isDividedLater(end)) return false;
        final asked = askedAt(at);
        final isAlike = asked != null &&
            asks == word(asked) &&
            isSpeaking(end) &&
            _abouts.contains(word(end + 1));
        return asked != null && (!isAlike || isSpokenOf(at));
      }

      /// Whether whoever is named from [at] to [end] is one more side with words
      /// of its own: "what Luther says about grace, what Calvin says about works
      /// and how Aquinas views hope".
      bool isAnother(int at, int end) {
        // Two who share a subject have it to the end: "Luther and Calvin on
        // what Augustine taught and what Pelagius taught".
        if (sharing > 1 && asks == '') return false;
        final asked = askedAt(at);
        var from = asked ?? at;
        while (asked == null &&
            from > start &&
            _titles.contains(word(from - 1))) {
          from--;
        }
        if (nested != null && nested != asked) return false;
        final isAfterComma = commas.contains(from) ||
            _joiners.contains(word(from - 1)) && commas.contains(from - 1);
        final isJoined = _joiners.contains(word(from - 1));
        if (!isAfterComma && !isJoined) return false;
        final isPossessive = !_isPlain(word(end - 1));
        final isWorded = asked != null ||
            says(end) ||
            isPossessive && _views.contains(word(end));
        if (!isWorded) return false;
        if (belongsToSide(at, end)) return false;
        // "Luther on grace and Augustine's view of it" can be one subject.
        if (isPossessive &&
            asked == null &&
            !isAfterComma &&
            !isListed &&
            (begins.isEmpty || isSpokenOf(at))) {
          return false;
        }
        if (isAfterComma) isListed = true;
        return true;
      }

      for (var at = start; at < question.length;) {
        final person = people.where((n) => n.start == at).firstOrNull;
        if (person != null) {
          var before = at - 1;
          while (before > start && _leadIns.contains(word(before))) {
            before--;
          }
          // "Compare Luther on Augustine and Calvin on Pelagius", with nothing
          // else between the two sides.
          final isPossessive = !_isPlain(word(person.end - 1));
          bool isOtherSide() {
            if (isAnother(at, person.end)) return true;
            // "Compare what Luther says and what Calvin says", but not "on what
            // Augustine taught" nor "on what Augustine taught and what Pelagius
            // taught", which is all one subject.
            final asked = askedAt(at);
            if (asked != null) {
              if (!says(person.end) || belongsToSide(at, person.end)) {
                return false;
              }
              final isAlike = asks == word(asked) && nested == asked;
              return _joiners.contains(word(asked - 1))
                  ? isAlike ||
                      sources + begins.length == 1 &&
                          (nested == asked || !leadsOnLater(at))
                  // In a list with its "and" still to come: "what Luther says,
                  // what Calvin says and what Zwingli says".
                  : isAlike &&
                      (opened == asked - 1
                          ? isSpeaking(opened)
                          : !_leading.contains(word(asked - 1)) &&
                              !isSpeaking(asked - 1));
            }
            if (isPossessive &&
                noun != null &&
                word(person.end) == noun &&
                before > opened &&
                !question.sublist(person.end).contains('with')) {
              return true;
            }
            if (sources != 1 ||
                !_joiners.contains(word(before)) &&
                    !_towards.contains(word(before))) {
              return false;
            }
            if (says(person.end)) return !isDiscussed(before);
            // Two sides are wanted, and nothing after this can be the other.
            return begins.isEmpty &&
                !question.sublist(person.end).contains('with') &&
                !isJoinedLater(at) &&
                (discussed == null ||
                    isPossessive &&
                        (_isPlain(word(discussed.end - 1)) ||
                            person.end == question.length));
          }

          if (!about || isOtherSide()) {
            addVoice(person);
            if (sources == 0 || about) asks = word(askedAt(at) ?? -1);
            sources++;
            sharing = about ? 1 : sharing + 1;
            about = false;
            nested = null;
          } else {
            discussed = person;
            subjects.addAll([for (var i = at; i < person.end; i++) i]);
          }
          at = person.end;
          // "Luther's Small Catechism" is his, and no side of its own.
          final own = isPossessive && !isTradition(at) ? source(at) : null;
          if (own != null) {
            if (!about) addWords(at, own);
            at = own;
          }
          continue;
        }
        final end = source(at);
        // "Compare Luther on Augustine and Catholics on Augustine" too.
        if (end != null &&
            (!about ||
                isAnother(at, end) ||
                sources == 1 &&
                    says(end) &&
                    _joiners.contains(_wordBefore(question, at)) &&
                    !isDiscussed(_indexBefore(question, at)))) {
          addWords(at, end);
          if (sources == 0 || about) asks = word(askedAt(at) ?? -1);
          sources++;
          sharing = about ? 1 : sharing + 1;
          about = false;
          nested = null;
          at = end;
          continue;
        }
        if (divides(at)) {
          begins.add(at);
          sources = 0;
          if (about) sharing = 0;
          about = false;
          discussed = null;
          noun = null;
          nested = null;
        } else if (sources > 0 &&
            (opensSubject(at) ||
                const {'to', 'with'}.contains(word(at)) ||
                isSpeaking(at) && !_sayings.contains(word(at)) ||
                asks != '' &&
                    (isSpeaking(at) || !_breaks.contains(word(at))))) {
          // At a verb too: "how Luther and Calvin interpret Augustine", where
          // whatever comes after the names is one.
          if (!about) {
            opened = at;
            noun = sources == 1 &&
                    word(at) == 'of' &&
                    _doing.contains(word(at - 1)) &&
                    !_isPlain(word(at - 2))
                ? word(at - 1)
                : null;
          }
          about = true;
        }
        if (about) {
          subjects.add(at);
          if (_inner.contains(word(at))) nested ??= at;
        }
        at++;
      }
      return begins;
    }

    // "Calvin's view, not Luther's" and "instead of Luther" leave him out, so
    // long as they leave somebody, or a church or a work.
    bool isExcluded(_Naming naming) {
      var before = naming.start - 1;
      while (_leadIns.contains(word(before)) ||
          const {'about', 'by', 'for', 'from'}.contains(word(before))) {
        before--;
      }
      return _excluding.contains(word(before)) ||
          word(before) == 'instead' && word(before + 1) == 'of' ||
          // "Leaving out Luther", "setting aside Luther", "apart from Luther".
          const {'apart', 'aside', 'out'}.contains(word(before)) &&
              (word(before + 1) == 'from' ||
                  const {'leave', 'leaving', 'setting'}
                      .contains(word(before - 1))) ||
          word(before) == 'than' && word(before - 1) == 'rather';
    }
    final excluded = people.where(isExcluded).toList();
    if (isPart ||
        excluded.length < people.length ||
        [for (var i = 0; i < question.length; i++) i]
            .any((i) => source(i) != null)) {
      subjects.addAll(excluded.map((n) => n.start));
      people.removeWhere(excluded.contains);
      firstStart = people.isEmpty ? question.length : people.first.start;
    }

    /// Where the tradition or work ends that a question names at [at] and asks
    /// something of before anybody else: "the Westminster Confession" in "does
    /// the Westminster Confession quote Calvin?". Null where it only goes with
    /// the name ("the Catholics Augustine and Aquinas") or is joined to it.
    int? askedSource(int at) {
      if (at >= firstStart) return null;
      final whole = source(at);
      if (whole == null) return null;
      var end = math.min(whole, firstStart);
      // A work runs on to the next word that breaks it off.
      while (!isTradition(end - 1) &&
          end - 1 > at &&
          _worksNamedBy(
                  _tokenise(question.sublist(at, end - 1).join(' ')).toSet())
              .isNotEmpty) {
        end--;
      }
      return end >= firstStart || _joiners.contains(word(end)) ? null : end;
    }

    // "According to Luther" gives him everything else in it.
    final accorded = people.where((naming) {
      var before = naming.start - 1;
      while (_leadIns.contains(word(before))) {
        before--;
      }
      return word(before) == 'to' && word(before - 1) == 'according' ||
          // "In Luther, what is grace?" and "From Luther's works, what is
          // grace?", but not "In Augustine, what does Luther see?"
          _indexBefore(question, naming.start) == 0 &&
              const {'for', 'from', 'in'}.contains(question.first) &&
              _questioning.contains(word(_views.contains(word(naming.end))
                  ? naming.end + 1
                  : naming.end)) &&
              !people.any((n) =>
                  n != naming &&
                  _asking.contains(_wordBefore(question, n.start)));
    }).toList();
    accorded.forEach(addVoice);
    // So does "according to the Council of Trent", whoever else is named.
    var isAccorded = accorded.isNotEmpty;
    for (var i = 1; i < question.length && !isAccorded; i++) {
      if (word(i) != 'to' || word(i - 1) != 'according') continue;
      var start = i + 1;
      while (_leadIns.contains(word(start))) {
        start++;
      }
      final end = source(start);
      if (end == null) continue;
      addWords(start, end);
      if (_joiners.contains(word(end))) operand(end + 1);
      isAccorded = true;
    }

    // Traditions and works that say something before anybody is named.
    var isSaid = false;
    for (var i = 0; i < firstStart && !isAccorded; i++) {
      // "The Catholic response to Luther" is something said too.
      final before = _wordBefore(question, i - 1);
      final isHeld = _views.contains(word(i)) &&
          isTradition(i - 1) &&
          // But not "on Catholic teaching".
          (!_leading.contains(before) || _clauses.contains(before));
      if (!_doing.contains(word(i)) && !isHeld || _abouts.contains(word(i))) {
        continue;
      }
      var start = clause(i);
      while (_leadIns.contains(word(start))) {
        start++;
      }
      if (start >= i || _abouts.contains(word(start - 1))) continue;
      final end = isHeld ? i : source(start);
      if (end != null && end <= i) {
        addWords(start, end);
        spoken = end;
        isSaid = _doing.contains(word(i));
        isSpokenAsked = _asking.contains(_wordBefore(question, start));
      }
      break;
    }
    // And those that are asked about somebody, whatever it is they do: "why did
    // the Catholic Church excommunicate Luther?".
    for (var i = 0; i < firstStart && !isAccorded && spoken == 0; i++) {
      if (!_putting.contains(word(i))) continue;
      var start = i + 1;
      while (_leadIns.contains(word(start))) {
        start++;
      }
      final end = askedSource(start);
      if (end == null) continue;
      addWords(start, end);
      spoken = end;
      isSpokenAsked = true;
    }
    // Whoever else is named is then who they are asked about.
    var speaksAlone = spoken > 0 && !isSaid;
    // "How is Luther viewed by Catholics?"
    for (var i = firstStart; i < question.length && !isAccorded; i++) {
      if (word(i) != 'by' ||
          _influencing.contains(word(i - 1)) ||
          !_putting.contains(_wordBefore(question, firstStart))) {
        continue;
      }
      var start = i + 1;
      while (_leadIns.contains(word(start))) {
        start++;
      }
      final end = source(start);
      if (end == null) continue;
      addWords(start, end);
      speaksAlone = true;
    }
    final spokenFor = spoken > 0;

    /// Whether what [naming] says is only what somebody else is asked about:
    /// "Luther and Calvin on what Augustine and Pelagius taught".
    bool isTold(_Naming naming) {
      var at = _indexBefore(question, naming.start);
      while (_joiners.contains(word(at))) {
        final other = people.where((n) => n.end == at).firstOrNull;
        if (other == null) return false;
        at = _indexBefore(question, other.start);
      }
      return _telling.contains(word(at)) &&
          ([for (var i = 0; i < at; i++) i].any(opensSubject) ||
              // "How Luther saw what Augustine taught".
              people.first.end < at &&
                  _wordBefore(question, people.first.start) == 'how');
    }

    // People who are given the words. "Compare Calvin with Luther on grace"
    // gives them to both, and so does "on Augustine, compare Calvin with
    // Luther", which is about whoever comes before it.
    final compares = question.indexWhere(_setting.contains);
    final firstCompared =
        people.where((n) => compares >= 0 && n.start > compares).firstOrNull;
    final comparesAll = firstCompared != null &&
        !isAccorded &&
        ![for (var i = 0; i < firstCompared.start; i++) i].any((i) =>
            _asking.contains(word(i)) &&
            !const {'i', 'one', 'we', 'you'}.contains(word(i + 1))) &&
        (compares < firstStart ||
            question.sublist(0, firstStart).any(_abouts.contains));
    var begins = const <int>[];
    if (comparesAll) {
      subjects.addAll([for (var i = 0; i < compares; i++) i]);
      begins = compare(compares + 1);
    }
    for (final naming in people) {
      if (comparesAll || isAccorded) break;
      final before = _wordBefore(question, naming.start);
      // "When did Calvin live?" asks nothing of him.
      final asked =
          _asking.contains(before) && !_living.contains(word(naming.end));
      if (voices.isEmpty && !spokenFor) {
        if (asked ||
            isSpeaking(naming.end) &&
                word(naming.end + 1) != 'by' &&
                !isTold(naming) ||
            // "Passages by Luther", and not "I was surprised by Luther".
            before == 'by' &&
                (isAsked ||
                    !question.sublist(0, naming.start).any(_finite.contains))) {
          // "How was Calvin influenced by Augustine?" asks after both.
          if (before == 'by' &&
              _influencing.contains(
                  word(_indexBefore(question, naming.start) - 1))) {
            people
                .where((n) =>
                    n.end <= naming.start &&
                    _putting.contains(_wordBefore(question, n.start)))
                .forEach(addVoice);
          }
          addVoice(naming);
        }
      } else if (asked ||
          (_joiners.contains(before) &&
              isSpeaking(naming.end) &&
              isInterrupted(naming.start) == false)) {
        addVoice(naming);
      }
    }
    if (voices.isEmpty && isAccorded) {
      // They have the words already.
    } else if (voices.isEmpty && !comparesAll && isPart) {
      // "What do Catholics say about Augustine's view of grace?" asks them.
      if (!spokenFor && !speaksAlone) {
        _givenIn(question, people, isSpeaking, isAsked: isAsked, goesOn: goesOn)
            .forEach(addVoice);
      }
      if (people.isEmpty && words.isEmpty) {
        // "Can you summarise the Catholic view of grace?"
        for (var i = 0; i < question.length && !opensSubject(i); i++) {
          final end = source(i);
          if (end == null) continue;
          if (_views.contains(word(end)) || _abouts.contains(word(end))) {
            addWords(i, end);
          }
          break;
        }
      }
    } else if (voices.isEmpty &&
        !comparesAll &&
        !speaksAlone &&
        people.isNotEmpty) {
      // "Luther on Augustine and Calvin" asks Luther, and "what do Catholics
      // say about Luther and Calvin?" asks neither.
      final opens = spokenFor ? spoken : people.first.end;
      // "How Luther saw Augustine": whatever comes after "how" and the names is
      // a verb.
      final isHow = !spokenFor &&
          _wordBefore(question, people.first.start) == 'how' &&
          !_breaks.contains(word(opens)) &&
          !people.any((n) => n.start == opens);
      final about = isHow ? opens : subject(opens);
      final others = people.where((n) => n.start < about);
      (others.isEmpty && !spokenFor ? people : others).toList()
          .forEach(addVoice);
    }

    // "…and what do Catholics say about it?"
    for (var i = isPart ? 0 : firstStart; i < question.length; i++) {
      if (!_asking.contains(word(i))) continue;
      var start = i + 1;
      while (_leadIns.contains(word(start))) {
        start++;
      }
      final end = source(start);
      if (end != null &&
          (_doing.contains(word(end)) || isPart && end == question.length)) {
        addWords(start, end);
      }
    }

    // One thing after another, with commas: "Luther on grace, Calvin on works"
    // and "what does Luther say about grace, and Calvin about works?".
    for (final naming in people) {
      if (voices.isEmpty || comparesAll || isAccorded) break;
      if (naming.start < voices.first.end) continue;
      final before = _indexBefore(question, naming.start);
      final isThen = word(before) == 'then';
      final isNext = isThen ||
          commas.contains(before + 1) ||
          _joiners.contains(word(before)) && commas.contains(before);
      final isPossessive = !_isPlain(word(naming.end - 1));
      if (isNext &&
          (isPossessive
              ? (_views.contains(word(naming.end)) ||
                      isThen && naming.end == question.length) &&
                  !_isPlain(word(voices.first.end - 1))
              : _abouts.contains(word(naming.end)) ||
                  isThen && naming.end == question.length)) {
        // Whoever ends what comes before it is part of that.
        subjects.addAll([
          for (final other in people)
            if (other.end == naming.start && !voices.contains(other))
              other.start,
        ]);
        addVoice(naming);
      }
    }

    if (voices.isNotEmpty && !comparesAll) {
      // "Luther's view of divorce or Calvin's?" and "the same as Calvin's?":
      // nothing after it, so it is the same thing of somebody else.
      final last = people.last;
      final before = _wordBefore(question, last.start);
      if (last.end == question.length &&
          !_isPlain(question.last) &&
          (_joiners.contains(before) ||
              _towards.contains(before) ||
              const {'as', 'like'}.contains(before)) &&
          voices.any((n) => n.end < last.start && !_isPlain(word(n.end - 1)))) {
        addVoice(last);
      }
      // "Luther's view of war and Calvin's view of war."
      final first = voices.first;
      if (!_isPlain(word(first.end - 1)) && _views.contains(word(first.end))) {
        for (final naming in people) {
          if (naming.start > first.end &&
              word(naming.end) == word(first.end) &&
              !_isPlain(word(naming.end - 1)) &&
              _joiners.contains(_wordBefore(question, naming.start)) &&
              isInterrupted(naming.start) == false &&
              !question.sublist(naming.end).any(_comparing.contains)) {
            addVoice(naming);
          }
        }
      }
      // "How did Augustine influence Calvin?" is as much about Calvin.
      for (final voice in [...voices]) {
        // "How did Augustine's theology influence Calvin?" too.
        final verb =
            _views.contains(word(voice.end)) ? voice.end + 1 : voice.end;
        if (!_influencing.contains(word(verb))) continue;
        var next = verb + 1;
        while (_titles.contains(word(next))) {
          next++;
        }
        people.where((n) => n.start == next).forEach(addVoice);
      }
    }

    /// Takes in whoever a voice is set against.
    void comparisons() {
      for (var at = 0; at < question.length; at++) {
        final after = switch (question[at]) {
          'versus' || 'vs' || 'unlike' || 'than' => at + 1,
          final verb when _comparing.contains(verb) =>
            _towards.contains(word(at + 1))
                ? at + 2
                // "Differ sharply from", though what Luther compares with
                // something is between the same two words.
                : !_setting.contains(verb) && _towards.contains(word(at + 2))
                    ? at + 3
                    : null,
          _ => null,
        };
        if (after == null) continue;
        var against = after;
        while (_leadIns.contains(word(against))) {
          against++;
        }
        // "And how does that differ from Calvin's view?" is still theirs.
        if (!(isOfVoice(at, against) ??
            (question[at] == 'unlike' ||
                goesOn && question.sublist(0, at).any(_pronouns.contains)))) {
          continue;
        }
        operand(after,
            anyTitle: _setting.contains(question[at]) &&
                voices.any((n) => n.end == at));
      }
    }

    comparisons();
    // Whoever is joined to them, or set against them. A voice found here can
    // bring in others, so this goes on until it finds no more.
    for (var i = 0; i < voices.length; i++) {
      final voice = voices[i];
      comparisons();
      if (_joiners.contains(word(voice.end))) operand(voice.end + 1);
      // "Luther, Zwingli and Calvin", without its comma.
      people.where((n) => n.start == voice.end).forEach(addVoice);
      people.where((n) => n.end == voice.start).forEach(addVoice);

      var before = voice.start - 1;
      while (before >= 0 && _leadIns.contains(word(before))) {
        before--;
      }
      if (_joiners.contains(word(before))) {
        final person = people.where((n) => n.end == before).firstOrNull;
        if (person != null) {
          addVoice(person);
        } else {
          var start = before;
          while (start > 0 && !_breaks.contains(word(start - 1))) {
            start--;
          }
          operand(start);
        }
      }
      // "How do Catholics differ from Luther?"
      if (_towards.contains(word(before)) && !accorded.contains(voice)) {
        var verb = before - 1;
        if (!_comparing.contains(word(verb))) verb--;
        if (_comparing.contains(word(verb)) ||
            const {'than', 'versus', 'vs'}.contains(word(before))) {
          final at = _comparing.contains(word(verb)) ? verb : before;
          if (isOfVoice(at, voice.start) != true) operand(clause(at));
        } else if (compares >= 0 && compares < before) {
          operand(compares + 1);
        }
      }

      // "Compare Luther on grace with Augustine", or with a work set directly
      // beside him.
      if (comparesAll) {
        for (final at in begins) {
          operand(at + 1, anyTitle: at == voice.end);
        }
        if (_joiners.contains(word(voice.end)) ||
            _towards.contains(word(voice.end))) {
          operand(voice.end + 1, anyTitle: true);
        }
      }
    }
    return words;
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

    for (final row in sources) {
      final id = row['id'] as int;
      final title = row['title'] as String? ?? '';
      final author = row['author'] as String? ?? '';

      sourceNames[id] = title;
      if (_Bible.isOne(title)) continue;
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
    final withDistinctive = <int>{};
    for (final token in tokens) {
      final candidates = _sourceTokens[token];
      if (candidates == null) continue;
      if (candidates.length <= _distinctiveWorkThreshold) {
        withDistinctive.addAll(candidates);
      }
      for (final id in candidates) {
        hits[id] = (hits[id] ?? 0) + 1;
      }
    }

    final named = <int>{};
    for (final entry in hits.entries) {
      final total = _sourceTokenCounts[entry.key] ?? 0;
      if (total == 0 || entry.value < _minTokensNamingWork) continue;
      if (entry.value >= total ||
          entry.value >= total * _minTitleFraction ||
          withDistinctive.contains(entry.key)) {
        named.add(entry.key);
      }
    }
    return named;
  }

  /// Resolve whatever [query] names. Returns empty when it names nothing,
  /// which is the common case and must stay cheap.
  RecognisedEntities recognise(String query) {
    final tokens = _tokenise(query).toSet();
    if (tokens.isEmpty) return const RecognisedEntities();

    final traditionIds = <int>{};
    final labels = <String>[];
    final nameWords = <String>{};

    // Whose answer the question wants, when it names a person. Everything else
    // it seems to name is then its subject, and brings nobody else's works in.
    final words = _questionWords(query);
    final namings = _namings(words);
    final bibles = [for (final bible in _bibles) (bible, bible.namedIn(words))];
    final voices = _voices(query);
    bool isVoice(String token) => voices == null || voices.contains(token);

    // A name given in full wins its words: "Eastern Catholic" is one
    // tradition, not Eastern Orthodox plus Catholic.
    final unclaimed = {...tokens};
    for (final MapEntry(key: id, value: phrase) in _traditionPhrases.entries) {
      if (tokens.containsAll(phrase) && phrase.every(isVoice)) {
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
    for (final (bible, spans) in bibles) {
      final named = {
        for (final span in spans)
          if (words.sublist(span.start, span.end).every(isVoice))
            for (final word in words.sublist(span.start, span.end))
              ...[word, _plain(word)].where(tokens.contains),
      };
      if (named.isEmpty) continue;
      if (bible.credited) nameWords.addAll(named);
      sourceIds.add(bible.id);
      labels.add(_sourceNames[bible.id]!);
    }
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
        tokens.where((token) => isVoice(token) && !isOfEdition(token)));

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
    );
  }
}
