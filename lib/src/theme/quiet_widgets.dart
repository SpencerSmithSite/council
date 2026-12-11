import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_theme.dart';

// The few pieces every screen of the Quiet design is built from, so the
// Library, Ask, Notes and Search screens read as one book with Home rather
// than as separate apps: one measure for the page, one kind of section
// label, one kind of cell, one empty state.

/// The width the content of a screen keeps to on a wide window. Lines of
/// text and rows of works stop being easy to follow well before a desktop
/// window's width, so past this the page grows margins instead.
const double kQuietMeasure = 760;

/// How far content has to come in from each side, beyond its usual 16-point
/// inset, to keep to [kQuietMeasure] in a window [width] wide. Zero on a
/// phone.
double quietExtraInset(double width) =>
    math.max(0, (width - kQuietMeasure) / 2).floorToDouble();

/// [child], held to the measure in the middle of a wide window.
///
/// For a scrolling list, pad the list with [quietExtraInset] instead, so the
/// whole window still scrolls it.
class QuietMeasure extends StatelessWidget {
  final Widget child;

  const QuietMeasure({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kQuietMeasure),
          child: child,
        ),
      );
}

/// A section's name: small, grey, spaced capitals, as on Home.
class QuietLabel extends StatelessWidget {
  final String text;
  final EdgeInsetsGeometry padding;

  /// Something at the end of the line, such as a count.
  final Widget? trailing;

  const QuietLabel(
    this.text, {
    super.key,
    this.padding = const EdgeInsets.only(bottom: 12),
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = Text(
      text.toUpperCase(),
      style: theme.textTheme.labelMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        letterSpacing: 1.6,
      ),
    );
    return Semantics(
      header: true,
      child: Padding(
        padding: padding,
        child: trailing == null
            ? label
            : Row(children: [Expanded(child: label), trailing!]),
      ),
    );
  }
}

/// A cell: the page's white (or, at night, its lifted blue-grey) with a
/// hairline edge. A [Material], so the ink of a tile inside it shows.
class QuietCell extends StatelessWidget {
  final Widget child;
  final double radius;

  const QuietCell({super.key, required this.child, this.radius = 16});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: theme.dividerColor, width: 0.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// What a screen says when it has nothing to show: a line in the display
/// serif, a sentence beneath, and at most one way forward. No large icon: the
/// type carries it.
class QuietEmptyState extends StatelessWidget {
  final String title;
  final String? message;
  final Widget? action;

  const QuietEmptyState({
    super.key,
    required this.title,
    this.message,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall
                ?.copyWith(color: theme.colorScheme.onSurface),
          ),
          if (message != null) ...[
            const SizedBox(height: 10),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ],
          if (action != null) ...[
            const SizedBox(height: 16),
            action!,
          ],
        ],
      ),
    );
  }
}

/// The touch of flair on a quoted passage (the passage at the top of a note,
/// the passage pinned above Ask): a large opening quotation mark in
/// Instrument Serif, in the accent, set into [child]'s top-left corner, with
/// the passage stepped in beside it. Wrap the card's content, inside its
/// padding. It took the place of an accent rule down the left edge (asked
/// 2026-12-10, chosen 2026-12-11), as the Apple app's `quietQuotationMark`.
class QuietQuoted extends StatelessWidget {
  final Widget child;

  /// For a passage kept in view as a reminder (the pinned banner) rather
  /// than read in place: set beside [TextTheme.bodySmall] instead of
  /// [TextTheme.bodyMedium], with a slightly smaller mark.
  final bool compact;

  const QuietQuoted({super.key, required this.child, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text =
        compact ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium;
    final passageSize =
        MediaQuery.textScalerOf(context).scale(text?.fontSize ?? 14);
    // Instrument Serif's “ is small for its em (its ink is 0.228 of the size
    // tall, measured from the bundled font), so this makes the ink about one
    // and a half lines of the passage tall.
    final size = passageSize * (compact ? 1.3 : 1.5) / 0.228;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          // The mark's ink is 0.26 of its size wide; the rest is the space
          // between it and the passage.
          padding: EdgeInsets.only(left: size * 0.38),
          child: child,
        ),
        Positioned(
          left: 0,
          // The ink starts 0.2 of the size below the line's top (ascent 0.99,
          // top of the mark 0.79): lift it so its top meets the top of the
          // passage's first line, which sits a little below the passage's own
          // top (0.165, as measured in the Apple app).
          top: -size * 0.165,
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: Text(
                '\u201C',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontFamily: kDisplayFontFamily,
                  fontSize: size,
                  // The face's own ascent plus descent, so the line box is
                  // the font's and the measurements above hold.
                  height: 1.3,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The title of a work as a row shows it: Literata, a little larger than the
/// interface text around it, so works read as books rather than settings.
TextStyle? quietWorkTitle(BuildContext context) =>
    Theme.of(context).textTheme.bodyLarge?.copyWith(
          fontFamily: kReadingFontFamily,
          fontSize: 17,
          fontWeight: FontWeight.w500,
          color: Theme.of(context).colorScheme.onSurface,
        );

/// A caution: something to know before going on, not something broken (that
/// is the error colour). The same amber in every theme, matching the Apple
/// app's `CouncilPalette.caution`: deep enough to read on a light page and
/// lighter on a dark one.
Color cautionColor(Brightness brightness) => brightness == Brightness.dark
    ? const Color(0xFFE3B341)
    : const Color(0xFF8A5A00);

/// The "sent off this device" warnings the reader has dismissed, one key per
/// destination, so a new one warns again. Settings' Reset All clears it
/// (`SettingsService.clearAll`). The Apple app uses the same key.
const String privacyNoticesDismissedKey = 'privacy_notices_dismissed';
