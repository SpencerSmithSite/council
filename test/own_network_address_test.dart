import 'package:council/src/services/inference/cloud_consent.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only real addresses on the reader\'s own network count as theirs', () {
    for (final own in [
      'http://127.0.0.1:11434',
      'localhost:11434',
      '192.168.1.20',
      'http://172.16.0.4',
    ]) {
      expect(isOwnNetworkAddress(own), isTrue, reason: own);
    }
    for (final other in [
      'http://127.0.0.999',
      '192.168.1.300',
      '172.32.0.1',
      'https://api.example.com',
    ]) {
      expect(isOwnNetworkAddress(other), isFalse, reason: other);
    }
  });
}
