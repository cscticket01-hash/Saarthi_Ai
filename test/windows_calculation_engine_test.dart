import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_ai/windows/windows_calculation_engine.dart';

void main() {
  group('WindowsCalculationEngine', () {
    test('parses and formats rupees/paise accurately', () {
      expect(WindowsCalculationEngine.parseRupeesToPaise('₹1,250.50'), 125050);
      expect(WindowsCalculationEngine.parseRupeesToPaise(500), 50000);
      expect(WindowsCalculationEngine.formatPaiseToRupees(125050), '₹1250.50');
      expect(WindowsCalculationEngine.formatPaiseToRupees(50000), '₹500');
    });

    test('computes fee summary with discount, fine, and partial/full receipts', () {
      final partial = WindowsCalculationEngine.calculateFeeSummary(
        totalFeePaise: 500000, // ₹5000
        discountPaise: 50000,  // ₹500
        finePaise: 10000,      // ₹100
        paymentAmountsPaise: [200000, 60000], // ₹2600
      );
      expect(partial.netPayablePaise, 460000);
      expect(partial.paidPaise, 260000);
      expect(partial.pendingPaise, 200000);
      expect(partial.overpaidPaise, 0);
      expect(partial.receiptCount, 2);
      expect(partial.status, 'Partial');
    });

    test('computes salary net payable and increment', () {
      final sal = WindowsCalculationEngine.calculateSalary(
        basicPaise: 2000000,
        allowancePaise: 300000,
        bonusPaise: 100000,
        deductionPaise: 250000,
      );
      expect(sal.grossPaise, 2400000);
      expect(sal.netPayablePaise, 2150000);

      expect(
        WindowsCalculationEngine.applySalaryIncrement(
          currentBasicPaise: 2000000,
          incrementPercentBps: 1000, // 10%
        ),
        2200000,
      );
    });

    test('computes exam marks, percentage, grade, and pass/fail', () {
      final pass = WindowsCalculationEngine.calculateExamResult(const [
        ExamSubjectScore(subject: 'Math', obtainedMarks: 90, maxMarks: 100, passMarks: 33),
        ExamSubjectScore(subject: 'Science', obtainedMarks: 80, maxMarks: 100, passMarks: 33),
      ]);
      expect(pass.obtainedMarks, 170);
      expect(pass.maxMarks, 200);
      expect(pass.percentage, 85.0);
      expect(pass.grade, 'A');
      expect(pass.passed, isTrue);

      final failBySubject = WindowsCalculationEngine.calculateExamResult(const [
        ExamSubjectScore(subject: 'Math', obtainedMarks: 95, maxMarks: 100, passMarks: 33),
        ExamSubjectScore(subject: 'English', obtainedMarks: 20, maxMarks: 100, passMarks: 33),
      ]);
      expect(failBySubject.passed, isFalse);
      expect(failBySubject.grade, 'F');
    });

    test('computes attendance summary including half-day', () {
      final att = WindowsCalculationEngine.calculateAttendance([
        {'status': 'present'},
        {'status': 'present'},
        {'status': 'half_day'},
        {'status': 'absent'},
      ]);
      expect(att.totalDays, 4);
      expect(att.present, 2);
      expect(att.absent, 1);
      expect(att.halfDay, 1);
      expect(att.percentage, 62.5);
    });

    test('computes store profit, remaining stock, and net school balance', () {
      final store = WindowsCalculationEngine.calculateStoreSummary(
        catalog: const [
          {'id': 'bag', 'name': 'SCHOOL BAG', 'category': 'Store Item', 'costPrice': 300, 'price': 450, 'stockQty': 10},
          {'id': 'pen', 'name': 'PEN', 'category': 'Store Item', 'costPrice': 6, 'price': 10, 'stockQty': 3},
          {'id': 'fn', 'name': 'ANNUAL FUNCTION', 'category': 'Event Fee', 'price': 200},
        ],
        sales: const [
          {
            'amount': 1100,
            'items': [
              {'id': 'bag', 'name': 'SCHOOL BAG', 'category': 'Store Item', 'qty': 2, 'unitCost': 300, 'lineTotal': 900},
              {'id': 'fn', 'name': 'ANNUAL FUNCTION', 'category': 'Event Fee', 'qty': 1, 'lineTotal': 200},
            ],
          },
        ],
      );
      expect(store.totalRevenuePaise, 110000);
      expect(store.storeRevenuePaise, 90000);
      expect(store.eventRevenuePaise, 20000);
      expect(store.totalCostPaise, 60000);
      expect(store.storeProfitPaise, 30000); // ₹300 profit
      expect(store.remainingStockUnits, 13);
      expect(store.lowStockItemCount, 1); // pen has 3 <= 5

      expect(
        WindowsCalculationEngine.calculateNetSchoolBalancePaise(
          tuitionFeesPaise: 500000,
          storeAndExtraPaise: 110000,
          expensesPaise: 250000,
        ),
        360000,
      );

      final audit = WindowsCalculationEngine.calculateAuditSummary(
        payments: const [
          {'amount': 2000, 'paymentMode': 'Cash'},
          {
            'amount': 450,
            'paymentMode': 'UPI',
            'paymentCategory': 'store_extra',
            'items': [
              {'id': 'bag', 'name': 'SCHOOL BAG', 'category': 'Store Item', 'qty': 1, 'unitCost': 300, 'lineTotal': 450},
            ],
          },
          {'amount': 999, 'deleted': true},
        ],
        ledgers: const [
          {'balance': 1500},
        ],
        expenses: const [
          {'amount': 500},
        ],
        salaries: const [
          {'amountPaise': 100000}, // ₹1000
        ],
        catalog: const [
          {'id': 'bag', 'name': 'SCHOOL BAG', 'category': 'Store Item', 'costPrice': 300, 'price': 450, 'stockQty': 9},
        ],
      );
      expect(audit.tuitionIncomePaise, 200000);
      expect(audit.storeExtraIncomePaise, 45000);
      expect(audit.totalIncomePaise, 245000);
      expect(audit.cashIncomePaise, 200000);
      expect(audit.bankUpiIncomePaise, 45000);
      expect(audit.expensesPaise, 50000);
      expect(audit.salaryPaidPaise, 100000);
      expect(audit.storeCostPaise, 30000);
      expect(audit.totalOutflowPaise, 180000);
      expect(audit.netSurplusPaise, 65000);
      expect(audit.pendingDuesPaise, 150000);
      expect(audit.closingStockUnits, 9);
    });
  });
}
