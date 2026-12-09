import 'package:flutter_test/flutter_test.dart';
import 'package:council/src/screens/home_screen.dart';

void main() {
  test('a Bible counts chapters within the book', () {
    final titles = [
      for (var i = 1; i <= 50; i++) 'Genesis $i',
      for (var i = 1; i <= 16; i++) 'Romans $i',
    ];
    final p = ReadingProgress.of(titles, 50 + 7)!;
    expect((p.position, p.count, p.grouped), (8, 16, true));
    expect(p.fraction, closeTo(0.5, 1e-9));
  });

  test('a short work counts its sections', () {
    final titles = [for (var i = 1; i <= 12; i++) 'Article $i'];
    final p = ReadingProgress.of(titles, 3)!;
    expect((p.position, p.count, p.grouped), (4, 12, false));
  });

  test('an index outside the work gives nothing', () {
    expect(ReadingProgress.of(['One', 'Two'], 5), isNull);
  });
}
