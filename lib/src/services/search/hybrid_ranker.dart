import 'vector_index.dart';

/// Combines a lexical ranking with a semantic one.
///
/// The two find different things and neither subsumes the other. FTS5 nails
/// exact terminology — "homoousion", a quoted phrase, a proper name — but
/// returns nothing when the user's words and the text's words differ.
/// Embeddings match meaning across vocabulary but drift on rare proper nouns
/// and can rank a merely topical passage above an exact quotation.
///
/// Fusion is by reciprocal rank rather than by score. Raw BM25 and cosine
/// values are on incomparable scales, and normalizing them requires knowing
/// each distribution; rank position needs no such calibration, which is why
/// reciprocal rank fusion is the standard choice.
class HybridRanker {
  /// Dampens the top of each list so one engine's first result cannot
  /// automatically win. 60 is the value from the original RRF paper and is
  /// what most implementations use.
  static const double k = 60.0;

  /// Fuse the ranked lists of unit ids into one.
  ///
  /// Items are scored `1 / (k + rank)` in each list they appear in, summed,
  /// then sorted. Appearing in more than one list is what promotes a result —
  /// which is the property we want, since agreement between engines that work
  /// differently is a strong signal.
  ///
  /// [tags] is the third engine: units carrying the topic tags extracted from
  /// the query. It used to be concatenated onto [lexical] by the caller, which
  /// broke the promotion rule in both directions. A unit found by both FTS and
  /// tags appeared twice in one list and collected two contributions, scoring as
  /// though a further engine had agreed about it when only one had; and every tag
  /// result sat below every FTS result whatever its own rank, so its ranking
  /// carried no information at all.
  ///
  /// [proximity] is the fourth: passages where two of the question's words
  /// sit within a few words of each other
  /// (`DatabaseService.proximityMatchQuery`). A question that paraphrases a
  /// famous line keeps a pair of its words together ("our heart is restless"
  /// against "our hearts are restless until they rest in You"), and the one
  /// passage holding them close is otherwise one more bm25 hit among dozens
  /// that hold the words apart. Agreeing with the OR ranking is what lifts it.
  ///
  /// It counts half as much as the others by default. At full weight a pair
  /// of common words ("Holy Spirit", "the Lord's") outvoted the passages the
  /// other engines agreed on: across the golden queries it pushed Luke 22
  /// out of "the Lord's Supper" and John 10 out of "the Lord is my shepherd".
  /// At half, a passage it agrees on with the OR ranking still rises to the
  /// top, which is all the paraphrase case needs.
  static List<int> fuse({
    required List<int> lexical,
    required List<int> semantic,
    List<int> tags = const [],
    List<int> proximity = const [],
    double lexicalWeight = 1.0,
    double semanticWeight = 1.0,
    double tagWeight = 1.0,
    double proximityWeight = 0.5,
    int? limit,
  }) {
    if (limit != null && limit <= 0) return [];

    final scores = <int, double>{};

    void accumulate(List<int> ranking, double weight) {
      // One rank per list, which is what RRF is defined over. A repeated id
      // inside a single ranking is not two engines agreeing, and scoring it
      // twice invents agreement nobody reported. Positions are left as they
      // fall, since a duplicate's rank in the list it came from is still its
      // rank.
      final counted = <int>{};
      for (var i = 0; i < ranking.length; i++) {
        if (!counted.add(ranking[i])) continue;
        scores.update(
          ranking[i],
          (existing) => existing + weight / (k + i + 1),
          ifAbsent: () => weight / (k + i + 1),
        );
      }
    }

    accumulate(lexical, lexicalWeight);
    accumulate(semantic, semanticWeight);
    accumulate(tags, tagWeight);
    accumulate(proximity, proximityWeight);

    final ordered = scores.keys.toList()
      ..sort((a, b) {
        final byScore = scores[b]!.compareTo(scores[a]!);
        // Deterministic ordering for equal scores keeps results stable across
        // runs, which matters for both tests and user trust.
        return byScore != 0 ? byScore : a.compareTo(b);
      });

    if (limit != null && ordered.length > limit) {
      return ordered.sublist(0, limit);
    }
    return ordered;
  }

  /// Enforce variety across sources and traditions.
  ///
  /// Relevance alone does not produce a usable comparative answer. The corpus
  /// is lopsided — hundreds of patristic sources against a handful for most
  /// other traditions — so a purely relevance-ordered list fills with whichever
  /// tradition happens to be largest, and the one passage that would let a
  /// reader compare gets pushed off the end. Heidelberg's question on infant
  /// baptism is the best semantic match for a question about Reformed infant
  /// baptism and still lost every slot to patristic material.
  ///
  /// Items are taken in relevance order while their source and tradition are
  /// under quota. Anything skipped is held back, then used to top the list up
  /// if the quotas leave it short.
  ///
  /// The quotas are therefore a **reservation, not a hard ceiling**: their job
  /// is to guarantee that minority sources reach the result set, not to punish
  /// the majority. Once that is secured, topping up with more of the larger
  /// tradition adds context and costs nothing — whereas returning a short list
  /// would hand the model less to work with for no benefit. A caller wanting a
  /// strict ceiling should pass a smaller `limit`.
  ///
  /// Ordering within the final set stays relevance-ordered, so this is a no-op
  /// when results are already varied.
  static List<T> diversify<T>(
    List<T> ranked, {
    required Object? Function(T) sourceOf,
    required Object? Function(T) traditionOf,
    required int limit,
    int maxPerSource = 2,
    int? maxPerTradition,
  }) {
    // Default: no tradition may take more than half the slots, so at least two
    // are always represented when the corpus can manage it.
    final traditionCap = maxPerTradition ?? (limit / 2).ceil();

    final selected = <T>[];
    final deferred = <T>[];
    final perSource = <Object?, int>{};
    final perTradition = <Object?, int>{};

    for (final item in ranked) {
      if (selected.length >= limit) {
        deferred.add(item);
        continue;
      }

      final source = sourceOf(item);
      final tradition = traditionOf(item);

      if ((perSource[source] ?? 0) >= maxPerSource ||
          (perTradition[tradition] ?? 0) >= traditionCap) {
        deferred.add(item);
        continue;
      }

      selected.add(item);
      perSource[source] = (perSource[source] ?? 0) + 1;
      perTradition[tradition] = (perTradition[tradition] ?? 0) + 1;
    }

    // A quota can leave the set short — a query genuinely answered by one
    // source should still return results rather than an artificially thin list.
    for (final item in deferred) {
      if (selected.length >= limit) break;
      selected.add(item);
    }

    return selected;
  }

  /// Keep only the best-scoring chunk per content unit.
  ///
  /// Overlapping chunks mean one passage can occupy several of the top slots.
  /// Without this, a single long work crowds out every other source and the
  /// answer ends up citing one author repeatedly.
  static List<ChunkMatch> bestPerUnit(List<ChunkMatch> matches) {
    final best = <int, ChunkMatch>{};
    for (final match in matches) {
      final existing = best[match.contentUnitId];
      if (existing == null || match.score > existing.score) {
        best[match.contentUnitId] = match;
      }
    }

    return best.values.toList()
      ..sort((a, b) => b.score.compareTo(a.score));
  }
}
