import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:council/src/services/reading_plans.dart';
import 'package:council/src/services/reading_widgets.dart';
import 'package:council/src/widgets/reading_plan_days.dart';

/// The list of every day in a plan: ticking any day, and going by the date.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final titles = <String?>[
    for (var i = 1; i <= 50; i++) 'Genesis $i',
  ];

  Future<void> show(WidgetTester tester) async {
    await ReadingPlanStore().add(ReadingPlan(
      id: '1',
      name: 'Genesis in a month',
      sourceId: 1,
      title: 'The Holy Bible',
      first: 0,
      count: 50,
      days: 25,
      started: DateTime(2026, 12, 1),
    ));
    await tester.pumpWidget(MaterialApp(
      home: ReadingPlanDaysScreen(
        planId: '1',
        titles: titles,
        onOpen: (_) async {},
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('shows a day marked read on a widget while it is open',
      (tester) async {
    await show(tester);
    await ReadingPlanStore().markRead('1', DateTime.now(), day: 0);
    await tester.pumpAndSettle();
    expect(find.text('0 of 25 days read'), findsOneWidget);
    ReadingWidgets.instance.changes.value++;
    await tester.pumpAndSettle();
    expect(find.text('1 of 25 days read'), findsOneWidget);

    // And stops listening once it is closed.
    await tester.pumpWidget(const SizedBox());
    ReadingWidgets.instance.changes.value++;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a day that can’t be marked says so, and shows what is stored',
      (tester) async {
    await show(tester);
    const channel = MethodChannel('site.spencersmith.council/widgets');
    final messenger = tester.binding.defaultBinaryMessenger;
    ReadingWidgets.supportedInTest = true;
    messenger.setMockMethodCallHandler(channel, (_) async {
      // A widget has marked the first day, and nothing answers.
      final plan = (await ReadingPlanStore().load()).single;
      await SharedPreferencesStorePlatform.instance.setValue(
          'String',
          'flutter.${ReadingPlanStore.key}',
          jsonEncode([
            plan.copyWith(readDays: {0}).toJson()
          ]));
      return null;
    });
    addTearDown(() {
      ReadingWidgets.supportedInTest = false;
      messenger.setMockMethodCallHandler(channel, null);
    });
    await tester.tap(find.byTooltip('Mark read').at(2));
    await tester.pumpAndSettle();
    expect(find.text('1 of 25 days read'), findsOneWidget);
    expect(find.textContaining('couldn’t be saved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lists every day by its portion and ticks any of them',
      (tester) async {
    await show(tester);
    expect(find.text('Genesis 1–2'), findsOneWidget);
    expect(find.text('Genesis 5–6'), findsOneWidget);
    expect(find.text('0 of 25 days read'), findsOneWidget);

    await tester.tap(find.byTooltip('Mark read').at(2));
    await tester.pumpAndSettle();
    expect((await ReadingPlanStore().load()).single.readDays, {2});
    expect(find.text('1 of 25 days read'), findsOneWidget);

    await tester.tap(find.byTooltip('Mark unread'));
    await tester.pumpAndSettle();
    expect((await ReadingPlanStore().load()).single.readDays, isEmpty);
  });

  testWidgets('goes by the date, showing each day\'s date', (tester) async {
    await show(tester);
    await tester.tap(find.text('Go by the date'));
    await tester.pumpAndSettle();
    final plan = (await ReadingPlanStore().load()).single;
    expect(plan.byDate, isTrue);
    expect(find.textContaining('Today'), findsOneWidget);
  });
}
