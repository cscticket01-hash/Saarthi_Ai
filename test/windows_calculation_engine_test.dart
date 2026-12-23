import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_ai/windows_calculation_engine.dart';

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
  });
}
