import 'package:flutter/material.dart';

/// A grouped list section: several rows joined inside one filled card with
/// plain dividers, under a small header, rather than a stack of separate
/// `Card`s with gaps between every row.
class InsetGroup extends StatelessWidget {
  /// A small header above the section, in spaced capitals.
  final String? header;

  /// Explanatory text below the section, in a muted footnote style, to explain
  /// a toggle without cluttering the row.
  final String? footer;

  final List<Widget> children;

  const InsetGroup({
    super.key,
    this.header,
    this.footer,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final separated = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      separated.add(children[i]);
      if (i != children.length - 1) {
        separated.add(Divider(
          height: 0.5,
          thickness: 0.5,
          indent: 0,
          color: theme.dividerTheme.color,
        ));
      }
    }

    final section = DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: theme.dividerTheme.color ?? scheme.outlineVariant,
            width: 0.5),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        // A transparent Material sitting *above* the section's opaque fill, so
        // the ink splashes of the rows (ListTiles, InkWells) paint on it and
        // stay visible. Without it their nearest Material is the Scaffold,
        // whose ink is hidden behind this section's colour.
        child: Material(
          type: MaterialType.transparency,
          child: Column(children: separated),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            // The Quiet design's section label on every platform: small
            // spaced capitals in the secondary ink, as on Home.
            child: Semantics(
              header: true,
              child: Text(
                header!.toUpperCase(),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 1.6,
                ),
              ),
            ),
          ),
        section,
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
            child: Text(
              footer!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}
