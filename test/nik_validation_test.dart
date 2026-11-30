import 'package:flutter_test/flutter_test.dart';
import 'package:smart_id_extractor/utils/ext.dart';

// Dummy test NIKs built to Indonesian civil registry structure (not real individuals).
void main() {
  group('NIK Structural Validation (isPlausibleNik)', () {
    test('isPlausibleNik accepts structurally valid NIKs', () {
      expect('3171011708900001'.isPlausibleNik, isTrue); // Male, 17-08-90
      expect(
          '3171015708900001'.isPlausibleNik, isTrue); // Female (17 + 40 = 57)
      expect('3201010101950002'.isPlausibleNik, isTrue);
    });

    test('isPlausibleNik rejects OCR noise and non-standard digits', () {
      expect('317101170890000'.isPlausibleNik, isFalse); // 15 digits
      expect('31710117089000001'.isPlausibleNik, isFalse); // 17 digits
      expect('0971011708900001'.isPlausibleNik, isFalse); // Province code < 11
      expect('3171013508900001'.isPlausibleNik, isFalse); // Invalid day 35
      expect('3171011713900001'.isPlausibleNik, isFalse); // Invalid month 13
      expect('3171011708900000'.isPlausibleNik, isFalse); // Serial number 0000
      expect('31710117O8900001'.isPlausibleNik, isFalse); // Contains letter O
    });
  });
}
