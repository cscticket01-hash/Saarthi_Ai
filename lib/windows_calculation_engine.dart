/// Pure-Dart, UI-independent calculation engine for Vidya Saarthi.
///
/// Centralizes fee, salary, exam/marksheet, and attendance math using exact
/// integer paise arithmetic for currency so screens never duplicate or drift on
/// financial or academic formulas.
class WindowsCalculationEngine {
  const WindowsCalculationEngine._();

  /// Parses rupees from num or formatted strings (e.g. "₹1,250.50") into paise.
  static int parseRupeesToPaise(Object? value) {
    if (value == null) return 0;
    if (value is int) return value * 100;
    if (value is num) return (value.toDouble() * 100).round();
    final cleaned = value
        .toString()
        .replaceAll('₹', '')
        .replaceAll(',', '')
        .replaceAll('Rs.', '')
        .replaceAll('Rs', '')
        .trim();
    if (cleaned.isEmpty) return 0;
    final parsed = double.tryParse(cleaned);
    if (parsed == null || !parsed.isFinite) return 0;
    return (parsed * 100).round();
  }

  /// Formats integer paise into a human-readable rupee string.
  static String formatPaiseToRupees(
    int paise, {
    bool withSymbol = true,
    bool includeDecimals = false,
  }) {
    final negative = paise < 0;
    final absPaise = paise.abs();
    final rupees = absPaise ~/ 100;
    final rem = absPaise % 100;
    final prefix = '${negative ? '-' : ''}${withSymbol ? '₹' : ''}';
    if (!includeDecimals && rem == 0) {
      return '$prefix$rupees';
    }
    return '$prefix$rupees.${rem.toString().padLeft(2, '0')}';
  }

  /// Computes fee ledger totals and balance in exact paise.
  static FeeLedgerSummary calculateFeeSummary({
    int totalFeePaise = 0,
    int discountPaise = 0,
    int finePaise = 0,
    Iterable<int> paymentAmountsPaise = const [],
  }) {
    final safeTotal = totalFeePaise < 0 ? 0 : totalFeePaise;
    final safeDiscount = discountPaise < 0 ? 0 : discountPaise;
    final safeFine = finePaise < 0 ? 0 : finePaise;
    final rawNet = safeTotal - safeDiscount + safeFine;
    final netPayablePaise = rawNet < 0 ? 0 : rawNet;

    var paidPaise = 0;
    var receiptCount = 0;
    for (final amt in paymentAmountsPaise) {
      if (amt > 0) {
        paidPaise += amt;
        receiptCount++;
      }
    }

    final pendingPaise =
        paidPaise >= netPayablePaise ? 0 : (netPayablePaise - paidPaise);
    final overpaidPaise =
        paidPaise > netPayablePaise ? (paidPaise - netPayablePaise) : 0;

    final String status;
    if (netPayablePaise == 0 || pendingPaise == 0) {
      status = paidPaise > 0 || netPayablePaise == 0 ? 'Paid' : 'Unpaid';
    } else if (paidPaise > 0) {
      status = 'Partial';
    } else {
      status = 'Unpaid';
    }

    final double collectionPercent;
    if (netPayablePaise <= 0) {
      collectionPercent = paidPaise > 0 ? 100.0 : 0.0;
    } else {
      collectionPercent =
          ((paidPaise / netPayablePaise) * 100.0).clamp(0.0, 100.0);
    }

    return FeeLedgerSummary(
      totalFeePaise: safeTotal,
      discountPaise: safeDiscount,
      finePaise: safeFine,
      netPayablePaise: netPayablePaise,
      paidPaise: paidPaise,
      pendingPaise: pendingPaise,
      overpaidPaise: overpaidPaise,
      receiptCount: receiptCount,
      status: status,
      collectionPercent: collectionPercent,
    );
  }

  /// Sums non-cancelled fee payment rows (accepts `amount`, `paidAmount`, `totalPaid`).
  static FeeLedgerSummary summarizeFeeRecords({
    Iterable<Map<String, dynamic>> ledgers = const [],
    Iterable<Map<String, dynamic>> payments = const [],
  }) {
    var totalPaise = 0;
    var discountPaise = 0;
    var finePaise = 0;
    for (final l in ledgers) {
      if (l['deleted'] == true || l['_syncDeleted'] == true) continue;
      totalPaise += parseRupeesToPaise(
        l['totalFee'] ?? l['totalAmount'] ?? l['amount'],
      );
      discountPaise += parseRupeesToPaise(l['discount'] ?? l['concession']);
      finePaise += parseRupeesToPaise(l['fine'] ?? l['lateFee']);
    }

    final paymentList = <int>[];
    for (final p in payments) {
      if (p['deleted'] == true ||
          p['_syncDeleted'] == true ||
          p['cancelled'] == true) {
        continue;
      }
      final paise = parseRupeesToPaise(
        p['amount'] ?? p['installmentAmount'] ?? p['paidAmount'] ?? p['totalPaid'],
      );
      if (paise > 0) paymentList.add(paise);
    }

    return calculateFeeSummary(
      totalFeePaise: totalPaise,
      discountPaise: discountPaise,
      finePaise: finePaise,
      paymentAmountsPaise: paymentList,
    );
  }

  /// Computes net payable salary from basic, allowance, bonus, and deduction.
  static SalaryCalculation calculateSalary({
    int basicPaise = 0,
    int allowancePaise = 0,
    int bonusPaise = 0,
    int deductionPaise = 0,
  }) {
    final safeBasic = basicPaise < 0 ? 0 : basicPaise;
    final safeAllowance = allowancePaise < 0 ? 0 : allowancePaise;
    final safeBonus = bonusPaise < 0 ? 0 : bonusPaise;
    final safeDeduction = deductionPaise < 0 ? 0 : deductionPaise;
    final grossPaise = safeBasic + safeAllowance + safeBonus;
    final rawNet = grossPaise - safeDeduction;
    final netPayablePaise = rawNet < 0 ? 0 : rawNet;
    return SalaryCalculation(
      basicPaise: safeBasic,
      allowancePaise: safeAllowance,
      bonusPaise: safeBonus,
      deductionPaise: safeDeduction,
      grossPaise: grossPaise,
      netPayablePaise: netPayablePaise,
    );
  }

  /// Applies either a percentage (in basis points, e.g. 1000 = 10%) or fixed increment.
  static int applySalaryIncrement({
    required int currentBasicPaise,
    int? incrementPercentBps,
    int? fixedIncrementPaise,
  }) {
    final base = currentBasicPaise < 0 ? 0 : currentBasicPaise;
    if (fixedIncrementPaise != null && fixedIncrementPaise > 0) {
      return base + fixedIncrementPaise;
    }
    if (incrementPercentBps != null && incrementPercentBps > 0) {
      final delta = ((base * incrementPercentBps) / 10000).round();
      return base + delta;
    }
    return base;
  }

  /// Sums paid salary transactions in rupees/paise.
  static SalaryHistorySummary summarizeSalaryEntries(
    Iterable<Map<String, dynamic>> entries,
  ) {
    var totalPaidPaise = 0;
    var count = 0;
    for (final e in entries) {
      if (e['deleted'] == true || e['_syncDeleted'] == true) continue;
      final amtPaise = e['amountPaise'] is num
          ? (e['amountPaise'] as num).toInt()
          : parseRupeesToPaise(
              e['netPaid'] ?? e['paidAmount'] ?? e['amount'],
            );
      if (amtPaise > 0) {
        totalPaidPaise += amtPaise;
        count++;
      }
    }
    return SalaryHistorySummary(
      totalPaidPaise: totalPaidPaise,
      transactionCount: count,
    );
  }

  /// Calculates exam total, percentage, grade, and pass/fail status.
  static ExamResultSummary calculateExamResult(
    Iterable<ExamSubjectScore> subjects, {
    double overallPassPercent = 33.0,
  }) {
    var obtained = 0.0;
    var maxTotal = 0.0;
    var anySubjectFailed = false;
    var count = 0;

    for (final s in subjects) {
      if (s.maxMarks <= 0) continue;
      count++;
      final safeObtained = s.obtainedMarks < 0 ? 0.0 : s.obtainedMarks;
      obtained += safeObtained;
      maxTotal += s.maxMarks;
      if (s.passMarks != null && safeObtained < s.passMarks!) {
        anySubjectFailed = true;
      }
    }

    final rawPercent = maxTotal <= 0 ? 0.0 : (obtained / maxTotal) * 100.0;
    final percentage = double.parse(
      rawPercent.clamp(0.0, 100.0).toStringAsFixed(2),
    );
    final passed = count > 0 &&
        maxTotal > 0 &&
        !anySubjectFailed &&
        percentage >= overallPassPercent;

    return ExamResultSummary(
      subjectCount: count,
      obtainedMarks: obtained,
      maxMarks: maxTotal,
      percentage: percentage,
      grade: gradeForPercentage(percentage, passed: passed),
      passed: passed,
    );
  }

  static String gradeForPercentage(double percentage, {bool passed = true}) {
    if (!passed) return 'F';
    if (percentage >= 90) return 'A+';
    if (percentage >= 80) return 'A';
    if (percentage >= 70) return 'B+';
    if (percentage >= 60) return 'B';
    if (percentage >= 50) return 'C';
    if (percentage >= 33) return 'D';
    return 'F';
  }

  /// Calculates attendance counts and percentage from attendance records.
  static AttendanceSummary calculateAttendance(
    Iterable<Map<String, dynamic>> rows,
  ) {
    var present = 0;
    var absent = 0;
    var late = 0;
    var halfDay = 0;
    var leave = 0;
    var total = 0;

    for (final r in rows) {
      if (r['deleted'] == true || r['_syncDeleted'] == true) continue;
      final status = (r['status']?.toString() ?? '').trim().toLowerCase();
      if (status.isEmpty) continue;
      total++;
      if (status == 'present' || status == 'p') {
        present++;
      } else if (status == 'absent' || status == 'a') {
        absent++;
      } else if (status == 'late' || status == 'l') {
        late++;
      } else if (status == 'halfday' || status == 'half_day' || status == 'hd') {
        halfDay++;
      } else if (status == 'leave') {
        leave++;
      }
    }

    final effectivePresent = present + late + (halfDay * 0.5);
    final percentage = total == 0
        ? null
        : double.parse(
            ((effectivePresent / total) * 100.0).clamp(0.0, 100.0).toStringAsFixed(1),
          );

    return AttendanceSummary(
      totalDays: total,
      present: present,
      absent: absent,
      late: late,
      halfDay: halfDay,
      leave: leave,
      percentage: percentage,
    );
  }
}

class FeeLedgerSummary {
  const FeeLedgerSummary({
    required this.totalFeePaise,
    required this.discountPaise,
    required this.finePaise,
    required this.netPayablePaise,
    required this.paidPaise,
    required this.pendingPaise,
    required this.overpaidPaise,
    required this.receiptCount,
    required this.status,
    required this.collectionPercent,
  });

  final int totalFeePaise;
  final int discountPaise;
  final int finePaise;
  final int netPayablePaise;
  final int paidPaise;
  final int pendingPaise;
  final int overpaidPaise;
  final int receiptCount;
  final String status;
  final double collectionPercent;
}

class SalaryCalculation {
  const SalaryCalculation({
    required this.basicPaise,
    required this.allowancePaise,
    required this.bonusPaise,
    required this.deductionPaise,
    required this.grossPaise,
    required this.netPayablePaise,
  });

  final int basicPaise;
  final int allowancePaise;
  final int bonusPaise;
  final int deductionPaise;
  final int grossPaise;
  final int netPayablePaise;
}

class SalaryHistorySummary {
  const SalaryHistorySummary({
    required this.totalPaidPaise,
    required this.transactionCount,
  });

  final int totalPaidPaise;
  final int transactionCount;
}

class ExamSubjectScore {
  const ExamSubjectScore({
    required this.subject,
    required this.obtainedMarks,
    required this.maxMarks,
    this.passMarks,
  });

  final String subject;
  final double obtainedMarks;
  final double maxMarks;
  final double? passMarks;
}

class ExamResultSummary {
  const ExamResultSummary({
    required this.subjectCount,
    required this.obtainedMarks,
    required this.maxMarks,
    required this.percentage,
    required this.grade,
    required this.passed,
  });

  final int subjectCount;
  final double obtainedMarks;
  final double maxMarks;
  final double percentage;
  final String grade;
  final bool passed;
}

class AttendanceSummary {
  const AttendanceSummary({
    required this.totalDays,
    required this.present,
    required this.absent,
    required this.late,
    required this.halfDay,
    required this.leave,
    required this.percentage,
  });

  final int totalDays;
  final int present;
  final int absent;
  final int late;
  final int halfDay;
  final int leave;
  final double? percentage;

  String get percentageLabel =>
      percentage == null ? '--' : '${percentage!.toStringAsFixed(0)}%';
}
