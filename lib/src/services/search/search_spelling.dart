import 'search_spelling.g.dart';

/// Search text only. The corpus, quotes and annotation offsets stay original.
class SearchSpelling {
  static const int version = searchSpellingVersion;
  static final String indexMatch =
      searchSpellingVariants.keys.map((w) => '"$w"').join(' OR ');
  static String word(String value) =>
      searchSpellingVariants[value.toLowerCase()] ?? value;

  static String variantWords(String text) => (_pattern
          .allMatches(text)
          .map((m) => m[0]!.toLowerCase())
          .where((w) => searchSpellingVariants.containsKey(w))
          .map((w) => searchSpellingVariants[w]!)
          .toSet()
          .toList()
        ..sort())
      .join(' ');

  /// An old spelling mustn't boost unrelated, ordinary words in its passage.
  static String? variantMatch(String expression) {
    final terms = RegExp('[a-z]+', caseSensitive: false)
        .allMatches(expression)
        .map((m) => m[0]!.toLowerCase())
        .where((t) =>
            !const {'or', 'and', 'not', 'near', 'content', 'title'}.contains(t))
        .where((t) => searchSpellingVariants.values.any((w) => w.startsWith(t)))
        .toSet()
        .toList()
      ..sort();
    if (terms.isEmpty) return null;
    final variants = terms.map((t) => '"$t"*').join(' OR ');
    return '({content title} : ($expression)) AND variants : ($variants)';
  }

  static final _pattern = RegExp(
    r'(?<![\p{L}\p{M}\p{N}_])(?:' +
        searchSpellingVariants.keys.map(RegExp.escape).join('|') +
        r')(?![\p{L}\p{M}\p{N}_])',
    caseSensitive: false,
    unicode: true,
  );

  static String normalize(String text) => text.replaceAllMapped(_pattern, (m) {
        final original = m[0]!;
        final modern = word(original);
        if (original.toUpperCase() == original) return modern.toUpperCase();
        if (original[0].toUpperCase() == original[0]) {
          return modern[0].toUpperCase() + modern.substring(1);
        }
        return modern;
      });
}
