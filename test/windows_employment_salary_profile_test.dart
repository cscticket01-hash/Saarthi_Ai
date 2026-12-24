import 'package:flutter_test/flutter_test.dart';

import '../lib/windows/windows_employment_salary_profile.dart';

void main() {
  group('WindowsEmploymentSalaryProfile', () {
    test('creates a permanent monthly salary profile with a percentage increment', () {
      final profile = WindowsEmploymentSalaryProfile.build(
        staffId: 'teacher:one',
        employmentType: 'Permanent',
        joiningDate: '04/12/2026',
        contractEndDate: '',
        basicPaise: 3000000,
        allowancePaise: 200000,
        deductionPaise: 0,
        incrementType: 'Percentage',
        incrementValue: '10',
        firstIncrementDate: '04/12/2027',
      );

      expect(profile['employmentType'], 'Permanent');
      expect(profile['joiningDate'], '2026-12-04');
      expect(profile['contractEndDate'], '');
      expect(profile['basicPaise'], 3000000);
      expect(WindowsEmploymentSalaryProfile.effectiveBasicPaise(profile, '2027-11'), 3000000);
      expect(WindowsEmploymentSalaryProfile.effectiveBasicPaise(profile, '2027-12'), 3300000);
      expect(WindowsEmploymentSalaryProfile.effectiveBasicPaise(profile, '2028-12'), 3630000);
    });

    test('requires a valid end date for contractual and guest employees', () {
      expect(
        () => WindowsEmploymentSalaryProfile.build(
          staffId: 'staff:one',
          employmentType: 'Contractual',
          joiningDate: '2026-12-04',
          contractEndDate: '',
          basicPaise: 1000000,
          incrementType: 'No Increment',
        ),
        throwsFormatException,
      );

      final profile = WindowsEmploymentSalaryProfile.build(
        staffId: 'staff:one',
        employmentType: 'Contract',
        joiningDate: '04/12/2026',
        contractEndDate: '03/12/2027',
        basicPaise: 1000000,
        incrementType: 'No Increment',
      );
      expect(profile['employmentType'], 'Contractual');
      expect(profile['contractEndDate'], '2027-12-03');
    });

    test('rejects an increment earlier than the first service anniversary', () {
      expect(
        () => WindowsEmploymentSalaryProfile.build(
          staffId: 'teacher:two',
          employmentType: 'Permanent',
          joiningDate: '04/12/2026',
          contractEndDate: '',
          basicPaise: 1000000,
          incrementType: 'Fixed Amount',
          incrementValue: '1000',
          firstIncrementDate: '03/12/2027',
        ),
        throwsFormatException,
      );
    });

    test('applies fixed annual increments without compounding', () {
      final profile = WindowsEmploymentSalaryProfile.build(
        staffId: 'teacher:three',
        employmentType: 'Permanent',
        joiningDate: '01/04/2026',
        contractEndDate: '',
        basicPaise: 2500000,
        incrementType: 'Fixed Amount',
        incrementValue: '1000',
        firstIncrementDate: '01/04/2027',
      );
      expect(WindowsEmploymentSalaryProfile.effectiveBasicPaise(profile, '2027-03'), 2500000);
      expect(WindowsEmploymentSalaryProfile.effectiveBasicPaise(profile, '2027-04'), 2600000);
      expect(WindowsEmploymentSalaryProfile.effectiveBasicPaise(profile, '2028-04'), 2700000);
    });

    test('pro-rates contract eligibility to school working days only', () {
      final profile = WindowsEmploymentSalaryProfile.build(
        staffId: 'staff:two',
        employmentType: 'Guest',
        joiningDate: '10/12/2026',
        contractEndDate: '20/12/2026',
        basicPaise: 1200000,
        incrementType: 'No Increment',
      );
      expect(
        WindowsEmploymentSalaryProfile.eligibleWorkingDays(profile, [
          '2026-12-01',
          '2026-12-10',
          '2026-12-15',
          '2026-12-21',
        ]),
        {'2026-12-10', '2026-12-15'},
      );
    });

    test('legacy salary structures without increment metadata do not gain invented increments', () {
      expect(
        WindowsEmploymentSalaryProfile.effectiveBasicPaise({'basicPaise': 3000000}, '2027-12'),
        3000000,
      );
    });

    test('keeps salary structure document ids stable and employee-specific', () {
      expect(
        WindowsEmploymentSalaryProfile.structureId('teacher:one'),
        WindowsEmploymentSalaryProfile.structureId('teacher:one'),
      );
      expect(
        WindowsEmploymentSalaryProfile.structureId('teacher:one'),
        isNot(WindowsEmploymentSalaryProfile.structureId('teacher:two')),
      );
    });
  });
}
