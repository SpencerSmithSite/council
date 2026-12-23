import 'package:council/src/screens/content_detail_screen.dart';
import 'package:council/src/services/database_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// A library that can't be read says nothing about the passage: the screen
/// says so and tries again, rather than spinning or calling it removed.
class _Library extends Fake implements DatabaseService {
  bool broken = true;

  @override
  Future<Map<String, dynamic>?> getContentUnit(int id) async =>
      broken ? throw StateError('busy') : null;
}

void main() {
  testWidgets('a failed read offers another try', (tester) async {
    final library = _Library();
    await tester.pumpWidget(Provider<DatabaseService>.value(
      value: library,
      child: const MaterialApp(home: ContentDetailScreen(contentId: 1)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('This passage could not be read'), findsOneWidget);

    library.broken = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('This passage is no longer available'), findsOneWidget);
  });
}
