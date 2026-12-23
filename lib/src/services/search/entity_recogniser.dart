import 'package:sqflite/sqflite.dart';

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

  /// Words of an author's name that a question also uses for something else.
  ///
  /// The catalogue's authors include churches, councils and Bible versions, a
  /// William Law, a Barton Stone and a Moses of Chorene, so "the law",
  /// "other churches" and "Moses" each match exactly one. They still bring
  /// that author in, as they did, but they don't settle whose answer the
  /// question wants: they don't keep it to that author, and beside a person
  /// who *is* named they are the subject.
  static const _notAPerson = {
    // Churches, councils and translations.
    'american', 'anonymous', 'assembly', 'baptists', 'berean', 'colored',
    'councils', 'english', 'episcopal', 'evangelical', 'general', 'liturgies',
    'miscellaneous', 'national', 'other', 'plenary', 'states', 'union',
    'version', 'westminster', 'world',
    // Places.
    'antioch', 'baltimore', 'caesarea', 'cambridge', 'carthage', 'damascus',
    'ireland', 'missouri', 'moscow', 'ohio', 'wales',
  };

  /// As [_notAPerson], but these do name the person with another word of the
  /// name beside them: "law" is a subject and "William Law" is a writer.
  static const _notAPersonAlone = {
    // Ordinary words, and the pieces of foreign names.
    'ball', 'brown', 'gore', 'hook', 'law', 'ller', 'mar', 'martyr',
    'philosopher', 'rins', 'stone', 'strong', 'van', 'vila', 'von',
    // Names from Scripture.
    'amos', 'barnabas', 'felix', 'jacob', 'jesse', 'jonathan', 'julius',
    'marcus', 'matthew', 'moses', 'peter', 'samuel', 'stephen',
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

  EntityRecogniser._(
    this._sourceTokens,
    this._sourceNames,
    this._sourceTokenCounts,
    this._traditionTokens,
    this._traditionNames,
    this._traditionPhrases,
    this._authorTokens,
    this._authorSources,
  );

  /// The words that say a question sets one voice beside another.
  static const _comparing = {
    'agree', 'agreed', 'agrees', 'compare', 'compared', 'compares',
    'comparing', 'comparison', 'contrast', 'contrasted', 'differ',
    'differed', 'difference', 'differences', 'different', 'differs',
    'disagree', 'disagreed', 'disagrees',
  };

  /// Where a voice ends and what it says begins.
  static const _saying = {
    'about', 'believe', 'believed', 'believes', 'concerning', 'held', 'hold',
    'holds', 'mean', 'means', 'meant', 'on', 'over', 'regarding', 'said',
    'say', 'saying', 'says', 'taught', 'teach', 'teaches', 'teaching',
    'teachings', 'think', 'thinks', 'thought', 'view', 'views',
  };

  /// The words of [words] that name a second voice beside the author at each
  /// of the places in [named]: "Westminster Confession" in "how does Luther
  /// differ from the Westminster Confession on baptism?", and nothing in
  /// "what does Luther say about infant baptism?".
  ///
  /// A question that names an author is answered from that author, so what
  /// else it seems to name is its subject unless it is set beside them:
  /// joined to the name by "and" or "or", or on the far side of "versus" or
  /// "compared with". It lasts until the question says what they speak about.
  static Set<String> _besideAuthor(List<String> words, Set<int> named) {
    final beside = <String>{};
    final comparing = words.any(_comparing.contains);

    void take(int from, int step) {
      for (var i = from; i >= 0 && i < words.length; i += step) {
        if (_saying.contains(words[i])) return;
        if (!named.contains(i)) beside.add(words[i]);
      }
    }

    for (var i = 0; i < words.length; i++) {
      switch (words[i]) {
        case 'versus' || 'vs' || 'unlike':
          take(i + 1, 1);
        case 'with' || 'to' || 'from' || 'than' when comparing:
          take(i + 1, 1);
        case 'and' || 'or' || 'nor':
          if (named.contains(i - 1)) take(i + 1, 1);
          // The name may take a word or two to reach: "and St Thomas Aquinas".
          for (var j = i + 1; j <= i + 3 && j < words.length; j++) {
            if (_saying.contains(words[j])) break;
            if (named.contains(j)) {
              take(i - 1, -1);
              break;
            }
          }
      }
    }
    return beside;
  }

  static List<String> _words(String text) => text
      .toLowerCase()
      .split(RegExp(r"[^a-z0-9']+"))
      .where((w) => w.isNotEmpty)
      .toList();

  /// The author [word] names, whether or not it is a possessive: "Luther's"
  /// as well as "Luther".
  String? _authorNamed(String word) =>
      _authorTokens[word] ??
      (word.endsWith("'s")
          ? _authorTokens[word.substring(0, word.length - 2)]
          : word.endsWith("'")
              ? _authorTokens[word.substring(0, word.length - 1)]
              : null);

  /// Whether [word], in a question of [tokens], names a person whose answer it
  /// wants, rather than a church, a tradition or something people also say.
  bool _namesPerson(String word, Set<String> tokens) {
    final author = _authorNamed(word);
    if (author == null) return false;
    final name = word.replaceFirst(RegExp(r"'s?$"), '');
    if (_notAPerson.contains(name) || _traditionTokens.containsKey(name)) {
      return false;
    }
    return !_notAPersonAlone.contains(name) ||
        _tokenise(author).any((t) => t != name && tokens.contains(t));
  }

  static List<String> _tokenise(String text) => text
      .toLowerCase()
      .split(RegExp(r"[^a-z0-9']+"))
      .where((t) => t.length > 2 && !_stopwords.contains(t))
      .toList();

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

  /// Resolve whatever [query] names. Returns empty when it names nothing,
  /// which is the common case and must stay cheap.
  RecognisedEntities recognise(String query) {
    final tokens = _tokenise(query).toSet();
    if (tokens.isEmpty) return const RecognisedEntities();

    final traditionIds = <int>{};
    final labels = <String>[];
    final nameWords = <String>{};

    // Whose answer the question wants, when it names a person. Everything else
    // it seems to name is then its subject, and brings nobody else's works in,
    // unless it is set beside them ([_besideAuthor]).
    final words = _words(query);
    final people = {
      for (final token in tokens)
        if (_namesPerson(token, tokens)) _authorNamed(token)!,
    };
    final beside = people.isEmpty
        ? null
        : _besideAuthor(words, {
            // Every word of the name: "Ignatius of Antioch and…".
            for (var i = 0; i < words.length; i++)
              if (tokens.contains(words[i]) &&
                  people.contains(_authorNamed(words[i])))
                i,
          });
    bool isVoice(String token) => beside == null || beside.contains(token);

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
    for (final token in tokens) {
      final author = _authorNamed(token);
      if (author == null) continue;
      final person = people.contains(author);
      if (!person && !isVoice(token)) continue;
      nameWords.addAll([token, token.split("'").first]);
      if (!labels.contains(author)) {
        sourceIds.addAll(_authorSources[author]!);
        labels.add(author);
      }
      if (person && !authors.contains(author)) {
        authors.add(author);
        authorSourceIds.addAll(_authorSources[author]!);
      }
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
    final hits = <int, int>{};
    final withDistinctive = <int>{};
    for (final token in tokens) {
      final candidates = _sourceTokens[token];
      if (candidates == null || !isVoice(token)) continue;
      if (candidates.length <= _distinctiveWorkThreshold) {
        withDistinctive.addAll(candidates);
      }
      for (final id in candidates) {
        hits[id] = (hits[id] ?? 0) + 1;
      }
    }

    final namedWorks = <int>{};
    for (final entry in hits.entries) {
      final total = _sourceTokenCounts[entry.key] ?? 0;
      if (total == 0 || entry.value < _minTokensNamingWork) continue;
      if (entry.value >= total ||
          entry.value >= total * _minTitleFraction ||
          withDistinctive.contains(entry.key)) {
        namedWorks.add(entry.key);
      }
    }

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
