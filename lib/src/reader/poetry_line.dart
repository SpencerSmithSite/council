import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A stretch of text with one style, kept as words rather than as a span so a
/// line can be cut in two where it wraps.
class TextRun {
  final String text;
  final TextStyle? style;
  final GestureRecognizer? recognizer;
  final String? semanticsLabel;

  /// The width of an empty run: a paragraph's indent.
  final double? _width;

  const TextRun(this.text, TextStyle this.style,
      {this.recognizer, this.semanticsLabel})
      : _width = null;

  /// Empty space, which counts as one code unit of the laid-out text.
  const TextRun.space(double width)
      : text = '\uFFFC',
        style = null,
        recognizer = null,
        semanticsLabel = null,
        _width = width;

  bool get isSpace => _width != null;

  /// The run, or its code units from [from] to [to]. A screen reader says the
  /// whole run at its beginning.
  InlineSpan span([int from = 0, int? to]) {
    if (_width case final width?) {
      return WidgetSpan(child: SizedBox(width: width));
    }
    final label = from == 0
        ? semanticsLabel ?? (to == null || to == text.length ? null : text)
        : '';
    if (label == '') {
      return _UnspokenSpan(text.substring(from, to), style, recognizer);
    }
    return TextSpan(
      text: text.substring(from, to),
      style: style,
      recognizer: recognizer,
      semanticsLabel: label,
    );
  }
}

/// Words that were read out with others. They can still be tapped, but a
/// screen reader doesn't stop at them: a span with a recognizer of its own is a
/// stop even when it has nothing to say.
class _UnspokenSpan extends TextSpan {
  final GestureRecognizer? _onTap;

  const _UnspokenSpan(String text, TextStyle? style, this._onTap)
      : super(
          text: text,
          style: style,
          mouseCursor:
              _onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        );

  @override
  void computeSemanticsInformation(
      List<InlineSpanSemanticsInformation> collector,
      {Locale? inheritedLocale,
      bool inheritedSpellOut = false}) {
    collector.add(InlineSpanSemanticsInformation(text!, semanticsLabel: ''));
  }

  @override
  void handleEvent(PointerEvent event, HitTestEntry entry) {
    if (event is PointerDownEvent) _onTap?.addPointer(event);
  }

  @override
  bool operator ==(Object other) =>
      super == other && other is _UnspokenSpan && other._onTap == _onTap;

  @override
  int get hashCode => Object.hash(super.hashCode, _onTap);
}

/// A line of poetry, whose turnover is set further in: the part that doesn't
/// fit stands [hang] to the right of where the line began, as a printed psalm
/// has it, so it can't be taken for a line of its own.
///
/// Flutter has no hanging indent, so the line is measured, and set as two
/// texts when it doesn't fit.
class PoetryLine extends StatelessWidget {
  final List<TextRun> runs;
  final double hang;

  const PoetryLine({super.key, required this.runs, required this.hang});

  /// [runs] from [start] to [end], in code units of the whole line.
  TextSpan _cut(int start, int end) {
    final spans = <InlineSpan>[];
    var at = 0;
    for (final run in runs) {
      final from = (start - at).clamp(0, run.text.length);
      final to = (end - at).clamp(0, run.text.length);
      if (from < to) spans.add(run.span(from, to));
      at += run.text.length;
    }
    return TextSpan(children: spans);
  }

  @override
  Widget build(BuildContext context) {
    final whole = runs.map((run) => run.text).join();
    // What Text itself would apply, or the measure isn't of what is shown.
    var style = DefaultTextStyle.of(context).style;
    if (MediaQuery.boldTextOf(context)) {
      style = style.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(builder: (context, constraints) {
      final painter = TextPainter(
        text: TextSpan(style: style, children: [_cut(0, whole.length)]),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout(maxWidth: constraints.maxWidth);
      final end = painter.getLineBoundary(const TextPosition(offset: 0)).end;
      painter.dispose();
      if (end <= 0 || end >= whole.length) {
        return Text.rich(_cut(0, whole.length));
      }
      // Without the space the line broke at, which a highlight would colour.
      final shown = whole.substring(0, end).trimRight().length;
      final rest = Padding(
        padding: EdgeInsetsDirectional.only(start: hang),
        child: Text.rich(_cut(end, whole.length)),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(_cut(0, shown)),
          // Its words have been said with the line's, unless a verse begins
          // in it.
          _opens(end) ? rest : ExcludeSemantics(child: rest),
        ],
      );
    });
  }

  /// Whether a run after the first [end] code units is still to be read out.
  bool _opens(int end) {
    var at = 0;
    for (final run in runs) {
      if (at >= end && run.text.trim().isNotEmpty && run.semanticsLabel != '') {
        return true;
      }
      at += run.text.length;
    }
    return false;
  }
}
