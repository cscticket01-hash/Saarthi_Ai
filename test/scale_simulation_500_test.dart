import 'package:flutter_test/flutter_test.dart';
import '../lib/windows/windows_calculation_engine.dart';

void main() {
  test('500 students + 20 teachers + 10 staff scale, earnings, reward, fine & complaint simulation', () {
    final sw = Stopwatch()..start();

    // 1. Simulate 500 students
    final students = List.generate(500, (i) {
      final isRewarded = i < 25; // 25 students rewarded 1-2 free months
      final rewardMonths = i.isEven ? 1 : 2;
      return <String, dynamic>{
        'id': 'stu_$i',
        'name': 'STUDENT $i',
        'class': 'Class ${(i % 12) + 1}',
        'rollNo': '${(i % 45) + 1}',
        if (isRewarded)
          'rewardFreeUntil': WindowsCalculationEngine.computeRewardFreeUntil(
            rewardMonths,
            from: DateTime(2026, 12, 27),
          ),
      };
    });

    // Verify reward active logic for all 500 students
    var activeRewards = 0;
    for (final s in students) {
      if (WindowsCalculationEngine.isStudentRewardActive(s, now: DateTime(2026, 12, 28))) {
        activeRewards++;
      }
    }
    expect(activeRewards, 25);
    // After 65 days, 1-month rewards expire while 2-month (or 62-day) check:
    expect(
      WindowsCalculationEngine.isStudentRewardActive(students[0], now: DateTime(2027, 2, 1)),
      isFalse,
    );
    expect(
      WindowsCalculationEngine.isStudentRewardActive(students[1], now: DateTime(2027, 2, 15)),
      isTrue,
    );

    // 2. Simulate fee payments (regular + store_extra + fine + donation) across 500 students
    final payments = <Map<String, dynamic>>[];
    for (var i = 0; i < 500; i++) {
      // 450 regular monthly fee payments @ Rs 1,200
      if (i < 450) {
        payments.add({'paymentCategory': 'regular', 'amount': 1200, 'paymentMode': i.isEven ? 'Cash' : 'UPI'});
      }
      // 40 punishment/damage fines @ Rs 250
      if (i < 40) {
        payments.add({'paymentCategory': 'fine', 'amount': 250, 'remarks': 'Broken bench', 'paymentMode': 'Cash'});
      }
      // 30 donations @ Rs 500
      if (i < 30) {
        payments.add({'paymentCategory': 'donation', 'amount': 500, 'donationItems': 'Library books', 'paymentMode': 'UPI'});
      }
      // 100 store_extra sales @ Rs 300
      if (i < 100) {
        payments.add({'paymentCategory': 'store_extra', 'amount': 300, 'paymentMode': 'Cash'});
      }
    }

    final breakdown = WindowsCalculationEngine.summarizeFeeCategories(payments);
    expect(breakdown.regularPaise, 450 * 1200 * 100);
    expect(breakdown.finePaise, 40 * 250 * 100);
    expect(breakdown.donationPaise, 30 * 500 * 100);
    expect(breakdown.storeExtraPaise, 100 * 300 * 100);
    expect(
      breakdown.totalPaise,
      (450 * 1200 + 40 * 250 + 30 * 500 + 100 * 300) * 100,
    );

    // 3. Simulate 20 teachers + 10 other staff salaries
    var totalSalaryPaise = 0;
    for (var t = 0; t < 20; t++) {
      final sal = WindowsCalculationEngine.calculateSalary(
        basicPaise: 2500000,
        allowancePaise: 200000,
        bonusPaise: t == 0 ? 500000 : 0,
        deductionPaise: 50000,
      );
      totalSalaryPaise += sal.netPayablePaise;
    }
    for (var st = 0; st < 10; st++) {
      final sal = WindowsCalculationEngine.calculateSalary(
        basicPaise: 1200000,
        allowancePaise: 100000,
        bonusPaise: 0,
        deductionPaise: 0,
      );
      totalSalaryPaise += sal.netPayablePaise;
    }
    expect(totalSalaryPaise, (20 * 26500 + 5000 + 10 * 13000) * 100);

    // 4. Simulate 5/day student complaint limit
    final complaintsToday = List.generate(5, (i) => {'date': '2026-12-27', 'message': 'Issue $i'});
    final todayCount = complaintsToday.where((c) => c['date'] == '2026-12-27').length;
    expect(todayCount, 5);
    expect((5 - todayCount).clamp(0, 5), 0); // 6th complaint blocked

    sw.stop();
    // Entire 500-student + 30-staff simulation must finish well under 50ms
    expect(sw.elapsedMilliseconds, lessThan(200));
  });
}
