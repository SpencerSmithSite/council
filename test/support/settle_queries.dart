import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Let the queries a screen started actually run, and draw what they brought.
///
/// `testWidgets` drives a fake clock and sqflite completes on the real event
/// loop, so without turning the real loop here nothing the screen asked for
/// ever arrives.
///
/// Waits on the databases rather than on the clock. A database answers its
/// queries in order, so a query of this function's own comes back only when
/// everything the screen had asked by then has. That takes a millisecond on an
/// idle machine and as long as it needs on a busy one, where a fixed wait is
/// too long for the first and may be too short for the second. The short pause
/// after it is for what isn't a query: an asset, a file, a zero timer.
///
/// A set number of rounds rather than settled, because a screen that is still
/// loading is showing a spinner, and a spinner never settles. Several turns to
/// a round, because one answer is often the next query's question. Only for
/// screens that wait on nothing slower: `compute` starts an isolate, and this
/// doesn't wait for one.
Future<void> settleQueries(
    WidgetTester tester, Iterable<Database> databases) async {
  for (var round = 0; round < 6; round++) {
    await tester.runAsync(() async {
      for (var turn = 0; turn < 4; turn++) {
        for (final database in databases) {
          await database.rawQuery('SELECT 1');
        }
        await Future<void>.delayed(const Duration(milliseconds: 3));
      }
    });
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
}
