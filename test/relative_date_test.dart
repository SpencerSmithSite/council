import 'package:council/src/util/relative_date.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('yesterday is the previous calendar day across a clock change', () {
    expect(
      formatWhen(DateTime(2026, 3, 8, 23),
          reference: DateTime(2026, 3, 9)),
      'Yesterday',
    );
  });
}
