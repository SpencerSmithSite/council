/// The Psalms as the Greek and Latin Bibles number them.
///
/// The Douay-Rheims and Brenton's Septuagint count most of the Psalms one lower
/// than the King James Version does, and count a psalm's title as a verse or
/// two of it: "The LORD is my shepherd" is Psalm 23 in one and Psalm 22 in the
/// others. A passage is always cited as its own Bible numbers it, so this is
/// needed only where a question sets two Bibles side by side that number the
/// psalm differently.
///
/// The native Apple app has the same rule (`PsalmNumbering` in
/// apple/CouncilCore/Sources/CouncilCore/Reading/PsalmNumbering.swift), and both
/// are held to shared/golden/bibles.
library;

import 'scripture_reference.dart';

/// The Bibles that number the Psalms so.
const Set<String> greekNumberedBibles = {
  'the-holy-bible-douay-rheims-challoner-revision',
  'the-septuagint-brenton-s-english-translation',
};

/// A psalm of the King James Version, or a part of one, in the Greek
/// numbering.
class GreekPsalm {
  const GreekPsalm(this.reference, this.shift);

  /// The psalm there; its verses still as the King James numbers them.
  final ScriptureReference reference;

  /// What to add to those verses. Null where it is the difference between the
  /// number of verses that the two psalms have, which is the title's.
  final int? shift;

  /// Where [reference], a King James one, is in the Greek numbering: one psalm,
  /// or two for a psalm that is divided there, each with its own part of the
  /// verses. [reference] itself where it isn't in the Psalms.
  static List<GreekPsalm> of(ScriptureReference reference) {
    if (reference.book.name != 'Psalms' || reference.endChapter != null) {
      return [GreekPsalm(reference, 0)];
    }
    final verse = reference.verse;
    final last = reference.endVerse ?? verse;
    GreekPsalm at(int psalm, int? shift, {int from = 1, int? to}) {
      if (verse == null) {
        return GreekPsalm(ScriptureReference(reference.book, psalm), shift);
      }
      final first = verse < from ? from : verse;
      final end = to != null && last! > to ? to : last!;
      return GreekPsalm(
          ScriptureReference(reference.book, psalm,
              verse: first, endVerse: end == first ? null : end),
          shift);
    }

    return switch (reference.chapter) {
      9 => [at(9, 1)],
      10 => [at(9, 21)],
      114 => [at(113, 0)],
      115 => [at(113, 8)],
      116 => [
          if (verse == null || verse < 10) at(114, 0, to: 9),
          if (verse == null || last! > 9) at(115, -9, from: 10),
        ],
      147 => [
          if (verse == null || verse < 12) at(146, 0, to: 11),
          if (verse == null || last! > 11) at(147, -11, from: 12),
        ],
      < 9 || > 147 => [at(reference.chapter, null)],
      _ => [at(reference.chapter - 1, null)],
    };
  }
}
