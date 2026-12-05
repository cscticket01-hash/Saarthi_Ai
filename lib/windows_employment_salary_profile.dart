import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

/// Shared, school-neutral employment and recurring salary profile.
///
/// The profile is stored in a school_settings payroll structure document,
/// separately from the teacher/staff identity record. This keeps existing
/// directory schemas and identity ownership unchanged.
class WindowsEmploymentSalaryProfile {
  static const employmentTypes = ['Permanent', 'Contractual', 'Guest'];
  static const incrementTypes = ['Percentage', 'Fixed Amount', 'No Increment'];

  static String structureId(String staffId) {
    if (staffId.trim().isEmpty) throw ArgumentError('Staff identity is required.');
    return 'payroll_salary_structure_${sha256.convert(utf8.encode(staffId))}';
  }

  static DateTime? parseDate(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    final match = RegExp(r'^(\\d{2})/(\\d{2})/(\\d{4})$').firstMatch(text);
    final parsed = match == null
        ? DateTime.tryParse(text)
        : DateTime.tryParse('${match.group(3)}-${match.group(2)}-${match.group(1)}');
    if (parsed == null) return null;
    final iso = dateKey(parsed);
    final expected = match == null ? text : iso;
    return iso == expected ? DateTime(parsed.year, parsed.month, parsed.day) : null;
  }

  static String dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static String formatDate(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  static int moneyPaise(String raw) {
    final text = raw.trim();
    if (!RegExp(r'^\\d{1,9}(\\.\\d{1,2})?$').hasMatch(text)) {
      throw const FormatException('Enter a valid salary amount with up to two decimal places.');
    }
    final parts = text.split('.');
    return int.parse(parts[0]) * 100 +
        (parts.length == 1 ? 0 : int.parse(parts[1].padRight(2, '0')));
  }

  static String formatPaise(int paise) => (paise / 100).toStringAsFixed(2);

  static String normalizeEmploymentType(String value) {
    final text = value.trim().toLowerCase();
    if (text == 'permanent') return 'Permanent';
    if (text == 'contract' || text == 'contractual') return 'Contractual';
    if (text == 'guest' || text == 'guest teacher' || text == 'guest staff') return 'Guest';
    throw ArgumentError('Select Permanent, Contractual or Guest employment.');
  }

  static String normalizeIncrementType(String value) {
    final text = value.trim().toLowerCase();
    if (text == 'percentage' || text == 'percent') return 'Percentage';
    if (text == 'fixed amount' || text == 'fixed') return 'Fixed Amount';
    if (text == 'no increment' || text == 'none') return 'No Increment';
    throw ArgumentError('Select a yearly increment policy.');
  }

  static Map<String, dynamic> build({
    required String staffId,
    required String employmentType,
    required String joiningDate,
    required String contractEndDate,
    required int basicPaise,
    int allowancePaise = 0,
    int deductionPaise = 0,
    required String incrementType,
    String incrementValue = '',
    String firstIncrementDate = '',
  }) {
    if (staffId.trim().isEmpty) throw ArgumentError('Staff identity is required.');
    final employment = normalizeEmploymentType(employmentType);
    final increment = normalizeIncrementType(incrementType);
    final joined = parseDate(joiningDate);
    if (joined == null) throw const FormatException('A valid joining date is required.');
    final end = parseDate(contractEndDate);
    if (employment != 'Permanent' && end == null) {
      throw const FormatException('Contract end date is required for Contractual / Guest employment.');
    }
    if (end != null && end.isBefore(joined)) {
      throw const FormatException('Contract end date cannot be before the joining date.');
    }
    if (basicPaise <= 0 || allowancePaise < 0 || deductionPaise < 0) {
      throw ArgumentError('Enter a positive fixed monthly salary. Allowances and deductions cannot be negative.');
    }
    if (deductionPaise > basicPaise + allowancePaise) {
      throw ArgumentError('Recurring deductions cannot exceed fixed salary and allowance.');
    }

    var percentBps = 0;
    var amountPaise = 0;
    var first = '';
    if (increment == 'Percentage') {
      final raw = incrementValue.trim();
      if (!RegExp(r'^\\d{1,3}(\\.\\d{1,2})?$').hasMatch(raw)) {
        throw const FormatException('Enter the yearly increment percentage.');
      }
      final value = double.parse(raw);
      if (value <= 0 || value > 100) throw const FormatException('Yearly percentage must be greater than 0 and at most 100.');
      percentBps = (value * 100).round();
    } else if (increment == 'Fixed Amount') {
      amountPaise = moneyPaise(incrementValue);
      if (amountPaise <= 0) throw const FormatException('Enter the yearly increment amount.');
    }
    if (increment != 'No Increment') {
      final firstDate = parseDate(firstIncrementDate);
      if (firstDate == null) throw const FormatException('First increment date is required.');
      final nextYear=joined.year+1;
      final lastDay=DateTime(nextYear,joined.month+1,0).day;
      final earliest=DateTime(nextYear,joined.month,math.min(joined.day,lastDay).toInt());
      if (firstDate.isBefore(earliest)) throw const FormatException('First increment date must be at least one year after joining.');
      first = dateKey(firstDate);
    }

    return {
      'profileVersion': 1,
      'staffId': staffId,
      'employmentType': employment,
      'joiningDate': dateKey(joined),
      'contractStartDate': dateKey(joined),
      'contractEndDate': employment == 'Permanent' ? '' : dateKey(end!),
      'basicPaise': basicPaise,
      'allowancePaise': allowancePaise,
      'deductionPaise': deductionPaise,
      'incrementType': increment,
      'incrementPercentBps': percentBps,
      'incrementAmountPaise': amountPaise,
      'firstIncrementDate': first,
    };
  }

  static int incrementCount(Map<String, dynamic> profile, String month) {
    if (!RegExp(r'^\\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
      throw ArgumentError('Invalid salary month.');
    }
    final type = profile['incrementType']?.toString() ?? 'No Increment';
    if (type.isEmpty || type == 'No Increment') return 0;
    final first = parseDate(profile['firstIncrementDate']);
    if (first == null) return 0; // Legacy structures do not acquire invented increments.
    final parts = month.split('-').map(int.parse).toList();
    final monthEnd = DateTime(parts[0], parts[1] + 1, 0);
    var due = first;
    var count = 0;
    while (!due.isAfter(monthEnd) && count < 80) {
      count++;
      final year = due.year + 1;
      final last = DateTime(year, due.month + 1, 0).day;
      due = DateTime(year, due.month, math.min(due.day, last).toInt());
    }
    return count;
  }

  static int effectiveBasicPaise(Map<String, dynamic> profile, String month) {
    final base = profile['basicPaise'];
    if (base is! int || base < 0) throw StateError('Saved basic salary requires review.');
    final count = incrementCount(profile, month);
    var amount = base;
    final type = (profile['incrementType']?.toString().isNotEmpty ?? false)
        ? profile['incrementType'].toString() : 'No Increment';
    if (type == 'Percentage') {
      final bps = profile['incrementPercentBps'];
      if (bps is! int || bps <= 0 || bps > 10000) {
        if (count > 0) throw StateError('Saved yearly percentage increment requires review.');
        return amount;
      }
      for (var i = 0; i < count; i++) {
        amount = (amount * (10000 + bps) / 10000).round();
      }
    } else if (type == 'Fixed Amount') {
      final increment = profile['incrementAmountPaise'];
      if (increment is! int || increment <= 0) {
        if (count > 0) throw StateError('Saved fixed yearly increment requires review.');
        return amount;
      }
      amount += increment * count;
    } else if (type != 'No Increment') {
      throw StateError('Unknown yearly increment policy.');
    }
    return amount;
  }

  static Set<String> eligibleWorkingDays(
    Map<String, dynamic> profile,
    Iterable<String> workingDays,
  ) {
    final joined = parseDate(profile['contractStartDate']) ?? parseDate(profile['joiningDate']);
    final end = parseDate(profile['contractEndDate']);
    return {
      for (final day in workingDays)
        if (RegExp(r'^\\d{4}-\\d{2}-\\d{2}$').hasMatch(day) &&
            (joined == null || day.compareTo(dateKey(joined)) >= 0) &&
            (end == null || day.compareTo(dateKey(end)) <= 0))
          day,
    };
  }
}
