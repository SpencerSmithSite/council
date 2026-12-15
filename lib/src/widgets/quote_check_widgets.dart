import 'package:flutter/material.dart';

import '../services/search/quote_check.dart';
import '../theme/app_theme.dart';
import '../theme/quiet_widgets.dart';

/// "Exact", "Close" or "In part" beside a search result or an Ask citation:
/// how much weight it can bear as the source of the words asked about, in
/// the verdict's own terms (word for word, nearly, only in part). Nothing for
/// a passage that only shares words.
class QuoteMatchLabel extends StatelessWidget {
  final QuoteMatchKind kind;

  const QuoteMatchLabel(this.kind, {super.key});

  /// The label's word, or null for a passage that doesn't hold the words.
  static String? word(QuoteMatchKind kind) => switch (kind) {
        QuoteMatchKind.exact => 'Exact',
        QuoteMatchKind.near => 'Close',
        QuoteMatchKind.partial => 'In part',
        QuoteMatchKind.none => null,
      };

  @override
  Widget build(BuildContext context) {
    final text = word(kind);
    if (text == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final exact = kind == QuoteMatchKind.exact;
    final colour =
        exact ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant;
    return Semantics(
      label: switch (kind) {
        QuoteMatchKind.exact => 'Exact match',
        QuoteMatchKind.near => 'Close match',
        _ => 'Matches in part',
      },
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: colour.withValues(
                  alpha: kind == QuoteMatchKind.partial ? 0.3 : 0.5),
              width: 0.5),
        ),
        child: Text(
          text,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colour,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// The answer to "is this quote real?": how closely the library holds the
/// line, the words as the source has them, and whose they are. At the top of
/// Search's results, and above an Ask answer whose question quoted a line.
class QuoteVerdictCard extends StatelessWidget {
  final QuoteVerdict verdict;

  /// The source's own words where it matched, when a passage holds the line.
  final String? words;

  /// Who wrote the passage that holds it, and where it is.
  final String? author;
  final String? sourceTitle;
  final String? title;

  /// The author or work the search or question was kept inside, if any.
  final String? within;

  /// Opens the passage that holds it.
  final VoidCallback? onOpen;

  const QuoteVerdictCard({
    super.key,
    required this.verdict,
    this.words,
    this.author,
    this.sourceTitle,
    this.title,
    this.within,
    this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final found = words != null && verdict.kind != QuoteMatchKind.none;
    final author = this.author?.trim();
    final source = [
      if (author != null && author.isNotEmpty) author,
      if (sourceTitle?.isNotEmpty ?? false) sourceTitle!,
      if (title?.isNotEmpty ?? false) title!,
    ].join(' · ');
    final note = found ? verdict.attributionNote(author) : null;
    final also = found ? verdict.alsoNote : null;

    final card = Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const QuietLabel('Is this quote real?',
              padding: EdgeInsets.only(bottom: 6)),
          Text(
            verdict.headline(within: within),
            style: theme.textTheme.titleLarge?.copyWith(
              fontFamily: kDisplayFontFamily,
              fontWeight: FontWeight.w400,
              fontSize: 24,
              height: 1.1,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            verdict.explanation(within: within),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
          ),
          if (found) ...[
            const SizedBox(height: 14),
            QuietQuoted(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    words!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: kReadingFontFamily,
                      color: scheme.onSurface,
                      height: 1.45,
                    ),
                  ),
                  if (source.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      source,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (note != null) ...[
            const SizedBox(height: 10),
            Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (also != null) ...[
            const SizedBox(height: 4),
            Text(
              also,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );

    return QuietCell(
      child:
          found && onOpen != null ? InkWell(onTap: onOpen, child: card) : card,
    );
  }
}
