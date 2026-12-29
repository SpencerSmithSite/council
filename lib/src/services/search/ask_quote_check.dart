import '../database_service.dart';
import 'entity_recogniser.dart';
import 'library_scope.dart';
import 'quote_check.dart';

/// "Is this quote real?" and the Exact / Close labels, for Ask.
///
/// Search says how closely each result holds what was typed, and answers a
/// quotation in quote marks with a verdict ([QuoteCheck]). Ask does the same
/// for a question: each citation that holds the question's quotation is
/// labelled, so a passage that is merely on the topic is never read as the
/// source of a line, and a question that puts a line in quote marks ("Did
/// Luther say “Here I stand”?") gets the verdict above its answer.
///
/// The verdict is Search's, not retrieval's. Chat retrieval brings back six
/// passages chosen for the question as a whole, and a line it missed would
/// read as "not in your library" when Search would have found it. So a quoted
/// question is looked up as Search looks it up ([lookupQuery], forty rows),
/// judged on those rows, and the passage that holds it is given to the model
/// as well, cut to the words around the line ([excerpt]), so the answer can
/// quote its source rather than guess. An unquoted question is only checked
/// against what retrieval found, and says something only when it was found
/// (a pasted line, as [QuoteCheck.offersVerdict] has it), so a question about
/// a topic is never told it "isn't in your library".
///
/// The Apple app's `AskQuoteCheck` (apple/CouncilCore/.../Search/
/// AskQuoteCheck.swift) has the same rules and test cases.
class AskQuoteCheck {
  AskQuoteCheck._();

  /// How many rows the lookup asks Search for: the Read tab's limit, so Ask's
  /// verdict is the one Search would give.
  static const int lookupLimit = 40;

  /// How far before the matched words [excerpt] looks for the start of their
  /// sentence, in UTF-16 code units.
  static const int excerptLead = 200;

  /// About how long an [excerpt] is: a chunk of a passage, as chat retrieval
  /// cuts the others.
  static const int excerptLength = 1200;

  /// What Ask searches the library for to check a question's quotation: its
  /// first quotation, in quote marks, as a reader would type it into Search.
  /// Null when the question puts nothing in quote marks.
  static String? lookupQuery(String question) {
    if (!QuoteCheck.isQuoted(question)) return null;
    final quotes = QuoteCheck.quotations(question);
    return quotes.isEmpty ? null : '"${quotes.first}"';
  }

  /// Search's answer to [question]'s quotation, for [plan]: null when it puts
  /// nothing in quote marks.
  ///
  /// Null as well when the question names a Bible that hasn't got the passage it
  /// cites and nothing else is asked for: the same words found in another Bible
  /// are not what it says there. Where the Bible lacks only one of them, or an
  /// author is asked too, the quotation may still be found, but not in a Bible
  /// that the question doesn't name; and when it is only there, nothing is said
  /// of it, rather than that the library hasn't got it.
  static Future<List<Map<String, dynamic>>?> lookup(
      DatabaseService library, String question,
      {LibraryScope? within}) async {
    final query = lookupQuery(question);
    if (query == null ||
        await library.passageNotFound(question, within: within) != null) {
      return null;
    }
    final rows =
        await library.search(query, limit: lookupLimit, within: within);
    if ((await library.passagesLacking(question, within: within)).isEmpty) {
      return rows;
    }
    final named = (await library.recogniser).recognise(question).bibles;
    final kept = [
      for (final row in rows)
        if (!EntityRecogniser.isBible(row['source_title'] as String?) ||
            named.contains(row['source_id']))
          row,
    ];
    if (kept.length == rows.length) return rows;
    final judged =
        QuoteCheck.judge(question, [for (final row in kept) _content(row)]);
    return judged.index == null ? null : kept;
  }

  static bool _isAskedAbout(Map<String, dynamic> row) =>
      row[DatabaseService.askedAbout] == true;

  /// Checks [question]'s quotation against what Ask will answer from, and
  /// says which passages to answer from.
  ///
  /// [retrieved] is chat retrieval's answer, at most [limit] rows; [lookup]
  /// is Search's answer to [lookupQuery], when there was one. [pinned] is the
  /// passage the reader asked about, which leads the citations. [known] is
  /// every installed author, so a line pinned on one of them can be checked;
  /// [within] names the author or work the question was kept inside.
  ///
  /// When the lookup found the line in a passage retrieval left out, or in a
  /// part of it retrieval didn't cut, that passage leads [AskQuotePlan
  /// .retrieved] as an [excerpt] around the line, and the last one drops so
  /// there are still [limit], not counting the Scripture asked about
  /// ([DatabaseService.askedAbout]).
  static AskQuotePlan plan({
    required String question,
    required List<Map<String, dynamic>> retrieved,
    List<Map<String, dynamic>>? lookup,
    ({int id, String content})? pinned,
    Iterable<String>? known,
    String? within,
    int limit = 6,
  }) {
    final quotes = QuoteCheck.quotations(question);
    if (quotes.isEmpty) return AskQuotePlan(retrieved: retrieved);

    var rows = retrieved;
    QuoteVerdict? verdict;
    int? holderId;
    String? words;

    if (lookup != null) {
      final judged = QuoteCheck.judge(
        question,
        [for (final r in lookup) _content(r)],
        years: [for (final r in lookup) r['date_composed'] as String?],
        works: [for (final r in lookup) r['source_id'] as int?],
        known: known,
      );
      verdict = judged;
      final index = judged.index;
      if (index != null) {
        final hit = lookup[index];
        final content = _content(hit);
        holderId = hit['id'] as int?;
        words = quotedWords(content, judged.match);
        if (holderId != pinned?.id) {
          final at = rows.indexWhere((r) => r['id'] == holderId);
          final held = at < 0
              ? QuoteMatchKind.none
              : QuoteCheck.matchAny(quotes, _content(rows[at])).kind;
          // Retrieval's cut of that passage already holds the line as well:
          // nothing to add.
          if (held.index > judged.kind.index) {
            rows = [
              {
                ...hit,
                'content': excerpt(content, judged.match),
                if (at >= 0 && _isAskedAbout(rows[at]))
                  DatabaseService.askedAbout: true,
              },
              for (var i = 0; i < rows.length; i++)
                if (i != at) rows[i],
            ];
            final most = limit + rows.where(_isAskedAbout).length;
            if (rows.length > most) rows = rows.sublist(0, most);
          }
        }
      }
    }

    final passages = [
      if (pinned != null) (id: pinned.id, content: pinned.content),
      for (final r in rows) (id: r['id'] as int?, content: _content(r)),
    ];
    final matches = [
      for (final p in passages) QuoteCheck.matchAny(quotes, p.content),
    ];

    if (lookup == null) {
      // Unquoted: only what retrieval found, and only when it was found.
      final judged = QuoteCheck.judge(
        question,
        [for (final p in passages) p.content],
        matches: matches,
        years: [
          if (pinned != null) null,
          for (final r in rows) r['date_composed'] as String?,
        ],
        works: [
          if (pinned != null) null,
          for (final r in rows) r['source_id'] as int?,
        ],
        known: known,
      );
      final index = judged.index;
      if (QuoteCheck.offersVerdict(question, judged.kind) && index != null) {
        verdict = judged;
        holderId = passages[index].id;
        words = quotedWords(passages[index].content, judged.match);
      }
    }

    AskQuoteVerdict? record;
    if (verdict != null) {
      final citation =
          holderId == null ? -1 : passages.indexWhere((p) => p.id == holderId);
      record = AskQuoteVerdict(
        kind: verdict.kind,
        quote: verdict.quote,
        citation: citation < 0 ? null : citation,
        words: citation < 0 ? null : words,
        alsoIn: verdict.alsoIn,
        namedAuthor: verdict.namedAuthor,
        within: within,
      );
    }
    return AskQuotePlan(
      retrieved: rows,
      matches: [for (final m in matches) m.kind],
      verdict: record,
    );
  }

  static String _content(Map<String, dynamic> row) =>
      row['content'] as String? ?? '';

  /// The source's own words for [match] ([QuoteCheck.sourceWords]).
  static String quotedWords(String content, QuoteMatch match) =>
      QuoteCheck.sourceWords(content, match);

  /// About [excerptLength] code units of [content] around [match], for the
  /// model: from the start of the sentence the matched words are in (when
  /// one starts within [excerptLead] before them; otherwise from the words
  /// themselves), cut at a space after them. "…" marks a cut at either end.
  ///
  /// The words open the excerpt rather than sitting in its middle because a
  /// prompt shortens each passage from its end to fit the model's context,
  /// and a small model's share can be 400 characters.
  static String excerpt(String content, QuoteMatch match) {
    final n = content.length;
    if (n <= excerptLength) return content;
    var from = 0;
    if (match.start > excerptLead) {
      from = match.start;
      for (var i = match.start - 1; i >= match.start - excerptLead; i--) {
        final c = content.codeUnitAt(i);
        if (c == 0x0A ||
            ((c == 0x2E || c == 0x3F || c == 0x21) &&
                _isSpace(content.codeUnitAt(i + 1)))) {
          from = i + 1;
          break;
        }
      }
    }
    var to = from + excerptLength;
    if (to < match.end) to = match.end;
    if (to >= n) {
      to = n;
    } else {
      for (var i = to - 1; i > match.end; i--) {
        if (_isSpace(content.codeUnitAt(i))) {
          to = i;
          break;
        }
      }
      if (_isHighSurrogate(content.codeUnitAt(to - 1))) to--;
    }
    return '${from > 0 ? '…' : ''}${content.substring(from, to).trim()}'
        '${to < n ? '…' : ''}';
  }

  static bool _isSpace(int c) =>
      c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

  static bool _isHighSurrogate(int c) => c >= 0xD800 && c <= 0xDBFF;
}

/// What [AskQuoteCheck.plan] decides for one question.
class AskQuotePlan {
  /// The passages to answer from, after the pinned one: retrieval's, with
  /// the passage holding the quotation leading when the lookup found it
  /// elsewhere.
  final List<Map<String, dynamic>> retrieved;

  /// How closely each citation holds the question's quotation, in the
  /// citations' order (the pinned passage first, when there is one). Null
  /// when the question has nothing to check (one word).
  final List<QuoteMatchKind>? matches;

  /// The answer to "is this quote real?", when the question asks it.
  final AskQuoteVerdict? verdict;

  const AskQuotePlan({required this.retrieved, this.matches, this.verdict});
}

/// The verdict on a question's quotation, as an answer carries it and the
/// chat history stores it.
///
/// Stored on the answer's first citation (`Citation.quoteCheck`), inside the
/// citations JSON the history already keeps, so it needs no new column and
/// an older build reading the same history simply doesn't show it.
class AskQuoteVerdict {
  final QuoteMatchKind kind;

  /// The quotation checked, as the reader typed it.
  final String quote;

  /// Which of the answer's citations holds it, counted from 0, or null when
  /// none does.
  final int? citation;

  /// The source's own words where it matched ([QuoteCheck.sourceWords]).
  final String? words;

  /// How many works hold it as closely.
  final int alsoIn;

  /// The installed author the question pinned the line on, if any.
  final String? namedAuthor;

  /// The author or work the question was kept inside, if any.
  final String? within;

  const AskQuoteVerdict({
    required this.kind,
    required this.quote,
    this.citation,
    this.words,
    this.alsoIn = 0,
    this.namedAuthor,
    this.within,
  });

  /// As [QuoteCheck.judge] gave it, for its sentences.
  QuoteVerdict get verdict => QuoteVerdict(
        kind: kind,
        quote: quote,
        index: citation,
        alsoIn: alsoIn,
        namedAuthor: namedAuthor,
      );

  String get headline => verdict.headline(within: within);
  String get explanation => verdict.explanation(within: within);

  /// Whether the line was found closely enough to show the source's words.
  bool get found => citation != null && kind != QuoteMatchKind.none;

  /// Optional keys only when set, so the JSON is the same text in both apps.
  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'quote': quote,
        if (citation != null) 'citation': citation,
        if (words != null) 'words': words,
        'alsoIn': alsoIn,
        if (namedAuthor != null) 'namedAuthor': namedAuthor,
        if (within != null) 'within': within,
      };

  /// Null when [json] isn't a verdict: stored by a later build in a shape
  /// this one doesn't know, say. A citation's verdict must never take its
  /// conversation down with it.
  static AskQuoteVerdict? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = matchKindNamed(json['kind']);
    final quote = json['quote'];
    if (kind == null || quote is! String) return null;
    final citation = json['citation'];
    final words = json['words'];
    final alsoIn = json['alsoIn'];
    final named = json['namedAuthor'];
    final within = json['within'];
    return AskQuoteVerdict(
      kind: kind,
      quote: quote,
      citation: citation is int && citation >= 0 ? citation : null,
      words: words is String ? words : null,
      alsoIn: alsoIn is int ? alsoIn : 0,
      namedAuthor: named is String ? named : null,
      within: within is String ? within : null,
    );
  }

  /// The kind stored under [name] ("exact", "near", "partial", "none"), or
  /// null for anything else.
  static QuoteMatchKind? matchKindNamed(Object? name) {
    for (final kind in QuoteMatchKind.values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}
