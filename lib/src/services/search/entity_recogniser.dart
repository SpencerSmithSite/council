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

  /// The words of [question] that name it, empty when it isn't named.
  Set<String> namedBy(List<String> question) {
    final found = <String>{};
    for (final name in names) {
      for (var at = 0; at + name.length <= question.length; at++) {
        var same = true;
        for (var i = 0; same && i < name.length; i++) {
          same = _plain(question[at + i]) == name[i];
        }
        if (same) found.addAll(question.sublist(at, at + name.length));
      }
    }
    return found;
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

  const RecognisedEntities({
    this.sourceIds = const {},
    this.traditionIds = const {},
    this.labels = const [],
    this.nameWords = const {},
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

  /// Resolve whatever [query] names. Returns empty when it names nothing,
  /// which is the common case and must stay cheap.
  RecognisedEntities recognise(String query) {
    final words = _tokenise(query);
    final tokens = words.toSet();
    if (tokens.isEmpty) return const RecognisedEntities();

    final traditionIds = <int>{};
    final labels = <String>[];
    final nameWords = <String>{};

    // A name given in full wins its words: "Eastern Catholic" is one
    // tradition, not Eastern Orthodox plus Catholic.
    final unclaimed = {...tokens};
    for (final MapEntry(key: id, value: words) in _traditionPhrases.entries) {
      if (tokens.containsAll(words)) {
        unclaimed.removeAll(words);
        nameWords.addAll(words);
        if (traditionIds.add(id)) labels.add(_traditionNames[id]!);
      }
    }

    for (final token in unclaimed) {
      final id = _traditionTokens[token];
      if (id != null) {
        nameWords.add(token);
        if (traditionIds.add(id)) labels.add(_traditionNames[id]!);
      }
    }

    // Authors first: naming one scopes to everything they wrote.
    final sourceIds = <int>{};
    for (final token in tokens) {
      final author = _authorTokens[token];
      if (author == null) continue;
      nameWords.add(token);
      if (!labels.contains(author)) {
        sourceIds.addAll(_authorSources[author]!);
        labels.add(author);
      }
    }
    for (final bible in _bibles) {
      final named = bible.namedBy(words);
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
    );
  }
}
