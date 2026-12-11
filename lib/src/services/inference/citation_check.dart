/// Finds the citation markers in an answer that name a source it was never
/// given.
///
/// A model handed six passages can still write "[7]". Nothing in the library
/// backs that number, and a reader who sees a bracketed citation reasonably
/// takes the sentence before it to be sourced. The prompt asks the model to
/// stay inside the numbers it was given; this is how the app tells the reader
/// when it didn't, so the claim is read as unsupported rather than trusted.
///
/// Markers are found as the native Apple app's `CitationMarkers` finds them
/// (apple/Council/Features/Chat/MarkdownText.swift), and its port in
/// `apple/CouncilCore/.../Inference/CitationCheck.swift` has the same rules
/// and test cases:
///
/// - `[3]`, `[2, 3]`, `[2,3]`, `[1-3]` and `[1–3]` are markers; each number
///   in one is checked on its own (a range's ends, not what lies between).
/// - Not a marker: an escaped `\[3]`, an image `![3]`, a link label `[3](…)`,
///   a reference definition `[3]: …`, and anything in code (fenced blocks and
///   backtick spans).
/// - Numbers of more than three digits are left alone: an answer naming the
///   year "[1054]" in brackets isn't citing a thousandth source.
class CitationCheck {
  CitationCheck._();

  static const _separators = ', -–';

  /// The numbers [answer] cites that aren't 1 through [sourceCount], in
  /// ascending order, each once. Empty when every marker names a real source,
  /// and when there are no sources to check against (a sentence the app wrote
  /// itself, or search-only mode).
  static List<int> outOfRange(String answer, int sourceCount) {
    if (sourceCount <= 0 || !answer.contains('[')) return const [];
    final found = <int>{};
    String? fence;
    for (final line in answer.split('\n')) {
      final trimmed = line.replaceFirst(RegExp(r'^ +'), '');
      if (fence != null) {
        if (trimmed.startsWith(fence)) fence = null;
        continue;
      }
      final indent = line.length - trimmed.length;
      if (indent < 4) {
        if (trimmed.startsWith('```')) {
          fence = '```';
          continue;
        }
        if (trimmed.startsWith('~~~')) {
          fence = '~~~';
          continue;
        }
      }
      _scanLine(line, sourceCount, found);
    }
    return found.toList()..sort();
  }

  static void _scanLine(String line, int sourceCount, Set<int> found) {
    if (!line.contains('[')) return;
    // Code units are enough: every character that matters here is ASCII or
    // the en dash, and none of them is half of a surrogate pair.
    var i = 0;
    while (i < line.length) {
      final c = line[i];
      if (c == '`') {
        var run = 0;
        while (i + run < line.length && line[i + run] == '`') {
          run++;
        }
        final opener = '`' * run;
        final close = line.indexOf(opener, i + run);
        i = close >= 0 ? close + run : i + run;
        continue;
      }
      if (c == '[') {
        final end = _markerEnd(line, i);
        if (end != null) {
          _collect(line.substring(i + 1, end), sourceCount, found);
          i = end + 1;
          continue;
        }
      }
      i++;
    }
  }

  /// The index of the `]` closing a marker that opens at [start], or null
  /// when the bracket there isn't a marker.
  static int? _markerEnd(String line, int start) {
    if (start > 0 && (line[start - 1] == '\\' || line[start - 1] == '!')) {
      return null;
    }
    var end = start + 1;
    while (end < line.length && line[end] != ']') {
      final c = line[end];
      if (!_isDigit(c) && !_separators.contains(c)) return null;
      end++;
    }
    if (end >= line.length || end == start + 1) return null;
    if (end + 1 < line.length && '(:'.contains(line[end + 1])) return null;
    return end;
  }

  static void _collect(String inner, int sourceCount, Set<int> found) {
    for (final digits in inner.split(RegExp('[, \\-–]+'))) {
      if (digits.isEmpty || digits.length > 3) continue;
      final n = int.parse(digits);
      if (n < 1 || n > sourceCount) found.add(n);
    }
  }

  static bool _isDigit(String c) {
    final u = c.codeUnitAt(0);
    return u >= 0x30 && u <= 0x39;
  }

  /// What the reader is told under an answer with such markers, or null when
  /// there are none: "[7]", "[7] and [9]", "[7], [8] and [9]".
  static String? notice(List<int> numbers, int sourceCount) {
    if (numbers.isEmpty) return null;
    final marks = numbers.map((n) => '[$n]').toList();
    final named = marks.length == 1
        ? marks.single
        : '${marks.sublist(0, marks.length - 1).join(', ')} and ${marks.last}';
    final given = sourceCount == 1 ? '1 source' : '$sourceCount sources';
    final statements = marks.length == 1 ? 'statement' : 'statements';
    return 'This answer cites $named, but it was given only $given. '
        'Treat the $statements marked $named as unsupported.';
  }
}
