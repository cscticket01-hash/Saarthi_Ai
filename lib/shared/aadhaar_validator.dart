/// Offline UIDAI Verhoeff checksum validator for 12-digit Aadhaar numbers.
class AadhaarValidator {
  AadhaarValidator._();

  static const List<List<int>> _d = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
    [1, 2, 3, 4, 0, 6, 7, 8, 9, 5],
    [2, 3, 4, 0, 1, 7, 8, 9, 5, 6],
    [3, 4, 0, 1, 2, 8, 9, 5, 6, 7],
    [4, 0, 1, 2, 3, 9, 5, 6, 7, 8],
    [5, 9, 8, 7, 6, 0, 4, 3, 2, 1],
    [6, 5, 9, 8, 7, 1, 0, 4, 3, 2],
    [7, 6, 5, 9, 8, 2, 1, 0, 4, 3],
    [8, 7, 6, 5, 9, 3, 2, 1, 0, 4],
    [9, 8, 7, 6, 5, 4, 3, 2, 1, 0],
  ];

  static const List<List<int>> _p = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
    [1, 5, 7, 6, 2, 8, 3, 0, 9, 4],
    [5, 8, 0, 3, 7, 9, 6, 1, 4, 2],
    [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
    [9, 4, 5, 3, 1, 2, 6, 8, 7, 0],
    [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
    [2, 7, 9, 3, 8, 0, 6, 4, 1, 5],
    [7, 0, 4, 6, 9, 1, 3, 2, 5, 8],
  ];

  /// Returns `true` when [raw] is a valid 12-digit Aadhaar number (starts with
  /// 2-9, not all identical digits, and satisfies the UIDAI Verhoeff checksum).
  static bool isValid(String raw) {
    final digits = raw.trim();
    if (!RegExp(r'^[2-9][0-9]{11}$').hasMatch(digits)) return false;
    if (digits.split('').toSet().length == 1) return false;
    var c = 0;
    for (var i = 0; i < digits.length; i++) {
      final digit = digits.codeUnitAt(digits.length - 1 - i) - 48;
      c = _d[c][_p[i % 8][digit]];
    }
    return c == 0;
  }

  /// Inline UI error message for optional Aadhaar text fields.
  static String? errorText(String raw) {
    final digits = raw.trim();
    if (digits.isEmpty) return null;
    if (digits.startsWith('0') || digits.startsWith('1')) {
      return 'Aadhaar cannot start with 0 or 1';
    }
    if (!RegExp(r'^[0-9]{12}$').hasMatch(digits)) {
      return 'Enter 12 digits (${digits.length}/12)';
    }
    if (!isValid(digits)) {
      return 'Invalid Aadhaar (Verhoeff checksum failed)';
    }
    return null;
  }
}
