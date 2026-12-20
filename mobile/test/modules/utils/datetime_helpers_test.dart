import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/utils/datetime_helpers.dart';

void main() {
  group('tryFromSecondsSinceEpoch', () {
    test('returns null for null input', () {
      final result = tryFromSecondsSinceEpoch(null);
      expect(result, isNull);
    });

    test('returns null for value above maximum allowed range', () {
      const seconds = 8640000000000000 ~/ 1000 + 1;
      final result = tryFromSecondsSinceEpoch(seconds);
      expect(result, isNull);
    });

    test('returns correct DateTime for minimum allowed value', () {
      const seconds = -62135596800000 ~/ 1000;
      final result = tryFromSecondsSinceEpoch(seconds);
      expect(result, DateTime.fromMillisecondsSinceEpoch(-62135596800000));
    });

    test('returns correct DateTime for maximum allowed value', () {
      const seconds = 8640000000000000 ~/ 1000;
      final result = tryFromSecondsSinceEpoch(seconds);
      expect(result, DateTime.fromMillisecondsSinceEpoch(8640000000000000));
    });

    test('returns correct DateTime for negative timestamp', () {
      const seconds = -1577836800;
      final result = tryFromSecondsSinceEpoch(seconds);
      expect(result, DateTime.fromMillisecondsSinceEpoch(-1577836800 * 1000));
    });

    test('returns correct DateTime for zero timestamp', () {
      const seconds = 0;
      final result = tryFromSecondsSinceEpoch(seconds);
      expect(result, DateTime.fromMillisecondsSinceEpoch(0));
    });

    test('returns correct DateTime for recent timestamp', () {
      final now = DateTime.now();
      final seconds = now.millisecondsSinceEpoch ~/ 1000;
      final result = tryFromSecondsSinceEpoch(seconds);
      expect(result?.year, now.year);
      expect(result?.month, now.month);
      expect(result?.day, now.day);
    });
  });
}
