import 'package:flutter/material.dart';

import '../reader/bible_layout.dart';
import '../theme/app_theme.dart';

/// How a chapter of the Bible opens: the book's name in small spaced capitals
/// and the chapter's number set very large, as a printed Bible opens one.
///
/// A number rather than a decorated first letter, so it is the same opening in
/// any language. Where the window leaves a wide enough margin beside the text,
/// the opening stands in it and the words begin at the top of the page.
class ChapterHeading extends StatelessWidget {
  final ChapterOpening opening;

  /// The empty space to the left of the text.
  final double margin;

  const ChapterHeading(
      {super.key, required this.opening, required this.margin});

  static const double _size = 112;
  static const double _marginSize = 176;

  /// Room for three figures of the larger size, and some air: "119".
  static const double _marginNeeded = 280;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final beside = margin >= _marginNeeded;
    final heading = Semantics(
      header: true,
      label: '${opening.book} ${opening.number}',
      excludeSemantics: true,
      // Already large: at the largest text sizes it would fill the screen.
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: Column(
          crossAxisAlignment:
              beside ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              opening.book.toUpperCase(),
              style: TextStyle(
                fontFamily: kReadingFontFamily,
                fontSize: 13,
                height: 1.3,
                letterSpacing: 2.6,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${opening.number}',
              style: TextStyle(
                fontFamily: kDisplayFontFamily,
                fontSize: beside ? _marginSize : _size,
                height: 0.86,
                letterSpacing: -2,
                color: scheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
    if (!beside) {
      return Padding(
          padding: const EdgeInsets.only(bottom: 20), child: heading);
    }
    // Drawn in the margin, out of the way of the text's own layout.
    return SizedBox(
      height: 8,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: 0,
            left: -margin,
            width: margin - 52,
            child: heading,
          ),
        ],
      ),
    );
  }
}
