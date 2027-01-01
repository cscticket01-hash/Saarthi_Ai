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

    // Wrong length or non-digits or identical digits.
    expect(AadhaarValidator.isValid('12345'), isFalse);
    expect(AadhaarValidator.isValid('23412341234a'), isFalse);
    expect(AadhaarValidator.isValid('222222222222'), isFalse);

    // Inline UI errorText messages.
    expect(AadhaarValidator.errorText(''), isNull);
    expect(AadhaarValidator.errorText('234123412346'), isNull);
    expect(AadhaarValidator.errorText('12345'), contains('0 or 1'));
    expect(AadhaarValidator.errorText('23456'), contains('12 digits'));
    expect(AadhaarValidator.errorText('234123412345'), contains('Verhoeff checksum'));
  });
}
