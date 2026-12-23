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

  /// Of those, the ones that set two things side by side, whoever does it:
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
    'did', 'do', 'does', 'had', 'has', 'have', 'might', 'would',
  };

  /// Where a voice ends and what it says is about begins.
  static const _abouts = {'about', 'concerning', 'on', 'over', 'regarding'};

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

  /// Where a clause of a question starts afresh.
  static const _clauses = {
    ..._asking, ..._comparing,
    'are', 'between', 'but', 'how', 'is', 'was', 'were', 'what', 'when',
    'where', 'which', 'while', 'who', 'why',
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
    var i = at - 1;
    while (i >= 0 && _titles.contains(question[i])) {
      i--;
    }
    return i < 0 ? '' : question[i];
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
  Set<String>? _voices(
      List<String> question, List<_Naming> namings, List<_Span> bibles) {
    final people = [
      for (final naming in namings)
        if (naming.isPerson) naming,
    ];
    if (people.isEmpty) return null;

    String word(int at) =>
        at >= 0 && at < question.length ? question[at] : '';
    final words = <String>{};
    final voices = <_Naming>[];

    void addWords(int start, int end) {
      for (final word in question.sublist(start, end)) {
        words.addAll([word, _plain(word)]);
      }
    }
    void addVoice(_Naming naming) {
      if (voices.contains(naming)) return;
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
      while (isTradition(end)) {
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
    /// noun in "Luther's teaching".
    bool isSpeaking(int at) =>
        _doing.contains(word(at)) &&
        !_abouts.contains(word(at)) &&
        _isPlain(word(at - 1));

    /// Where what is spoken about begins, looking from [at] on: at "about", or
    /// at "of" in "think of" and "Luther's view of". Everything named from
    /// there on is what somebody says something of, however long the list.
    int subject(int at) {
      var i = at;
      while (i < question.length &&
          !_abouts.contains(word(i)) &&
          !(word(i) == 'of' && _doing.contains(word(i - 1)))) {
        i++;
      }
      return i;
    }

    /// Whether anything between a voice and [at] is named and isn't a voice:
    /// "Zwingli" in "what did Luther say about Zwingli compared with Calvin?".
    /// The comparison is then theirs. Null when no voice comes before it.
    bool? isInterrupted(int at) {
      final before = voices.where((n) => n.end <= at);
      if (before.isEmpty) return null;
      final from = before.map((n) => n.end).reduce(math.max);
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
      final interrupted = isInterrupted(at);
      if (interrupted == null) return null;
      if (interrupted) return false;
      final from = voices
          .where((n) => n.end <= at)
          .map((n) => n.end)
          .reduce(math.max);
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

    // Traditions and works that say something before anybody is named.
    final first = people.first;
    var spoken = 0;
    for (var i = 0; i < first.start; i++) {
      if (!_doing.contains(word(i)) || _abouts.contains(word(i))) continue;
      var start = clause(i);
      while (_leadIns.contains(word(start))) {
        start++;
      }
      if (start >= i || _abouts.contains(word(start - 1))) continue;
      final end = source(start);
      if (end != null && end <= i) {
        addWords(start, end);
        spoken = end;
      }
      break;
    }
    final spokenFor = spoken > 0;

    // People who are given the words. "Compare Calvin with Luther on grace"
    // gives them to both.
    final compares = question.indexWhere(_setting.contains);
    final comparesAll = compares >= 0 &&
        compares < first.start &&
        !question.sublist(0, first.start).any(_asking.contains);
    for (final naming in people) {
      if (comparesAll) break;
      final before = _wordBefore(question, naming.start);
      final asked = _asking.contains(before);
      if (voices.isEmpty && !spokenFor) {
        if (asked ||
            isSpeaking(naming.end) && word(naming.end + 1) != 'by' ||
            before == 'by' ||
            (before == 'to' && question.contains('according'))) {
          addVoice(naming);
        }
      } else if (asked ||
          (_joiners.contains(before) &&
              isSpeaking(naming.end) &&
              isInterrupted(naming.start) == false)) {
        addVoice(naming);
      }
    }
    if (voices.isEmpty) {
      // "Luther on Augustine and Calvin" asks Luther, and "what do Catholics
      // say about Luther and Calvin?" asks neither.
      final about =
          comparesAll ? question.length : subject(spokenFor ? spoken : first.end);
      final others = people.where((n) => n.start < about);
      (others.isEmpty && !spokenFor ? people : others).toList()
          .forEach(addVoice);
    }

    // Whoever is joined to them, or set against them. A voice found here can
    // bring in others, so this goes on until it finds no more.
    for (var i = 0; i < voices.length; i++) {
      final voice = voices[i];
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
      if (_towards.contains(word(before))) {
        var verb = before - 1;
        if (!_comparing.contains(word(verb))) verb--;
        if (_comparing.contains(word(verb)) || word(before) == 'than') {
          operand(clause(verb < 0 ? before : verb));
        } else if (compares >= 0 && compares < before) {
          operand(compares + 1);
        }
      }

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
        if (!(isOfVoice(at, against) ?? question[at] == 'unlike')) continue;
        operand(after,
            anyTitle: _setting.contains(question[at]) &&
                voices.any((n) => n.end == at));
      }

      // "Compare Luther on grace with Augustine."
      if (comparesAll) {
        for (var at = voice.end; at < question.length; at++) {
          final beside = at == voice.end;
          if (question[at] == 'with' ||
              beside && (_towards.contains(question[at]) ||
                  _joiners.contains(question[at]))) {
            operand(at + 1, anyTitle: beside);
            break;
          }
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
    final voices = _voices(
        words, namings, [for (final (_, named) in bibles) ...named]);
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
    final namedWorks = _worksNamedBy(tokens.where(isVoice));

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
