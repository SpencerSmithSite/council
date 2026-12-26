import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'query_encoder.dart';
import 'vector_index.dart';

/// Semantic retrieval over the precomputed corpus vectors.
///
/// Kept separate from [DatabaseService] on purpose. The encoder runs through a
/// native plugin, so anything that loads it cannot run under `flutter test`;
/// isolating it here keeps the unit suite free of the platform dependency and
/// makes the degraded path explicit — if the model fails to load, search stays
/// lexical rather than Ask failing.
///
/// Creating one loads nothing. The model is ~20 MB and the index around
/// 240 MB for the whole library, only Ask uses them, and many sessions never
/// ask anything, so they are loaded by the first question, or by [load] when
/// Ask is opened.
class SemanticSearch {
  final Database _db;
  final Future<QueryEncoder> Function() _loadEncoder;
  final Future<VectorIndex> Function(Database) _loadIndex;

  /// The loads, not what they load, so that callers close together share one.
  Future<QueryEncoder>? _encoder;
  Future<VectorIndex>? _index;

  SemanticSearch(
    this._db, {
    @visibleForTesting
    Future<QueryEncoder> Function() loadEncoder = QueryEncoder.load,
    @visibleForTesting
    Future<VectorIndex> Function(Database) loadIndex = VectorIndex.load,
  })  : _loadEncoder = loadEncoder,
        _loadIndex = loadIndex;

  /// Forget the index, because the library has changed. The next question
  /// reads it again.
  ///
  /// The index is a resident snapshot, so content installed after it was read
  /// is invisible to semantic search until this is called. That failure is
  /// quiet in the worst way: lexical search finds the new text, so the pack
  /// looks installed, while half of retrieval silently ignores it.
  ///
  /// Dropped rather than reloaded at once: several packs in a row would each
  /// read it all again, holding two copies while they did, perhaps for nobody.
  /// A load under way is forgotten too, as it may have begun before the
  /// change; whoever is waiting for it still gets it.
  void invalidate() => _index = null;

  /// Load the model and the index, unless they are loaded or loading, and
  /// return how many vectors there are, or null if either cannot be loaded.
  Future<int?> load() async => (await _loaded())?.$2.length;

  /// Null if either part fails to load.
  ///
  /// Deliberately non-fatal. Semantic search is an improvement over lexical
  /// search, not a precondition for it, and a device that cannot run the model
  /// should still be able to read the library. A failure is not kept: the next
  /// question tries again.
  Future<(QueryEncoder, VectorIndex)?> _loaded() async {
    final encoding = _encoder ??= _loadEncoder();
    Future<VectorIndex>? indexing;
    try {
      final encoder = await encoding;
      final index = await (indexing = _index ??= _loadIndex(_db));
      return (encoder, index);
    } catch (error, stack) {
      debugPrint('Semantic search unavailable, falling back to lexical: $error');
      debugPrintStack(stackTrace: stack);
      // Only what failed, and only if nothing newer has taken its place.
      if (indexing == null) {
        if (identical(_encoder, encoding)) _encoder = null;
      } else if (identical(_index, indexing)) {
        _index = null;
      }
      return null;
    }
  }

  /// Content unit ids ranked by semantic similarity, best first.
  ///
  /// Waits for the model and the index if they are not loaded yet, rather than
  /// letting a question asked early be answered from its words alone. Empty if
  /// they cannot be loaded.
  ///
  /// [allowedUnitIds] applies a recognised scope. Both engines must honour it:
  /// scoping only the lexical side lets unscoped semantic hits back in through
  /// fusion, which is how a question about the Council of Trent kept returning
  /// Carthage and Nicaea.
  Future<List<int>> rankedUnits(
    String query, {
    int limit = 30,
    Set<int>? allowedUnitIds,
  }) async {
    final loaded = await _loaded();
    if (loaded == null) return const [];
    final (encoder, index) = loaded;
    final vector = await encoder.encode(query);

    // Ask for more chunks than units wanted: several chunks of one long work
    // routinely occupy the top of the list, and they collapse to a single unit.
    final matches =
        index.search(vector, limit: limit * 6, allowedUnitIds: allowedUnitIds);

    final units = <int>[];
    final seen = <int>{};
    for (final match in matches) {
      if (seen.add(match.contentUnitId)) {
        units.add(match.contentUnitId);
        if (units.length >= limit) break;
      }
    }
    return units;
  }
}
