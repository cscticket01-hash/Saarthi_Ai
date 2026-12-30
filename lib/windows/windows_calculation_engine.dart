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
        l['totalFee'] ?? l['totalAmount'] ?? l['expectedAmount'] ?? l['amount'],
      );
      discountPaise += parseRupeesToPaise(l['discount'] ?? l['concession']);
      finePaise += parseRupeesToPaise(l['fine'] ?? l['lateFee']);
    }

    final paymentList = <int>[];
    for (final p in payments) {
      if (p['deleted'] == true ||
          p['_syncDeleted'] == true ||
          p['cancelled'] == true ||
          p['voided'] == true) {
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

  /// Computes ISO date (YYYY-MM-DD) for 1-2+ free rewarded months from [from].
  static String computeRewardFreeUntil(int extraMonths, {DateTime? from}) {
    final base = from ?? DateTime.now();
    final safeMonths = extraMonths < 1 ? 1 : extraMonths;
    final target = DateTime(base.year, base.month + safeMonths, base.day);
    return '${target.year}-${target.month.toString().padLeft(2, '0')}-${target.day.toString().padLeft(2, '0')}';
  }

  /// Returns true while a student's free-month reward period is still active.
  static bool isStudentRewardActive(Map<String, dynamic> record, {DateTime? now}) {
    final raw = record['rewardFreeUntil']?.toString().trim() ?? '';
    if (raw.isEmpty) return false;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return false;
    final d = now ?? DateTime.now();
    final today = DateTime(d.year, d.month, d.day);
    final endDay = DateTime(parsed.year, parsed.month, parsed.day);
    return !today.isAfter(endDay);
  }

  /// Fee billing cycle modes configured in Admin Settings:
  /// - `calendar_month`: Full calendar month charged from admission month
  ///   (even if month-end / 30th falls 2 days after admission).
  /// - `rolling_30_days`: Every 30 days from admission date counts as 1 month.
  /// - `session_start`: Charges from session start month (Jan/Apr) up to
  ///   current month even if student joined mid-session.
  static const String billingModeCalendarMonth = 'calendar_month';
  static const String billingModeRolling30Days = 'rolling_30_days';
  static const String billingModeSessionStart = 'session_start';

  static String normalizeBillingCycleMode(String? raw) {
    switch (raw?.trim()) {
      case billingModeRolling30Days:
        return billingModeRolling30Days;
      case billingModeSessionStart:
        return billingModeSessionStart;
      default:
        return billingModeCalendarMonth;
    }
  }

  /// Parses common date strings (YYYY-MM-DD, DD/MM/YYYY, ISO-8601) into DateTime.
  static DateTime? parseFlexibleDate(Object? raw) {
    if (raw == null) return null;
    if (raw is DateTime) return DateTime(raw.year, raw.month, raw.day);
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final iso = DateTime.tryParse(s);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);
    final slash = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$').firstMatch(s);
    if (slash != null) {
      final d = int.tryParse(slash.group(1)!);
      final m = int.tryParse(slash.group(2)!);
      final y = int.tryParse(slash.group(3)!);
      if (d != null && m != null && y != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }
    return null;
  }

  /// Computes previous due months and total previous due (`monthlyFeePaise * dueMonths`)
  /// according to the school's configured [billingMode].
  static PreviousDueSummary calculatePreviousDue({
    required int monthlyFeePaise,
    required String targetMonth,
    required String billingMode,
    int sessionStartMonth = 1,
    DateTime? admissionDate,
    Set<String> paidMonths = const <String>{},
    Map<String, int> partialRemainingPaiseByMonth = const <String, int>{},
    DateTime? asOfDate,
  }) {
    final safeFee = monthlyFeePaise < 0 ? 0 : monthlyFeePaise;
    final mode = normalizeBillingCycleMode(billingMode);
    final rollover = sessionStartMonth == 4 ? 4 : 1;

    final match = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(targetMonth.trim());
    if (match == null) {
      return PreviousDueSummary(
        dueMonths: 0,
        monthlyFeePaise: safeFee,
        previousDuePaise: 0,
        dueMonthLabels: const <String>[],
        billingMode: mode,
      );
    }
    final targetYear = int.parse(match.group(1)!);
    final targetMon = int.parse(match.group(2)!);
    final targetStart = DateTime(targetYear, targetMon, 1);

    if (mode == billingModeRolling30Days && admissionDate != null) {
      final adm = DateTime(admissionDate.year, admissionDate.month, admissionDate.day);
      final ref = asOfDate != null
          ? DateTime(asOfDate.year, asOfDate.month, asOfDate.day)
          : DateTime.now();
      final effectiveRef = DateTime(ref.year, ref.month, ref.day);
      final elapsedDays = effectiveRef.difference(adm).inDays;
      // Completed 30-day cycles prior to the active cycle
      final completedCycles = elapsedDays <= 0 ? 0 : (elapsedDays ~/ 30);
      final unpaidCycles = (completedCycles - paidMonths.length).clamp(0, 36);
      final labels = <String>[];
      for (var i = 0; i < unpaidCycles; i++) {
        final cycleStart = adm.add(Duration(days: (paidMonths.length + i) * 30));
        labels.add(
          '${cycleStart.year}-${cycleStart.month.toString().padLeft(2, '0')}',
        );
      }
      return PreviousDueSummary(
        dueMonths: unpaidCycles,
        monthlyFeePaise: safeFee,
        previousDuePaise: unpaidCycles * safeFee,
        dueMonthLabels: labels,
        billingMode: mode,
      );
    }

    DateTime startMonthDate;
    if (mode == billingModeSessionStart) {
      final sYear = targetMon >= rollover ? targetYear : targetYear - 1;
      startMonthDate = DateTime(sYear, rollover, 1);
    } else {
      // calendar_month: Admission month counts as a full month even if
      // the 30th / month-end falls 2 days after admissionDate.
      if (admissionDate != null) {
        startMonthDate = DateTime(admissionDate.year, admissionDate.month, 1);
      } else {
        final sYear = targetMon >= rollover ? targetYear : targetYear - 1;
        startMonthDate = DateTime(sYear, rollover, 1);
      }
    }

    final labels = <String>[];
    var totalPaise = 0;
    var cursor = startMonthDate;
    var guard = 0;
    while (cursor.isBefore(targetStart) && guard < 36) {
      final key = '${cursor.year}-${cursor.month.toString().padLeft(2, '0')}';
      if (!paidMonths.contains(key)) {
        labels.add(key);
        totalPaise += partialRemainingPaiseByMonth[key] ?? safeFee;
      }
      cursor = DateTime(cursor.year, cursor.month + 1, 1);
      guard++;
    }

    return PreviousDueSummary(
      dueMonths: labels.length,
      monthlyFeePaise: safeFee,
      previousDuePaise: totalPaise,
      dueMonthLabels: labels,
      billingMode: mode,
    );
  }

  /// Validates payment amount, minimum ₹100 partial payment rule, remarks & promise date.
  static String? validateFeePaymentInput({
    required int requiredAmountPaise,
    required int enteredAmountPaise,
    required bool partialEnabled,
    required bool penaltyOnly,
    required String partialRemarks,
    required String nextPaymentDateIso,
  }) {
    if (requiredAmountPaise <= 0) return 'Select at least one payable item.';
    if (enteredAmountPaise <= 0) return 'Enter a valid payment amount.';
    if (enteredAmountPaise > requiredAmountPaise) {
      return 'Amount cannot exceed ${formatPaiseToRupees(requiredAmountPaise)}.';
    }
    if (!partialEnabled || penaltyOnly) {
      if (enteredAmountPaise != requiredAmountPaise) {
        return 'Please pay the exact selected amount (${formatPaiseToRupees(requiredAmountPaise)}).';
      }
      return null;
    }
    if (requiredAmountPaise <= 10000) {
      return 'Partial payment is only available when payable amount exceeds ₹100.';
    }
    if (enteredAmountPaise < 10000) {
      return 'Minimum partial payment is ₹100.';
    }
    if (enteredAmountPaise >= requiredAmountPaise) {
      return 'Full amount entered — turn off Partial Payment.';
    }
    if (partialRemarks.trim().isEmpty) {
      return 'Remarks are required for partial payment.';
    }
    if (nextPaymentDateIso.trim().isEmpty) {
      return 'Next payment date is required for partial payment.';
    }
    final parsedDate = DateTime.tryParse(nextPaymentDateIso.trim());
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (parsedDate == null || !DateTime(parsedDate.year, parsedDate.month, parsedDate.day).isAfter(today)) {
      return 'Next payment date must be a future date.';
    }
    return null;
  }

  /// Centralized math for Fees Collection Payment Details & Remaining Due.
  /// Keeps all financial arithmetic in integer paise out of the UI layer.
  static FeeCollectionDisplayState calculateFeeCollectionState({
    required int currentMonthExpectedPaise,
    required int currentMonthPaidPaise,
    required int selectedFeeHeadsPaise,
    int configuredMonthlyPaise = 0,
    required int previousDuePaise,
    required bool includePreviousDue,
    required bool penaltyChecked,
    required int penaltyAmountPaise,
    required bool penaltyOnlyMode,
    bool donationMode = false,
    int advanceCreditPaise = 0,
    required bool hasSelectedFeeHeads,
    int? enteredReceivedPaise,
  }) {
    final safeExpected = currentMonthExpectedPaise < 0 ? 0 : currentMonthExpectedPaise;
    final safePaid = currentMonthPaidPaise < 0 ? 0 : currentMonthPaidPaise;
    final safeSelected = selectedFeeHeadsPaise < 0 ? 0 : selectedFeeHeadsPaise;
    final safeConfigured = configuredMonthlyPaise < 0 ? 0 : configuredMonthlyPaise;
    final safePrev = previousDuePaise < 0 ? 0 : previousDuePaise;
    final safeAdvance = advanceCreditPaise < 0 ? 0 : advanceCreditPaise;
    final safePenalty = (!donationMode && penaltyChecked && penaltyAmountPaise > 0)
        ? penaltyAmountPaise
        : 0;

    final alreadyPaid = safeExpected > 0 && safePaid >= safeExpected;
    final effectiveCurrentExpected = safeExpected > 0
        ? safeExpected
        : (safeSelected > 0 ? safeSelected : safeConfigured);
    final currentRemaining = alreadyPaid
        ? 0
        : (effectiveCurrentExpected - safePaid).clamp(0, 9007199254740991);

    final prevActive = !penaltyOnlyMode && !donationMode && includePreviousDue && safePrev > 0;
    final prevOnly = !donationMode && prevActive && !hasSelectedFeeHeads;
    final penaltyOnly = !donationMode && !prevOnly && (penaltyOnlyMode || (penaltyChecked && (alreadyPaid || !hasSelectedFeeHeads)));

    final unbilledPrev = (!penaltyOnlyMode && !donationMode && safePrev > 0) ? safePrev : 0;
    final baseDonationPaise = ((hasSelectedFeeHeads && !alreadyPaid ? currentRemaining : 0) +
        (includePreviousDue && safePrev > 0 ? safePrev : 0));
    final donationAmountPaise = baseDonationPaise > 0
        ? baseDonationPaise
        : (alreadyPaid ? safeConfigured : 0);

    if (donationMode) {
      return FeeCollectionDisplayState(
        totalBilledPaise: donationAmountPaise,
        alreadyPaidPaise: 0,
        suggestedReceivedPaise: donationAmountPaise,
        liveRemainingPaise: 0,
        isPenaltyOnly: false,
        isPreviousDueOnly: false,
        isCurrentMonthPaid: alreadyPaid,
        isDonation: true,
        donationAmountPaise: donationAmountPaise,
      );
    }

    if (!alreadyPaid && !hasSelectedFeeHeads && !prevActive && safePenalty == 0) {
      return FeeCollectionDisplayState(
        totalBilledPaise: 0,
        alreadyPaidPaise: safePaid,
        suggestedReceivedPaise: 0,
        liveRemainingPaise: 0,
        isPenaltyOnly: false,
        isPreviousDueOnly: false,
        isCurrentMonthPaid: false,
        isDonation: false,
        donationAmountPaise: 0,
      );
    }

    final totalBilledPaise = penaltyOnly
        ? safePenalty
        : (effectiveCurrentExpected + safePenalty + unbilledPrev);

    final baseRemainingPaise = penaltyOnly
        ? safePenalty
        : (currentRemaining + safePenalty + unbilledPrev);

    final baseSuggestedPaise = penaltyOnly
        ? safePenalty
        : ((hasSelectedFeeHeads && !alreadyPaid ? currentRemaining : 0) +
            (prevActive ? safePrev : 0) +
            safePenalty);

    final appliedAdvancePaise = (!penaltyOnly && !donationMode && safeAdvance > 0 && baseSuggestedPaise > 0)
        ? (safeAdvance >= baseSuggestedPaise ? baseSuggestedPaise : safeAdvance)
        : 0;
    final suggestedReceivedPaise = (baseSuggestedPaise - appliedAdvancePaise).clamp(0, 9007199254740991);

    final received = enteredReceivedPaise ?? suggestedReceivedPaise;
    final safeReceived = received < 0 ? 0 : received;
    final liveRemainingPaise = (baseRemainingPaise - appliedAdvancePaise - safeReceived).clamp(0, 9007199254740991);

    return FeeCollectionDisplayState(
      totalBilledPaise: totalBilledPaise,
      alreadyPaidPaise: penaltyOnly ? 0 : safePaid,
      suggestedReceivedPaise: suggestedReceivedPaise,
      liveRemainingPaise: liveRemainingPaise,
      appliedAdvancePaise: appliedAdvancePaise,
      isPenaltyOnly: penaltyOnly,
      isPreviousDueOnly: prevOnly,
      isCurrentMonthPaid: alreadyPaid,
      isDonation: false,
      donationAmountPaise: donationAmountPaise,
    );
  }

  /// Summarizes a student's full fee statement (billed vs paid vs fine vs donation vs advance).
  static StudentFeeStatementSummary summarizeStudentStatement({
    required Iterable<Map<String, dynamic>> ledgers,
    required Iterable<Map<String, dynamic>> payments,
    int advanceCreditPaise = 0,
  }) {
    var totalBilledPaise = 0;
    var totalFeePaidPaise = 0;
    var totalFinePaise = 0;
    var totalDonationPaise = 0;
    var totalAdvanceAddedPaise = 0;

    for (final l in ledgers) {
      if (l['deleted'] == true || l['_syncDeleted'] == true) continue;
      if (l['paidByDonation'] == true) continue;
      totalBilledPaise += parseRupeesToPaise(l['expectedAmount']);
    }
    for (final p in payments) {
      if (p['deleted'] == true ||
          p['_syncDeleted'] == true ||
          p['cancelled'] == true ||
          p['voided'] == true) {
        continue;
      }
      final paise = parseRupeesToPaise(
        p['installmentAmount'] ?? p['amount'] ?? p['paidAmount'] ?? p['totalPaid'],
      );
      if (paise <= 0) continue;
      final cat = (p['paymentCategory'] ?? 'regular').toString().toLowerCase().trim();
      if (cat == 'fine') {
        totalFinePaise += paise;
      } else if (cat == 'donation') {
        totalDonationPaise += paise;
      } else if (cat == 'advance') {
        totalAdvanceAddedPaise += paise;
      } else {
        totalFeePaidPaise += paise;
      }
    }
    final netDuePaise = (totalBilledPaise - totalFeePaidPaise).clamp(0, 9007199254740991);
    return StudentFeeStatementSummary(
      totalBilledPaise: totalBilledPaise,
      totalFeePaidPaise: totalFeePaidPaise,
      totalFinePaise: totalFinePaise,
      totalDonationPaise: totalDonationPaise,
      totalAdvanceAddedPaise: totalAdvanceAddedPaise,
      availableAdvancePaise: advanceCreditPaise < 0 ? 0 : advanceCreditPaise,
      netDuePaise: netDuePaise,
    );
  }

  /// Allocates received payment in FIFO order: Penalty -> Previous Due -> Current Month.
  static FeeFifoAllocation allocateFeeCollectionFifo({
    required int receivedPaise,
    int penaltyDuePaise = 0,
    int previousDuePaise = 0,
    int currentMonthDuePaise = 0,
  }) {
    var pool = receivedPaise < 0 ? 0 : receivedPaise;
    final safePenalty = penaltyDuePaise < 0 ? 0 : penaltyDuePaise;
    final safePrev = previousDuePaise < 0 ? 0 : previousDuePaise;
    final safeCur = currentMonthDuePaise < 0 ? 0 : currentMonthDuePaise;

    final penaltyPaid = pool >= safePenalty ? safePenalty : pool;
    pool -= penaltyPaid;

    final prevPaid = pool >= safePrev ? safePrev : pool;
    pool -= prevPaid;

    final curPaid = pool >= safeCur ? safeCur : pool;
    pool -= curPaid;

    return FeeFifoAllocation(
      penaltyPaidPaise: penaltyPaid,
      previousDuePaidPaise: prevPaid,
      currentMonthPaidPaise: curPaid,
      unallocatedPaise: pool,
    );
  }

  /// Breaks down fee payments by category (regular, store_extra, fine, donation).
  static FeeCategoryBreakdown summarizeFeeCategories(
    Iterable<Map<String, dynamic>> payments,
  ) {
    var regularPaise = 0;
    var storeExtraPaise = 0;
    var finePaise = 0;
    var donationPaise = 0;
    for (final p in payments) {
      if (p['deleted'] == true ||
          p['_syncDeleted'] == true ||
          p['cancelled'] == true ||
          p['voided'] == true) {
        continue;
      }
      final paise = parseRupeesToPaise(
        p['amount'] ?? p['installmentAmount'] ?? p['paidAmount'] ?? p['totalPaid'],
      );
      if (paise <= 0) continue;
      final cat = (p['paymentCategory'] ?? 'regular').toString().toLowerCase().trim();
      if (cat == 'store_extra') {
        storeExtraPaise += paise;
      } else if (cat == 'fine') {
        finePaise += paise;
      } else if (cat == 'donation') {
        donationPaise += paise;
      } else {
        regularPaise += paise;
      }
    }
    return FeeCategoryBreakdown(
      regularPaise: regularPaise,
      storeExtraPaise: storeExtraPaise,
      finePaise: finePaise,
      donationPaise: donationPaise,
      totalPaise: regularPaise + storeExtraPaise + finePaise + donationPaise,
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
      if (!s.maxMarks.isFinite || s.maxMarks <= 0) continue;
      count++;
      final safeObtained = (!s.obtainedMarks.isFinite || s.obtainedMarks < 0)
          ? 0.0
          : s.obtainedMarks;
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

  /// Calculates store revenue, cost, net profit, and remaining stock summary.
  static StoreInventoryProfitSummary calculateStoreSummary({
    required Iterable<Map<String, dynamic>> catalog,
    required Iterable<Map<String, dynamic>> sales,
  }) {
    var totalRevenuePaise = 0;
    var totalCostPaise = 0;
    var eventRevenuePaise = 0;
    var storeRevenuePaise = 0;

    final costById = <String, int>{};
    final costByName = <String, int>{};
    var remainingStockUnits = 0;
    var remainingStockValuePaise = 0;
    var lowStockItemCount = 0;

    for (final item in catalog) {
      final id = item['id']?.toString().trim() ?? '';
      final name = item['name']?.toString().trim().toUpperCase() ?? '';
      final costPaise = parseRupeesToPaise(item['costPrice'] ?? 0);
      final sellPaise = parseRupeesToPaise(item['price'] ?? 0);
      if (id.isNotEmpty) costById[id] = costPaise;
      if (name.isNotEmpty) costByName[name] = costPaise;

      if (item['category']?.toString() != 'Event Fee') {
        final stock = (item['stockQty'] as num?)?.toInt() ?? 0;
        if (stock > 0) {
          remainingStockUnits += stock;
          remainingStockValuePaise += stock * (costPaise > 0 ? costPaise : sellPaise);
        }
        if (item.containsKey('stockQty') && stock <= 5) {
          lowStockItemCount++;
        }
      }
    }

    for (final s in sales) {
      if (s['deleted'] == true || s['_syncDeleted'] == true) continue;
      final saleAmountPaise = parseRupeesToPaise(s['amount']);
      totalRevenuePaise += saleAmountPaise;

      final items = (s['items'] as List? ?? const []).whereType<Map>();
      if (items.isEmpty) {
        storeRevenuePaise += saleAmountPaise;
        continue;
      }
      var hasEvent = false;
      var hasStore = false;
      for (final line in items) {
        final qty = ((line['qty'] as num?)?.toInt() ?? 1).clamp(1, 100000);
        final cat = line['category']?.toString() ?? 'Store Item';
        final lineTotal = parseRupeesToPaise(line['lineTotal']);
        if (cat == 'Event Fee') {
          hasEvent = true;
          eventRevenuePaise += lineTotal;
        } else {
          hasStore = true;
          storeRevenuePaise += lineTotal;
          final lineId = line['id']?.toString().trim() ?? '';
          final lineName = line['name']?.toString().trim().toUpperCase() ?? '';
          final unitCost = line['unitCost'] != null
              ? parseRupeesToPaise(line['unitCost'])
              : (costById[lineId] ?? costByName[lineName] ?? 0);
          totalCostPaise += unitCost * qty;
        }
      }
      // Adjust for bill-level discount if mixed
      if (!hasEvent && !hasStore) {
        storeRevenuePaise += saleAmountPaise;
      }
    }

    final storeProfitPaise = storeRevenuePaise - totalCostPaise;
    return StoreInventoryProfitSummary(
      totalRevenuePaise: totalRevenuePaise,
      storeRevenuePaise: storeRevenuePaise,
      eventRevenuePaise: eventRevenuePaise,
      totalCostPaise: totalCostPaise,
      storeProfitPaise: storeProfitPaise,
      remainingStockUnits: remainingStockUnits,
      remainingStockValuePaise: remainingStockValuePaise,
      lowStockItemCount: lowStockItemCount,
    );
  }

  /// Calculates school net balance: (tuition + store/extra) - expenses.
  static int calculateNetSchoolBalancePaise({
    required int tuitionFeesPaise,
    required int storeAndExtraPaise,
    required int expensesPaise,
  }) =>
      (tuitionFeesPaise + storeAndExtraPaise) - expensesPaise;

  /// Calculates full financial audit summary across tuition, store, expenses,
  /// salary, pending dues, and cash vs online/bank split.
  static SchoolAuditSummary calculateAuditSummary({
    required Iterable<Map<String, dynamic>> payments,
    required Iterable<Map<String, dynamic>> ledgers,
    required Iterable<Map<String, dynamic>> expenses,
    required Iterable<Map<String, dynamic>> salaries,
    required Iterable<Map<String, dynamic>> catalog,
  }) {
    var tuitionPaise = 0;
    var storeExtraPaise = 0;
    var cashInPaise = 0;
    var bankUpiInPaise = 0;

    final storeSales = <Map<String, dynamic>>[];

    for (final p in payments) {
      if (p['deleted'] == true ||
          p['_syncDeleted'] == true ||
          p['cancelled'] == true ||
          p['voided'] == true) {
        continue;
      }
      final amtPaise = parseRupeesToPaise(
        p['installmentAmount'] ?? p['amount'] ?? p['paidAmount'] ?? p['totalPaid'],
      );
      if (amtPaise <= 0) continue;

      if (p['paymentCategory'] == 'store_extra') {
        storeExtraPaise += amtPaise;
        storeSales.add(p);
      } else {
        tuitionPaise += amtPaise;
      }

      final mode = (p['paymentMode']?.toString() ?? 'cash').trim().toLowerCase();
      if (mode.contains('cash')) {
        cashInPaise += amtPaise;
      } else {
        bankUpiInPaise += amtPaise;
      }
    }

    final storeSummary = calculateStoreSummary(catalog: catalog, sales: storeSales);

    var expensesPaise = 0;
    for (final e in expenses) {
      if (e['deleted'] == true || e['_syncDeleted'] == true) continue;
      final amtPaise = e['amountPaise'] is num
          ? (e['amountPaise'] as num).toInt()
          : parseRupeesToPaise(e['amount']);
      if (amtPaise > 0) expensesPaise += amtPaise;
    }

    final salaryPaise = summarizeSalaryEntries(salaries).totalPaidPaise;

    var pendingDuesPaise = 0;
    for (final l in ledgers) {
      if (l['deleted'] == true || l['_syncDeleted'] == true) continue;
      final bal = parseRupeesToPaise(l['balance'] ?? l['dueAmount'] ?? l['pending']);
      if (bal > 0) pendingDuesPaise += bal;
    }

    final totalIncomePaise = tuitionPaise + storeExtraPaise;
    final totalOutflowPaise = expensesPaise + salaryPaise + storeSummary.totalCostPaise;
    final netSurplusPaise = totalIncomePaise - totalOutflowPaise;

    return SchoolAuditSummary(
      tuitionIncomePaise: tuitionPaise,
      storeExtraIncomePaise: storeExtraPaise,
      totalIncomePaise: totalIncomePaise,
      cashIncomePaise: cashInPaise,
      bankUpiIncomePaise: bankUpiInPaise,
      expensesPaise: expensesPaise,
      salaryPaidPaise: salaryPaise,
      storeCostPaise: storeSummary.totalCostPaise,
      totalOutflowPaise: totalOutflowPaise,
      netSurplusPaise: netSurplusPaise,
      pendingDuesPaise: pendingDuesPaise,
      closingStockUnits: storeSummary.remainingStockUnits,
      closingStockValuePaise: storeSummary.remainingStockValuePaise,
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

class StoreInventoryProfitSummary {
  const StoreInventoryProfitSummary({
    required this.totalRevenuePaise,
    required this.storeRevenuePaise,
    required this.eventRevenuePaise,
    required this.totalCostPaise,
    required this.storeProfitPaise,
    required this.remainingStockUnits,
    required this.remainingStockValuePaise,
    required this.lowStockItemCount,
  });

  final int totalRevenuePaise;
  final int storeRevenuePaise;
  final int eventRevenuePaise;
  final int totalCostPaise;
  final int storeProfitPaise;
  final int remainingStockUnits;
  final int remainingStockValuePaise;
  final int lowStockItemCount;
}

class SchoolAuditSummary {
  const SchoolAuditSummary({
    required this.tuitionIncomePaise,
    required this.storeExtraIncomePaise,
    required this.totalIncomePaise,
    required this.cashIncomePaise,
    required this.bankUpiIncomePaise,
    required this.expensesPaise,
    required this.salaryPaidPaise,
    required this.storeCostPaise,
    required this.totalOutflowPaise,
    required this.netSurplusPaise,
    required this.pendingDuesPaise,
    required this.closingStockUnits,
    required this.closingStockValuePaise,
  });

  final int tuitionIncomePaise;
  final int storeExtraIncomePaise;
  final int totalIncomePaise;
  final int cashIncomePaise;
  final int bankUpiIncomePaise;
  final int expensesPaise;
  final int salaryPaidPaise;
  final int storeCostPaise;
  final int totalOutflowPaise;
  final int netSurplusPaise;
  final int pendingDuesPaise;
  final int closingStockUnits;
  final int closingStockValuePaise;
}

class FeeCollectionDisplayState {
  const FeeCollectionDisplayState({
    required this.totalBilledPaise,
    required this.alreadyPaidPaise,
    required this.suggestedReceivedPaise,
    required this.liveRemainingPaise,
    this.appliedAdvancePaise = 0,
    required this.isPenaltyOnly,
    required this.isPreviousDueOnly,
    required this.isCurrentMonthPaid,
    this.isDonation = false,
    this.donationAmountPaise = 0,
  });

  final int totalBilledPaise;
  final int alreadyPaidPaise;
  final int suggestedReceivedPaise;
  final int liveRemainingPaise;
  final int appliedAdvancePaise;
  final bool isPenaltyOnly;
  final bool isPreviousDueOnly;
  final bool isCurrentMonthPaid;
  final bool isDonation;
  final int donationAmountPaise;
}

class StudentFeeStatementSummary {
  const StudentFeeStatementSummary({
    required this.totalBilledPaise,
    required this.totalFeePaidPaise,
    required this.totalFinePaise,
    required this.totalDonationPaise,
    required this.totalAdvanceAddedPaise,
    required this.availableAdvancePaise,
    required this.netDuePaise,
  });

  final int totalBilledPaise;
  final int totalFeePaidPaise;
  final int totalFinePaise;
  final int totalDonationPaise;
  final int totalAdvanceAddedPaise;
  final int availableAdvancePaise;
  final int netDuePaise;
}

class FeeFifoAllocation {
  const FeeFifoAllocation({
    required this.penaltyPaidPaise,
    required this.previousDuePaidPaise,
    required this.currentMonthPaidPaise,
    required this.unallocatedPaise,
  });

  final int penaltyPaidPaise;
  final int previousDuePaidPaise;
  final int currentMonthPaidPaise;
  final int unallocatedPaise;
}

class PreviousDueSummary {
  const PreviousDueSummary({
    required this.dueMonths,
    required this.monthlyFeePaise,
    required this.previousDuePaise,
    required this.dueMonthLabels,
    required this.billingMode,
  });

  final int dueMonths;
  final int monthlyFeePaise;
  final int previousDuePaise;
  final List<String> dueMonthLabels;
  final String billingMode;
}

class FeeCategoryBreakdown {
  const FeeCategoryBreakdown({
    required this.regularPaise,
    required this.storeExtraPaise,
    required this.finePaise,
    required this.donationPaise,
    required this.totalPaise,
  });

  final int regularPaise;
  final int storeExtraPaise;
  final int finePaise;
  final int donationPaise;
  final int totalPaise;
}
