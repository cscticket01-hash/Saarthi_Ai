import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:saarthi_ai/windows/windows_universal_search.dart';
import 'package:saarthi_ai/windows_local_firestore.dart';
import 'package:saarthi_ai/windows_runtime_flags.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    final db = FirebaseFirestore.instance;
    await db.switchProfile(
      'search-test-${DateTime.now().microsecondsSinceEpoch}',
    );
    await db.collection('students_directory').doc('stu-1').set({
      'name': 'MINOTI BALA',
      'class': 'CLASS 1',
      'rollNo': '3',
      'parentContact': '8636458486',
    });
    await db.collection('teachers_directory').doc('tea-1').set({
      'name': 'MITHUN ROY',
      'subject': 'Mathematics',
      'teacherId': 'TCH-999',
      'designation': 'Senior Teacher',
    });
    await db.collection('school_settings').doc('staff_payroll_directory').set({
      'staff': [
        {
          'id': 'stf-1',
          'name': 'MINTU DAS',
          'role': 'Other staff',
          'designation': 'PEON',
          'employeeId': 'STF-1798100075488',
        },
      ],
    });
    await db.collection('fee_payments').doc('rec-1').set({
      'receiptNo': 'REC-42',
      'receiptType': 'Tuition Fee',
      'studentName': 'MINOTI BALA',
      'amount': 500,
    });
  });

  testWidgets(
    'universal search floats over notice board and hides ID numbers',
    (tester) async {

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  WindowsUniversalSearchPanel(),
                  SizedBox(height: 16),
                  Text('Digital Notice Board'),
                ],
              ),
            ),
          ),
        ),
      );

      final noticeRectBefore = tester.getRect(find.text('Digital Notice Board'));

      await tester.runAsync(() async {
        await tester.enterText(find.byType(TextField), 'mi');
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      await tester.pump();

      final noticeRectAfter = tester.getRect(find.text('Digital Notice Board'));
      expect(noticeRectAfter, noticeRectBefore);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Koi matching record nahi mila.'), findsNothing);

      expect(find.text('MINOTI BALA'), findsOneWidget);
      expect(find.text('Class 1'), findsOneWidget);
      expect(find.textContaining('8636458486'), findsNothing);
      expect(find.textContaining('Roll 3'), findsNothing);

      expect(find.text('MITHUN ROY'), findsOneWidget);
      expect(find.text('Mathematics'), findsOneWidget);
      expect(find.textContaining('TCH-999'), findsNothing);

      expect(find.text('MINTU DAS'), findsOneWidget);
      expect(find.text('PEON'), findsOneWidget);
      expect(find.textContaining('STF-1798100075488'), findsNothing);

      await tester.runAsync(() async {
        await tester.enterText(find.byType(TextField), 'REC-42');
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      await tester.pump();
      expect(find.text('Tuition Fee'), findsOneWidget);
      expect(find.text('Receipt No: REC-42'), findsOneWidget);
    },
  );
}
