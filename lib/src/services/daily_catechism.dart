import 'dart:convert';

import 'package:flutter/services.dart';

/// One catechism question for Home, from assets/daily_catechism.json (built
/// from the corpus by tools/build_daily_catechism.py).
class CatechismQuestion {
  /// "Q. 1", or the part a question belongs to ("The First Commandment")
  /// where the catechism doesn't number them.
  final String label;
  final String question;
  final String answer;

  /// The catechism and the content unit holding the question, to open it.
  final int sourceId;
  final int unitId;

  /// The catechism's full title, as the library shows it.
  final String catechismTitle;

  const CatechismQuestion({
    required this.label,
    required this.question,
    required this.answer,
    required this.sourceId,
    required this.unitId,
    required this.catechismTitle,
  });
}

/// A catechism Home can ask from.
class Catechism {
  final String id;
  final String title;

  /// The name in the chooser: "Westminster Shorter".
  final String shortTitle;
  final int sourceId;
  final List<({String label, String question, String answer, int unitId})>
      questions;

  const Catechism({
    required this.id,
    required this.title,
    required this.shortTitle,
    required this.sourceId,
    required this.questions,
  });
}

/// The catechisms Home can ask from, and the question for a date: entry
/// (days since 1 January 2000) mod count, counted in the reader's calendar,
/// the same rule the native Apple app uses, so both show the same question
/// on the same day. Unlike the verse, which follows the day of the year, the
/// count runs on across New Year, so a long catechism is asked through to
/// its end.
class DailyCatechisms {
  static const asset = 'assets/daily_catechism.json';

  /// The preference holding the chosen catechism's id, or [off]. Absent
  /// means the default.
  static const key = 'daily_catechism';

  /// Hides the question from Home.
  static const off = 'off';

  final String defaultId;
  final List<Catechism> catechisms;

  const DailyCatechisms(this.defaultId, this.catechisms);

  static DailyCatechisms? _cached;

  static Future<DailyCatechisms> load() async {
    final cached = _cached;
    if (cached != null) return cached;
    final doc =
        jsonDecode(await rootBundle.loadString(asset)) as Map<String, dynamic>;
    return _cached = DailyCatechisms.fromJson(doc);
  }

  factory DailyCatechisms.fromJson(Map<String, dynamic> doc) =>
      DailyCatechisms(doc['default'] as String, [
        for (final c
            in (doc['catechisms'] as List).cast<Map<String, dynamic>>())
          Catechism(
            id: c['id'] as String,
            title: c['title'] as String,
            shortTitle: c['shortTitle'] as String,
            sourceId: c['sourceId'] as int,
            questions: [
              for (final q
                  in (c['questions'] as List).cast<Map<String, dynamic>>())
                (
                  label: q['label'] as String,
                  question: q['question'] as String,
                  answer: q['answer'] as String,
                  unitId: q['unitId'] as int,
                ),
            ],
          ),
      ]);

  /// The catechism a stored choice names: the default when nothing (or a
  /// catechism no longer offered) is stored, none when it is [off].
  Catechism? catechismFor(String? choice) {
    if (choice == off || catechisms.isEmpty) return null;
    for (final c in catechisms) {
      if (c.id == choice) return c;
    }
    for (final c in catechisms) {
      if (c.id == defaultId) return c;
    }
    return catechisms.first;
  }

  /// The question for [date] from the chosen catechism.
  CatechismQuestion? forDate(DateTime date, String? choice) {
    final catechism = catechismFor(choice);
    if (catechism == null || catechism.questions.isEmpty) return null;
    final q = catechism.questions[dayNumber(date) % catechism.questions.length];
    return CatechismQuestion(
      label: q.label,
      question: q.question,
      answer: q.answer,
      sourceId: catechism.sourceId,
      unitId: q.unitId,
      catechismTitle: catechism.title,
    );
  }

  /// Whole days from 1 January 2000 to [date]'s calendar day: 0 on that day.
  /// Counted between UTC midnights of the two dates, so a clock change in the
  /// reader's time zone doesn't move it.
  static int dayNumber(DateTime date) {
    final days = DateTime.utc(date.year, date.month, date.day)
        .difference(DateTime.utc(2000))
        .inDays;
    return days < 0 ? 0 : days;
  }
}
