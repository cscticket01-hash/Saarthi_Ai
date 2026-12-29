import 'package:flutter_test/flutter_test.dart';
import '../lib/shared/app_resilience.dart';
import '../lib/windows/windows_calculation_engine.dart';

void main() {
  group('WindowsCalculationEngine.calculatePreviousDue billing modes', () {
    test('calendar_month charges full admission month even 2 days before 30th', () {
      // Joined 2026-10-28 (2 days before 30th), targetMonth 2026-12 -> Oct & Nov due (2 months)
      final res = WindowsCalculationEngine.calculatePreviousDue(
        monthlyFeePaise: 80000, // ₹800
        targetMonth: '2026-12',
        billingMode: WindowsCalculationEngine.billingModeCalendarMonth,
        sessionStartMonth: 1,
        admissionDate: DateTime(2026, 10, 28),
      );
      expect(res.dueMonths, 2);
      expect(res.previousDuePaise, 160000); // ₹1600
      expect(res.dueMonthLabels, ['2026-10', '2026-11']);
    });

    test('rolling_30_days counts completed 30-day cycles from admission date', () {
      // Joined 2026-10-01, asOf 2026-12-05 (65 days => 2 completed 30-day cycles), 0 paid
      final res = WindowsCalculationEngine.calculatePreviousDue(
        monthlyFeePaise: 80000,
        targetMonth: '2026-12',
        billingMode: WindowsCalculationEngine.billingModeRolling30Days,
        admissionDate: DateTime(2026, 10, 1),
        asOfDate: DateTime(2026, 12, 5),
      );
      expect(res.dueMonths, 2);
      expect(res.previousDuePaise, 160000);
    });

    test('session_start charges from session start month (Jan) even for March admission', () {
      // Session starts January 2027, student admitted March 10 2027, target 2027-03 -> Jan & Feb due
      final res = WindowsCalculationEngine.calculatePreviousDue(
        monthlyFeePaise: 100000, // ₹1000
        targetMonth: '2027-03',
        billingMode: WindowsCalculationEngine.billingModeSessionStart,
        sessionStartMonth: 1,
        admissionDate: DateTime(2027, 3, 10),
      );
      expect(res.dueMonths, 2);
      expect(res.previousDuePaise, 200000); // ₹2000
      expect(res.dueMonthLabels, ['2027-01', '2027-02']);
    });

    test('calculateFeeCollectionState computes remaining due for monthly only, prev-due only, and both', () {
      // Monthly only (800) with Prev Due (800) unticked -> Remaining = 800
      final monthlyOnly = WindowsCalculationEngine.calculateFeeCollectionState(
        currentMonthExpectedPaise: 0,
        currentMonthPaidPaise: 0,
        selectedFeeHeadsPaise: 80000,
        configuredMonthlyPaise: 80000,
        previousDuePaise: 80000,
        includePreviousDue: false,
        penaltyChecked: false,
        penaltyAmountPaise: 0,
        penaltyOnlyMode: false,
        hasSelectedFeeHeads: true,
      );
      expect(monthlyOnly.totalBilledPaise, 160000);
      expect(monthlyOnly.suggestedReceivedPaise, 80000);
      expect(monthlyOnly.liveRemainingPaise, 80000);

      // Prev Due only (800) with Monthly (800) unticked -> Remaining = 800
      final prevOnly = WindowsCalculationEngine.calculateFeeCollectionState(
        currentMonthExpectedPaise: 0,
        currentMonthPaidPaise: 0,
        selectedFeeHeadsPaise: 0,
        configuredMonthlyPaise: 80000,
        previousDuePaise: 80000,
        includePreviousDue: true,
        penaltyChecked: false,
        penaltyAmountPaise: 0,
        penaltyOnlyMode: false,
        hasSelectedFeeHeads: false,
      );
      expect(prevOnly.isPreviousDueOnly, true);
      expect(prevOnly.totalBilledPaise, 160000);
      expect(prevOnly.suggestedReceivedPaise, 80000);
      expect(prevOnly.liveRemainingPaise, 80000);

      // Both ticked -> Remaining = 0
      final both = WindowsCalculationEngine.calculateFeeCollectionState(
        currentMonthExpectedPaise: 0,
        currentMonthPaidPaise: 0,
        selectedFeeHeadsPaise: 80000,
        configuredMonthlyPaise: 80000,
        previousDuePaise: 80000,
        includePreviousDue: true,
        penaltyChecked: false,
        penaltyAmountPaise: 0,
        penaltyOnlyMode: false,
        hasSelectedFeeHeads: true,
      );
      expect(both.suggestedReceivedPaise, 160000);
      expect(both.liveRemainingPaise, 0);

      // All deselected -> Payment Details must show 0
      final allDeselected = WindowsCalculationEngine.calculateFeeCollectionState(
        currentMonthExpectedPaise: 0,
        currentMonthPaidPaise: 0,
        selectedFeeHeadsPaise: 0,
        configuredMonthlyPaise: 80000,
        previousDuePaise: 80000,
        includePreviousDue: false,
        penaltyChecked: false,
        penaltyAmountPaise: 0,
        penaltyOnlyMode: false,
        hasSelectedFeeHeads: false,
      );
      expect(allDeselected.totalBilledPaise, 0);
      expect(allDeselected.suggestedReceivedPaise, 0);
      expect(allDeselected.liveRemainingPaise, 0);
      expect(allDeselected.donationAmountPaise, 0);
    });

    test('validateFeePaymentInput enforces exact amount when partial OFF and >= 100 + remarks + date when partial ON', () {
      expect(
        WindowsCalculationEngine.validateFeePaymentInput(
          requiredAmountPaise: 80000,
          enteredAmountPaise: 50000,
          partialEnabled: false,
          penaltyOnly: false,
          partialRemarks: '',
          nextPaymentDateIso: '',
        ),
        contains('exact selected amount'),
      );

      expect(
        WindowsCalculationEngine.validateFeePaymentInput(
          requiredAmountPaise: 80000,
          enteredAmountPaise: 9000, // ₹90 < ₹100
          partialEnabled: true,
          penaltyOnly: false,
          partialRemarks: 'Parent request',
          nextPaymentDateIso: '2027-01-10',
        ),
        contains('₹100'),
      );

      expect(
        WindowsCalculationEngine.validateFeePaymentInput(
          requiredAmountPaise: 80000,
          enteredAmountPaise: 30000, // ₹300 >= ₹100
          partialEnabled: true,
          penaltyOnly: false,
          partialRemarks: 'Parent request',
          nextPaymentDateIso: '2020-01-01', // past date rejected
        ),
        contains('future date'),
      );

      expect(
        WindowsCalculationEngine.validateFeePaymentInput(
          requiredAmountPaise: 80000,
          enteredAmountPaise: 30000, // ₹300 >= ₹100
          partialEnabled: true,
          penaltyOnly: false,
          partialRemarks: 'Parent request',
          nextPaymentDateIso: '2099-01-10',
        ),
        isNull,
      );

      // Bill <= ₹100 cannot use partial payment, but exact ₹50 full payment works when partial is OFF
      expect(
        WindowsCalculationEngine.validateFeePaymentInput(
          requiredAmountPaise: 10000,
          enteredAmountPaise: 10000,
          partialEnabled: true,
          penaltyOnly: false,
          partialRemarks: 'Note',
          nextPaymentDateIso: '2099-01-10',
        ),
        contains('exceeds ₹100'),
      );
      expect(
        WindowsCalculationEngine.validateFeePaymentInput(
          requiredAmountPaise: 5000,
          enteredAmountPaise: 5000,
          partialEnabled: false,
          penaltyOnly: false,
          partialRemarks: '',
          nextPaymentDateIso: '',
        ),
        isNull,
      );
    });

    test('calculateFeeCollectionState handles donationMode and allocateFeeCollectionFifo splits safely', () {
      final donState = WindowsCalculationEngine.calculateFeeCollectionState(
        currentMonthExpectedPaise: 0,
        currentMonthPaidPaise: 0,
        selectedFeeHeadsPaise: 80000,
        configuredMonthlyPaise: 80000,
        previousDuePaise: 0,
        includePreviousDue: false,
        penaltyChecked: true,
        penaltyAmountPaise: 20000,
        penaltyOnlyMode: false,
        donationMode: true,
        hasSelectedFeeHeads: true,
      );
      expect(donState.isDonation, true);
      expect(donState.suggestedReceivedPaise, 80000);
      expect(donState.liveRemainingPaise, 0);

      final fifo = WindowsCalculationEngine.allocateFeeCollectionFifo(
        receivedPaise: 180000,
        penaltyDuePaise: 0,
        previousDuePaise: 160000,
        currentMonthDuePaise: 80000,
      );
      expect(fifo.penaltyPaidPaise, 0);
      expect(fifo.previousDuePaidPaise, 160000);
      expect(fifo.currentMonthPaidPaise, 20000);
      expect(fifo.unallocatedPaise, 0);

      // Advance credit auto-applies against payable bill
      final advState = WindowsCalculationEngine.calculateFeeCollectionState(
        currentMonthExpectedPaise: 0,
        currentMonthPaidPaise: 0,
        selectedFeeHeadsPaise: 80000,
        configuredMonthlyPaise: 80000,
        previousDuePaise: 0,
        includePreviousDue: false,
        penaltyChecked: false,
        penaltyAmountPaise: 0,
        penaltyOnlyMode: false,
        advanceCreditPaise: 30000, // ₹300 advance
        hasSelectedFeeHeads: true,
      );
      expect(advState.appliedAdvancePaise, 30000);
      expect(advState.suggestedReceivedPaise, 50000); // ₹800 - ₹300 = ₹500
      expect(advState.liveRemainingPaise, 0);

      final stmt = WindowsCalculationEngine.summarizeStudentStatement(
        ledgers: [
          {'expectedAmount': 800},
          {'expectedAmount': 800},
        ],
        payments: [
          {'amount': 800, 'paymentCategory': 'regular'},
          {'amount': 300, 'paymentCategory': 'regular'},
          {'amount': 100, 'paymentCategory': 'fine'},
          {'amount': 250, 'paymentCategory': 'donation'},
        ],
        advanceCreditPaise: 20000,
      );
      expect(stmt.totalBilledPaise, 160000);
      expect(stmt.totalFeePaidPaise, 110000);
      expect(stmt.netDuePaise, 50000);
      expect(stmt.totalFinePaise, 10000);
      expect(stmt.totalDonationPaise, 25000);
      expect(stmt.availableAdvancePaise, 20000);
    });

    test('AccountBackoffGuard applies exponential backoff after 3 failures without permanent lock', () {
      final guard = AccountBackoffGuard(freeAttempts: 3);
      final t0 = DateTime(2026, 12, 29, 10, 0, 0);
      expect(guard.recordFailure('pin', now: t0), 0);
      expect(guard.recordFailure('pin', now: t0), 0);
      expect(guard.recordFailure('pin', now: t0), 5);
      expect(guard.remainingWaitSeconds('pin', now: t0.add(const Duration(seconds: 2))), greaterThan(0));
      expect(guard.recordFailure('pin', now: t0.add(const Duration(seconds: 6))), 15);
      guard.recordSuccess('pin');
      expect(guard.remainingWaitSeconds('pin', now: t0.add(const Duration(seconds: 7))), 0);
    });

    test('IdempotencyGuard, QrGateEntryEvaluator, and RotatingQrTokenHelper enforce safety rules', () {
      final idem = IdempotencyGuard(ttl: const Duration(minutes: 2));
      final t0 = DateTime(2026, 12, 30, 1, 0, 0);
      expect(idem.tryAcquire('pay-1', now: t0), true);
      expect(idem.tryAcquire('pay-1', now: t0.add(const Duration(seconds: 30))), false);
      expect(idem.tryAcquire('pay-1', now: t0.add(const Duration(minutes: 3))), true);

      final green = QrGateEntryEvaluator.evaluate(
        student: {'status': 'active'},
        currentMonthLedger: {'status': 'PAID'},
      );
      expect(green.status, QrGateStatus.greenWelcome);

      final yellow = QrGateEntryEvaluator.evaluate(
        student: {'status': 'active'},
        currentMonthLedger: {'status': 'DUE'},
      );
      expect(yellow.status, QrGateStatus.yellowFeeDue);

      final red = QrGateEntryEvaluator.evaluate(
        student: {'status': 'inactive'},
        currentMonthLedger: {'status': 'PAID'},
      );
      expect(red.status, QrGateStatus.redBlocked);

      final tok = RotatingQrTokenHelper.generateSlotToken('S1', now: t0);
      expect(RotatingQrTokenHelper.verifySlotToken('S1', tok, now: t0), true);
      expect(RotatingQrTokenHelper.verifySlotToken('S1', tok, now: t0.add(const Duration(minutes: 5))), false);
    });
  });
}
