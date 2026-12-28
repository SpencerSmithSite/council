import 'package:flutter_test/flutter_test.dart';

/// Let a database read or write that the widget started actually run.
///
/// `testWidgets` drives a fake clock, and sqflite's work completes on the
/// real event loop — so without turning the real loop here, every query the
/// UI kicks off simply never finishes and the test hangs rather than fails.
///
/// Alternated rather than done once, because a screen typically issues
/// several queries in turn and each one's `setState` only lands on the next
/// pump — and pumped a fixed number of frames rather than settled, because a
/// screen that is still loading is showing a spinner, and a spinner never
/// settles.
Future<void> settleDatabase(WidgetTester tester) async {
  for (var round = 0; round < 6; round++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
}
