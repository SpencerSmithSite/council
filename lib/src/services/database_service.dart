import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'search/entity_recogniser.dart';
import 'search/hybrid_ranker.dart';
import 'search/library_scope.dart';
import 'search/ask_quote_check.dart';
import 'search/pasted_text.dart';
import 'search/quote_check.dart';
import 'search/semantic_search.dart';
import 'search/search_spelling.dart';
import 'search/spelling_index.dart';
import 'packs/pack_service.dart';
import 'scripture_reference.dart';
import 'verse_numbers.dart';

class DatabaseService {
  /// Optional semantic retrieval. Injected rather than constructed here so the
  /// unit suite never pulls in the native plugin, and so an app on a device
  /// that cannot run the model degrades to lexical search instead of failing.
  SemanticSearch? semantic;

  /// Lazily built on first scoped search — it reads every source row, which is
  /// wasted work for a session that never asks a scoped question.
  ///
  /// The *future* is cached, not the value. `_recogniser ??= await load()`
  /// assigns only after the await, so two scoped questions asked close together
  /// both read the whole sources table; holding the future means the second one
  /// waits on the first.
  Future<EntityRecogniser>? _recogniserLoad;

  Future<EntityRecogniser> get recogniser {
    return _recogniserLoad ??= EntityRecogniser.load(database)
        // A failed load must not be cached, or one transient error leaves every
        // later scoped question answering from the same failure.
        .onError<Object>((error, stack) {
      _recogniserLoad = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  /// Forget the recogniser, so the next scoped question is answered against the
  /// content that is actually installed.
  ///
  /// It holds a snapshot of the sources and traditions table, taken once and
  /// never refreshed. A reader who installed "Augustine of Hippo" mid-session and
  /// then asked "what did Augustine say about grace?" got an empty scope and an
  /// unscoped search — the very bug the scoping code exists to fix — until the
  /// app was restarted.
  void invalidateRecogniser() {
    _recogniserLoad = null;
    _contentChanges++;
    _lastScope = null;
  }

  /// Counts [invalidateRecogniser], so a scope read before a change to the
  /// library isn't kept after it.
  int _contentChanges = 0;

  /// The units the last scoped question's scope admits. A reader who has
  /// chosen what Ask searches asks one question after another inside the same
  /// scope, and it can be most of the library.
  ({RecognisedEntities scope, Set<int> units})? _lastScope;

  /// Bumped when the bundled corpus changes, so an installed copy of an older
  /// database is replaced rather than kept forever.
  ///
  /// This governs the database that ships *inside the binary*, and nothing
  /// else. It can only change with a release, because the file it describes
  /// can only change with a release.
  static const int corpusVersion = 17;

  /// Which assignment of row ids the bundled database belongs to.
  ///
  /// Downloadable packs are gated on this rather than on [corpusVersion]. The
  /// two used to be the same number, and that made every corpus correction
  /// wait for an app release — the app refused any catalogue whose version
  /// differed from its own, so republished text could not reach a reader who
  /// had not updated. The real requirement is narrower: a pack must not carry
  /// an id that already means something else here. A rebuild that only appends
  /// satisfies that against every app built since the last renumbering, and
  /// `tools/build_packs.py` proves it per build rather than trusting anyone to
  /// remember. Only a rebuild that genuinely reassigns ids advances this — or
  /// one that reshapes a table a pack carries, since the merge copies columns
  /// by position. Space 2 was that: `traditions` gained four columns with the
  /// branch taxonomy, and an app on space 1 would refuse every new fragment.
  /// Space 3 corrected the text of 385 settled sources where they stand
  /// (`tools/correct_in_place.py`): the ids kept their meaning, so readers'
  /// annotations stay put, but their text changed under them. Space 4 is the
  /// same kind of change: misprints corrected in the five catechisms
  /// (`tools/apply_errata.py`). Space 5 is that again: the text of 37
  /// published works, the Geneva Bible and Malachi 4 corrected in place, 30
  /// passages that weren't the works' own gone, and one work moved to Clement
  /// of Alexandria's pack.
  static const int idSpace = 5;

  /// The embedding model this build encodes queries with.
  ///
  /// Compared against the pack manifest's `embeddingModel` before a fragment's
  /// vectors are trusted. The two must match: similarity between vectors from
  /// different models is noise, and nothing else in the pipeline would notice —
  /// counts and checksums stay correct while retrieval quietly degrades.
  ///
  /// Changing this means re-embedding the whole corpus, so it is deliberately
  /// a constant rather than something derived at runtime.
  static const String embeddingModel = 'all-MiniLM-L6-v2-int8-384';

  Database? _database;

  /// Initialize database from bundled asset
  Future<void> initialize({int? migrationIdSpace}) async {
    // A path_provider directory rather than sqflite's getDatabasesPath(): under
    // the FFI factory (used so a bundled FTS5-enabled SQLite is available on
    // every platform) getDatabasesPath() is not a reliable writable location on
    // Android, whereas the application-support directory always is.
    final databasesPath = (await getApplicationSupportDirectory()).path;
    final dbPath = p.join(databasesPath, 'theology.db');
    final stampPath = p.join(databasesPath, 'theology.corpus-version');
    final spaceStamp = File(p.join(databasesPath, 'theology.id-space'));

    // Reinstall when absent or stale. Without the version check, users who
    // already ran the app would keep the old corpus forever.
    final stamp = File(stampPath);
    final installedVersion =
        await stamp.exists() ? int.tryParse(await stamp.readAsString()) : null;

    final expectedSpace = migrationIdSpace ?? idSpace;
    final installedSpace = await spaceStamp.exists()
        ? int.tryParse(await spaceStamp.readAsString())
        : null;
    if (!await File(dbPath).exists() ||
        installedVersion != corpusVersion ||
        (migrationIdSpace != null && installedSpace != migrationIdSpace)) {
      await _reinstall(dbPath, stamp);
    }
    if (installedSpace != expectedSpace) {
      await spaceStamp.writeAsString('$expectedSpace', flush: true);
    }

    // Writable, unlike every earlier version of this app. Content packs merge
    // downloaded sources into these same tables, so the corpus is no longer
    // purely a read-only shipped artefact.
    _database = await openDatabase(dbPath);
    await PackService.createTables(_database!);
    await _database!.transaction((txn) => SpellingIndex.prepare(txn));
  }

  /// Reinstalling the bundled corpus discards any packs the user downloaded.
  ///
  /// The stamp is written *after* the copy so that a crash midway leaves the
  /// app looking un-installed and retrying, rather than looking current while
  /// holding a half-written database.
  Future<void> _reinstall(String dbPath, File stamp) async {
    await deleteDatabase(dbPath);
    await _copyDatabaseFromAsset(dbPath);
    await stamp.writeAsString('$corpusVersion');
  }

  /// Unpack the bundled database into device storage.
  ///
  /// The asset ships gzipped: the corpus is ~95 MB of patristic text, which
  /// compresses to ~39 MB. That keeps the download and the repository within
  /// sane limits at the cost of a one-off decompression on first launch.
  Future<void> _copyDatabaseFromAsset(String dbPath) async {
    // Create parent directory if needed
    final parent = p.dirname(dbPath);
    await Directory(parent).create(recursive: true);

    final data = await rootBundle.load('assets/theology.db.gz');
    final compressed = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final bytes = gzip.decode(compressed);
    await File(dbPath).writeAsBytes(bytes, flush: true);
  }
  
  /// Get database instance
  Database get database {
    if (_database == null) {
      throw StateError('Database not initialized. Call initialize() first.');
    }
    return _database!;
  }

  /// Read the corpus from a database the caller opened.
  ///
  /// Lets a screen be driven against a handful of rows in memory, instead of
  /// against the bundled 400 MB asset that [initialize] installs.
  @visibleForTesting
  void useForTesting(Database db) => _database = db;
  
  /// Build an FTS5 MATCH expression from natural-language input.
  ///
  /// Terms are joined with OR, not juxtaposed. FTS5 reads "a b" as an implicit
  /// AND, so a question phrased as a sentence required *every* word — "what",
  /// "did", "the" included — to appear in a single passage. Against the real
  /// index that matched **zero** units for "What did the Council of Trent
  /// decree about justification?", where the OR form matches 1,423. Ranking
  /// already rewards passages containing more of the rarer terms, so OR gives
  /// up nothing in precision.
  ///
  /// Short words are dropped for the same reason: noise in the match, nothing
  /// in the ranking.
  ///
  /// Stopwords are dropped because of what the `*` costs. Every term is a
  /// prefix match, and `the*` matches most of the index — so a question
  /// phrased as a sentence asked FTS5 to rank a large fraction of the corpus
  /// in order to return six passages. That was survivable at 123 M characters
  /// and stopped being survivable at 453 M: a scoped question — where the
  /// filter admits one source in 638, so the scan runs a long way down the
  /// ranking before finding anything — went from about a second to over
  /// thirty. Dropping them costs nothing in precision, since a passage was
  /// never going to be worth returning because it contains "about".
  static const Set<String> _ftsStopwords = {
    'the', 'and', 'for', 'are', 'but', 'not', 'you', 'all', 'any', 'can',
    'has', 'had', 'have', 'was', 'were', 'what', 'when', 'where', 'which',
    'who', 'whom', 'why', 'how', 'did', 'does', 'about', 'from', 'into',
    'that', 'this', 'these', 'those', 'with', 'without', 'they', 'them',
    'their', 'there', 'then', 'than', 'his', 'her', 'its', 'our', 'your',
    'say', 'said', 'says', 'tell', 'teach', 'believe', 'mean', 'means',
    'between', 'differences', 'difference',
  };

  static String ftsMatchQuery(String query) => _orMatch(_ftsTerms(query));

  /// The words [ftsMatchQuery] searches for, unquoted.
  static List<String> _ftsTerms(String query) {
    final words = SearchSpelling.normalize(query)
        // Letters and digits in any script survive; everything else separates.
        // `\w` cannot do this job — Dart's is ASCII-only, so it deleted the
        // letters of exactly the words this corpus is most particular about.
        // "Küng" came out as "K ng" and then vanished under the length filter
        // below, leaving an empty match and a full-corpus LIKE scan behind it;
        // "Grégoire" came out as "goire", which matches nothing and scanned
        // anyway; "Νίκαια" and "ὁμοούσιος" disappeared entirely. FTS5 itself was
        // never the problem: its unicode61 tokenizer indexes Greek happily and
        // folds diacritics, so "gregoire" finds Grégoire once the letters
        // actually reach it.
        .replaceAll(RegExp(r'[^\p{L}\p{N}_\s]', unicode: true), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.length > 2)
        .toList();

    final terms = words.where((t) => !_ftsStopwords.contains(t.toLowerCase()));

    // A question made entirely of stopwords ("what are these about?") would
    // otherwise match nothing at all, which is worse than matching too much.
    return terms.isEmpty ? words : terms.toList();
  }

  /// The most words a query may have for the whole of it to be tried as an
  /// exact phrase. Famous lines are far shorter; a pasted paragraph is not
  /// going to appear verbatim, and is not worth a phrase scan.
  static const int phraseMaxWords = 64;

  /// The most distinct terms [nearMatchQuery] will ask to appear together.
  static const int nearMaxTerms = 16;

  /// Characters that open or close a quoted phrase: the straight quote and the
  /// curly ones iOS and macOS type in its place.
  static const Set<int> _quoteMarks = {0x22, 0x201C, 0x201D, 0x201E};

  /// Runs of letters and digits: how many words a phrase has, for the limits
  /// above. Close to how FTS5's tokenizer splits, but only used for counting.
  static final RegExp _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

  /// The FTS5 expression for the exact phrase the reader typed, or empty when
  /// there is none to try.
  ///
  /// Search ranks by bm25 over the OR of the query's words, so a famous line
  /// made of common words sinks: "made man that we might be made God" ranked
  /// Athanasius below the top 40 against the full library, because every
  /// sermon that says "God" and "made" often enough outscores the one passage
  /// with the words in order. [search] puts phrase matches first.
  ///
  /// Text the reader put in quotes ("…" or “…”) is the phrase, one per quoted
  /// part. Otherwise the whole query is, when it has 2 to [phraseMaxWords]
  /// words: a single word is already what the OR query matches.
  ///
  /// The text goes to FTS5 as typed, inside one quoted string, so the
  /// tokenizer splits it exactly as it split the corpus: stopwords, short
  /// words, apostrophes and combining accents included. Inside the string only
  /// a quote is special, and it is written doubled.
  static String phraseMatchQuery(String query) {
    final quoted = <String>[];
    final buffer = StringBuffer();
    var inQuote = false;
    var sawQuote = false;
    for (final rune in query.runes) {
      if (_quoteMarks.contains(rune)) {
        sawQuote = true;
        if (inQuote) quoted.add(buffer.toString());
        buffer.clear();
        inQuote = !inQuote;
      } else if (inQuote) {
        buffer.writeCharCode(rune);
      }
    }

    var phrases = [
      for (final q in quoted)
        if (_word.hasMatch(q)) q,
    ];
    if (!sawQuote || phrases.isEmpty) {
      final words = _word.allMatches(query).length;
      phrases = words >= 2 && words <= phraseMaxWords ? [query] : const [];
    }
    return phrases.map((p) => '"${p.replaceAll('"', '""')}"').join(' OR ');
  }

  /// The FTS5 expression asking for every search term within a few words of
  /// the others, or empty when the query has fewer than 2 distinct terms (or
  /// more than [nearMaxTerms]).
  ///
  /// The near-miss of [phraseMatchQuery]: a line quoted from memory with a
  /// word changed or a stopword out of place, or a question whose key words
  /// a passage uses together ("chief end of man is to glorify God" finds the
  /// Westminster catechisms here, where the exact wording is in Spurgeon). The
  /// window grows with the number of terms, leaving room for the stopwords
  /// and short words [ftsMatchQuery] drops between them.
  static String nearMatchQuery(String query) {
    final seen = <String>{};
    final terms = [
      for (final t in _ftsTerms(query))
        if (seen.add(t.toLowerCase())) t,
    ];
    if (terms.length < 2 || terms.length > nearMaxTerms) return '';
    return 'NEAR(${terms.map(_prefixTerm).join(' ')}, ${terms.length + 6})';
  }

  /// The most distinct terms [proximityMatchQuery] pairs up.
  static const int proximityMaxTerms = 8;

  /// How far apart, in words, [proximityMatchQuery] lets a pair be. Always
  /// below the smallest window [nearMatchQuery] writes (8, for two terms),
  /// which is how the golden test tells the two queries apart.
  static const int proximityWindow = 4;

  /// How far along the question a term looks for its partners: each term is
  /// paired with the next [proximityReach] terms.
  static const int proximityReach = 2;

  /// The FTS5 expression asking for any two of [terms] within
  /// [proximityWindow] words of each other, or empty for fewer than two
  /// distinct terms.
  ///
  /// Ask's fourth ranking (`HybridRanker.fuse`'s `proximity`). A question
  /// that paraphrases a line keeps some of its words together even when it
  /// changes the rest: "What does Augustine mean when he says our heart is
  /// restless?" holds "heart" and "restless" a word apart, as *Confessions*
  /// I.1 does ("our hearts are restless until they rest in You"), and
  /// [nearMatchQuery], which needs every term, fails as soon as the question
  /// adds a word the line lacks ("being", "God"). The OR ranking, meanwhile,
  /// scores the passage below letters that say "heart" often and "restless"
  /// once. Pairing each term with the next [proximityReach] after it, rather
  /// than with every other, keeps the expression short (at most 13 groups)
  /// and follows the order the reader remembered the words in.
  static String proximityMatchQuery(List<String> terms) {
    final seen = <String>{};
    final distinct = [
      for (final t in terms)
        if (seen.add(t.toLowerCase())) t,
    ].take(proximityMaxTerms).toList();
    if (distinct.length < 2) return '';
    final groups = <String>[];
    for (var i = 0; i < distinct.length; i++) {
      for (var j = i + 1; j <= i + proximityReach && j < distinct.length; j++) {
        groups.add('NEAR(${_prefixTerm(distinct[i])} '
            '${_prefixTerm(distinct[j])}, $proximityWindow)');
      }
    }
    return groups.join(' OR ');
  }

  /// The words Ask searches for inside a scope the question named: the
  /// [ftsMatchQuery] terms, less the ones that named an author or tradition
  /// ([RecognisedEntities.nameWords]). All of them when that would leave
  /// none ("Tell me about Augustine").
  static List<String> scopedTerms(String query, RecognisedEntities named) {
    final terms = _ftsTerms(query);
    if (named.nameWords.isEmpty) return terms;
    final kept = [
      for (final t in terms)
        if (!named.nameWords.contains(t.toLowerCase())) t,
    ];
    return kept.isEmpty ? terms : kept;
  }

  /// The OR expression for [terms], as [ftsMatchQuery] writes it.
  static String _orMatch(List<String> terms) =>
      terms.map(_prefixTerm).join(' OR ');

  /// One FTS5 prefix term, quoted.
  ///
  /// The quoting is not decoration. A bareword that happens to spell an FTS5
  /// operator is parsed as one, and the fallback directly above hands back the
  /// reader's words *as typed* — so "WHY NOT", two stopwords in either case,
  /// became `WHY* OR NOT*`, which is a syntax error rather than a search. The
  /// exception surfaced from `rawQuery`, and in the Read tab, whose search has no
  /// catch at all, it left the spinner turning for good.
  ///
  /// Inside a quoted string FTS5 reads those words as text. A literal quote is
  /// written by doubling it.
  static String _prefixTerm(String word) =>
      '"${word.replaceAll('"', '""')}"*';

  /// Search content with FTS5 full-text search.
  ///
  /// Three FTS5 queries, best first, each filling the list until it holds
  /// [limit] rows: the exact phrase ([phraseMatchQuery]), then every term
  /// close together ([nearMatchQuery]), then any term ([ftsMatchQuery]). A row
  /// an earlier query found keeps its place and its `rank`. Each runs only
  /// while there is room, so a phrase with 40 matches costs one query. LIKE
  /// runs when none of them finds anything.
  ///
  /// Every retrieval query here ends its ORDER BY with `cu.id`. bm25 ties are
  /// real (a Genesis or Psalm query has several), and without a tie-breaker the
  /// order of tied rows is whatever the SQLite build's scan happens to produce,
  /// which the native Apple app, on the system SQLite, is free to do
  /// differently. `shared/golden/search` holds both apps to the same order.
  ///
  /// With [within], every query is kept inside that author's or work's
  /// sources, and nothing outside them is ever returned.
  Future<List<Map<String, dynamic>>> search(String query,
      {int limit = 20, LibraryScope? within}) async {
    final ftsTerms = ftsMatchQuery(query);
    if (ftsTerms.isEmpty) {
      return _searchLike(query, limit: limit, within: within);
    }
    final filter = _sourceFilter(within?.sourceIds);

    final results = <Map<String, dynamic>>[];
    final seen = <int>{};
    for (final match in [
      phraseMatchQuery(query),
      nearMatchQuery(query),
      ftsTerms,
    ]) {
      if (match.isEmpty || results.length >= limit) continue;
      for (final row in await _searchFts(match, filter,
          limit: limit, literalFirst: match == phraseMatchQuery(query))) {
        if (seen.add(row['id'] as int)) results.add(row);
      }
    }

    // If FTS5 returns no results, fall back to LIKE search
    if (results.isEmpty) {
      return await _searchLike(query, limit: limit, within: within);
    }

    return results.length > limit ? results.sublist(0, limit) : results;
  }

  /// One FTS5 query, best bm25 first, inside [filter] when it has one.
  Future<List<Map<String, dynamic>>> _searchFts(
      String match, ({String sql, List<Object?> args}) filter,
      {required int limit, bool literalFirst = false}) async {
    Future<List<Map<String, dynamic>>> run(String table, String expression) =>
        database.rawQuery('''
      SELECT $_contentUnitColumns, fts.rank
      FROM $table fts
      JOIN content_units cu ON fts.rowid = cu.id
      JOIN sources s ON cu.source_id = s.id
      LEFT JOIN traditions t ON s.tradition_id = t.id
      LEFT JOIN source_types st ON s.source_type_id = st.id
      WHERE $table MATCH ?${filter.sql}
      ORDER BY fts.rank, cu.id
      LIMIT ?
    ''', [expression, ...filter.args, limit]);
    final original = await run('content_fts', match);
    final folded = SearchSpelling.normalize(match);
    final rankings = [original];
    if (folded != match) rankings.add(await run('content_fts', folded));
    final variantMatch = SearchSpelling.variantMatch(folded);
    if (variantMatch != null &&
        await SpellingIndex.exists(database) &&
        (await database.rawQuery('SELECT rowid FROM spelling_fts LIMIT 1'))
            .isNotEmpty) {
      rankings.add(await run('spelling_fts', variantMatch));
    }
    if (literalFirst && rankings.length > 1) {
      final seen = <int>{};
      return [
        for (final row in [
          ...original,
          ...SpellingIndex.fuse(rankings.sublist(1), limit)
        ])
          if (seen.add(row['id'] as int)) row
      ].take(limit).toList();
    }
    return SpellingIndex.fuse(rankings, limit);
  }
  
  /// Fallback LIKE search, for a query FTS5 found nothing for.
  ///
  /// Unindexed by nature, so it reads the corpus, and that is the reason the two
  /// guards below matter more than they look: this is the most expensive query in
  /// the app and sqflite runs it on the one queue everything else waits behind.
  Future<List<Map<String, dynamic>>> _searchLike(String query,
      {int limit = 20, LibraryScope? within}) async {
    final needle = query.trim();
    // An empty query is not a search for everything. Without this it becomes
    // LIKE '%%', which matches every unit in the corpus and hands back the first
    // `limit` of them as though they had been found.
    if (needle.isEmpty) return const [];

    final filter = _sourceFilter(within?.sourceIds);
    final results = await database.rawQuery('''
      SELECT $_contentUnitColumns
      FROM content_units cu
      JOIN sources s ON cu.source_id = s.id
      LEFT JOIN traditions t ON s.tradition_id = t.id
      LEFT JOIN source_types st ON s.source_type_id = st.id
      WHERE cu.content LIKE ? ESCAPE '\\'${filter.sql}
      ORDER BY cu.sequence, cu.id
      LIMIT ?
    ''', ['%${escapeLike(needle)}%', ...filter.args, limit]);

    return results;
  }

  /// Escape the two characters LIKE reads as wildcards.
  ///
  /// Searching for "100%" otherwise asks for the whole library: `%100%%` matches
  /// every unit there is, and forty arbitrary passages come back looking like
  /// results. `_` is the single-character wildcard and does the same in
  /// miniature — a reader searching `__init__` or a bare `_` got the same thing.
  @visibleForTesting
  static String escapeLike(String value) => value
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');
  
  /// Search by tags for better RAG retrieval
  ///
  /// Nearly every tagged unit matches exactly one tag, so `tag_matches` alone
  /// ties almost everything and `cu.id` decides which units survive the limit.
  ///
  /// [within] keeps the units to a scope, chosen or named in the question.
  Future<List<Map<String, dynamic>>> searchByTags(List<String> tags,
      {int limit = 20, RecognisedEntities? within}) async {
    final placeholders = tags.map((_) => '?').join(',');
    final filter = _scopeFilter(within);
    final results = await database.rawQuery('''
      SELECT $_contentUnitColumns, COUNT(ct.tag_id) as tag_matches
      FROM content_units cu
      JOIN content_tags ct ON cu.id = ct.content_unit_id
      JOIN tags tg ON ct.tag_id = tg.id
      JOIN sources s ON cu.source_id = s.id
      LEFT JOIN traditions t ON s.tradition_id = t.id
      LEFT JOIN source_types st ON s.source_type_id = st.id
      WHERE tg.slug IN ($placeholders)${filter.sql}
      GROUP BY cu.id
      ORDER BY tag_matches DESC, cu.id
      LIMIT ?
    ''', [
      ...tags.map((t) => t.toLowerCase().replaceAll(' ', '-')),
      ...filter.args,
      limit,
    ]);
    
    return results;
  }
  
  /// Guarantee that every tradition the question named is actually present.
  ///
  /// Only acts when the question named more than one — a question about a
  /// single tradition should be answered from it, and one that named none has
  /// no comparison to balance.
  Future<List<Map<String, dynamic>>> _ensureNamedTraditions(
    String scopedMatch,
    RecognisedEntities scope,
    List<Map<String, dynamic>> selected,
    int limit,
  ) async {
    if (scope.traditionIds.length < 2) return selected;

    final names = await _traditionNames(scope.traditionIds);
    final present = selected.map((r) => r['tradition'] as String?).toSet();
    final missing = names.entries.where((e) => !present.contains(e.value));
    if (missing.isEmpty) return selected;

    final result = [...selected];
    for (final entry in missing) {
      final rows = await _searchScoped(
        scopedMatch,
        RecognisedEntities(traditionIds: {entry.key}),
        limit: 2,
      );
      if (rows.isEmpty) continue;

      // Displace the lowest-ranked passage from whichever tradition is most
      // over-represented, so the comparison gains a voice without the answer
      // growing or a thinly-represented tradition losing its only one.
      final counts = <String?, int>{};
      for (final row in result) {
        final t = row['tradition'] as String?;
        counts[t] = (counts[t] ?? 0) + 1;
      }
      final crowded = counts.entries
          .reduce((a, b) => a.value >= b.value ? a : b)
          .key;

      final victim = result.lastIndexWhere((r) => r['tradition'] == crowded);
      if (result.length >= limit && victim >= 0) {
        result[victim] = rows.first;
      } else if (result.length < limit) {
        result.add(rows.first);
      }
    }
    return result;
  }

  Future<Map<int, String>> _traditionNames(Set<int> ids) async {
    if (ids.isEmpty) return const {};
    final marks = List.filled(ids.length, '?').join(',');
    final rows = await database.rawQuery(
      'SELECT id, name FROM traditions WHERE id IN ($marks)', ids.toList());
    return {
      for (final row in rows) row['id'] as int: row['name'] as String,
    };
  }

  /// An FTS5 [match] restricted to particular sources or traditions; nothing
  /// when the expression is empty.
  Future<List<Map<String, dynamic>>> _searchScoped(
    String match,
    RecognisedEntities scope, {
    int limit = 20,
  }) async {
    if (match.isEmpty || scope.isEmpty) return const [];
    return _searchFts(match, _scopeFilter(scope), limit: limit);
  }

  /// ` AND (…)` for a scope and its arguments, or nothing for no scope.
  ///
  /// Sources OR traditions: naming both ("what does the Belgic Confession
  /// say, and Reformed teaching generally") should widen the scope, not demand
  /// a passage satisfy both at once.
  static ({String sql, List<Object?> args}) _scopeFilter(
      RecognisedEntities? scope) {
    if (scope == null) return (sql: '', args: const []);
    // An empty scope admits nothing, rather than everything.
    if (scope.isEmpty) return (sql: '\n  AND 0', args: const []);
    String marks(Set<int> ids) => List.filled(ids.length, '?').join(',');
    final clauses = [
      if (scope.sourceIds.isNotEmpty) 's.id IN (${marks(scope.sourceIds)})',
      if (scope.traditionIds.isNotEmpty)
        's.tradition_id IN (${marks(scope.traditionIds)})',
    ];
    return (
      sql: '\n  AND (${clauses.join(' OR ')})',
      args: [...scope.sourceIds, ...scope.traditionIds],
    );
  }

  /// Told the order [searchForRAG] fused its rankings into, so the recorder of
  /// the search fixture can check what it wrote down against what was used.
  @visibleForTesting
  void Function(List<int> unitIds)? onFused;

  /// The authors a question named who have works on the device, and so the only
  /// ones [searchForRAG] answers it from.
  Future<List<String>> authorsAnswering(String query) async {
    final named = (await _pastedIn(query)).named;
    return await _holdsUnits(named.authorSourceIds) ? named.authors : const [];
  }

  /// The Bibles a question asks that are on the device, as a sentence names
  /// them ("the Darby Translation"). It is answered from them in the same way.
  Future<List<String>> biblesAnswering(String query) async =>
      _biblesAmong((await _pastedIn(query)).named.sourceIds);

  static const String _bibleTitle = 'The Holy Bible: ';

  /// Brenton's, which is a Bible though its title doesn't begin as theirs do.
  static const String _septuagint = 'The Septuagint';

  Future<List<String>> _biblesAmong(Set<int> sourceIds) async {
    if (sourceIds.isEmpty) return const [];
    final marks = List.filled(sourceIds.length, '?').join(',');
    final rows = await database.rawQuery(
        'SELECT title FROM sources WHERE id IN ($marks) '
        'AND (substr(title, 1, ?) = ? OR substr(title, 1, ?) = ?) AND EXISTS '
        '(SELECT 1 FROM content_units WHERE source_id = sources.id) '
        'ORDER BY id',
        [
          ...sourceIds,
          for (final start in const [_bibleTitle, _septuagint]) ...[
            start.length,
            start,
          ],
        ]);
    return [for (final row in rows) _bibleNamed(row['title'] as String)];
  }

  static String _bibleNamed(String title) {
    if (title.startsWith(_septuagint)) return 'the ${title.substring(4)}';
    final name = title.substring(_bibleTitle.length);
    // "Young's Literal Translation" has its article already.
    return RegExp("^\\S+['\u2019]s ").hasMatch(name) ? name : 'the $name';
  }

  /// Whether any of [sourceIds] has text on the device, whatever it says.
  Future<bool> _holdsUnits(Set<int> sourceIds) async {
    if (sourceIds.isEmpty) return false;
    final marks = List.filled(sourceIds.length, '?').join(',');
    final rows = await database.rawQuery(
      'SELECT 1 FROM content_units WHERE source_id IN ($marks) LIMIT 1',
      sourceIds.toList());
    return rows.isNotEmpty;
  }

  /// Combined search: FTS5 + tag-based for best RAG results
  ///
  /// [within] is the reader's own choice of author or work, and unlike a scope
  /// read from the question it is a hard limit: nothing outside it is
  /// searched, and a thin result stays thin rather than falling back to the
  /// whole library. A question naming works inside it ("what does the
  /// Institutes say…" while kept to Calvin) narrows it further.
  ///
  /// A scope the question names holds for every ranking alike, so that "what
  /// did Augustine say about baptism?" is answered from Augustine. The whole
  /// library answers only when none of them finds anything in it, and never in
  /// place of an author or a Bible the question named that is on the device:
  /// then nothing found is the answer ([authorsAnswering], [biblesAnswering]).
  Future<List<Map<String, dynamic>>> searchForRAG(String query,
      {int limit = 5, LibraryScope? within}) async {
    // When a question names an author, work or tradition, that is a constraint
    // rather than another term to match. Without this, "what did Aquinas say
    // about Mary?" ranks passages about Mary by whoever wrote most about her,
    // and a question about the Council of Trent returns Carthage and Nicaea.
    // Only the reader's own words name anybody, not a passage they pasted.
    final pasted = await _pastedIn(query, within);
    final recognised = pasted.named;
    final scope = within == null ? recognised : narrow(recognised, within);

    // A passage asked of a Bible that hasn't got it is answered by saying so,
    // not from the rest of that Bible or in another's words.
    if (await _passageNotIn(pasted.asked, recognised, within) != null) {
      return const [];
    }

    // Inside a scope, the words that named it are left out of the search:
    // the scope already says "Augustine", and as a search term inside his
    // works it ranks the letters addressed to him above what he wrote.
    final terms = scopedTerms(query, recognised);
    final scopedMatch = _orMatch(terms);

    // Which words and which scope the proximity ranking uses: the ones the
    // lexical ranking it is fused with ended up using.
    var proximityTerms = terms;
    RecognisedEntities? proximityScope = scope;

    final scoped = within != null || scope.isNotEmpty;
    var ftsResults = scoped
        ? await _searchScoped(scopedMatch, scope, limit: limit * 4)
        : await search(query, limit: limit * 2);

    // Extract potential tags from query, and the units that carry them.
    final queryTags = extractTags(query);
    Future<List<Map<String, dynamic>>> tagged(RecognisedEntities? inside) async =>
        queryTags.isEmpty
            ? const []
            : await searchByTags(queryTags, limit: limit, within: inside);
    var tagResults = await tagged(scoped ? scope : null);

    // Semantic ranking, when the model is available. This is what lets a
    // question be answered by passages that share its meaning but not its
    // words — "how is a person saved?" against confessional language about
    // justification, which lexical search structurally cannot reach.
    Future<List<int>> meaning(Set<int>? allowed) async =>
        await semantic?.rankedUnits(query,
            limit: limit * 4, allowedUnitIds: allowed) ??
        const [];
    var semanticUnits = await meaning(
        scoped && semantic != null ? await _unitsInScope(scope) : null);

    // A named scope should narrow the answer, not empty it, so where it holds
    // nothing for the question the whole library answers: a tradition none of
    // whose works is on the device, say. Not so a chosen one: an empty answer
    // from Calvin is the honest one when the reader asked for only Calvin, and
    // as honest when they asked it by naming him, or a Bible (Captain,
    // 2026-12-25).
    final authorAnswers =
        within == null && await _holdsUnits(scope.authorSourceIds);
    final bibles = within == null && scope.bibles.isNotEmpty
        ? await _biblesAmong(scope.sourceIds)
        : const <String>[];
    if (scoped &&
        within == null &&
        ftsResults.isEmpty &&
        tagResults.isEmpty &&
        semanticUnits.isEmpty &&
        !authorAnswers &&
        bibles.isEmpty) {
      ftsResults = await search(query, limit: limit * 2);
      tagResults = await tagged(null);
      semanticUnits = await meaning(null);
      proximityScope = null;
    }
    if (!scoped) proximityScope = null;
    if (proximityScope == null) proximityTerms = _ftsTerms(query);

    // Passages holding two of the question's words close together: what
    // finds the line a question paraphrases ([proximityMatchQuery]).
    final proximityMatch = proximityMatchQuery(proximityTerms);
    final proximityResults = proximityMatch.isEmpty
        ? const <Map<String, dynamic>>[]
        : proximityScope == null
            ? await _searchFts(proximityMatch, _sourceFilter(null),
                limit: limit * 4)
            : await _searchScoped(proximityMatch, proximityScope,
                limit: limit * 4);

    // Fuse the two rankings by reciprocal rank. BM25 and cosine sit on
    // incomparable scales, so rank position is what can be combined without
    // calibrating either distribution.
    final byId = <int, Map<String, dynamic>>{};
    for (final row in [...ftsResults, ...tagResults, ...proximityResults]) {
      byId.putIfAbsent(row['id'] as int, () => row);
    }

    final missing = semanticUnits.where((id) => !byId.containsKey(id)).toList();
    for (final row in await _unitsByIds(missing)) {
      byId[row['id'] as int] = row;
    }

    // Four rankings, not lists appended to one another. Tag matching and
    // proximity are engines of their own and are handed over as such, so a
    // unit two of them found is promoted for being agreed on rather than for
    // appearing twice in the same list.
    final fused = HybridRanker.fuse(
      lexical: [for (final row in ftsResults) row['id'] as int],
      tags: [for (final row in tagResults) row['id'] as int],
      semantic: semanticUnits,
      proximity: [for (final row in proximityResults) row['id'] as int],
      limit: limit * 4,
    );
    onFused?.call(fused);

    final combined = [
      for (final id in fused)
        if (byId[id] != null) byId[id]!,
    ];

    // Spread the results across sources and traditions before truncating.
    // Relevance order alone fills every slot from whichever tradition the
    // corpus happens to hold most of, which for a comparative question is the
    // wrong answer even when each individual passage is relevant.
    final selected = HybridRanker.diversify<Map<String, dynamic>>(
      combined,
      sourceOf: (row) => row['source_title'],
      traditionOf: (row) => row['tradition'],
      limit: limit,
    );

    // A question naming two traditions is asking for a comparison, and an
    // answer drawn entirely from one of them does not answer it. Diversity
    // quotas alone cannot guarantee this: they cap how many slots a tradition
    // may take, but if the other tradition never reaches the candidate pool
    // there is nothing to fill the remainder with, and the backfill hands the
    // slots straight back.
    //
    // This became a live failure rather than a theoretical one when Aquinas
    // was added: 14 million characters of Catholic material against 0.79
    // million Lutheran meant "how do Catholics and Lutherans differ on
    // baptism" returned six Catholic passages and no Lutheran ones.
    final balanced =
        await _ensureNamedTraditions(scopedMatch, scope, selected, limit);

    // A question that names a passage of Scripture ("Romans 8 and the Holy
    // Spirit", "what does Jas 2:24 mean?") is about that passage before
    // anything else, and neither ranking can be trusted to find it: "Romans"
    // is a word in every chapter's title, and "8" is no term at all. The
    // chapters it names lead, each cut to the verses cited when it cites
    // some, and the rest follow in the order they were ranked.
    //
    // Unless the question also names an author ("What did Luther say about
    // Romans 8:1?"). Then the passages are the author's, all [limit] of them,
    // and the verse is what they are about: it comes as well as them and
    // marked [askedAbout], never in the place of one, and it is no answer when
    // there are none.
    final references = ScriptureReference.findAll(pasted.asked);
    final cited =
        await _namedScripture(references, recognised.bibles, within);
    // A passage the reader pasted is what the question is about in the same way
    // ([PastedText]), and comes next, ahead of those it cites itself. One that
    // isn't by the author who is asked, or in the only Bibles that are, is
    // marked as well.
    final named = pasted.asked == query
        ? cited
        : await _namedScripture(
            [...references, ...ScriptureReference.findAll(query)],
            recognised.bibles,
            within);
    final keepsTo = authorAnswers ||
        bibles.isNotEmpty &&
            scope.traditionIds.isEmpty &&
            scope.bibles.toSet().containsAll(scope.sourceIds);
    final namedIds = {for (final passage in named) passage.unitId};
    final quoted = [
      for (final passage in pasted.passages)
        if (!namedIds.contains(passage.row['id'])) passage,
    ];
    final quotedIds = {for (final passage in quoted) passage.row['id']};
    final others = [
      for (final row in balanced)
        if (!namedIds.contains(row['id']) && !quotedIds.contains(row['id']))
          row,
    ];
    bool isTheirs(_PastedPassage passage) =>
        !keepsTo || scope.sourceIds.contains(passage.row['source_id']);
    final about = quoted.where((passage) => !isTheirs(passage));
    final theirs = quoted.where(isTheirs);
    final citedInIt = named.skip(cited.length);
    final answers = [
      if (!authorAnswers) ...cited,
      ...theirs,
      if (!authorAnswers) ...citedInIt,
      ...others,
    ].take(limit);
    final leading = authorAnswers ? 0 : cited.length;
    final ordered = answers.isEmpty
        ? const <Object>[]
        : [
            if (authorAnswers) ...cited,
            ...answers.take(leading),
            ...about,
            if (authorAnswers) ...citedInIt,
            ...answers.skip(leading),
          ];

    // Replace each unit's full text with the chunk that best matches the
    // query. A unit can be 162 KB; handing the model its first N characters
    // means the relevant passage is usually not in the window at all.
    return [
      for (final item in ordered)
        if (item is ScripturePassage)
          {
            ...item.row,
            'content': item.verseLines ?? await _bestChunkText(item.row, query),
            if (authorAnswers) askedAbout: true,
          }
        else if (item is _PastedPassage)
          {
            ...item.row,
            'content': item.excerpt,
            if (!isTheirs(item)) askedAbout: true,
          }
        else if (item is Map<String, dynamic>)
          {...item, 'content': await _bestChunkText(item, query)},
    ];
  }

  /// What [question] has pasted into it, what it has [asked] besides, and whom
  /// that names ([PastedText]): everything that says whom a question asks, or for
  /// which passage of Scripture, goes by those. [within] keeps the passages to
  /// the reader's choice, though one outside it is still known for a pasted
  /// one.
  Future<
      ({
        String asked,
        RecognisedEntities named,
        List<_PastedPassage> passages,
      })> _pastedIn(String question, [LibraryScope? within]) async {
    final hits = <int, int>{};
    final works = <int, int?>{};
    for (final probe in PastedText.probes(question)) {
      for (final row in await database.rawQuery(_pastedSql, [probe])) {
        final id = row['id'] as int;
        hits[id] = (hits[id] ?? 0) + 1;
        works[id] = row['source_id'] as int?;
      }
    }
    final likeliest = hits.keys.toList()
      ..sort((a, b) {
        final more = hits[b]!.compareTo(hits[a]!);
        return more != 0 ? more : a.compareTo(b);
      });
    bool isWithin(int id) =>
        within == null || within.sourceIds.contains(works[id]);

    final rows = <int, Map<String, dynamic>>{};
    final covers = <int, PastedCover>{};
    for (final row in await _unitsByIds({
      ...likeliest.take(PastedText.maxCandidates),
      ...likeliest.where(isWithin).take(PastedText.maxCandidates),
    }.toList())) {
      final cover =
          PastedText.cover(question, row['content'] as String? ?? '');
      if (cover == null) continue;
      rows[row['id'] as int] = row;
      covers[row['id'] as int] = cover;
    }
    List<int> choose(bool Function(int id) isAllowed) => PastedText.choose([
          for (final MapEntry(key: id, value: cover) in covers.entries)
            if (isAllowed(id))
              (
                id: id,
                date: rows[id]!['date_composed'] as String?,
                cover: cover,
              ),
        ]);
    final words = PastedText.ownWords(
        question, [for (final id in choose((_) => true)) covers[id]!]);
    return (
      asked: words.all,
      named: PastedText.named(await recogniser, words),
      passages: [
        for (final id in choose(isWithin)) _PastedPassage(rows[id]!, covers[id]!),
      ],
    );
  }

  /// The Bibles [question] names, in its order.
  Future<List<int>> biblesNamed(String question) async =>
      (await _pastedIn(question)).named.bibles;

  static const String _pastedSql = '''
      SELECT cu.id, cu.source_id
      FROM content_fts fts
      JOIN content_units cu ON fts.rowid = cu.id
      WHERE content_fts MATCH ?
      ORDER BY fts.rowid
      LIMIT 200
    ''';

  /// Set on a passage that the question asks a named author or Bible about, one
  /// of Scripture or one pasted into it: it is there to be read, and is not one
  /// of theirs.
  static const String askedAbout = 'asked_about';

  /// The most passages of Scripture a question may put ahead of retrieval,
  /// each of them in every Bible it names.
  static const int maxNamedScripture = 3;

  /// The chapters of [references] ([ScriptureReference.findAll]), the first
  /// [maxNamedScripture] distinct ones that exist, in the Bibles it asks for
  /// ([_biblesFor]).
  Future<List<ScripturePassage>> _namedScripture(
      List<ScriptureReference> references,
      List<int> named,
      LibraryScope? within) async {
    if (references.isEmpty) return const [];
    final bibles = await _biblesFor(named, within);
    final orKingJames = await _givesWay(named, within);
    final found = <ScripturePassage>[];
    final chapters = <String>{};
    for (final reference in references) {
      if (chapters.length >= maxNamedScripture) break;
      if (chapters.contains(reference.chapterTitle)) continue;
      final passages = await _passagesIn(bibles, reference,
          orKingJames: orKingJames);
      if (passages.isEmpty) continue;
      chapters.add(reference.chapterTitle);
      final ids = {for (final p in found) p.unitId};
      // Two psalms of one Bible can be one of another's.
      found.addAll(passages.where((p) => ids.add(p.unitId)));
    }
    return found;
  }

  /// What [searchForRAG] puts first for [query].
  @visibleForTesting
  Future<List<ScripturePassage>> namedScripture(String query,
          {LibraryScope? within}) async =>
      _namedScripture(ScriptureReference.findAll(query),
          (await _pastedIn(query, within)).named.bibles, within);

  /// What [query] asks a Bible for that it hasn't got: the passages, and the
  /// Bibles on the device it names, as a sentence names them ("the Darby
  /// Translation"). Null when one of them has one of the passages, or when
  /// somebody else is asked about them.
  Future<({List<String> passages, List<String> bibles})?> passageNotFound(
      String query, {LibraryScope? within}) async {
    final pasted = await _pastedIn(query, within);
    return _passageNotIn(pasted.asked, pasted.named, within);
  }

  /// As [passageNotFound], for what the question has [asked].
  Future<({List<String> passages, List<String> bibles})?> _passageNotIn(
      String asked, RecognisedEntities named, LibraryScope? within) async {
    if (named.bibles.isEmpty ||
        named.traditionIds.isNotEmpty ||
        !named.bibles.toSet().containsAll(named.sourceIds)) {
      return null;
    }
    final references = ScriptureReference.findAll(asked);
    if (references.isEmpty) return null;
    final here = await _onDevice(named.bibles, within);
    if (here.isEmpty ||
        (await _namedScripture(references, named.bibles, within)).isNotEmpty) {
      return null;
    }
    return (
      passages: {for (final r in references) r.display}.toList(),
      bibles: [for (final b in here) EntityRecogniser.bibleName(b.title)],
    );
  }

  /// What [query] asks for that some Bible it names hasn't got, whatever else
  /// answers it: "John 3:16 and Romans 3:28 in Webster's Bible" where it has only
  /// the one, or "Romans 3:28 in the King James and the Septuagint". Passages
  /// that the same Bibles lack are together.
  Future<List<({List<String> passages, List<String> bibles})>> passagesLacking(
      String query, {LibraryScope? within}) async {
    if (ScriptureReference.findAll(query).isEmpty) return const [];
    final pasted = await _pastedIn(query, within);
    final references = ScriptureReference.findAll(pasted.asked);
    final named = pasted.named.bibles;
    final here = await _onDevice(named, within);
    if (here.isEmpty) return const [];
    final beside = await _biblesFor(named, within);
    final lacking = <({List<String> passages, List<String> bibles})>[];
    final seen = <String>{};
    for (final reference in references) {
      if (!seen.add(reference.display)) continue;
      final isMixed = _isMixed(beside, reference);
      final bibles = [
        for (final b in here)
          if ((await _passagesInOne(b.slug, reference, isMixed: isMixed)).isEmpty)
            EntityRecogniser.bibleName(b.title),
      ];
      if (bibles.isEmpty) continue;
      final same = lacking.where((l) => listEquals(l.bibles, bibles)).firstOrNull;
      if (same != null) {
        same.passages.add(reference.display);
      } else {
        lacking.add((passages: [reference.display], bibles: bibles));
      }
    }
    return lacking;
  }

  /// The Bibles [named], inside [within] when the reader chose one, that have
  /// text on the device.
  Future<List<({String slug, String title})>> _onDevice(
      List<int> named, LibraryScope? within) async {
    final bibles = <({String slug, String title})>[];
    for (final id in named) {
      if (within != null && !within.sourceIds.contains(id)) continue;
      final rows = await database.rawQuery(
          'SELECT slug, title FROM sources WHERE id = ? AND EXISTS '
          '(SELECT 1 FROM content_units WHERE source_id = sources.id)',
          [id]);
      for (final row in rows) {
        bibles.add((slug: row['slug'] as String, title: row['title'] as String));
      }
    }
    return bibles;
  }

  /// Whether a passage that isn't in the Bibles it is looked up in is taken from
  /// the King James: where the question named none that is on the device, and
  /// the reader didn't choose other works. One it named that hasn't got the
  /// passage (the Septuagint has no Romans) is said not to (Captain,
  /// 2026-12-26).
  Future<bool> _givesWay(List<int> named, LibraryScope? within) async =>
      within == null && (await _onDevice(named, within)).isEmpty;

  /// The Bibles a passage is taken from, by slug: the ones the question
  /// [named], or else the one the reader chose to keep to, or else the King
  /// James. None where the reader chose works that hold no Bible.
  Future<List<String>> _biblesFor(List<int> named, LibraryScope? within) async {
    final chosen = within?.sourceIds;
    final wanted = [
      for (final id in named)
        if (chosen == null || chosen.contains(id)) id,
    ];
    if (wanted.isEmpty && chosen == null) return const [kjvSourceSlug];
    final ids = wanted.isEmpty ? chosen! : wanted;
    final rows = await database.rawQuery(
        'SELECT id, slug, title FROM sources '
        'WHERE id IN (${List.filled(ids.length, '?').join(',')}) ORDER BY id',
        ids);
    final slugs = {
      for (final row in rows)
        if (EntityRecogniser.isBible(row['title'] as String?))
          row['id'] as int: row['slug'] as String,
    };
    if (wanted.isEmpty) {
      return slugs.containsValue(kjvSourceSlug)
          ? const [kjvSourceSlug]
          : slugs.values.take(1).toList();
    }
    return [
      for (final id in wanted)
        if (slugs[id] case final slug?) slug,
    ];
  }

  /// [reference] in each of [bibles] that has it, as that Bible numbers it; or
  /// where none of them does, in the King James if [orKingJames] ([_givesWay]).
  Future<List<ScripturePassage>> _passagesIn(
      List<String> bibles, ScriptureReference reference,
      {required bool orKingJames}) async {
    final isMixed = _isMixed(bibles, reference);
    final found = <ScripturePassage>[
      for (final slug in bibles)
        ...await _passagesInOne(slug, reference, isMixed: isMixed),
    ];
    if (found.isNotEmpty || !orKingJames) return found;
    final passage = await scripturePassage(reference);
    return [if (passage != null) passage];
  }

  /// Whether [bibles] can number [reference] differently from each other. Side by
  /// side, they show the same words rather than the same number, and the number
  /// is the King James's. The two that number the Psalms as the Greek does agree
  /// on those, and not on Jeremiah.
  static bool _isMixed(List<String> bibles, ScriptureReference reference) =>
      bibles.any(greekNumberedBibles.contains) &&
      (reference.book.name == 'Psalms'
          ? !bibles.every(greekNumberedBibles.contains)
          : bibles.length > 1);

  /// [reference] in the Bible whose slug is [slug], beside others when
  /// [isMixed] ([_isMixed]). Empty where it hasn't got it.
  Future<List<ScripturePassage>> _passagesInOne(
      String slug, ScriptureReference reference,
      {required bool isMixed}) async {
    if (isMixed && greekNumberedBibles.contains(slug)) {
      return _greekPassages(reference, slug);
    }
    final passage = await scripturePassage(reference, slug);
    return [if (passage != null) passage];
  }

  /// A King James [reference] in a Bible that numbers the Psalms as the Greek
  /// does: the verses that have its words, by the table that the verse sheet
  /// uses, and one passage for each chapter they are in. Of a run of chapters,
  /// the first [maxNamedScripture].
  Future<List<ScripturePassage>> _greekPassages(
      ScriptureReference reference, String slug) async {
    final found = <ScripturePassage>[];
    final places =
        VerseNumbers.of(slug)?.passagesHere(reference) ?? [reference];
    for (final there in places.take(maxNamedScripture)) {
      final row = await _chapter(slug, there.chapterTitle);
      final passage = row == null ? null : _passageOf(there, row);
      if (passage != null) found.add(passage);
    }
    return found;
  }

  /// The passage [text] is, where all it holds is a Bible reference, with or
  /// without a Bible to take it from: "Rom 3:28", "Romans 3:28 in the Geneva
  /// Bible". What Search goes straight to, inside [within] when the reader
  /// chose one.
  Future<ScripturePassage?> searchedPassage(String text,
      {LibraryScope? within}) async {
    var reference = ScriptureReference.parse(text);
    var named = const <int>[];
    if (reference == null) {
      if (ScriptureReference.findAll(text).isEmpty) return null;
      final names = await recogniser;
      final rest = names.withoutBible(text);
      reference = rest == null ? null : ScriptureReference.parse(rest);
      if (reference == null) return null;
      named = names.recognise(text).bibles;
    }
    final bibles = await _biblesFor(named, within);
    final found = await _passagesIn(bibles.take(1).toList(), reference,
        orKingJames: await _givesWay(named, within));
    return found.firstOrNull;
  }

  /// [reference], which the reader typed in [question], in the Bible it names or
  /// the one chosen with [within], or else in the King James. Null when that is
  /// a Bible on the device that hasn't got it. Works without a Bible are asked
  /// about the King James's words.
  Future<ScripturePassage?> passageToPin(
      ScriptureReference reference, String question,
      {LibraryScope? within}) async {
    final named = await biblesNamed(question);
    final bibles = await _biblesFor(named, within);
    // Of two that number it differently, the one whose number was typed.
    for (final isGreek in [false, true]) {
      for (final slug in bibles) {
        if (greekNumberedBibles.contains(slug) != isGreek) continue;
        final passage = await scripturePassage(reference, slug);
        if (passage != null) return passage;
      }
    }
    final keepsToBible = named.isEmpty && within != null && bibles.isNotEmpty;
    return !keepsToBible && (await _onDevice(named, within)).isEmpty
        ? await scripturePassage(reference)
        : null;
  }

  /// [reference] in the Bible whose slug is [bible], the bundled King James
  /// Version unless another is given: its chapter's row, and the lines of the
  /// verses it cites. Null when that Bible isn't on the device or has no such
  /// chapter, or the chapter no such verse ("Romans 3:99").
  Future<ScripturePassage?> scripturePassage(ScriptureReference reference,
      [String bible = kjvSourceSlug]) async {
    final row = await _chapter(bible, reference.chapterTitle);
    return row == null ? null : _passageOf(reference, row);
  }

  Future<Map<String, dynamic>?> _chapter(String bible, String title) async {
    final rows = await database.rawQuery('''
      SELECT $_contentUnitColumns
      FROM content_units cu
      JOIN sources s ON cu.source_id = s.id
      LEFT JOIN traditions t ON s.tradition_id = t.id
      LEFT JOIN source_types st ON s.source_type_id = st.id
      WHERE s.slug = ? AND cu.title = ?
      ORDER BY cu.id
      LIMIT 1
    ''', [bible, title]);
    return rows.firstOrNull;
  }

  static ScripturePassage? _passageOf(
      ScriptureReference reference, Map<String, dynamic> row) {
    final verses = reference.versesInFirstChapter;
    if (verses == null) return ScripturePassage(reference, row, null);
    final lines = scriptureVerseLines(
        row['content'] as String? ?? '', verses.first, verses.last);
    return lines.isEmpty ? null : ScripturePassage(reference, row, lines);
  }

  /// A chosen scope as recognised entities: its works, or just the ones the
  /// question named among them when it named any. Traditions the question
  /// named are dropped, since the reader has already said whose voice they
  /// want; keeping them would widen the scope (sources OR traditions) past
  /// what was chosen.
  @visibleForTesting
  static RecognisedEntities narrow(
      RecognisedEntities recognised, LibraryScope within) {
    final allowed = within.sourceIds.toSet();
    final named = {
      for (final id in recognised.sourceIds)
        if (allowed.contains(id)) id,
    };
    return RecognisedEntities(
      sourceIds: named.isEmpty ? {...within.sourceIds} : named,
      labels: [within.name],
    );
  }

  /// ` AND cu.source_id IN (…)` and its arguments, or nothing for no scope.
  static ({String sql, List<Object?> args}) _sourceFilter(
      Iterable<int>? sourceIds) {
    if (sourceIds == null) return (sql: '', args: const []);
    // An empty scope admits nothing, rather than everything.
    if (sourceIds.isEmpty) return (sql: '\n        AND 0', args: const []);
    final marks = List.filled(sourceIds.length, '?').join(',');
    return (
      sql: '\n        AND cu.source_id IN ($marks)',
      args: sourceIds.toList(),
    );
  }

  /// The content unit ids a recognised scope admits.
  Future<Set<int>> _unitsInScope(RecognisedEntities scope) async {
    if (_lastScope case final last?
        when setEquals(last.scope.sourceIds, scope.sourceIds) &&
            setEquals(last.scope.traditionIds, scope.traditionIds)) {
      return last.units;
    }
    final changes = _contentChanges;
    final units = await _readUnitsInScope(scope);
    if (changes == _contentChanges) _lastScope = (scope: scope, units: units);
    return units;
  }

  Future<Set<int>> _readUnitsInScope(RecognisedEntities scope) async {
    final clauses = <String>[];
    final args = <Object?>[];
    if (scope.sourceIds.isNotEmpty) {
      clauses.add('s.id IN (${List.filled(scope.sourceIds.length, '?').join(',')})');
      args.addAll(scope.sourceIds);
    }
    if (scope.traditionIds.isNotEmpty) {
      clauses.add(
          's.tradition_id IN (${List.filled(scope.traditionIds.length, '?').join(',')})');
      args.addAll(scope.traditionIds);
    }
    if (clauses.isEmpty) return const {};

    final rows = await database.rawQuery('''
      SELECT cu.id FROM content_units cu
      JOIN sources s ON cu.source_id = s.id
      WHERE ${clauses.join(' OR ')}
    ''', args);
    return {for (final row in rows) row['id'] as int};
  }

  /// Fetch units the semantic ranking found that the lexical pass did not.
  Future<List<Map<String, dynamic>>> _unitsByIds(List<int> ids) async {
    if (ids.isEmpty) return const [];
    return database.rawQuery('''
      SELECT $_contentUnitColumns
      FROM content_units cu
      LEFT JOIN sources s ON cu.source_id = s.id
      LEFT JOIN traditions t ON s.tradition_id = t.id
      LEFT JOIN source_types st ON s.source_type_id = st.id
      WHERE cu.id IN (${List.filled(ids.length, '?').join(',')})
    ''', ids);
  }

  /// Text of the chunk within [row]'s unit that best matches [query].
  ///
  /// Scoring is term overlap, which is crude but adequate: the unit has
  /// already been selected by FTS, so this only has to choose between a
  /// handful of slices of one document. Semantic scoring happens earlier, at
  /// the point units are selected.
  Future<String> _bestChunkText(Map<String, dynamic> row, String query) async {
    final content = row['content'] as String? ?? '';
    final chunks = await database.query(
      'content_chunks',
      columns: ['char_start', 'char_end'],
      where: 'content_unit_id = ?',
      whereArgs: [row['id']],
      orderBy: 'sequence',
    );

    if (chunks.length <= 1) return content;

    final terms = SearchSpelling.normalize(query)
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.length > 2)
        .toSet();
    if (terms.isEmpty) return content;

    String? best;
    var bestScore = -1;

    for (final chunk in chunks) {
      final start = chunk['char_start'] as int;
      final end = (chunk['char_end'] as int).clamp(0, content.length);
      if (start >= end) continue;

      final text = content.substring(start, end);
      final lower = SearchSpelling.normalize(text).toLowerCase();

      var score = 0;
      for (final term in terms) {
        if (lower.contains(term)) score++;
      }

      if (score > bestScore) {
        bestScore = score;
        best = text;
      }
    }

    return best ?? content;
  }

  
  /// The complete tag vocabulary present in the bundled database.
  ///
  /// Every slug produced by [extractTags] must appear here — a mapping to a
  /// slug outside this set matches nothing and silently degrades retrieval.
  static const Set<String> tagSlugs = {
    'angels',
    'baptism',
    'christology',
    'church',
    'creation',
    'eschatology',
    'eucharist',
    'faith',
    'grace',
    'holy-spirit',
    'incarnation',
    'justification',
    'last-judgment',
    'prayer',
    'sacraments',
    'salvation',
    'sanctification',
    'scripture',
    'sin',
    'trinity',
    'worship',
  };

  /// Query phrases mapped onto the tag vocabulary.
  ///
  /// Several phrases are technical names for a doctrine the database tags under
  /// a plainer slug (soteriology → salvation, ecclesiology → church), so the
  /// mapping is many-to-many rather than one-to-one.
  static const Map<String, List<String>> _tagSynonyms = {
    'angel': ['angels'],
    'atonement': ['salvation', 'christology'],
    'baptism': ['baptism'],
    'christology': ['christology'],
    'church': ['church'],
    'communion': ['eucharist', 'sacraments'],
    'creation': ['creation'],
    'ecclesiology': ['church'],
    'eschatology': ['eschatology'],
    'eucharist': ['eucharist'],
    'faith': ['faith'],
    'free will': ['grace', 'salvation'],
    'grace': ['grace'],
    'heaven': ['eschatology'],
    'hell': ['eschatology', 'last-judgment'],
    'holiness': ['sanctification'],
    'holy spirit': ['holy-spirit'],
    'incarnation': ['incarnation'],
    'judgment': ['last-judgment'],
    'justification': ['justification'],
    'liturgy': ['worship'],
    'lord\'s supper': ['eucharist', 'sacraments'],
    'mass': ['eucharist'],
    'pneumatology': ['holy-spirit'],
    'prayer': ['prayer'],
    'predestination': ['salvation', 'grace'],
    'resurrection': ['eschatology', 'christology'],
    'sacrament': ['sacraments'],
    'salvation': ['salvation'],
    'sanctification': ['sanctification'],
    'scripture': ['scripture'],
    'second coming': ['eschatology'],
    'sin': ['sin'],
    'soteriology': ['salvation'],
    'trinity': ['trinity'],
    'worship': ['worship'],
  };

  /// [_tagSynonyms] compiled to whole-word patterns, built once.
  ///
  /// Plain substring matching produces nonsense hits — "hello" contains "hell",
  /// "sincere" contains "sin", "evangelical" contains "angel" — so each phrase
  /// is anchored on word boundaries, with an optional plural suffix so "sins"
  /// and "sacraments" still match.
  static final Map<RegExp, List<String>> _tagPatterns = {
    for (final entry in _tagSynonyms.entries)
      RegExp(
        r'\b' + RegExp.escape(entry.key) + r'(s|es)?\b',
        caseSensitive: false,
      ): entry.value,
  };

  /// Extract tag slugs from a query, deduplicated.
  ///
  /// Public rather than test-only because the coverage notice needs the same
  /// reading of the question that retrieval used. Deriving the subject a second
  /// way would let the two disagree — telling someone their Eucharist question
  /// was under-covered while the retriever had decided the question was about
  /// something else.
  List<String> extractTags(String query) {
    query = SearchSpelling.normalize(query);
    final matched = <String>{};

    for (final entry in _tagPatterns.entries) {
      if (entry.key.hasMatch(query)) {
        matched.addAll(entry.value);
      }
    }

    return matched.toList();
  }
  
  /// Every work with text, for choosing what to search or ask within (`id`,
  /// `title`, `author`): the shelf's works, without its grouping.
  Future<List<Map<String, dynamic>>> scopeSources() => database.rawQuery('''
        SELECT s.id, s.title, s.author FROM sources s
        WHERE EXISTS (SELECT 1 FROM content_units cu WHERE cu.source_id = s.id)
        ORDER BY s.id
      ''');

  /// The shelf's rows for one author's works, for their page
  /// (`LibraryAuthor`): those credited to them, and those with no author
  /// recorded that [LibraryScope.uncredited] says are theirs.
  Future<List<Map<String, dynamic>>> worksBy(String author) {
    final name = author.trim();
    final uncredited = [
      for (final MapEntry(key: id, value: writer)
          in LibraryScope.uncredited.entries)
        if (writer == name) id,
    ];
    return database.rawQuery('''
        SELECT s.id, s.title, s.author, s.date_composed,
               COALESCE(t.name, 'Other') AS tradition,
               COUNT(cu.id) AS units
        FROM sources s
        LEFT JOIN traditions t ON s.tradition_id = t.id
        JOIN content_units cu ON cu.source_id = s.id
        WHERE TRIM(s.author) = ?
           OR (TRIM(COALESCE(s.author, '')) = ''
               AND s.id IN (${List.filled(uncredited.length, '?').join(', ')}))
        GROUP BY s.id
      ''', [name, ...uncredited]);
  }

  /// The id of every work on the device.
  Future<Set<int>> sourceIds() async => {
        for (final row in await database.query('sources', columns: ['id']))
          row['id'] as int,
      };

  /// Get all traditions
  Future<List<Map<String, dynamic>>> getTraditions() async {
    return await database.query('traditions', orderBy: 'name');
  }
  
  /// Get all source types
  Future<List<Map<String, dynamic>>> getSourceTypes() async {
    return await database.query('source_types', orderBy: 'name');
  }
  
  /// Get sources by tradition
  Future<List<Map<String, dynamic>>> getSourcesByTradition(int traditionId) async {
    return await database.query(
      'sources',
      where: 'tradition_id = ?',
      whereArgs: [traditionId],
      orderBy: 'date_composed',
    );
  }
  
  /// Get sources by type
  Future<List<Map<String, dynamic>>> getSourcesByType(int typeId) async {
    return await database.query(
      'sources',
      where: 'source_type_id = ?',
      whereArgs: [typeId],
      orderBy: 'date_composed',
    );
  }
  
  /// A work's section titles in reading order (null where a section has
  /// none), for Home's Continue reading progress.
  Future<List<String?>> getSectionTitles(int sourceId) async {
    final rows = await database.rawQuery(
      'SELECT title FROM content_units WHERE source_id = ? ORDER BY sequence',
      [sourceId],
    );
    return [for (final r in rows) r['title'] as String?];
  }

  /// Whether the library holds [sourceId]: its pack may not be installed.
  Future<bool> hasSource(int sourceId) async {
    final rows = await database
        .rawQuery('SELECT 1 FROM sources WHERE id = ? LIMIT 1', [sourceId]);
    return rows.isNotEmpty;
  }

  /// The authors of the given works, by source id; works with no author are
  /// left out.
  Future<Map<int, String>> getAuthors(List<int> sourceIds) async {
    if (sourceIds.isEmpty) return {};
    final marks = List.filled(sourceIds.length, '?').join(',');
    final rows = await database.rawQuery(
      'SELECT id, author FROM sources WHERE id IN ($marks)',
      sourceIds,
    );
    return {
      for (final r in rows)
        if (r['author'] is String && (r['author'] as String).isNotEmpty)
          r['id'] as int: r['author'] as String,
    };
  }

  /// Columns shared by every query that returns a content unit with its source.
  ///
  /// Callers rely on `source_title` being present — bookmarks, recently viewed,
  /// and share text all record it.
  /// Everything a citation needs to be checkable.
  ///
  /// Used by *every* retrieval path, which matters more than it looks.
  /// `searchForRAG` fuses results from full-text search, tag search and the
  /// vector index, and each of those used to hand-write its own column list.
  /// The same passage therefore carried different metadata depending on how it
  /// happened to be found — a citation showing its tradition or not according
  /// to which engine surfaced it.
  ///
  /// `source_url` and `license` are here because a citation that names a work
  /// without saying where the text came from cannot be verified — and this
  /// corpus contains both properly-sourced editions and legacy stubs with no
  /// recorded origin. Carrying the field is what lets the UI tell them apart
  /// instead of presenting both with equal confidence.
  static const String _contentUnitColumns = '''
        cu.*,
        s.title as source_title,
        s.author as source_author,
        s.date_composed,
        s.source_url,
        s.license,
        t.name as tradition,
        st.name as source_type
  ''';

  /// Get single content unit, joined to its source.
  ///
  /// LEFT JOIN deliberately: 71 units carry a `source_id` with no matching row
  /// in `sources`, and an inner join would make those passages unopenable.
  /// They surface with a null `source_title` instead.
  Future<Map<String, dynamic>?> getContentUnit(int id) async {
    final results = await database.rawQuery('''
      SELECT $_contentUnitColumns
      FROM content_units cu
      LEFT JOIN sources s ON cu.source_id = s.id
      LEFT JOIN traditions t ON s.tradition_id = t.id
      LEFT JOIN source_types st ON s.source_type_id = st.id
      WHERE cu.id = ?
      LIMIT 1
    ''', [id]);
    return results.isNotEmpty ? results.first : null;
  }

  /// How the Bible [sourceId] numbers its verses, or null where the verse
  /// sheet can't answer for it ([VerseNumbers.of]).
  Future<VerseNumbers?> verseNumbers(int sourceId) async {
    final rows = await database
        .rawQuery('SELECT slug FROM sources WHERE id = ?', [sourceId]);
    return rows.isEmpty ? null : VerseNumbers.of(rows.first['slug'] as String?);
  }

  /// The slug of [sourceId] where it is a Bible, which names its layout file
  /// (`BibleLayout`); null for any other work.
  Future<String?> bibleSlug(int sourceId) async {
    final rows = await database.rawQuery('''
      SELECT s.slug FROM sources s
      JOIN source_types st ON s.source_type_id = st.id
      WHERE s.id = ? AND st.slug = 'scripture'
    ''', [sourceId]);
    return rows.isEmpty ? null : rows.first['slug'] as String?;
  }

  /// Get tags for content unit
  Future<List<Map<String, dynamic>>> getTagsForContent(int contentId) async {
    return await database.rawQuery('''
      SELECT t.id, t.name, t.slug, t.category
      FROM tags t
      JOIN content_tags ct ON t.id = ct.tag_id
      WHERE ct.content_unit_id = ?
      ORDER BY t.category, t.name
    ''', [contentId]);
  }
  
  /// Get database statistics
  Future<Map<String, dynamic>> getStats() async {
    final sources = Sqflite.firstIntValue(
      await database.rawQuery('SELECT COUNT(*) FROM sources')
    ) ?? 0;
    
    final content = Sqflite.firstIntValue(
      await database.rawQuery('SELECT COUNT(*) FROM content_units')
    ) ?? 0;
    
    final traditions = Sqflite.firstIntValue(
      await database.rawQuery('SELECT COUNT(*) FROM traditions')
    ) ?? 0;
    
    final tags = Sqflite.firstIntValue(
      await database.rawQuery('SELECT COUNT(*) FROM tags')
    ) ?? 0;
    
    return {
      'sources': sources,
      'content_units': content,
      'traditions': traditions,
      'tags': tags,
    };
  }
  
  /// Close database
  Future<void> close() async {
    await _database?.close();
    _database = null;
  }
}

/// A passage that a question has pasted into it, or part of it.
class _PastedPassage {
  _PastedPassage(this.row, this.cover);

  final Map<String, dynamic> row;
  final PastedCover cover;

  /// The passage from where the pasted words begin.
  String get excerpt => AskQuoteCheck.excerpt(
      row['content'] as String? ?? '',
      QuoteMatch(QuoteMatchKind.exact,
          start: cover.start,
          end: math.min(
              cover.end, cover.start + AskQuoteCheck.excerptLength)));
}
