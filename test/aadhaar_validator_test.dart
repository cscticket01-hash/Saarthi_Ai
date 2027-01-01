import 'package:flutter_test/flutter_test.dart';
import '../lib/shared/aadhaar_validator.dart';

void main() {
  test('AadhaarValidator accepts valid Verhoeff 12-digit numbers and rejects invalid ones', () {
    // Valid Verhoeff checksum 12-digit sample (starts with 2-9).
    expect(AadhaarValidator.isValid('234123412346'), isTrue);

    // Fails Verhoeff checksum (last digit altered).
    expect(AadhaarValidator.isValid('234123412345'), isFalse);

    // Starts with 0 or 1 (not issued by UIDAI).
    expect(AadhaarValidator.isValid('034123412346'), isFalse);
    expect(AadhaarValidator.isValid('134123412346'), isFalse);

    // Wrong length or non-digits.
    expect(AadhaarValidator.isValid('12345'), isFalse);
    expect(AadhaarValidator.isValid('23412341234a'), isFalse);
  });
}
