import 'dart:convert';

import 'package:council/src/services/reading_log.dart';
import 'package:council/src/services/reading_plans.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => ReadingLogStore.onChanged = null);

  Future<String?> stored() async =>
      (await SharedPreferences.getInstance()).getString(ReadingLogStore.key);

  test('a day is logged once, in order, and says when it is new', () async {
    var told = 0;
    ReadingLogStore.onChanged = () => told++;
    final log = ReadingLogStore();
    expect(await log.record(DateTime(2026, 12, 17, 23, 59)), isTrue);
    expect(await log.record(DateTime(2026, 12, 17, 6)), isFalse);
    expect(await log.record(DateTime(2026, 3, 1)), isTrue);
    expect(await stored(), '["2026-03-01","2026-12-17"]');
    expect(told, 2);
  });

  test('what is not a day is left out, and the rest kept', () {
    expect(ReadingLogStore.decode(null), isEmpty);
    expect(ReadingLogStore.decode('not json'), isEmpty);
    expect(ReadingLogStore.decode('{}'), isEmpty);
    expect(
        ReadingLogStore.decode(jsonEncode([
          '2026-02-29',
          '2028-02-29',
          'today',
          4,
          '2026-13-01',
          '2026-1-1'
        ])),
        {'2028-02-29'});
  });

  test('a plan’s day logs today when newly marked, however it is marked',
      () async {
    final plans = ReadingPlanStore();
    await plans.add(ReadingPlan(
        id: 'p',
        name: 'Genesis',
        sourceId: 1,
        title: 'The Holy Bible',
        first: 0,
        count: 10,
        days: 5,
        started: DateTime(2026, 12, 1)));
    expect(await stored(), isNull);
    await plans.markRead('p', DateTime(2026, 12, 16, 9));
    expect(await stored(), '["2026-12-16"]');
    // From the list of every day, in any order.
    await plans.setRead('p', 3, true, DateTime(2026, 12, 17, 9));
    expect(await stored(), '["2026-12-16","2026-12-17"]');
    // A day already read is not read again.
    await plans.markRead('p', DateTime(2026, 12, 18, 9), day: 3);
    // Nor is taking one back, or a plan that isn't there.
    await plans.markUnread('p');
    await plans.markRead('gone', DateTime(2026, 12, 19, 9));
    expect(await stored(), '["2026-12-16","2026-12-17"]');
  });

  test('a chapter is read by reading on into the next', () {
    final reading = ChapterReading();
    expect(reading.settled(4), isFalse); // Opened there.
    expect(reading.settled(5), isTrue);
    expect(reading.settled(5), isFalse);
    expect(reading.settled(4), isFalse); // Back.
    expect(reading.settled(7), isFalse); // Paged past two.
    reading.jumped();
    expect(reading.settled(8), isFalse); // From the contents.
    expect(reading.settled(9), isTrue);
  });
}
