import 'dart:io';
import 'dart:ui' as rendering;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/windows/windows_staff_payroll.dart';
import '../lib/windows/windows_employment_salary_profile.dart';
import '../lib/windows/windows_salary_payment_correction.dart';
import '../lib/main_dashboard_screen_windows.dart' show TeachersDirectoryScreen, WindowsSectionLocks;
import '../lib/windows/windows_salary_history.dart';
import '../lib/documents/fitted_document_preview.dart';
import 'package:printing/src/interface.dart';
import 'windows_document_review_owner_test.dart' show OwnerReviewPrinting;
import '../lib/windows/windows_other_staff.dart';
import '../lib/windows_local_firestore.dart' as local;
import '../lib/windows_runtime_flags.dart';
import '../lib/windows/windows_license_gate.dart';
import '../lib/windows/windows_platform_client.dart';
import '../lib/windows/windows_ui_localization.dart' as ui;
import '../lib/windows/windows_html_shim.dart' as html;
import '../lib/windows/windows_app_reset.dart';
import '../lib/windows/windows_local_settings.dart';
import '../lib/windows/windows_local_session.dart';
import '../lib/windows_sync_engine.dart';
import '../lib/windows/windows_school_operations.dart';
import '../lib/windows/windows_attendance_report.dart';
import 'package:archive/archive.dart';
import 'dart:convert';
import '../lib/sync/promotion_session_policy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final db = local.FirebaseFirestore.instance;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    WindowsPlatformClient.skippedOverride = null;
    ui.WindowsUiLanguage.change('en');
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    await db.switchProfile('payroll-${DateTime.now().microsecondsSinceEpoch}');
  });
  test('attendance reports default to the last completed month and year', () {
    final now=DateTime(2026,12,5,7,19);
    expect(attendanceReportDay(attendanceReportDefaultDate('day',now)),'2026-12-05');
    expect(attendanceReportDay(attendanceReportDefaultDate('month',now)),'2026-11-30');
    expect(attendanceReportDay(attendanceReportDefaultDate('year',now)),'2025-12-31');
  });
  testWidgets('embedded Teachers Directory keeps only the outer header Back', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(body:
      TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) =>
        const SchoolStaffDirectory(teachers: TeachersDirectoryScreen(embedded: true)))), child: const Text('Open teachers'))))));
    await tester.tap(find.text('Open teachers'));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byType(BackButton), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Open teachers'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  test('durable payroll journal checks read-only salary and advance dependencies atomically',()async{
    await db.ensureDurableSchoolRecords();
    expect(await db.localPersistenceEnabled(),true);
    final salary=db.collection('teacher_salary').doc('cas-salary'),advance=db.collection('school_settings').doc('cas-advance'),
      journal=db.collection('_local_payroll_recovery_journal').doc('cas-advance');
    await salary.set({'netPaise':100000});
    await advance.set({'balancePaise':40000});
    final beforeSalary=(await salary.get()).data()!,beforeAdvance=(await advance.get()).data()!;
    final batch=db.batch();
    batch.requireUnchanged(salary,beforeSalary);batch.requireUnchanged(advance,beforeAdvance);
    batch.requireUnchanged(journal,null);batch.set(journal,{'state':'pending'});
    await batch.commit();
    expect((await journal.get()).data()?['state'],'pending');
    expect((await salary.get()).data(),beforeSalary);expect((await advance.get()).data(),beforeAdvance);
    final oldJournal=(await journal.get()).data();
    final stale=db.batch();stale.requireUnchanged(salary,beforeSalary);stale.requireUnchanged(journal,oldJournal);
    stale.update(journal,{'state':'cloudCommitted'});
    await salary.update({'netPaise':90000});
    await expectLater(stale.commit(),throwsStateError);
    expect((await journal.get()).data()?['state'],'pending');
    expect((await salary.get()).data()?['netPaise'],90000);
  });
  test('salary correction audit requires 100–300 words and never changes the original', () async {
    final profile=db.activeProfileId;
    await WindowsLocalSecurity.initialize();
    await WindowsLocalSecurity.create(adminId:'School Admin',password:'secure-lock-123');
    await WindowsSectionLocks.addPassword(sectionKey:'admin_section',password:'payroll-admin-456');
    const rowId='salary-correction-fixture',paymentId='payment-original';
    final original=<String,dynamic>{
      'id':rowId,'name':'Teacher Test','month':'2026-10','netPaise':500000,
      'paidPaise':50000,'balancePaise':450000,'status':'Part paid',
      'payments':[{'id':paymentId,'amountPaise':50000,'mode':'Cash',
        'date':'2026-10-04T10:30:00','reference':'First entry'}],
    };
    await db.collection('teacher_salary').doc(rowId).set(original);
    final reason=List.generate(110,(i)=>'verified$i').join(' ');
    expect(SalaryPaymentCorrectionPolicy.wordCount(reason),110);
    expect(()=>SalaryPaymentCorrectionPolicy.validateNote('too short'),throwsFormatException);
    expect(()=>SalaryPaymentCorrectionPolicy.validateNote(List.filled(301,'word').join(' ')),throwsFormatException);
    await expectLater(StaffPayroll.correctPayment(profile,rowId,paymentId,
        expectedPaise:50000,correctedPaise:500000,reason:reason,
        correctionId:'correction-1',adminPassword:'secure-lock-123'),throwsStateError);
    expect((await db.collection('teacher_salary').doc(rowId).get()).data()?['paidPaise'],50000);
    await StaffPayroll.correctPayment(profile,rowId,paymentId,
        expectedPaise:50000,correctedPaise:500000,reason:reason,
        correctionId:'correction-1',adminPassword:'payroll-admin-456');
    final saved=(await db.collection('teacher_salary').doc(rowId).get()).data()!;
    expect((saved['payments'] as List).single['amountPaise'],50000);
    expect((saved['paymentCorrections'] as List),hasLength(1));
    expect((saved['paymentCorrections'] as List).single['reason'],reason);
    expect(saved['paidPaise'],500000);
    expect(saved['balancePaise'],0);
    expect(saved['status'],'Paid');
    final events=salaryPaymentHistory([saved],salaryRowId:rowId);
    expect(events,hasLength(2));
    expect(events.where((e)=>e['mode']=='Correction').single['amountPaise'],450000);
    expect(events.any((e)=>e['reference']?.toString().contains('Legacy paid total')==true),false);
    await StaffPayroll.correctPayment(profile,rowId,paymentId,
        expectedPaise:50000,correctedPaise:500000,reason:reason,
        correctionId:'correction-1',adminPassword:'payroll-admin-456');
    expect(((await db.collection('teacher_salary').doc(rowId).get()).data()!['paymentCorrections'] as List),hasLength(1));
    await expectLater(StaffPayroll.correctPayment(profile,rowId,paymentId,
        expectedPaise:50000,correctedPaise:510000,reason:reason,
        correctionId:'correction-2',adminPassword:'payroll-admin-456'),throwsStateError);
    final unchanged=(await db.collection('teacher_salary').doc(rowId).get()).data()!;
    expect(unchanged['paidPaise'],500000);
    expect((unchanged['payments'] as List).single['amountPaise'],50000);
    await StaffPayroll.correctPayment(profile,rowId,paymentId,expectedPaise:500000,correctedPaise:0,reason:reason,correctionId:'reversal-1',adminPassword:'payroll-admin-456',reverse:true);
    await StaffPayroll.correctPayment(profile,rowId,paymentId,expectedPaise:500000,correctedPaise:0,reason:reason,correctionId:'reversal-1',adminPassword:'payroll-admin-456',reverse:true);
    final reversed=(await db.collection('teacher_salary').doc(rowId).get()).data()!;
    expect(reversed['paidPaise'],0);
    expect(reversed['balancePaise'],500000);
    expect(reversed['status'],'Pending');
    expect((reversed['payments'] as List).single['amountPaise'],50000);
    expect((reversed['paymentCorrections'] as List),hasLength(2));
    expect((reversed['paymentCorrections'] as List).last['eventType'],'reversal');
  });
  test('payment history keeps separate staff/month events and never invents missing times', () {
    final rows = [
      {'staffId': 'a', 'name': 'A', 'month': '2026-10', 'payments': [
        {'id': 'p1', 'amountPaise': 5000, 'date': '2026-10-05T18:08:00', 'mode': 'Cash', 'timeRecorded': true},
        {'id': 'p2', 'amountPaise': 5000, 'date': '2026-10-06T00:00:00', 'mode': 'UPI'},
      ]},
      {'staffId': 'a', 'name': 'A', 'month': '2026-09', 'paidPaise': 10000, 'status': 'Paid'},
      {'staffId': 'b', 'name': 'B', 'month': '2026-10', 'payments': [
        {'id': 'p3', 'amountPaise': 7000, 'date': '2026-10-07T12:00:00', 'mode': 'Cash'},
      ]},
    ];
    final all = salaryPaymentHistory(rows);
    expect(all, hasLength(4));
    final person = salaryPaymentHistory(rows, staffId: 'a');
    expect(person, hasLength(3));
    expect(person.where((p) => p['name'] == 'B'), isEmpty);
    expect(person.last['date'], isNull);
    expect(person.last['reference'], contains('Legacy paid total'));
    expect(salaryPaymentTime(DateTime(2026, 10, 5, 18, 8)), '06:08 PM');
    expect(salaryPaymentTime(DateTime(2026, 10, 5)), '12:00 AM');
    final legacy = salaryPaymentHistory([
      {'id': 'old-a', 'name': 'A', 'status': 'Paid', 'amount': 100},
      {'id': 'old-b', 'name': 'B', 'status': 'Paid', 'amount': 200},
    ], staffId: 'legacy:old-a', salaryRowId: 'old-a');
    expect(legacy, hasLength(1));
    expect(legacy.single['name'], 'A');
  });
  testWidgets('salary history opens as a page with date/time columns and is school fenced', (tester) async {
    final profile = db.activeProfileId;
    await tester.runAsync(() async {
      await db.collection('teacher_salary').doc('history-fixture').set({
        'staffId': 'a', 'name': 'History staff', 'employeeId': 'E-1', 'role': 'Guard', 'month': '2026-10',
        'payments': [{'id': 'p1', 'amountPaise': 200000, 'date': '2026-10-05T18:08:00', 'mode': 'Cash', 'timeRecorded': true}],
      });
    });
    await tester.pumpWidget(MaterialApp(home: StaffSalaryHistoryScreen(profile: profile)));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      if (find.byType(DataTable).evaluate().isNotEmpty) break;
    }
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('Payment date'), findsOneWidget);
    expect(find.text('Payment time'), findsOneWidget);
    expect(find.text('05/10/2026'), findsOneWidget);
    expect(find.text('06:08 PM'), findsOneWidget);
    await tester.runAsync(() => db.switchProfile('foreign-history-profile'));
    await tester.pumpWidget(MaterialApp(home: StaffSalaryHistoryScreen(key: const ValueKey('changed-school'), profile: profile)));
    await tester.pump();
    expect(find.text('School changed. Reopen salary history.'), findsOneWidget);
    expect(find.text('History staff'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  Future<Map<String, dynamic>> teacher() async {
    await db.collection('teachers_directory').doc('teacher-doc').set({
      'name': 'School Teacher',
      'teacherId': 'T-11',
    });
    return (await StaffPayroll.staff(db.activeProfileId)).single;
  }

  test('Final Exam eligibility follows January/April session transitions and refuses draft exams', () {
    final exam = {'isFinal': true, 'academicSession': '2026-2027'};
    expect(
      PromotionSessionPolicy.matches(
        exam,
        DateTime(2027, 1, 1),
        1,
        allowPreviousSession: true,
      ),
      true,
    );
    expect(
      PromotionSessionPolicy.matches(exam, DateTime(2026, 12, 31), 1),
      true,
    );
    expect(
      PromotionSessionPolicy.matches(exam, DateTime(2027, 1, 1), 1),
      false,
    );
    expect(
      PromotionSessionPolicy.matches(exam, DateTime(2027, 3, 31), 4),
      true,
    );
    expect(
      PromotionSessionPolicy.matches(exam, DateTime(2027, 4, 1), 4),
      false,
    );
    expect(
      PromotionSessionPolicy.matches(
        {...exam, 'completed': false},
        DateTime(2026, 12, 31),
        1,
      ),
      false,
    );
    expect(
      PromotionSessionPolicy.matches(
        {...exam, 'status': 'draft'},
        DateTime(2026, 12, 31),
        1,
      ),
      false,
    );
  });
  test(
    'saved previous-session Final Exam cannot promote a pupil in a new session',
    () async {
      final exam = {
        'examId': 'old-final',
        'isFinal': true,
        'academicSession': '2025-2026',
      };
      await db
          .collection('_local_exam_center_exams')
          .doc('old-final')
          .set(exam);
      expect(
        await SchoolPromotionService.isFinal(
          exam,
          now: DateTime(2026, 10, 6),
          rolloverMonth: 1,
        ),
        false,
      );
      expect(
        await SchoolPromotionService.isFinal(
          exam,
          now: DateTime(2025, 12, 30),
          rolloverMonth: 1,
        ),
        true,
      );
    },
  );
  test('salary money is exact in paise and rejects negative, NaN and excess decimals', () {
    expect(StaffPayroll.money('12000.05'), 1200005);
    expect(
      StaffPayroll.net(
        basic: 100000,
        allowance: 20000,
        bonus: 1050,
        overtime: 900,
        deduction: 5000,
      ),
      116950,
    );
    for (final value in ['-2', 'NaN', 'Infinity', '2.001', '1e8'])
      expect(() => StaffPayroll.money(value), throwsFormatException);
    expect(
      () => StaffPayroll.net(basic: 100, deduction: 101),
      throwsArgumentError,
    );
  });
  test(
    'monthly salary is idempotent and teachers retain mobile identity',
    () async {
      final person = await teacher();
      final profile = db.activeProfileId;
      final row = await StaffPayroll.save(
        profile,
        person,
        '2026-11',
        basic: 1200000,
        allowance: 100000,
      );
      await StaffPayroll.save(
        profile,
        person,
        '2026-11',
        basic: 1200000,
        allowance: 100000,
      );
      await StaffPayroll.save(profile, person, '2026-12', basic: 1250000);
      expect((await db.collection('teacher_salary').get()).docs, hasLength(2));
      expect(row['teacherId'], 'T-11');
      expect(row['amount'], 13000);
      expect(row['status'], 'Pending');
      expect(row['balancePaise'], 1300000);
    },
  );
  test('partial payments, repeated submit and overpayment preserve financial history', () async {
    final person = await teacher();
    final profile = db.activeProfileId;
    final row = await StaffPayroll.save(
      profile,
      person,
      '2026-11',
      basic: 100000,
    );
    Future<void> pay(String id, int amount) => StaffPayroll.recordPayment(
      profile,
      row['id'] as String,
      amount,
      paymentId: id,
      date: DateTime(2026, 11, 5),
      mode: 'Cash',
    );
    await Future.wait([pay('one', 30000), pay('one', 30000)]);
    var saved =
        (await db.collection('teacher_salary').doc(row['id'] as String).get())
            .data()!;
    expect(saved['paidPaise'], 30000);
    expect(saved['payments'], hasLength(1));
    expect((saved['payments'] as List).single['recordedAt'], isA<int>());
    expect((saved['payments'] as List).single['timeRecorded'], true);
    expect(saved['status'], 'Part paid');
    await expectLater(pay('over', 80000), throwsStateError);
    await expectLater(
      StaffPayroll.save(profile, person, '2026-11', basic: 20000),
      throwsStateError,
    );
    await pay('two', 70000);
    saved =
        (await db.collection('teacher_salary').doc(row['id'] as String).get())
            .data()!;
    expect(saved['status'], 'Paid');
    expect(saved['balancePaise'], 0);
    expect(saved['payments'], hasLength(2));
  });
  test('legacy normalization derives only known amounts and preserves ambiguous rows',(){
    expect(StaffPayroll.legacyProposal({'month':'2026-10','netPaise':10000,'paidPaise':3000,'status':'Part paid'}),{'balancePaise':7000});
    expect(StaffPayroll.legacyProposal({'month':'2026-10','amount':100,'status':'Paid'}),{'netPaise':10000,'paidPaise':10000,'balancePaise':0,'status':'Paid'});
    expect(StaffPayroll.legacyProposal({'month':'2026-10','amount':100,'status':'Part paid'}),isNull);
  });
  test('advance ledger rejects duplicate events and repayments above outstanding',(){
    final advance={'id':'a','type':'advance','amountPaise':5000};
    final repayment={'id':'r','type':'repayment','amountPaise':2000};
    expect(StaffPayroll.advanceBalance([advance,repayment]),3000);
    expect(()=>StaffPayroll.advanceBalance([advance,advance]),throwsStateError);
    expect(()=>StaffPayroll.advanceBalance([advance,{'id':'r','type':'repayment','amountPaise':6000}]),throwsStateError);
  });
  test('closed payroll month blocks future salary creation and permits reopening',()async{
    final profile=db.activeProfileId;
    final person=await teacher();
    await WindowsSectionLocks.addPassword(sectionKey:'admin_section',password:'month-admin-456');
    await StaffPayroll.setMonthClosed(profile,'2026-11',closed:true,adminPassword:'month-admin-456');
    expect(await StaffPayroll.monthClosed(profile,'2026-11'),true);
    await expectLater(StaffPayroll.save(profile,person,'2026-11',basic:10000),throwsStateError);
    await StaffPayroll.setMonthClosed(profile,'2026-11',closed:false,adminPassword:'month-admin-456');
    final saved=await StaffPayroll.save(profile,person,'2026-11',basic:10000);
    expect(saved['netPaise'],10000);
  });
  test('leave decisions are append-only and paid or cancelled leave never becomes a deduction',(){
    final leave=StaffPayroll.effectiveLeave('2026-11',[
      {'id':'a','date':'2026-11-03','kind':'unpaid','reason':'Approved'},
      {'id':'b','date':'2026-11-04','kind':'paid','reason':'Approved'},
      {'id':'c','date':'2026-11-05','kind':'unpaid','reason':'Approved'},
      {'id':'d','date':'2026-11-05','kind':'cancelled','reason':'Cancelled'},
      {'id':'e','date':'2026-11-30','kind':'unpaid','reason':'Approved'},
    ]);
    final working={'2026-11-03','2026-11-04','2026-11-05','2026-11-30'};
    expect(StaffPayroll.approvedUnpaidDays(leave,working,{},DateTime(2026,11,24)),{'2026-11-03'});
    expect(()=>StaffPayroll.approvedUnpaidDays(leave,working,{'2026-11-03'},DateTime(2026,11,24)),throwsStateError);
    expect(()=>StaffPayroll.effectiveLeave('2026-11',[{'id':'a','date':'2026-11-31','kind':'paid','reason':'Approved'}]),throwsStateError);
  });
  test('salary calendar excludes holidays and respects explicit working day overrides',(){
    final days=StaffPayroll.schoolWorkingDays('2026-11',[
      {'date':'2026-11-02','isOpen':false},{'date':'2026-11-01','isOpen':true}
    ],[0]);
    expect(days.contains('2026-11-01'),true);
    expect(days.contains('2026-11-02'),false);
    expect(days.contains('2026-11-08'),false);
    expect(StaffPayroll.proratedDailyRate(260000,26),10000);
    expect(()=>StaffPayroll.validatedUnpaidDays('2026-11','2026-11-02',{},DateTime(2026,11,24),workingDays:days),throwsFormatException);
  });
  test('unpaid dates require distinct past dates without verified check-in',(){
    final today=DateTime(2026,11,24);
    expect(StaffPayroll.validatedUnpaidDays('2026-11','2026-11-01, 2026-11-02',{},today),{'2026-11-01','2026-11-02'});
    for(final input in ['2026-11-24','2026-11-31','2026-10-01','2026-11-02,2026-11-02']){
      expect(()=>StaffPayroll.validatedUnpaidDays('2026-11',input,{},today),throwsFormatException);
    }
    expect(()=>StaffPayroll.validatedUnpaidDays('2026-11','2026-11-03',{'2026-11-03'},today),throwsFormatException);
  });
  test('bulk payment is guarded, atomic locally, durable and idempotent',()async{
    final profile=db.activeProfileId;
    final a=await teacher();
    final first=await StaffPayroll.save(profile,a,'2026-11',basic:100000);
    final second=await StaffPayroll.save(profile,a,'2026-12',basic:200000);
    final date=DateTime(2026,11,5);
    final intents=<Map<String,dynamic>>[
      {'id':first['id'],'paymentId':'bulk-1','amountPaise':100000},
      {'id':second['id'],'paymentId':'bulk-2','amountPaise':199999}];
    await expectLater(StaffPayroll.recordBulkPayments(profile,intents,date:date,mode:'Cash'),throwsStateError);
    final ref=db.collection('teacher_salary').doc(first['id'] as String);
    expect((await ref.get()).data()?['paidPaise'],0);
    intents[1]['amountPaise']=200000;
    await StaffPayroll.recordBulkPayments(profile,intents,date:date,mode:'Cash');
    await StaffPayroll.recordBulkPayments(profile,intents,date:date,mode:'Cash');
    expect((await ref.get()).data()?['paidPaise'],100000);
    expect((await ref.get()).data()?['payments'],hasLength(1));
    expect(await db.localPersistenceEnabled(),true);
    final journals=(await db.collection('_local_salary_bulk_journal').get()).docs;
    expect(journals,hasLength(1));
    expect(journals.single.data()['identity']['entries'],hasLength(2));
    final report=await StaffPayroll.bulkVerification(profile);
    expect(report,hasLength(1));
    expect((report.single['entries'] as List).every((e)=>e['cloudflareRecordVerified']==false&&e['driveRecordVerified']==false),true);
  });
  test('bulk verification requires exact payment identity, amount and school',(){
    const school='vs-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final row={'schoolId':school,'id':'row-a','payments':[{'id':'payment-a','amountPaise':500,'date':'2026-11-05','mode':'Cash','reference':'evidence'}]};
    final entry={'id':'row-a','paymentId':'payment-a','amountPaise':500};
    final identity={'date':'2026-11-05','mode':'Cash','reference':'evidence'};
    expect(StaffPayroll.containsBulkPayment(row,entry,identity,school),true);
    expect(StaffPayroll.containsBulkPayment(row,{...entry,'amountPaise':501},identity,school),false);
    expect(StaffPayroll.containsBulkPayment(row,entry,identity,'other-school'),false);
    expect(StaffPayroll.containsBulkPayment(row,entry,{...identity,'reference':'changed'},school),false);
  });
  test('salary approval locks amounts but permits recording payment and authorized reopening',()async{
    final profile=db.activeProfileId;
    await WindowsSectionLocks.addPassword(sectionKey:'admin_section',password:'salary-admin-lock');
    final person=await teacher();
    final row=await StaffPayroll.save(profile,person,'2026-11',basic:100000);
    final id=row['id'] as String;
    await StaffPayroll.setSalaryLocked(profile,id,locked:true,adminPassword:'salary-admin-lock');
    await expectLater(StaffPayroll.save(profile,person,'2026-11',basic:110000,adminPassword:'salary-admin-lock'),throwsStateError);
    await StaffPayroll.recordPayment(profile,id,20000,paymentId:'paid-lock',date:DateTime(2026,11,5),mode:'Cash');
    await expectLater(StaffPayroll.setSalaryLocked(profile,id,locked:false,adminPassword:'wrong'),throwsStateError);
    await StaffPayroll.setSalaryLocked(profile,id,locked:false,adminPassword:'salary-admin-lock');
    final saved=await StaffPayroll.save(profile,person,'2026-11',basic:110000,adminPassword:'salary-admin-lock');
    expect(saved['paidPaise'],20000);
    expect(saved['salaryLockHistory'],hasLength(2));
  });
  test('worker records are school-isolated and cannot be confused with teacher salary', () async {
    final profile = db.activeProfileId;
    await StaffPayroll.addStaff(profile, 'Driver One', 'Driver', 'School bus');
    final driver = (await StaffPayroll.staff(profile)).single;
    final row = await StaffPayroll.save(
      profile,
      driver,
      '2026-11',
      basic: 900000,
    );
    expect(row['teacherId'], '');
    await db.switchProfile('different-school');
    expect(await StaffPayroll.staff(db.activeProfileId), isEmpty);
    expect((await db.collection('teacher_salary').get()).docs, isEmpty);
    await expectLater(
      StaffPayroll.save(profile, driver, '2026-11', basic: 1),
      throwsStateError,
    );
    await db.switchProfile(profile);
    expect((await db.collection('teacher_salary').get()).docs, hasLength(1));
  });
  testWidgets(
    'trial banner opens activation and back preserves an unsaved form',
    (tester) async {
      WindowsPlatformClient.instance.state.value = WindowsLicenseState(
        allowed: true,
        status: 'trial',
        expiresAt: DateTime.now().add(const Duration(days: 3)),
      );
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WindowsLicenseGate(
            connectionBuilder: (_) => const SizedBox(),
            child: Scaffold(
              body: TextField(
                controller: controller,
                key: const ValueKey('draft'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('license-skip-button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('draft')),
        'Unsaved student',
      );
      final field = tester.state<EditableTextState>(find.byType(EditableText));
      await tester.tap(find.byType(WindowsTrialBanner));
      await tester.pumpAndSettle();
      expect(find.text('Activate Vidya Saarthi'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
      expect(controller.text, 'Unsaved student');
      expect(
        identical(
          field,
          tester.state<EditableTextState>(find.byType(EditableText)),
        ),
        true,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('denied licensed status cannot hide the warning', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: WindowsTrialBanner(
          state: WindowsLicenseState(
            allowed: false,
            status: 'licensed',
            expiresAt: DateTime.now(),
          ),
        ),
      ),
    );
    expect(find.textContaining('licence ended'), findsOneWidget);
  });
  test('reset clears credentials, every profile session and links but not school data or trial', () async {
    FlutterSecureStorage.setMockInitialValues({
      'vs_trial_start': '2026-09-30',
      'vs_license_denied': 'true',
      'vs_installation_id': 'device',
      'vs_active_license_hash': 'a' * 64,
      'vs_license_cache': 'old',
      'vidya_saarthi_windows_admin_id_v1': 'old',
      'vidya_saarthi_windows_admin_password_v1': 'password',
      'vidya_saarthi_firebase_refresh_token_v1': 'old-token',
    });
    await WindowsLocalSecurity.initialize();
    await WindowsExternalConnections.save(
      googleEmail: 'school@example.com',
      googleScriptUrl: 'https://script.google.com/macros/s/school/exec',
    );
    await WindowsLocalSession.logout();
    final profile = db.activeProfileId;
    await db.collection('students_directory').doc('keep').set({
      'name': 'Keep student',
    });
    await db.collection('teacher_salary').doc('keep').set({'amount': 1234});
    for (final namespace in ['school-one', 'school-two']) {
      html.setSchoolStorageNamespace(namespace);
      html.window.localStorage['saarthi_portal_role_v1'] = 'admin';
      html.window.localStorage['school-record-cache'] = 'preserve';
    }
    await WindowsAppReset.reset();
    expect(WindowsLocalSecurity.configured, false);
    expect(WindowsLocalSession.loggedOut, false);
    expect(await WindowsExternalConnections.googleScriptUrl(), '');
    const secure = FlutterSecureStorage();
    expect(await secure.read(key: 'vs_trial_start'), '2026-09-30');
    expect(await secure.read(key: 'vs_license_denied'), 'true');
    expect(await secure.read(key: 'vs_license_cache'), isNull);
    expect(
      await secure.read(key: 'vidya_saarthi_firebase_refresh_token_v1'),
      isNull,
    );
    await db.switchProfile(profile);
    expect(
      (await db.collection('students_directory').doc('keep').get())
          .data()?['name'],
      'Keep student',
    );
    expect(
      (await db.collection('teacher_salary').doc('keep').get())
          .data()?['amount'],
      1234,
    );
    for (final namespace in ['school-one', 'school-two']) {
      html.setSchoolStorageNamespace(namespace);
      expect(html.window.localStorage['saarthi_portal_role_v1'], isNull);
      expect(html.window.localStorage['school-record-cache'], 'preserve');
    }
    await WindowsSyncEngine.instance.pauseForAppReset();
  });
  test('other staff directory feeds payroll without changing teachers or mixing schools', () async {
    final profile = db.activeProfileId;
    final salaryProfile=WindowsEmploymentSalaryProfile.build(staffId:'pending-staff',employmentType:'Permanent',joiningDate:'01/01/2026',contractEndDate:'',basicPaise:150000,incrementType:'No Increment');
    final teacherRecord = await teacher();
    await OtherStaffDirectory.save(profile, {
      'salaryProfile': salaryProfile,
      'id': 'staff:guard',
      'name': 'School Guard',
      'employeeId': 'G-1',
      'role': 'Other staff',
      'designation': 'Guard',
      'country': 'India',
      'state': 'Assam',
      'district': 'Sribhumi',
      'active': true,
    });
    final savedGuard = (await OtherStaffDirectory.load(profile)).single;
    final savedSalaryProfile=await StaffPayroll.structure(profile,savedGuard['id'].toString());
    expect(savedSalaryProfile?['employmentType'],'Permanent');
    expect(savedSalaryProfile?['basicPaise'],150000);
    expect(savedGuard['joiningDate'],'01/01/2026');
    expect(savedGuard['country'], 'India');
    expect(savedGuard['state'], 'Assam');
    expect(savedGuard['district'], 'Sribhumi');
    final people = await StaffPayroll.staff(profile);
    expect(people.length, 2);
    final guard = people.singleWhere((p) => p['role'] == 'Other staff');
    expect(guard['employeeId'], 'G-1');
    expect(guard['designation'], 'Guard');
    expect(StaffPayroll.displayCategory(guard), 'Other staff');
    final salary = await StaffPayroll.save(
      profile,
      guard,
      '2026-10',
      basic: 150000,
    );
    expect(salary['employeeId'], 'G-1');
    expect(
      people.singleWhere((p) => p['role'] == 'Teacher')['id'],
      teacherRecord['id'],
    );
    await expectLater(
      OtherStaffDirectory.save(profile, {
        'salaryProfile': salaryProfile,
        'name': 'Duplicate',
        'employeeId': 'g-1',
        'role': 'Other staff',
        'designation': 'Guard',
      }),
      throwsStateError,
    );
    await expectLater(
      OtherStaffDirectory.save(profile, {
        'salaryProfile': salaryProfile,
        'name': 'Duplicate Teacher',
        'employeeId': 'T-11',
        'role': 'Other staff',
        'designation': 'Assistant',
      }),
      throwsStateError,
    );
    await db.switchProfile('other-school');
    expect(await StaffPayroll.staff(db.activeProfileId), isEmpty);
    await expectLater(OtherStaffDirectory.load(profile), throwsStateError);
    await expectLater(
      OtherStaffDirectory.save(profile, {
        'name': 'Foreign',
        'employeeId': 'F-1',
        'role': 'Other staff',
        'designation': 'Assistant',
      }),
      throwsStateError,
    );
    await db.switchProfile(profile);
    expect(
      (await OtherStaffDirectory.load(profile)).single['name'],
      'School Guard',
    );
  });
  test('other staff requires manual designation and preserves legacy staff until edited', () async {
    final profile = db.activeProfileId;
    final salaryProfile=WindowsEmploymentSalaryProfile.build(staffId:'pending-staff',employmentType:'Permanent',joiningDate:'01/01/2026',contractEndDate:'',basicPaise:150000,incrementType:'No Increment');
    await expectLater(
      OtherStaffDirectory.save(profile, {
        'salaryProfile': salaryProfile,
        'name': 'New Guard',
        'employeeId': 'G-2',
        'role': 'Other staff',
        'designation': '   ',
      }),
      throwsArgumentError,
    );
    expect(await OtherStaffDirectory.load(profile), isEmpty);

    // Seed a historical record exactly as stored before designation was required.
    await db.collection('school_settings').doc('staff_payroll_directory').set({
      'staff': [
        {
          'id': 'staff:legacy-guard',
          'name': 'Legacy Guard',
          'employeeId': 'G-OLD',
          'role': 'Guard',
          'active': true,
        },
      ],
    });
    final legacy = (await OtherStaffDirectory.load(profile)).single;
    expect(legacy['role'], 'Guard');
    expect(legacy.containsKey('designation'), isFalse);
    expect(OtherStaffDirectory.suggestedDesignation(legacy), 'Guard');
    for (final role in ['Driver', 'Guard', 'Support staff']) {
      expect(OtherStaffDirectory.suggestedDesignation({'role': role}), role);
    }
    expect(OtherStaffDirectory.suggestedDesignation({'role': 'Other'}), isEmpty);
    final payrollPerson = (await StaffPayroll.staff(profile)).single;
    expect(StaffPayroll.displayCategory(payrollPerson), 'Other staff');
    expect(payrollPerson['employeeId'], 'G-OLD');
    expect((await OtherStaffDirectory.load(profile)).single, legacy);

    // The UI requires an employment/salary profile when a legacy employee
    // is first edited. Keep the original staff identity and attach the new
    // salary structure to that same identity.
    final legacySalaryProfile = WindowsEmploymentSalaryProfile.build(
      staffId: legacy['id'].toString(),
      employmentType: 'Permanent',
      joiningDate: '01/01/2026',
      contractEndDate: '',
      basicPaise: 150000,
      incrementType: 'No Increment',
    );
    await OtherStaffDirectory.save(profile, {
      ...legacy,
      'salaryProfile': legacySalaryProfile,
      'designation': OtherStaffDirectory.suggestedDesignation(legacy),
    });
    final edited = (await OtherStaffDirectory.load(profile)).single;
    expect(edited['id'], 'staff:legacy-guard');
    expect(edited['role'], 'Guard');
    expect(edited['designation'], 'Guard');
    final savedSalary = await db
        .collection('school_settings')
        .doc(WindowsEmploymentSalaryProfile.structureId('staff:legacy-guard'))
        .get();
    expect(savedSalary.data()?['staffId'], 'staff:legacy-guard');
    expect(savedSalary.data()?['basicPaise'], 150000);
  });
  test('promotion rejects invented final flags, unsaved results and mismatched results', () async {
    final exam = {'examId': 'final-check', 'isFinal': true};
    await db.collection('students_directory').doc('student').set({
      'name': 'Student',
      'class': 'Class 1',
      'rollNo': '1',
    });
    await expectLater(
      SchoolPromotionService.apply(
        studentId: 'student',
        student: {},
        exam: exam,
        result: 'PASS',
      ),
      throwsStateError,
    );
    await db
        .collection('_local_exam_center_exams')
        .doc('final-check')
        .set(exam);
    await expectLater(
      SchoolPromotionService.apply(
        studentId: 'student',
        student: {},
        exam: exam,
        result: 'PASS',
      ),
      throwsStateError,
    );
    await db.collection('exam_results').doc('final-check_student').set({
      'studentId': 'student',
      'result': 'FAIL',
    });
    await expectLater(
      SchoolPromotionService.apply(
        studentId: 'student',
        student: {},
        exam: exam,
        result: 'PASS',
      ),
      throwsStateError,
    );
    expect(
      (await db.collection('students_directory').doc('student').get())
          .data()?['class'],
      'Class 1',
    );
  });
  test(
    'Class 12 final pass graduates; a final failure remains in Class 12',
    () async {
      await db.collection('students_directory').doc('pass').set({
        'name': 'Senior',
        'class': 'Class 12',
        'rollNo': '1',
      });
      await db.collection('students_directory').doc('fail').set({
        'name': 'Retained',
        'class': 'Class 12',
        'rollNo': '2',
      });
      final exam = {
        'examId':'final-12','examName':'Final','isFinal':true,
        'subjects':['English','Math'],'fullMarks':100,'passMarks':33,
      };
      await db.collection('_local_exam_center_exams').doc('final-12').set(exam);
      for (final entry in {'pass': 'PASS', 'fail': 'FAIL'}.entries) {
        await db.collection('exam_results').doc('final-12_${entry.key}').set({
          'studentId': entry.key,
          'result': entry.value,
          'examId':'final-12',
          'marks':entry.value=='PASS'
              ? {'English':80,'Math':75}
              : {'English':20,'Math':60},
        });
      }
      expect(
        await SchoolPromotionService.apply(
          studentId: 'pass',
          student: {},
          exam: exam,
          result: 'PASS',
        ),
        'Completed Class 12',
      );
      expect(
        await SchoolPromotionService.apply(
          studentId: 'fail',
          student: {},
          exam: exam,
          result: 'FAIL',
        ),
        'Retained in Class 12',
      );
      expect(
        (await db.collection('students_directory').doc('fail').get())
            .data()?['class'],
        'Class 12',
      );
    },
  );
  test('incomplete final marks and a previous pupil identity cannot promote the current pupil', () async {
    final exam = {
      'examId': 'complete-final',
      'isFinal': true,
      'subjects': ['Math', 'English'],
      'fullMarks': 100,
      'passMarks': 33,
    };
    await db
        .collection('_local_exam_center_exams')
        .doc('complete-final')
        .set(exam);
    await db.collection('students_directory').doc('current').set({
      'name': 'Current pupil',
      'class': 'Class 12',
      'rollNo': '1',
      'mobileStableId': 'current-person',
    });
    final result = db.collection('exam_results').doc('complete-final_current');
    await result.set({
      'studentId': 'current',
      'personId': 'current-person',
      'result': 'PASS',
      'marks': {'Math': 90},
    });
    await expectLater(
      SchoolPromotionService.apply(
        studentId: 'current',
        student: {},
        exam: exam,
        result: 'PASS',
      ),
      throwsStateError,
    );
    await result.set({
      'studentId': 'current',
      'personId': 'previous-person',
      'result': 'PASS',
      'marks': {'Math': 90, 'English': 90},
    });
    await expectLater(
      SchoolPromotionService.apply(
        studentId: 'current',
        student: {},
        exam: exam,
        result: 'PASS',
      ),
      throwsStateError,
    );
    expect(
      (await db.collection('students_directory').doc('current').get())
          .data()?['classMovement'],
      isNull,
    );
  });
  test(
    'senior students progress through Class 11 and 12 before graduation',
    () {
      expect(SchoolPromotionService.nextClassNumber(10), 11);
      expect(SchoolPromotionService.nextClassNumber(11), 12);
      expect(SchoolPromotionService.nextClassNumber(12), isNull);
      expect(
        () => SchoolPromotionService.nextClassNumber(13),
        throwsArgumentError,
      );
    },
  );
  testWidgets('payroll displays teacher salary, totals and actionable payments', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1600, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final previewKey = GlobalKey();
    await tester.runAsync(() async {
      final fonts = FontLoader('Roboto')
        ..addFont(rootBundle.load('assets/id_card_regular.ttf'));
      await fonts.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
      await WindowsRuntimeFlags.setLocalStorageEnabled(true);
      final person = await teacher();
      await StaffPayroll.save(
        db.activeProfileId,
        person,
        '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}',
        basic: 1000000,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: previewKey,
            child: const StaffSalaryScreen(),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
    }
    await tester.pumpAndSettle();
    expect(find.text('School Teacher'), findsOneWidget);
    expect(find.text('View Payslip'), findsOneWidget);
    await tester.tap(find.byTooltip('Salary actions'));
    await tester.pumpAndSettle();
    expect(find.text('Record payment'), findsOneWidget);
    expect(find.text('Payment history'), findsOneWidget);
    expect(find.text('Modify Payment • Admin Password'), findsNothing); // no payment yet
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('Net payroll'), findsOneWidget);
    expect(find.text('Generate Payslips'), findsNothing);
    expect(find.text('Payment History'), findsOneWidget);
    expect(find.text('Export CSV'), findsOneWidget);
    final nativePrinting = PrintingPlatform.instance;
    PrintingPlatform.instance = OwnerReviewPrinting('synthetic-payslip');
    try {
      await tester.tap(find.text('View Payslip'));
      for (var i = 0; i < 100 && find.byType(FittedDocumentPreview).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(FittedDocumentPreview), findsOneWidget);
      await tester.pumpAndSettle();
      // No installed printer is exposed by the synthetic printing platform.
      expect(find.widgetWithText(FilledButton, 'Save as PDF'), findsOneWidget);
      // The common preview retains the PDF printer destination, not duplicate
      // footer actions. Closing the preview must still leave payroll intact.
      expect(find.text('Save PDF'), findsNothing);
      expect(find.widgetWithText(TextButton,'Cancel'), findsNothing);
      expect(find.text('More printers / system print dialog'), findsNothing);
      expect(tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Save as PDF')).onPressed, isNotNull);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
    } finally { PrintingPlatform.instance = nativePrinting; }
    expect(find.text('Total Deductions'), findsOneWidget);
    expect(find.byType(DataTable), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final image =
          await (previewKey.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 1);
      final bytes = await image.toByteData(
        format: rendering.ImageByteFormat.png,
      );
      final output = File('build/payroll-preview/staff-salary.png');
      await output.parent.create(recursive: true);
      await output.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  });
  test('attendance XLSX stores formula-like strings as text and preserves Unicode and IDs', () {
    final bytes = attendanceXlsx([['Name','ID'],['বাংলা & <name>','=1+1'],['Hindi','0012']]);
    final zip = ZipDecoder().decodeBytes(bytes);
    final names = zip.files.map((f)=>f.name).toSet();
    expect(names,containsAll(['[Content_Types].xml','xl/workbook.xml','xl/worksheets/sheet1.xml']));
    final sheet = utf8.decode(zip.files.singleWhere((f)=>f.name=='xl/worksheets/sheet1.xml').content);
    expect(sheet,contains('বাংলা &amp; &lt;name&gt;'));
    expect(sheet,contains('=1+1'));
    expect(sheet,contains('0012'));
    expect(sheet,contains('t="inlineStr"'));
    expect(sheet,isNot(contains('<f>')));
  });
  test('Attendance register uses exact IST dates and unique person-days', () {
    final now = DateTime.utc(2026,11,29,19); // 30 Nov in India.
    final day = DateTime(2026,11,30);
    expect(attendanceReportIncludes('2026-11-30',day,'day',now),true);
    expect(attendanceReportIncludes('2026-12-01',day,'year',now),false);
    expect(attendanceReportIncludes('2026-02-30',day,'year',now),false);
    expect(attendanceReportIncludes('2026-10-01',day,'month',now),false);
    final rows = <Map<String,dynamic>>[
      {'personId':'p','date':'2026-11-29','checkIn':1},
      {'personId':'p','date':'2026-11-29','checkIn':2},
      {'personId':'p','date':'2026-11-30','checkIn':3},
      {'personId':'q','date':'2026-11-30','checkIn':0},
    ];
    expect(attendanceReportCount(rows,'checkIn',(v)=>v is num && v>0),2);
    expect(attendanceCsvCell('=1+1'), '"\'=1+1"');
    expect(attendanceCsvCell('a"b'), '"a""b"');
  });

  test('attendance summaries never double count conflicting or unverified person-days', () {
    final rows=<Map<String,dynamic>>[
      {'personId':'p','date':'2026-11-30','source':'CLASS_TEACHER','attendanceStatus':'present'},
      {'personId':'p','date':'2026-11-30','source':'CLASS_TEACHER','attendanceStatus':'absent'},
      {'personId':'q','date':'2026-11-30','source':'CLASS_TEACHER','attendanceStatus':'present'},
      {'personId':'q','date':'2026-11-30','source':'CLASS_TEACHER','attendanceStatus':'present'},
      {'personId':'bad','date':'2026-02-30','source':'CLASS_TEACHER','attendanceStatus':'present'},
      {'personId':'pending','date':'2026-11-30','source':'CLASS_TEACHER','attendanceStatus':'present','_cloudflarePending':true},
    ];
    expect(attendanceStatusCount(rows,'present'),1);
    expect(attendanceStatusCount(rows,'absent'),0);
  });

  // Widget tests use a fake clock, while the local store reads its runtime
  // flags from real files even in RAM-only mode. Seed and mutate it in
  // runAsync, and advance frames separately while waiting for visible evidence.
  Future<void> pumpAttendanceUntil(WidgetTester tester, Finder target) async {
    for (var i = 0; i < 200; i++) {
      if (target.evaluate().isNotEmpty) return;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 30));
      final error = tester.takeException();
      if (error != null) throw error;
    }
    expect(target, findsOneWidget, reason: 'Attendance UI did not reach the expected state');
  }

  Future<void> openAttendanceReports(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Attendance options'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Attendance register / calendar'),findsNothing);
    expect(tester.getTopLeft(find.text('Attendance schedule')).dy,
      lessThan(tester.getTopLeft(find.text('Attendance Reports')).dy));
    expect(tester.getTopLeft(find.text('Attendance Reports')).dy,
      lessThan(tester.getTopLeft(find.text('A4 Print • student register')).dy));
    await tester.tap(find.text('Attendance Reports'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Live Attendance'),findsNothing);
  }

  testWidgets('Attendance overview refreshes committed mobile records and configured school closure', (tester) async {
    tester.view.physicalSize = const Size(1500, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final day = schoolDateKey(now);
    await tester.runAsync(() async {
      await db.collection('school_settings').doc('calendar').set({'closedWeekdays': [now.weekday % 7]});
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: SchoolAttendanceOverview()));
      await pumpAttendanceUntil(tester, find.text('School closed'));
      expect(find.text('School closed'), findsOneWidget);
      expect(find.text('Attendance Reports'),findsNothing);
      final totalCard=find.text('All Students');
      expect(find.ancestor(of:totalCard,matching:find.byType(InkWell)),findsNothing);
      await tester.tap(totalCard,warnIfMissed:false);
      await tester.pump();
      expect(find.text('Live Attendance'),findsOneWidget);
      expect(find.text('Attendance Reports'),findsNothing);
      await tester.runAsync(() => db.collection('attendance_records').doc('mobile-fixture').set({
        'role': 'student', 'date': day, 'personId': 'fixture-1', 'name': 'Mobile Fixture',
        'studentClass': 'VI', 'rollNo': '1', 'checkIn': 1, 'source': 'ANDROID_QR',
      }));
      // No manual refresh: the local commit notification must reload the view.
      await pumpAttendanceUntil(tester, find.text('Mobile Fixture'));
      expect(find.text('Mobile Fixture'), findsOneWidget);
      // A committed legacy Android QR check-in is valid present evidence.
      expect(find.text('Recorded class marks: 1 present / 0 absent / 0 leave'), findsOneWidget);
      expect(find.text('Live Attendance'), findsOneWidget);
      final eventList = find.byKey(const ValueKey('live-attendance-events'));
      Finder eventName(String name) => find.descendant(of:eventList,matching:find.text(name));
      final stamp = DateTime.now().millisecondsSinceEpoch;
      await tester.runAsync(() async {
        await db.collection('attendance_records').doc('live-teacher-fixture').set({
          'role':'teacher','date':day,'personId':'teacher-fixture','name':'Teacher Fixture',
          'checkIn':stamp-2000,'checkOut':stamp,'source':'ANDROID_QR',
        });
        await db.collection('attendance_records').doc('live-staff-fixture').set({
          'role':'office_staff','date':day,'personId':'staff-fixture','name':'Staff Fixture',
          'checkIn':stamp-1000,'source':'ANDROID_QR',
        });
        await db.collection('attendance_records').doc('live-other-staff-fixture').set({
          'role':'other_staff','date':day,'personId':'other-staff-fixture','name':'Other Staff Fixture',
          'checkIn':stamp-1500,'source':'ANDROID_QR',
        });
      });
      await pumpAttendanceUntil(tester,eventName('Other Staff Fixture'));
      expect(eventName('Teacher Fixture'),findsNWidgets(2));
      expect(eventName('Staff Fixture'),findsOneWidget);
      expect(tester.getTopLeft(eventName('Teacher Fixture').first).dy,
        lessThan(tester.getTopLeft(eventName('Staff Fixture')).dy));
      expect(tester.getTopLeft(eventName('Staff Fixture')).dy,
        lessThan(tester.getTopLeft(eventName('Teacher Fixture').last).dy));
      expect(tester.getTopLeft(eventName('Teacher Fixture').last).dy,
        lessThan(tester.getTopLeft(eventName('Mobile Fixture')).dy));
      expect(find.descendant(of:eventList,matching:find.text('OUT')),findsOneWidget);
      // Staff includes both roles, with no student or teacher entries.
      await tester.tap(find.widgetWithText(ChoiceChip,'Staff'));
      await tester.pump();
      expect(eventName('Staff Fixture'),findsOneWidget);
      expect(eventName('Other Staff Fixture'),findsOneWidget);
      expect(eventName('Teacher Fixture'),findsNothing);
      expect(eventName('Mobile Fixture'),findsNothing);
      expect(tester.getTopLeft(eventName('Staff Fixture')).dy,
        lessThan(tester.getTopLeft(eventName('Other Staff Fixture')).dy));
      await tester.tap(find.widgetWithText(ChoiceChip,'All'));
      await tester.pump();
      expect(eventName('Mobile Fixture'),findsOneWidget);
      // The separate class page retains detailed records and protected actions.
      await openAttendanceReports(tester);
      await tester.tap(find.widgetWithText(ListTile,'Staff'));
      await tester.pump();
      await pumpAttendanceUntil(tester,find.text('Other Staff Fixture'));
      expect(find.text('Staff Fixture'),findsOneWidget);
      expect(find.text('Other Staff Fixture'),findsOneWidget);
      expect(find.text('Teacher Fixture'),findsNothing);
      await tester.tap(find.widgetWithText(ListTile,'All'));
      await tester.pump();
      await pumpAttendanceUntil(tester,find.text('Teacher Fixture'));
      expect(find.text('Mobile Fixture'),findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile,'Students'));
      await tester.pump();
      final classTile=find.widgetWithText(ListTile,'Class 6');
      await pumpAttendanceUntil(tester,classTile);
      await tester.tap(classTile);
      await tester.pump();
      await pumpAttendanceUntil(tester,find.text('Mobile Fixture'));
      expect(find.text('Recorded class marks: 1 present / 0 absent / 0 leave'), findsOneWidget);
      expect(find.text('Student name'), findsOneWidget);
      expect(find.text('Attendance status'), findsOneWidget);
      expect(find.text('Sync status'), findsOneWidget);
      expect(find.text('Check-in'), findsNothing);
      expect(find.text('Check-out'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('attendance Schedule belongs to the active school and cannot save across a profile switch', (tester) async {
    tester.view.physicalSize = const Size(1500, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final schoolA = db.activeProfileId;
    await tester.runAsync(() async {
      await db.collection('school_settings').doc('attendance_schedule').set({
        'enabled': true, 'startMinute': 480, 'endMinute': 600,
      });
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: SchoolAttendanceOverview()));
      await pumpAttendanceUntil(tester, find.text('Recorded class marks: 0 present / 0 absent / 0 leave'));
      await tester.tap(find.byTooltip('Attendance options'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Attendance schedule'));
      await tester.pump();
      await pumpAttendanceUntil(tester, find.text('Student attendance schedule'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Student attendance schedule'), findsOneWidget);
      expect(find.text('Opens at'), findsOneWidget);
      expect(find.text('Locks at'), findsOneWidget);
      final schoolB = '$schoolA-other';
      await tester.runAsync(() => db.switchProfile(schoolB));
      await tester.tap(find.text('Save schedule'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Student attendance schedule'), findsNothing);
      await tester.runAsync(() async {
        expect((await db.collection('school_settings').doc('attendance_schedule').get()).exists, false);
        await db.switchProfile(schoolA);
        expect((await db.collection('school_settings').doc('attendance_schedule').get()).data()?['startMinute'], 480);
      });
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  }, timeout: const Timeout(Duration(seconds: 30)));

  testWidgets('Student attendance dashboard shows class overview and student-first columns', (tester) async {
    tester.view.physicalSize = const Size(1500, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final day = schoolDateKey(now);
    await tester.runAsync(() async {
      await db.collection('school_settings').doc('calendar').set({'closedWeekdays': []});
      await db.collection('students_directory').doc('attendance-student-1').set({
        'name': 'Attendance Student One',
        'class': 'Class 8',
        'section': 'A',
        'rollNo': '01',
        'uid': 'STU-001',
        'active': true,
      });
      await db.collection('students_directory').doc('attendance-student-2').set({
        'name': 'Attendance Student Two',
        'class': 'Class 8',
        'section': 'A',
        'rollNo': '02',
        'uid': 'STU-002',
        'active': true,
      });
      await db.collection('attendance_records').doc('class-attendance-fixture').set({
        'role': 'student',
        'date': day,
        'personId': 'attendance-student-1',
        'name': 'Attendance Student One',
        'studentClass': 'Class 8',
        'section': 'A',
        'rollNo': '01',
        'displayId': 'STU-001',
        'source': 'CLASS_TEACHER',
        'attendanceStatus': 'present',
        'markedAt': now.millisecondsSinceEpoch,
        'markedBy': 'Class Teacher',
      });
    });
    try {
      await tester.pumpWidget(const MaterialApp(home: SchoolAttendanceOverview()));
      await pumpAttendanceUntil(tester, find.text('Attendance Student One'));
      expect(find.text('Attendance Reports'),findsNothing);
      expect(find.text('Live Attendance'),findsOneWidget);
      expect(find.text('Class mark'),findsOneWidget);
      expect(find.text('IN'),findsNothing); // A class mark must not manufacture a scan.
      expect(find.text('Recorded class marks: 1 present / 0 absent / 0 leave'),findsOneWidget);
      // Present remains clickable while total students is read-only.
      await tester.tap(find.text('Present').first);
      await tester.pump();
      await pumpAttendanceUntil(tester,find.text('Attendance Student One'));
      expect(find.text('Attendance Reports'),findsOneWidget);
      expect(find.text('Attendance Student Two'),findsNothing);
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await pumpAttendanceUntil(tester,find.text('Attendance Student One'));
      await openAttendanceReports(tester);
      await tester.tap(find.widgetWithText(ListTile,'Students'));
      await tester.pump();
      final classTile=find.widgetWithText(ListTile,'Class 8');
      await pumpAttendanceUntil(tester,classTile);
      await tester.tap(classTile);
      await tester.pump();
      await pumpAttendanceUntil(tester,find.text('Attendance Student One'));
      expect(find.text('Attendance Student Two'),findsOneWidget);
      expect(find.text('Not marked locally'),findsOneWidget);
      expect(find.text('Class 8'), findsWidgets);
      expect(find.text('Submitted: 1 / 2 • Not marked: 1'), findsOneWidget);
      expect(find.text('Student name'), findsOneWidget);
      expect(find.text('Marked at IST'), findsOneWidget);
      expect(find.text('Check-in'), findsNothing);
      expect(find.text('Check-out'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  }, timeout: const Timeout(Duration(seconds: 30)));

}
