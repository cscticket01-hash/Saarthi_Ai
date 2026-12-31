import '../shared/app_resilience.dart';
import 'windows_admin_security.dart';
import 'windows_admin_sidebar.dart';
import 'windows_payment_confirmation.dart';
import 'windows_employment_salary_profile.dart';
import '../main_dashboard_screen_windows.dart' show WindowsSectionLocks;
import 'windows_appearance.dart';
import '../windows_connect/school_drive_images.dart';
import 'windows_other_staff.dart';
import 'windows_person_fields.dart';
import 'windows_school_identity.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:printing/printing.dart';
import 'windows_document_templates.dart';
import 'windows_salary_history.dart';
import 'windows_salary_payment_correction.dart';
import 'windows_local_settings.dart';
import 'windows_receipt_print_dialog.dart';
import 'windows_save_pdf.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart' hide Text, InputDecoration;
import 'windows_ui_localization.dart';
import '../windows_local_firestore.dart';
import 'windows_payroll_recovery_pilot.dart';
import '../windows_sync_engine.dart' show WindowsSyncEngine;
import 'windows_sheet_recovery.dart' show sheetRecoveryCacheKey;
import '../sync/live_sync_protocol.dart' show isDriveRecoveryRevision;

/// Integer paise throughout calculations; rupee fields remain compatible with
/// the school-owned mobile backend's existing teacher_salary response.
class StaffPayroll {
  static Future<void> _tail = Future<void>.value();
  static String monthKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
  static int money(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return 0;
    if (!RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(text)) {
      throw const FormatException('Enter a positive amount with at most two decimal places.');
    }
    final parts = text.split('.');
    return int.parse(parts[0]) * 100 + (parts.length == 1 ? 0 : int.parse(parts[1].padRight(2, '0')));
  }
  static String format(int paise) => (paise / 100).toStringAsFixed(2);
  static int net({required int basic, int allowance = 0, int bonus = 0, int overtime = 0, int deduction = 0}) {
    if ([basic, allowance, bonus, overtime, deduction].any((v) => v < 0)) throw ArgumentError('Salary amounts cannot be negative.');
    final total = basic + allowance + bonus + overtime - deduction;
    if (total < 0) throw ArgumentError('Deductions cannot exceed earnings.');
    return total;
  }
  static String rowId(String staffId, String month) {
    if (staffId.trim().isEmpty || !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) throw ArgumentError('Staff and salary month are required.');
    return sha256.convert(utf8.encode(jsonEncode([staffId, month]))).toString();
  }
  static void _sameSchool(String profile) {
    if (FirebaseFirestore.instance.activeProfileId != profile) throw StateError('School changed. Reopen the salary page.');
  }
  static Future<void> _durable(String profile) async {
    _sameSchool(profile);
    await FirebaseFirestore.instance.ensureDurableSchoolRecords();
    _sameSchool(profile);
    if(!await FirebaseFirestore.instance.localPersistenceEnabled())throw StateError('Durable school storage is required before recording salary changes.');
    _sameSchool(profile);
  }
  static Future<void> requireAdmin(String profile, String? password) async {
    _sameSchool(profile);
    if (password == null || password.isEmpty) {
      throw StateError('Admin password verification required.');
    }
    if (await WindowsSectionLocks.configured('admin_section')) {
      if (!await WindowsSectionLocks.verify(sectionKey: 'admin_section', password: password)) {
        throw StateError('Admin Section password verification required. Configure it in Password Management.');
      }
    } else if (await WindowsAdminSecurity.configured()) {
      await WindowsAdminSecurity.unlock(password);
    } else {
      throw StateError('Configure the Admin Password in Password Management before changing financial records.');
    }
    _sameSchool(profile);
  }
  static Future<T> _serial<T>(Future<T> Function() operation) {
    final next = _tail.then((_) => operation());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }
  /// Display grouping only: retain the stored role and salary identifiers.
  static String displayCategory(Map<String, dynamic> person) =>
      person['role'] == 'Teacher'
          ? 'Teacher'
          : OtherStaffDirectory.categoryFor(person);

  static Future<List<Map<String, dynamic>>> staff(String profile) async {
    _sameSchool(profile);
    final teachers = await FirebaseFirestore.instance.collection('teachers_directory').get();
    final extra = await OtherStaffDirectory.load(profile);
    final mgmtDoc = await FirebaseFirestore.instance
        .collection('school_settings')
        .doc('management_access_directory')
        .get();
    final mgmtMembers = (mgmtDoc.data()?['members'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((m) =>
            m['deleted'] != true &&
            m['_syncDeleted'] != true &&
            m['active'] != false &&
            (m['id']?.toString().trim().isNotEmpty ?? false));
    _sameSchool(profile);
    return [
      for (final m in mgmtMembers)
        if ((m['role']?.toString().toLowerCase() == 'principal' ||
                m['designation']?.toString().trim().toLowerCase() == 'principal') ||
            (m['basicSalary']?.toString().trim().isNotEmpty ?? false))
          {
            'id': m['id'].toString(),
            'employeeId': m['employeeId'] ?? m['id'].toString(),
            'name': m['name'] ?? m['id'].toString(),
            'role': (m['role']?.toString().toLowerCase() == 'principal' ||
                    m['designation']?.toString().trim().toLowerCase() == 'principal')
                ? 'Teacher'
                : 'Other staff',
            'designation': m['designation'] ?? (m['role'] ?? 'Management'),
            'photoUrl': m['photoUrl'] ?? '',
            'joiningDate': m['joiningDate'] ?? '',
            'employmentType': m['employmentType'] ?? '',
            'basicSalary': m['basicSalary'] ?? '',
            'mobileStableId': m['mobileStableId'],
          },
      for (final d in teachers.docs.where((d) =>
          d.data()['deleted'] != true &&
          d.data()['_syncDeleted'] != true &&
          d.data()['active'] != false &&
          d.data()['inactive'] != true)) {
        'id': 'teacher:${d.id}',
        'teacherId': (d.data()['teacherId']?.toString().trim().isNotEmpty ?? false) ? d.data()['teacherId'] : d.id,
        'employeeId': d.data()['teacherId'] ?? d.id,
        'name': d.data()['name'] ?? d.data()['teacherName'] ?? d.id,
        'role': 'Teacher', 'designation': d.data()['designation'] ?? 'Teacher',
        'photoUrl': d.data()['photoUrl'] ?? '',
        'joiningDate':d.data()['joiningDate']??'', 'employmentType':d.data()['employmentType']??'',
        'mobileStableId': d.data()['mobileStableId'],
      },
      for (final d in extra.where((p) =>
          p['deleted'] != true &&
          p['_syncDeleted'] != true &&
          p['active'] != false)) d,
    ];
  }
  static Future<void> addStaff(String profile, String name, String role, String designation) => _serial(() async {
    _sameSchool(profile);
    if (name.trim().isEmpty || name.trim().length > 120 || designation.length > 120) throw ArgumentError('Enter a staff name (up to 120 characters).');
    if (!OtherStaffDirectory.roles.contains(role) &&
        !OtherStaffDirectory.legacyOtherRoles.contains(role)) {
      throw ArgumentError('Select a staff category. Add teachers in the Teachers section.');
    }
    if (OtherStaffDirectory.categoryFor({'role': role}) == 'Other staff' &&
        designation.trim().isEmpty) {
      throw ArgumentError('Enter a designation for Other Staff.');
    }
    final ref = FirebaseFirestore.instance.collection('school_settings').doc('staff_payroll_directory');
    final previous = await ref.get();
    _sameSchool(profile);
    final people = List<dynamic>.from(previous.data()?['staff'] as List? ?? []);
    final generation = SchoolPersonIdentity.newGeneration();
    people.add({
      'id': 'staff:$generation',
      'mobileStableId': generation,
      'name': name.trim(),
      'role': role,
      'designation': designation.trim(),
    });
    final batch = FirebaseFirestore.instance.batch();
    batch.requireUnchanged(ref, previous.data());
    batch.set(ref, {'staff': people}, SetOptions(merge: true));
    await batch.commit();
  });
  static int paid(Map<String, dynamic> row) => (row['paidPaise'] as num?)?.toInt() ??
      (row['status']?.toString().toLowerCase() == 'paid' ? total(row) : 0);
  static int total(Map<String, dynamic> row) => (row['netPaise'] as num?)?.toInt() ?? ((row['amount'] as num? ?? 0) * 100).round();
  static String attendanceRole(Map<String,dynamic> person) {
    final role=(person['role']??'').toString().toLowerCase().replaceAll('_',' ').trim();
    if(role=='teacher')return 'teacher';
    if(role=='office staff')return 'office_staff';
    return 'other_staff';
  }
  static Future<Set<String>> _verifiedAttendanceDates(
      String profile,Map<String,dynamic> person,String month,
      {required bool absent}) async {
    _sameSchool(profile);
    final stable=person['mobileStableId']?.toString()??'';
    if(stable.isEmpty)return {};
    final role=attendanceRole(person);
    final snapshot=await FirebaseFirestore.instance.collection('attendance_records')
        .where('personId',isEqualTo:stable).get();
    _sameSchool(profile);
    final today = DateTime.now().toIso8601String().substring(0, 10);
    return {
      for(final doc in snapshot.docs)
        if(doc.data()['_syncDeleted']!=true&&doc.data()['deleted']!=true&&
          doc.data()['role']==role&&doc.data()['personId']==stable&&
          (absent ? doc.data()['verifiedAbsent']==true :
            doc.data()['checkIn'] is num&&(doc.data()['checkIn'] as num).isFinite&&
            (doc.data()['checkIn'] as num)>0)&&
          _validAttendanceDate(doc.data()['date'],month)&&
          (!absent||doc.data()['date'].toString().compareTo(today)<0))
          doc.data()['date'].toString()
    };
  }
  static Future<Set<String>> verifiedAttendanceDays(String profile,Map<String,dynamic> person,String month) =>
      _verifiedAttendanceDates(profile,person,month,absent:false);
  static Future<Set<String>> verifiedAbsentDays(String profile,Map<String,dynamic> person,String month) =>
      _verifiedAttendanceDates(profile,person,month,absent:true);
  static bool _validAttendanceDate(dynamic value,String month) {
    if(value is! String||!value.startsWith('$month-')||!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value))return false;
    final date=DateTime.tryParse(value);
    return date!=null&&date.toIso8601String().substring(0,10)==value;
  }
  static Set<String> schoolWorkingDays(String month,Iterable<Map<String,dynamic>> calendar,List<dynamic> closedWeekdays){
    rowId('attendance-calendar',month);
    if(closedWeekdays.any((v)=>v is! int||v<0||v>6))throw StateError('School calendar settings require review.');
    final start=DateTime.parse('$month-01');
    final end=DateTime(start.year,start.month+1,1);
    final overrides=<String,bool>{};
    for(final r in calendar){
      final key=(r['date']??r['id'])?.toString()??'';
      if(!key.startsWith('$month-')||r['_syncDeleted']==true)continue;
      final day=DateTime.tryParse(key);
      if(day==null||!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(key)||day.toIso8601String().substring(0,10)!=key||r['isOpen'] is! bool)throw StateError('Invalid school calendar entry.');
      final open=r['isOpen'] as bool;
      if(overrides.containsKey(key)&&overrides[key]!=open)throw StateError('Conflicting school calendar entries.');
      overrides[key]=open;
    }
    final result=<String>{};
    for(var d=start;d.isBefore(end);d=DateTime(d.year,d.month,d.day+1)){
      final key=d.toIso8601String().substring(0,10);
      if(overrides[key]??!closedWeekdays.contains(d.weekday%7))result.add(key);
    }
    return result;
  }
  static Future<Set<String>> loadWorkingDays(String profile,String month)async{
    _sameSchool(profile);
    final db=FirebaseFirestore.instance;
    final config=(await db.collection('school_settings').doc('calendar').get()).data();
    final rows=await db.collection('school_calendar').get();
    _sameSchool(profile);
    final closed=config?['closedWeekdays']??[0];
    if(closed is! List)throw StateError('School calendar settings require review.');
    return schoolWorkingDays(month,[for(final r in rows.docs){...r.data(),'id':r.id}],closed);
  }
  static String leaveId(String staffId,String month)=>'payroll_leave_'+rowId(staffId,month);
  static Map<String,String> effectiveLeave(String month,Iterable<dynamic> events){
    final result=<String,String>{},ids=<String>{};
    for(final e in events){
      if(e is! Map||e['id'] is! String||(e['id'] as String).isEmpty||!ids.add(e['id'] as String)||
          e['date'] is! String||e['reason'] is! String||(e['reason'] as String).trim().isEmpty||
          !['paid','unpaid','cancelled'].contains(e['kind']))throw StateError('Leave history requires review.');
      final date=e['date'] as String,kind=e['kind'] as String,day=DateTime.tryParse(date);
      if(!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)||!date.startsWith('$month-')||
          day==null||day.toIso8601String().substring(0,10)!=date||
          result[date]==kind||kind=='cancelled'&&!result.containsKey(date))throw StateError('Invalid leave decision history.');
      result[date]=kind;
    }
    return result;
  }
  static Future<Map<String,String>> approvedLeave(String profile,String staffId,String month)async{
    _sameSchool(profile);
    final row=(await FirebaseFirestore.instance.collection('school_settings').doc(leaveId(staffId,month)).get()).data();
    _sameSchool(profile);
    if(row==null)return {};
    if(row['staffId']!=staffId||row['month']!=month||row['events'] is! List)throw StateError('Leave record identity mismatch.');
    return effectiveLeave(month,row['events'] as List);
  }
  static Future<void> recordLeave(String profile,Map<String,dynamic> person,String month,{required String date,required String kind,required String reason,required String eventId,required String adminPassword})=>_serial(()async{
    await requireAdmin(profile,adminPassword);
    await _durable(profile);
    await _requireMonthOpen(profile,month);
    final staffId=person['id']?.toString()??'';
    final active=(await staff(profile)).where((p)=>p['id']==staffId).toList();
    if(active.length!=1)throw StateError('Active staff record required.');
    if(reason.trim().isEmpty||reason.length>500||eventId.isEmpty)throw ArgumentError('Approved leave reason required.');
    final working=await loadWorkingDays(profile,month);
    if(kind!='cancelled'&&!working.contains(date))throw StateError('Choose a school working day.');
    final present=await verifiedAttendanceDays(profile,active.single,month);
    if(kind=='unpaid'&&present.contains(date))throw StateError('Recorded attendance conflicts with unpaid leave.');
    final db=FirebaseFirestore.instance,ref=db.collection('school_settings').doc(leaveId(staffId,month));
    final before=(await ref.get()).data();
    _sameSchool(profile);
    if(before!=null&&(before['staffId']!=staffId||before['month']!=month||before['events'] is! List))throw StateError('Leave identity mismatch.');
    final events=List<dynamic>.from(before?['events'] as List? ?? []);
    final prior=events.where((e)=>e is Map&&e['id']==eventId).toList();
    if(prior.isNotEmpty){
      if(prior.length!=1||prior.single['date']!=date||prior.single['kind']!=kind||prior.single['reason']!=reason.trim())throw StateError('Leave decision identity conflict.');
      return;
    }
    final effective=effectiveLeave(month,events);
    if(effective[date]==kind)return;
    await WindowsLocalSecurity.initialize();
    await requireAdmin(profile,adminPassword);
    events.add({'id':eventId,'date':date,'kind':kind,'reason':reason.trim(),'at':DateTime.now().millisecondsSinceEpoch,
      if(WindowsLocalSecurity.configured)'recordedBy':WindowsLocalSecurity.adminId});
    effectiveLeave(month,events);
    final batch=db.batch();
    batch.requireUnchanged(ref,before);
    batch.set(ref,{'staffId':staffId,'month':month,'events':events,'updatedAt':DateTime.now().millisecondsSinceEpoch});
    await batch.commit();
  });
  static Set<String> approvedUnpaidDays(Map<String,String> leave,Set<String> working,Set<String> present,DateTime now){
    final today=now.toIso8601String().substring(0,10);
    final dates=leave.entries.where((e)=>e.value=='unpaid'&&e.key.compareTo(today)<0).map((e)=>e.key).toSet();
    if(dates.any((d)=>!working.contains(d)||present.contains(d)))throw StateError('Approved unpaid leave conflicts with attendance or calendar. Review leave first.');
    return dates;
  }
  static int proratedDailyRate(int basicPaise,int workingDays){
    if(basicPaise<0||workingDays<=0)throw ArgumentError('A valid basic salary and school working days are required.');
    return (basicPaise+workingDays~/2)~/workingDays;
  }
  static Set<String> validatedUnpaidDays(String month,String raw,Set<String> present,DateTime now,{Set<String>? workingDays}){
    final dates=raw.split(',').map((v)=>v.trim()).where((v)=>v.isNotEmpty).toList();
    if(dates.toSet().length!=dates.length)throw FormatException('Duplicate unpaid dates.');
    final today=DateTime(now.year,now.month,now.day);
    for(final d in dates){
      final parsed=DateTime.tryParse(d);
      if(!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(d)||!d.startsWith('$month-')||parsed==null||
        parsed.toIso8601String().substring(0,10)!=d||!parsed.isBefore(today)||present.contains(d)||workingDays!=null&&!workingDays.contains(d)){
        throw FormatException('Invalid, closed, future/current or recorded-present unpaid date: $d');
      }
    }
    return dates.toSet();
  }
  /// Only normalize fields that are already provable from this row. Never
  /// manufacture a dated transaction or infer an ambiguous partial amount.
  static Map<String,dynamic>? legacyProposal(Map<String,dynamic> row){
    if(row['_syncDeleted']==true||row['month'] is! String||!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(row['month'] as String))return null;
    if(row['netPaise'] is int&&row['paidPaise'] is int&&row['balancePaise']==null){
      final net=row['netPaise'] as int,paid=row['paidPaise'] as int;
      if(net<0||paid<0||paid>net||row['status']!=(paid==net?'Paid':paid==0?'Pending':'Part paid'))return null;
      return {'balancePaise':net-paid};
    }
    if(row['netPaise']!=null||row['balancePaise']!=null||row['amount'] is! num||
      (row['payments'] as List? ?? []).isNotEmpty||(row['paymentCorrections'] as List? ?? []).isNotEmpty||
      ['basicPaise','allowancePaise','bonusPaise','overtimePaise','deductionPaise'].any(row.containsKey))return null;
    final amount=(row['amount'] as num).toDouble(),scaled=amount*100;
    if(!scaled.isFinite||scaled<0||scaled>99999999999||(scaled-scaled.round()).abs()>0.00001)return null;
    final net=scaled.round(),status=(row['status']?.toString()??'').toLowerCase();
    if(status!='paid'&&status!='pending')return null;
    final paid=status=='paid'?net:0;
    if(row['paidPaise']!=null&&row['paidPaise']!=paid)return null;
    return {'netPaise':net,'paidPaise':paid,'balancePaise':net-paid,'status':paid==net?'Paid':'Pending'};
  }
  static Future<List<Map<String,dynamic>>> legacyReview(String profile)async{
    _sameSchool(profile);
    final data=await FirebaseFirestore.instance.collection('teacher_salary').get();
    _sameSchool(profile);
    final rows=[for(final d in data.docs){...d.data(),'id':d.id}];
    String owner(Map<String,dynamic> r){
      final teacher=(r['teacherId']?.toString()??'').trim();
      return teacher.isNotEmpty?'teacher:$teacher':(r['staffId']?.toString()??'');
    }
    final counts=<String,int>{};
    for(final row in rows){
      if(owner(row).isEmpty||row['month']==null)continue;
      final key=jsonEncode([owner(row),row['month']]);counts[key]=(counts[key]??0)+1;
    }
    final review=<Map<String,dynamic>>[];
    for(final row in rows){
      final key=jsonEncode([owner(row),row['month']]);
      final duplicate=(counts[key]??0)>1;
      if(!duplicate&&row['netPaise']!=null&&row['balancePaise']!=null)continue;
      Map<String,dynamic>? proposal;
      try{if(!duplicate&&owner(row).isNotEmpty)proposal=legacyProposal(row);}catch(_){}
      review.add({...row,'reviewIssue':duplicate?'Duplicate owner/month; manual reconciliation required':proposal==null?'Ambiguous legacy record; original retained':'Derived fields available for reviewed normalization','canNormalize':proposal!=null});
    }
    return review;
  }
  static Future<void> normalizeLegacy(String profile,String id,{required String adminPassword})=>_serial(()async{
    await requireAdmin(profile,adminPassword);
    await _durable(profile);
    final review=await legacyReview(profile);
    if(!review.any((r)=>r['id']==id&&r['canNormalize']==true))throw StateError('Record is ambiguous or already normalized. Refresh review.');
    final db=FirebaseFirestore.instance,ref=db.collection('teacher_salary').doc(id);
    final row=(await ref.get()).data();
    _sameSchool(profile);
    if(row==null)throw StateError('Legacy record missing.');
    final proposal=legacyProposal(row);
    if(proposal==null)throw StateError('No safe normalization available.');
    await _requireMonthOpen(profile,row['month'] as String);
    if(row['salaryLocked']==true)throw StateError('Reopen the approved salary before normalizing.');
    await requireAdmin(profile,adminPassword);
    final batch=db.batch();
    batch.requireUnchanged(ref,row);
    batch.update(ref,{...proposal,'updatedAt':DateTime.now().millisecondsSinceEpoch});
    await batch.commit();
  });
  static String monthControlId(String month){
    rowId('month-control',month);
    return 'payroll_month_'+month;
  }
  static Future<bool> monthClosed(String profile,String month) async{
    _sameSchool(profile);
    final value=(await FirebaseFirestore.instance.collection('school_settings').doc(monthControlId(month)).get()).data();
    _sameSchool(profile);
    if(value!=null&&value['month']!=month)throw StateError('Payroll month control identity mismatch.');
    return value?['closed']==true;
  }
  static Future<void> _requireMonthOpen(String profile,String month) async{
    if(await monthClosed(profile,month))throw StateError('Payroll month is closed. Reopen with Admin Password before changing salary or correcting payment.');
  }
  static Future<void> setMonthClosed(String profile,String month,{required bool closed,required String adminPassword})=>_serial(()async{
    await requireAdmin(profile,adminPassword);
    await _durable(profile);
    final db=FirebaseFirestore.instance,ref=db.collection('school_settings').doc(monthControlId(month));
    final old=(await ref.get()).data();
    _sameSchool(profile);
    if(old!=null&&old['month']!=month)throw StateError('Payroll month control identity mismatch.');
    if((old?['closed']==true)==closed)return;
    await WindowsLocalSecurity.initialize();
    await requireAdmin(profile,adminPassword);
    final history=List<dynamic>.from(old?['history'] as List? ?? []);
    history.add({'id':SchoolPersonIdentity.newGeneration(),'closed':closed,'at':DateTime.now().millisecondsSinceEpoch,
      if(WindowsLocalSecurity.configured)'recordedBy':WindowsLocalSecurity.adminId});
    final batch=db.batch();
    batch.requireUnchanged(ref,old);
    batch.set(ref,{'month':month,'closed':closed,'history':history,'updatedAt':DateTime.now().millisecondsSinceEpoch});
    await batch.commit();
  });
  static String advanceId(String staffId) => 'payroll_advance_'+sha256.convert(utf8.encode(staffId)).toString();
  static int advanceBalance(Iterable<dynamic> events){
    var balance=0;
    final ids=<String>{};
    for(final event in events){
      if(event is! Map||event['id'] is! String||!ids.add(event['id'] as String)||event['amountPaise'] is! int||(event['amountPaise'] as int)<=0)throw StateError('Advance history requires review.');
      final amount=event['amountPaise'] as int;
      if(event['type']=='advance'||event['type']=='loan')balance+=amount;
      else if(event['type']=='repayment')balance-=amount;
      else throw StateError('Unknown advance event.');
      if(balance<0)throw StateError('Advance repayment exceeds the outstanding amount.');
    }
    return balance;
  }
  static Future<Map<String,dynamic>?> advanceLedger(String profile,String staffId) async{
    _sameSchool(profile);
    final row=(await FirebaseFirestore.instance.collection('school_settings').doc(advanceId(staffId)).get()).data();
    _sameSchool(profile);
    if(row!=null&&(row['staffId']!=staffId||row['balancePaise']!=advanceBalance(row['events'] as List? ?? [])))throw StateError('Advance ledger identity or balance requires review.');
    return row;
  }
  static Future<void> recordAdvance(String profile,String staffId,{required String type,required int amount,required String eventId,required String reference,required String adminPassword})=>_serial(()async{
    await requireAdmin(profile,adminPassword);
    await _durable(profile);
    if(amount<=0||eventId.isEmpty||reference.trim().isEmpty||reference.length>500||!['advance','loan','repayment'].contains(type))throw ArgumentError('Enter a valid amount, event and payment reference.');
    final db=FirebaseFirestore.instance,ref=db.collection('school_settings').doc(advanceId(staffId));
    await WindowsPayrollRecoveryPilot.guardStaff(staffId);
    final before=await advanceLedger(profile,staffId);
    final people=await staff(profile);
    if(!people.any((p)=>p['id']==staffId)&&(before==null||type!='repayment'))throw StateError('Active staff required for a new advance or loan.');
    final events=List<dynamic>.from(before?['events'] as List? ?? []);
    final prior=events.where((e)=>e is Map&&e['id']==eventId).toList();
    if(prior.isNotEmpty){
      if(prior.length!=1||prior.single['type']!=type||prior.single['amountPaise']!=amount||prior.single['reference']!=reference.trim())throw StateError('Advance event ID conflict.');
      return;
    }
    await WindowsLocalSecurity.initialize();
    await requireAdmin(profile,adminPassword);
    events.add({'id':eventId,'type':type,'amountPaise':amount,'reference':reference.trim(),'recordedAt':DateTime.now().millisecondsSinceEpoch,
      if(WindowsLocalSecurity.configured)'recordedBy':WindowsLocalSecurity.adminId});
    final balance=advanceBalance(events);
    final batch=db.batch();
    batch.requireUnchanged(ref,before);
    batch.set(ref,{'staffId':staffId,'events':events,'balancePaise':balance,'updatedAt':DateTime.now().millisecondsSinceEpoch});
    await batch.commit();
  });
  static String structureId(String staffId) => 'payroll_salary_structure_${sha256.convert(utf8.encode(staffId))}';
  static Future<Map<String,dynamic>?> structure(String profile,String staffId) async {
    _sameSchool(profile);
    final row=(await FirebaseFirestore.instance.collection('school_settings').doc(structureId(staffId)).get()).data();
    _sameSchool(profile);
    if(row!=null&&row['staffId']!=staffId)throw StateError('Salary structure identity mismatch.');
    return row;
  }
  static Future<void> saveStructure(String profile,String staffId,{required int basic,required int allowance,required int deduction,Map<String,dynamic>? employmentProfile,required String adminPassword})=>_serial(()async{
    await requireAdmin(profile,adminPassword);
    await _durable(profile);
    net(basic:basic,allowance:allowance,deduction:deduction);
    final people=await staff(profile);
    final matching=people.where((p)=>p['id']==staffId).toList();
    if(matching.length!=1)throw StateError('Active staff not found.');
    Map<String,dynamic>? validatedProfile;
    if(employmentProfile!=null){
      final type=employmentProfile['incrementType']?.toString()??'No Increment';
      final value=type=='Percentage'
          ?(((employmentProfile['incrementPercentBps'] as num?)?.toInt()??0)/100).toStringAsFixed(2)
          :type=='Fixed Amount'?WindowsEmploymentSalaryProfile.formatPaise((employmentProfile['incrementAmountPaise'] as num?)?.toInt()??0):'';
      validatedProfile=WindowsEmploymentSalaryProfile.build(
        staffId:staffId,employmentType:employmentProfile['employmentType']?.toString()??'',
        joiningDate:employmentProfile['joiningDate']?.toString()??'',
        contractEndDate:employmentProfile['contractEndDate']?.toString()??'',
        basicPaise:basic,allowancePaise:allowance,deductionPaise:deduction,
        incrementType:type,incrementValue:value,
        firstIncrementDate:employmentProfile['firstIncrementDate']?.toString()??'',
      );
    }
    final db=FirebaseFirestore.instance;
    final ref=db.collection('school_settings').doc(structureId(staffId));
    final old=(await ref.get()).data();
    if(old!=null&&old['staffId']!=staffId)throw StateError('Salary structure identity mismatch.');
    final batch=db.batch();
    batch.requireUnchanged(ref,old);
    batch.set(ref,{...?old,...?validatedProfile,'staffId':staffId,
      'basicPaise':basic,'allowancePaise':allowance,'deductionPaise':deduction,
      'updatedAt':DateTime.now().millisecondsSinceEpoch});
    if(validatedProfile!=null&&staffId.startsWith('teacher:')){
      final teacherRef=db.collection('teachers_directory').doc(staffId.substring('teacher:'.length));
      final teacher=(await teacherRef.get()).data();
      _sameSchool(profile);
      if(teacher==null)throw StateError('Teacher record is unavailable for employment update.');
      batch.requireUnchanged(teacherRef,teacher);
      batch.set(teacherRef,{
        'employmentType':validatedProfile['employmentType']=='Contractual'?'Contract':validatedProfile['employmentType'],
        'joiningDate':WindowsEmploymentSalaryProfile.formatDate(WindowsEmploymentSalaryProfile.parseDate(validatedProfile['joiningDate'])!),
        'updatedAt':FieldValue.serverTimestamp(),
      },const SetOptions(merge:true));
    }
    if(validatedProfile!=null&&staffId.startsWith('staff:')){
      final directoryRef=db.collection('school_settings').doc('staff_payroll_directory');
      final directory=(await directoryRef.get()).data();
      _sameSchool(profile);
      final staffRows=List<dynamic>.from(directory?['staff'] as List? ?? []);
      final index=staffRows.indexWhere((row)=>row is Map&&row['id']==staffId);
      if(index<0)throw StateError('Staff directory record is unavailable for employment update.');
      final updated=Map<String,dynamic>.from(staffRows[index] as Map)
        ..['joiningDate']=WindowsEmploymentSalaryProfile.formatDate(WindowsEmploymentSalaryProfile.parseDate(validatedProfile['joiningDate'])!)
        ..['employmentType']=validatedProfile['employmentType']
        ..['contractEndDate']=validatedProfile['contractEndDate']
        ..['updatedAt']=DateTime.now().millisecondsSinceEpoch;
      staffRows[index]=updated;
      batch.requireUnchanged(directoryRef,directory);
      batch.set(directoryRef,{'staff':staffRows},const SetOptions(merge:true));
    }
    await requireAdmin(profile,adminPassword);
    await batch.commit();
  });
  static bool _matchesEmployee(Map<String,dynamic> row,Map<String,dynamic> person) =>
      row['staffId']==person['id'] || ((row['staffId']?.toString()??'').isEmpty &&
      (person['teacherId']?.toString()??'').isNotEmpty && row['teacherId']==person['teacherId']);
  static Future<Map<String,int>> generateMonth(String profile,String month,{required String adminPassword})=>_serial(()async{
    await requireAdmin(profile,adminPassword);
    await _durable(profile);
    await _requireMonthOpen(profile,month);
    final people=await staff(profile);
    final db=FirebaseFirestore.instance;
    final existing=(await db.collection('teacher_salary').where('month',isEqualTo:month).get()).docs.map((d)=>d.data()).toList();
    final batch=db.batch();
    int created=0,skipped=0,missing=0;
    final now=DateTime.now();
    final today=now.toIso8601String().substring(0,10);
    for(final p in people){
      _sameSchool(profile);
      final staffId=p['id'].toString();
      if(existing.any((r)=>_matchesEmployee(r,p))){skipped++;continue;}
      final template=await structure(profile,staffId);
      if(template==null){missing++;continue;}
      final fullWorking=await loadWorkingDays(profile,month);
      final working=WindowsEmploymentSalaryProfile.eligibleWorkingDays(template,fullWorking);
      if(working.isEmpty){skipped++;continue;}
      final effectiveBasic=WindowsEmploymentSalaryProfile.effectiveBasicPaise(template,month);
      final basic=(effectiveBasic*working.length/fullWorking.length).round();
      final allowance=template['allowancePaise'],deduction=template['deductionPaise'];
      if(allowance is! int||deduction is! int)throw StateError('Invalid saved salary structure for ${p['name']}.');
      final leave=await approvedLeave(profile,staffId,month);
      final present=await verifiedAttendanceDays(profile,p,month);
      final verifiedAbsent=await verifiedAbsentDays(profile,p,month);
      final unpaidLeave=approvedUnpaidDays(leave,working,present,now);
      final paidLeave={for(final e in leave.entries)if(e.value=='paid'&&working.contains(e.key)&&e.key.compareTo(today)<0)e.key};
      final absent={
        for(final day in verifiedAbsent)
          if(working.contains(day)&&!present.contains(day)&&!paidLeave.contains(day)&&!unpaidLeave.contains(day))day,
      };
      final deductionDays={...unpaidLeave,...absent}..removeAll(present);
      final rate=deductionDays.isEmpty?0:proratedDailyRate(basic,working.length);
      final attendance=deductionDays.length*rate;
      if(deductionDays.isNotEmpty&&rate<=0)throw StateError('Verified attendance deduction requires review for '+p['name'].toString());
      final amount=net(basic:basic,allowance:allowance,deduction:deduction+attendance);
      final elapsed=working.where((day)=>day.compareTo(today)<=0).toSet();
      final presentDays=present.intersection(working);
      final unmarked=elapsed.difference(presentDays).difference(paidLeave).difference(unpaidLeave).difference(absent);
      final incrementCount=WindowsEmploymentSalaryProfile.incrementCount(template,month);
      final snapshot={
        'workingDays':working.length,'elapsedWorkingDays':elapsed.length,
        'presentDays':presentDays.length,'verifiedAbsentDays':absent.length,
        'approvedPaidLeaveDays':paidLeave.length,'approvedUnpaidLeaveDays':unpaidLeave.length,
        'notMarkedDays':unmarked.length,
      };
      final id=rowId(staffId,month);
      final ref=db.collection('teacher_salary').doc(id);
      if((await ref.get()).data()!=null){skipped++;continue;}
      _sameSchool(profile);
      batch.requireUnchanged(ref,null);
      batch.set(ref,{'id':id,'staffId':staffId,'teacherId':p['teacherId']??'','employeeId':p['employeeId']??p['teacherId']??'',
       'name':p['name'],'role':p['role'],'designation':p['designation'],'month':month,'basicPaise':basic,
       'allowancePaise':allowance,'bonusPaise':0,'bonusItems':[],'overtimePaise':0,
       'deductionPaise':deduction+attendance,'netPaise':amount,
       'salaryProfileSnapshot':{
         'employmentType':template['employmentType']??'Permanent',
         'joiningDate':template['joiningDate']??'',
         'contractStartDate':template['contractStartDate']??'',
         'contractEndDate':template['contractEndDate']??'',
         'baseBasicPaise':template['basicPaise'],
         'effectiveBasicPaise':effectiveBasic,
         'incrementType':template['incrementType']??'No Increment',
         'incrementCount':incrementCount,
       },
       'attendanceSnapshot':snapshot,
       if(deductionDays.isNotEmpty)'attendanceAdjustment':{
         'unpaidDates':unpaidLeave.toList()..sort(),
         'verifiedAbsentDates':absent.toList()..sort(),
         'ratePaise':rate,'amountPaise':attendance,
         'reason':'Verified absent attendance and approved unpaid leave; school working days',
       },
       'attendanceSummary':'${presentDays.length}/${working.length} present • ${absent.length+unpaidLeave.length} verified unpaid • ${unmarked.length} not marked',
       'amount':amount/100,'paidPaise':0,'balancePaise':amount,
       'status':amount==0?'Paid':'Pending','updatedAt':now.millisecondsSinceEpoch});
      created++;
    }
    await requireAdmin(profile,adminPassword);
    if(created>0)await batch.commit();
    return {'created':created,'existing':skipped,'missing':missing};
  });
  static Future<Map<String, dynamic>> save(String profile, Map<String, dynamic> person, String month,
      {required int basic, int allowance = 0, int bonus = 0, int overtime = 0, int deduction = 0, String? adminPassword, Map<String,dynamic>? attendanceAdjustment}) => _serial(() async {
    await _durable(profile);
    await _requireMonthOpen(profile,month);
    final people = await staff(profile);
    final current = people.where((s) => s['id'] == person['id']);
    if (current.length != 1) throw StateError('Staff record is no longer available. Reload the page.');
    final employee = current.single;
    await WindowsPayrollRecoveryPilot.guardStaff(employee['id'].toString());
    if(attendanceAdjustment!=null){
      final unpaidDates=attendanceAdjustment['unpaidDates'] as List? ?? const [];
      final absentDates=attendanceAdjustment['verifiedAbsentDates'] as List? ?? const [];
      final dates=[...unpaidDates,...absentDates],rate=attendanceAdjustment['ratePaise'],reason=attendanceAdjustment['reason'];
      if(rate is! int||rate<0||reason is! String||reason.trim().isEmpty)throw StateError('Attendance adjustment requires verified dates, rate and reason.');
      final present=await verifiedAttendanceDays(profile,employee,month);
      final verifiedAbsent=await verifiedAbsentDays(profile,employee,month);
      final workingDays=await loadWorkingDays(profile,month);
      final checked=validatedUnpaidDays(month,dates.join(','),present,DateTime.now(),workingDays:workingDays);
      final leave=await approvedLeave(profile,employee['id'].toString(),month);
      final required=approvedUnpaidDays(leave,workingDays,present,DateTime.now());
      final paidLeave=leave.entries.where((e)=>e.value=='paid').map((e)=>e.key).toSet();
      final requiredAbsent=verifiedAbsent.intersection(workingDays).difference(present).difference(paidLeave);
      if(!checked.containsAll(required)||!checked.containsAll(requiredAbsent)||checked.any((d)=>leave[d]=='paid'))throw StateError('Attendance deduction must include verified unpaid leave and verified absence, and exclude paid leave.');
      if(checked.length*rate>deduction||attendanceAdjustment['amountPaise']!=checked.length*rate)throw StateError('Invalid attendance deduction.');
      await requireAdmin(profile,adminPassword);
    }
    if(attendanceAdjustment==null){
      final leave=await approvedLeave(profile,employee['id'].toString(),month);
      if(leave.entries.any((e)=>e.value=='unpaid'&&e.key.compareTo(DateTime.now().toIso8601String().substring(0,10))<0))throw StateError('Review approved unpaid leave before saving salary.');
    }
    final id = rowId(employee['id'].toString(), month);
    final ref = FirebaseFirestore.instance.collection('teacher_salary').doc(id);
    final before = (await ref.get()).data();
    final old = before ?? <String, dynamic>{};
    final extraAllowance=(old['additionalAllowancePaise'] as num?)?.toInt()??0;
    final amount = net(basic:basic,allowance:allowance+extraAllowance,bonus:bonus,overtime:overtime,deduction:deduction);
    _sameSchool(profile);
    if(before==null){
      final sameMonth=await FirebaseFirestore.instance.collection('teacher_salary').where('month',isEqualTo:month).get();
      _sameSchool(profile);
      if(sameMonth.docs.any((d)=>d.id!=id&&_matchesEmployee(d.data(),employee)))throw StateError('A historical salary row already exists for this staff and month. Review it before creating another.');
    }
    if (before != null) {
      if(old['salaryLocked']==true)throw StateError('Salary is approved and locked. Reopen it with the Admin Password before editing.');
      final same = old['basicPaise']==basic && old['allowancePaise']==allowance && old['bonusPaise']==bonus && old['overtimePaise']==overtime && old['deductionPaise']==deduction;
      if (same && attendanceAdjustment==null) return old;
      await requireAdmin(profile, adminPassword);
    }
    final alreadyPaid = paid(old);
    if (amount < alreadyPaid) throw StateError('Net salary cannot be lower than the payments already recorded.');
    final row = <String, dynamic>{...old, 'id': id, 'staffId': employee['id'],
      'teacherId': employee['teacherId'] ?? '', 'employeeId':employee['employeeId']??employee['teacherId']??'', 'name': employee['name'], 'role': employee['role'],
      'designation': employee['designation'], 'month': month, 'basicPaise': basic,
      'allowancePaise': allowance, 'bonusPaise': bonus,
      if(bonus==0)'bonusItems':<Map<String,dynamic>>[]
      else if(bonus!=((old['bonusPaise'] as num?)?.toInt()??0))'bonusItems':[{'name':'Bonus (salary editor)','amountPaise':bonus}],
      'overtimePaise': overtime,
      'deductionPaise': deduction, 'schoolAdjustmentPaise':0,
      'netPaise': amount, 'amount': amount / 100,
      if(attendanceAdjustment!=null)'attendanceAdjustment':attendanceAdjustment,
      if(attendanceAdjustment!=null)'attendanceSummary':'${((attendanceAdjustment['unpaidDates'] as List? ?? const []).length+(attendanceAdjustment['verifiedAbsentDates'] as List? ?? const []).length)} verified unpaid / absent days',
      'paidPaise': alreadyPaid, 'balancePaise': amount - alreadyPaid,
      'status': alreadyPaid == amount ? 'Paid' : alreadyPaid == 0 ? 'Pending' : 'Part paid',
      'updatedAt': DateTime.now().millisecondsSinceEpoch};
    if(before!=null&&old['schoolAdjustmentPaise']!=null){
      row.remove('approvedBasePaise');
      row.remove('salaryApproval');
    }
    final batch = FirebaseFirestore.instance.batch();
    batch.requireUnchanged(ref, before);
    batch.set(ref, row);
    await batch.commit();
    return row;
  });
  static Future<void> approveSalary(String profile,String id,{
      required int approvedBasePaise,
      required List<Map<String,dynamic>> bonusItems,
      required List<Map<String,dynamic>> allowanceItems,
      required String reason,
      required String adminPassword,
  })=>_serial(()async{
    await requireAdmin(profile,adminPassword);
    await _durable(profile);
    final ref=FirebaseFirestore.instance.collection('teacher_salary').doc(id);
    final row=(await ref.get()).data();
    _sameSchool(profile);
    if(row==null||row['netPaise'] is! num||row['month'] is! String)throw StateError('Monthly salary record is missing.');
    await _requireMonthOpen(profile,row['month'] as String);
    await WindowsPayrollRecoveryPilot.guardStaff(row['staffId']?.toString()??'');
    if(row['salaryLocked']==true)throw StateError('Salary is approved and locked. Reopen it with Admin Password before changing.');
    if(approvedBasePaise<0||reason.trim().isEmpty||reason.trim().length>500)throw ArgumentError('Enter an approved salary and a reason for the adjustment.');
    List<Map<String,dynamic>> normalizeItems(List<Map<String,dynamic>> values,String label){
      if(values.length>20)throw ArgumentError('A maximum of 20 $label entries is allowed.');
      final result=<Map<String,dynamic>>[];
      for(final item in values){
        final name=item['name']?.toString().trim()??'',amount=item['amountPaise'];
        if(name.isEmpty||name.length>100||amount is! int||amount<0||amount>99999999999)throw ArgumentError('Check every $label name and amount.');
        if(amount>0)result.add({'name':name,'amountPaise':amount});
      }
      return result;
    }
    final bonuses=normalizeItems(bonusItems,'bonus');
    final allowances=normalizeItems(allowanceItems,'allowance');
    final bonusTotal=bonuses.fold<int>(0,(sum,item)=>sum+(item['amountPaise'] as int));
    final additionalAllowance=allowances.fold<int>(0,(sum,item)=>sum+(item['amountPaise'] as int));
    final basic=(row['basicPaise'] as num?)?.toInt()??0;
    final allowance=(row['allowancePaise'] as num?)?.toInt()??0;
    final overtime=(row['overtimePaise'] as num?)?.toInt()??0;
    final deduction=(row['deductionPaise'] as num?)?.toInt()??0;
    final attendance=row['attendanceAdjustment'] is Map
        ?(row['attendanceAdjustment']['amountPaise'] as num?)?.toInt()??0:0;
    if(basic<0||allowance<0||overtime<0||deduction<0||attendance<0||attendance>deduction)
      throw StateError('Stored salary components require review.');
    final calculatedBase=basic-attendance;
    final otherDeduction=deduction-attendance;
    final schoolAdjustment=approvedBasePaise-calculatedBase;
    final netAmount=approvedBasePaise+allowance+additionalAllowance+bonusTotal+overtime-otherDeduction;
    if(netAmount<0)throw ArgumentError('Deductions cannot exceed the approved salary.');
    final alreadyPaid=paid(row);
    if(netAmount<alreadyPaid)throw StateError('Approved salary cannot be lower than payments already recorded.');
    final timestamp=DateTime.now().millisecondsSinceEpoch;
    await WindowsLocalSecurity.initialize();
    await requireAdmin(profile,adminPassword);
    final event={
      'id':'salary-approval:${SchoolPersonIdentity.newGeneration()}',
      'calculatedBasePaise':calculatedBase,
      'approvedBasePaise':approvedBasePaise,
      'schoolAdjustmentPaise':schoolAdjustment,
      'bonusPaise':bonusTotal,
      'additionalAllowancePaise':additionalAllowance,
      'reason':reason.trim(),
      'approvedAt':timestamp,
      if(WindowsLocalSecurity.configured)'approvedBy':WindowsLocalSecurity.adminId,
    };
    final history=List<dynamic>.from(row['salaryApprovalHistory'] as List? ?? []);
    history.add(event);
    final batch=FirebaseFirestore.instance.batch();
    batch.requireUnchanged(ref,row);
    batch.set(ref,{
      'schoolAdjustmentPaise':schoolAdjustment,
      'approvedBasePaise':approvedBasePaise,
      'bonusPaise':bonusTotal,'bonusItems':bonuses,
      'additionalAllowancePaise':additionalAllowance,
      'additionalAllowanceItems':allowances,
      'netPaise':netAmount,'amount':netAmount/100,
      'paidPaise':alreadyPaid,'balancePaise':netAmount-alreadyPaid,
      'status':alreadyPaid==netAmount?'Paid':alreadyPaid==0?'Pending':'Part paid',
      'salaryApproval':event,'salaryApprovalHistory':history,
      'updatedAt':timestamp,
    },const SetOptions(merge:true));
    await batch.commit();
  });

  static Future<void> recordPayment(String profile, String id, int amount, {required String paymentId,
      required DateTime date, required String mode, String reference = ''}) => _serial(() async {
    await _durable(profile);
    if (amount <= 0 || paymentId.isEmpty || !['Cash', 'Bank transfer', 'UPI', 'Cheque'].contains(mode)) throw ArgumentError('Enter a valid payment amount and method.');
    final ref = FirebaseFirestore.instance.collection('teacher_salary').doc(id);
    final row = (await ref.get()).data();
    _sameSchool(profile);
    if (row == null || row['netPaise'] is! num) throw StateError('Create a monthly salary record first.');
    await WindowsPayrollRecoveryPilot.guardStaff(row['staffId']?.toString()??'');
    final payments = List<dynamic>.from(row['payments'] as List? ?? []);
    if (payments.any((p) => p is! Map)) throw StateError('Stored payment history requires review. Original payments retained.');
    final prior = payments.where((p) => p is Map && p['id'] == paymentId).toList();
    if (prior.isNotEmpty) {
      // A repeated submit is idempotent only for this exact financial intent.
      // Reusing an ID for a correction must not falsely report a saved change.
      final same = prior.length == 1 && prior.single['amountPaise'] == amount &&
          prior.single['date'] == date.toIso8601String() &&
          prior.single['mode'] == mode && prior.single['reference'] == reference.trim();
      if (!same) throw StateError('Payment identity already belongs to different details. Original payment retained; review the correction.');
      return;
    }
    final next = paid(row) + amount;
    if (next > total(row)) throw StateError('Payment exceeds the remaining salary balance.');
    await WindowsLocalSecurity.initialize();
    _sameSchool(profile);
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    payments.add({'id': paymentId, 'amountPaise': amount, 'date': date.toIso8601String(), 'mode': mode, 'reference': reference.trim(), 'timeRecorded': true, 'recordedAt': timestamp,
      if (WindowsLocalSecurity.configured) 'recordedBy': WindowsLocalSecurity.adminId});
    final batch = FirebaseFirestore.instance.batch();
    batch.requireUnchanged(ref, row);
    batch.set(ref, {'payments': payments, 'paidPaise': next, 'balancePaise': total(row) - next,
      'status': next == total(row) ? 'Paid' : 'Part paid', 'updatedAt': timestamp}, const SetOptions(merge: true));
    await batch.commit();
  });

  /// One guarded local transaction: all reviewed entries are saved together,
  /// or none are. Cloud delivery remains independently acknowledged per row.
  static Future<void> recordBulkPayments(String profile,List<Map<String,dynamic>> intents,
      {required DateTime date,required String mode,String reference=''})=>_serial(()async{
    await _durable(profile);
    if(intents.isEmpty||intents.length>200||!['Cash','Bank transfer','UPI','Cheque'].contains(mode))throw ArgumentError('Select 1–200 staff and a payment method.');
    await WindowsLocalSecurity.initialize();
    _sameSchool(profile);
    final db=FirebaseFirestore.instance,batch=db.batch();
    final rowIds=<String>{},paymentIds=<String>{};
    final timestamp=DateTime.now().millisecondsSinceEpoch;
    final journalEntries=<Map<String,dynamic>>[];
    int changed=0;
    for(final intent in intents){
      final id=intent['id'],paymentId=intent['paymentId'],amount=intent['amountPaise'];
      if(id is! String||id.isEmpty||!rowIds.add(id)||paymentId is! String||paymentId.isEmpty||!paymentIds.add(paymentId)||amount is! int||amount<=0)throw ArgumentError('Invalid or repeated bulk payment entry.');
      journalEntries.add({'id':id,'paymentId':paymentId,'amountPaise':amount});
      final ref=db.collection('teacher_salary').doc(id);
      final row=(await ref.get()).data();
      _sameSchool(profile);
      if(row==null||row['netPaise'] is! num)throw StateError('A selected salary record is missing. No bulk payments saved.');
      await WindowsPayrollRecoveryPilot.guardStaff(row['staffId']?.toString()??'');
      final payments=List<dynamic>.from(row['payments'] as List? ?? []);
      if(payments.any((p)=>p is! Map))throw StateError('Payment history requires review.');
      final prior=payments.where((p)=>p is Map&&p['id']==paymentId).toList();
      if(prior.isNotEmpty){
        if(prior.length!=1||prior.single['amountPaise']!=amount||prior.single['date']!=date.toIso8601String()||prior.single['mode']!=mode||prior.single['reference']!=reference.trim())throw StateError('Bulk payment identity conflict.');
        continue;
      }
      final remaining=total(row)-paid(row);
      if(remaining!=amount)throw StateError('A selected salary balance changed. Refresh and review all amounts. No bulk payments saved.');
      final next=paid(row)+amount;
      payments.add({'id':paymentId,'amountPaise':amount,'date':date.toIso8601String(),'mode':mode,'reference':reference.trim(),'timeRecorded':true,'recordedAt':timestamp,
        if(WindowsLocalSecurity.configured)'recordedBy':WindowsLocalSecurity.adminId});
      batch.requireUnchanged(ref,row);
      batch.update(ref,{'payments':payments,'paidPaise':next,'balancePaise':total(row)-next,'status':'Paid','updatedAt':timestamp});
      changed++;
    }
    _sameSchool(profile);
    final batchId='salary-bulk-'+sha256.convert(utf8.encode(jsonEncode(journalEntries.map((e)=>e['paymentId']).toList()..sort((a,b)=>a.toString().compareTo(b.toString()))))).toString();
    final journalRef=db.collection('_local_salary_bulk_journal').doc(batchId);
    final old=(await journalRef.get()).data();
    _sameSchool(profile);
    final identity={'entries':journalEntries,'date':date.toIso8601String(),'mode':mode,'reference':reference.trim(),
      'schoolId':db.activeProfileIdentity['schoolSyncId']??''};
    if(old!=null){
      if(jsonEncode(old['identity'])!=jsonEncode(identity))throw StateError('Bulk payment journal identity conflict.');
    }else{
      batch.requireUnchanged(journalRef,null);
      batch.set(journalRef,{'id':batchId,'identity':identity,'recordedAt':timestamp});
    }
    if(changed>0||old==null)await batch.commit();
  });
  static bool containsBulkPayment(Map? row,Map entry,Map identity,String school){
    if(row==null||school.isEmpty||row['schoolId']!=school||row['_syncDeleted']==true||
        row['id']!=null&&row['id']!=entry['id']||row['payments'] is! List)return false;
    final found=(row['payments'] as List).where((p)=>p is Map&&p['id']==entry['paymentId']).toList();
    return found.length==1&&found.single['amountPaise']==entry['amountPaise']&&
      found.single['date']==identity['date']&&found.single['mode']==identity['mode']&&found.single['reference']==identity['reference'];
  }
  static Future<List<Map<String,dynamic>>> bulkVerification(String profile)async{
    _sameSchool(profile);
    final db=FirebaseFirestore.instance,school=db.activeProfileIdentity['schoolSyncId']?.toString()??'';
    final journals=(await db.collection('_local_salary_bulk_journal').get()).docs;
    final result=<Map<String,dynamic>>[];
    for(final journal in journals){
      final data=journal.data(),identity=data['identity'];
      if(identity is! Map||identity['schoolId']!=school||identity['entries'] is! List)continue;
      final entries=<Map<String,dynamic>>[];
      for(final raw in identity['entries'] as List){
        if(raw is! Map||raw['id'] is! String||raw['paymentId'] is! String)continue;
        _sameSchool(profile);
        final id=raw['id'] as String;
        final baselineKey=base64Url.encode(utf8.encode('teacher_salary\\n$id')).replaceAll('=', '');
        final baseline=(await db.collection('_windows_sync_baselines').doc(baselineKey).get()).data();
        final drive=(await db.collection('_windows_verified_cloud_records').doc(sheetRecoveryCacheKey('teacher_salary',id)).get()).data();
        _sameSchool(profile);
        final canonical=baseline?['record'],driveRecord=drive?['record'];
        final rev=canonical is Map?canonical['_syncRevision']:null;
        final edge=rev is String&&rev.startsWith('live-')&&baseline?['revision']==rev&&containsBulkPayment(canonical as Map,raw,identity,school);
        final driveFromBaseline=canonical is Map&&isDriveRecoveryRevision(rev)&&baseline?['revision']==rev&&containsBulkPayment(canonical,raw,identity,school);
        final driveVerified=driveFromBaseline||drive?['schoolId']==school&&drive?['collection']=='teacher_salary'&&drive?['documentId']==id&&
          driveRecord is Map&&isDriveRecoveryRevision(driveRecord['_syncRevision'])&&containsBulkPayment(driveRecord,raw,identity,school);
        entries.add({...Map<String,dynamic>.from(raw),'cloudflareRecordVerified':edge,'driveRecordVerified':driveVerified});
      }
      result.add({'id':journal.id,'recordedAt':data['recordedAt'],'entries':entries});
    }
    result.sort((a,b)=>((b['recordedAt'] as num?)??0).compareTo((a['recordedAt'] as num?)??0));
    return result;
  }
  /// Approval is attached to each salary row, not a separate unsynchronised UI flag.
  static Future<void> setSalaryLocked(String profile,String id,{required bool locked,required String adminPassword})=>_serial(()async{
    await requireAdmin(profile,adminPassword);
    await _durable(profile);
    final db=FirebaseFirestore.instance,ref=db.collection('teacher_salary').doc(id);
    final old=(await ref.get()).data();
    _sameSchool(profile);
    if(old==null||old['netPaise'] is! num)throw StateError('Modern salary record required.');
    await WindowsPayrollRecoveryPilot.guardStaff(old['staffId']?.toString()??'');
    if((old['salaryLocked']==true)==locked)return;
    await WindowsLocalSecurity.initialize();
    await requireAdmin(profile,adminPassword);
    final history=List<dynamic>.from(old['salaryLockHistory'] as List? ?? []);
    history.add({'id':SchoolPersonIdentity.newGeneration(),'locked':locked,'at':DateTime.now().millisecondsSinceEpoch,
      if(WindowsLocalSecurity.configured)'recordedBy':WindowsLocalSecurity.adminId});
    final batch=db.batch();
    batch.requireUnchanged(ref,old);
    batch.update(ref,{'salaryLocked':locked,'salaryLockHistory':history,'updatedAt':DateTime.now().millisecondsSinceEpoch});
    await batch.commit();
  });
  /// A payment correction is a new immutable event, not a rewrite of the
  /// original record. Every write re-reads the current row under the existing
  /// serialized school-local queue before checking its expected amount.
  static Future<void> correctPayment(
    String profile,
    String salaryRowId,
    String paymentId, {
    required int expectedPaise,
    required int correctedPaise,
    required String reason,
    required String correctionId,
    required String adminPassword,
    bool reverse = false,
  }) => _serial(() async {
    await requireAdmin(profile, adminPassword);
    await _durable(profile);
    final explanation = SalaryPaymentCorrectionPolicy.validateNote(reason);
    if (correctedPaise < 0 || (reverse ? correctedPaise != 0 : correctedPaise == 0) || correctedPaise == expectedPaise ||
        expectedPaise <= 0 || correctionId.trim().isEmpty) {
      throw StateError('Enter a different positive amount, or use the explicit reversal action.');
    }
    final doc = FirebaseFirestore.instance.collection('teacher_salary').doc(salaryRowId);
    final row = (await doc.get()).data();
    _sameSchool(profile);
    if (row == null || (row['id'] != salaryRowId && row['id'] != null) ||
        (row['schoolId'] != null &&
            row['schoolId'] != FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'])) {
      throw StateError('Salary record or school changed. Reopen Staff Salary.');
    }
    await WindowsPayrollRecoveryPilot.guardStaff(row['staffId']?.toString()??'');
    if(row['month'] is String)await _requireMonthOpen(profile,row['month'] as String);
    if(row['salaryLocked']==true)throw StateError('Salary is approved and locked. Reopen it before correcting a payment.');
    final payments = List<dynamic>.from(row['payments'] as List? ?? []);
    final matched = payments.where((v) => v is Map && v['id'] == paymentId).toList();
    if (matched.length != 1) throw StateError(
      'Original itemized payment not found. Legacy summaries cannot be silently modified.');
    final corrections = List<dynamic>.from(row['paymentCorrections'] as List? ?? []);
    final previous = corrections.where((v) => v is Map && v['id'] == correctionId).toList();
    if (previous.isNotEmpty) {
      if (previous.length != 1 || previous.single['paymentId'] != paymentId ||
          previous.single['previousPaise'] != expectedPaise ||
          previous.single['correctedPaise'] != correctedPaise ||
          previous.single['reason'] != explanation) {
        throw StateError('Correction ID conflicts with another operation.');
      }
      return; // A confirmed retry never creates a duplicate correction.
    }
    final effective = SalaryPaymentCorrectionPolicy.effectiveAmount(
        Map<String,dynamic>.from(matched.single as Map), corrections);
    if (effective != expectedPaise) throw StateError(
        'Someone modified this payment. Refresh and review before saving again.');
    final next = paid(row) + correctedPaise - effective;
    if (next < 0 || next > total(row)) throw StateError(
      'Correction exceeds the saved net salary. Review Edit salary first; original payment retained.');
    await WindowsLocalSecurity.initialize();
    _sameSchool(profile);
    final timestamp = DateTime.now().toUtc().millisecondsSinceEpoch;
    corrections.add({
      'id': correctionId,
      'paymentId': paymentId,
      'originalPaise': (matched.single as Map)['amountPaise'],
      'previousPaise': effective,
      'correctedPaise': correctedPaise,
      'differencePaise': correctedPaise - effective,
      'reason': explanation,
      'eventType': reverse ? 'reversal' : 'correction',
      'authorizedBy': WindowsLocalSecurity.adminId,
      'correctedAt': timestamp,
    });
    _sameSchool(profile);
    await requireAdmin(profile, adminPassword);
    final batch = FirebaseFirestore.instance.batch();
    batch.requireUnchanged(doc, row);
    batch.set(doc, {
      'paymentCorrections': corrections,
      'paidPaise': next, 'balancePaise': total(row) - next,
      'status': next == total(row) ? 'Paid' : next == 0 ? 'Pending' : 'Part paid',
      'updatedAt': timestamp,
    }, const SetOptions(merge: true));
    await batch.commit();
  });
}

class StaffSalaryScreen extends StatefulWidget {
  const StaffSalaryScreen({super.key});
  @override
  State<StaffSalaryScreen> createState() => _StaffSalaryScreenState();
}
class _StaffSalaryScreenState extends State<StaffSalaryScreen> {
  late final String _profile;
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  List<Map<String, dynamic>> _staff = [], _rows = [], _contractAlerts = [];
  Map<String, Map<String, dynamic>> _structures = {};
  Map<String, String> _attendanceSummaryByStaff = {};
  bool _loading = true, _local = true, _monthClosed=false;
  String _search = '', _role = 'Teacher', _paymentFilter = 'Available';
  String? _error;
  String _schoolName='';
  final Set<String> _selected = {};
  final SearchDebouncer _searchDebouncer = SearchDebouncer();
  bool _working = false;
  int _loadGeneration = 0;
  StreamSubscription<QuerySnapshot<Map<String,dynamic>>>? _salarySubscription;
  StreamSubscription<DocumentSnapshot<Map<String,dynamic>>>? _monthSubscription;
  @override
  void initState() { super.initState(); _profile = FirebaseFirestore.instance.activeProfileId; _load(); }
  @override
  void dispose() { _loadGeneration++; _searchDebouncer.dispose(); _salarySubscription?.cancel(); _monthSubscription?.cancel(); super.dispose(); }
  void _changeMonth(DateTime month) {
    setState(() { _month = DateTime(month.year,month.month); _selected.clear(); _rows=[]; });
    _load();
  }
  Future<void> _load({bool silent = false}) async {
    if(!mounted)return;
    final generation = ++_loadGeneration;
    final month = StaffPayroll.monthKey(_month);
    final previous = _salarySubscription;
    final previousMonth = _monthSubscription;
    _salarySubscription = null;
    _monthSubscription=null;
    if (!silent) {
      setState(() { _loading = true; _error = null; });
    } else {
      setState(() { _error = null; });
    }
    try {
      await previous?.cancel();
      await previousMonth?.cancel();
      if(!mounted||generation!=_loadGeneration)return;
      StaffPayroll._sameSchool(_profile);
      final people = await StaffPayroll.staff(_profile);
      final structures=await Future.wait(people.map((person)=>StaffPayroll.structure(_profile,person['id'].toString())));
      final today=DateTime.now();
      final todayDate=DateTime(today.year,today.month,today.day);
      final structureMap = <String, Map<String, dynamic>>{};
      final alerts=<Map<String,dynamic>>[];
      for(var i=0;i<people.length;i++){
        final id = people[i]['id']?.toString() ?? '';
        final profile=structures[i];
        if (profile != null && ((profile['basicPaise'] as num?)?.toInt() ?? 0) > 0) {
          if (id.isNotEmpty) structureMap[id] = profile;
        } else {
          final rawBasic = (people[i]['basicSalary'] ?? people[i]['salary'])?.toString().trim() ?? '';
          if (rawBasic.isNotEmpty && id.isNotEmpty) {
            try {
              final paise = StaffPayroll.money(rawBasic);
              if (paise > 0) {
                structureMap[id] = {
                  'basicPaise': paise,
                  'allowancePaise': 0,
                  'deductionPaise': 0,
                  'joiningDate': people[i]['joiningDate'] ?? '',
                };
              }
            } catch (_) {}
          }
        }
        if(profile==null)continue;
        final type=profile['employmentType']?.toString()??'';
        if(type!='Contractual'&&type!='Guest')continue;
        final end=WindowsEmploymentSalaryProfile.parseDate(profile['contractEndDate']);
        if(end==null)continue;
        final days=end.difference(todayDate).inDays;
        if(days<=30)alerts.add({'person':people[i],'daysLeft':days,'endDate':end,'employmentType':type});
      }
      alerts.sort((a,b)=>(a['daysLeft'] as int).compareTo(b['daysLeft'] as int));
      final query = FirebaseFirestore.instance.collection('teacher_salary').where('month',isEqualTo:month);
      final salary = await query.get();
      final attSummary = <String, String>{};
      try {
        final attSnap = await FirebaseFirestore.instance.collection('teacher_attendance').get();
        final presentCounts = <String, int>{};
        final absentCounts = <String, int>{};
        for (final doc in attSnap.docs) {
          final d = doc.data();
          if (d['deleted'] == true || d['_syncDeleted'] == true) continue;
          final date = d['date']?.toString() ?? '';
          if (!date.startsWith('$month-')) continue;
          final tid = (d['teacherId'] ?? d['staffId'] ?? '').toString();
          if (tid.isEmpty) continue;
          final st = (d['status'] ?? '').toString().trim().toLowerCase();
          if (st == 'present' || st == 'p' || st == 'late') {
            presentCounts[tid] = (presentCounts[tid] ?? 0) + 1;
          } else if (st == 'absent' || st == 'a') {
            absentCounts[tid] = (absentCounts[tid] ?? 0) + 1;
          }
        }
        for (final p in people) {
          final pid = p['id']?.toString() ?? '';
          final altId = (p['teacherId'] ?? p['employeeId'] ?? '').toString();
          final pCnt = (presentCounts[pid] ?? 0) + (altId.isNotEmpty && altId != pid ? (presentCounts[altId] ?? 0) : 0);
          final aCnt = (absentCounts[pid] ?? 0) + (altId.isNotEmpty && altId != pid ? (absentCounts[altId] ?? 0) : 0);
          if (pCnt > 0 || aCnt > 0) {
            attSummary[pid] = '$pCnt P${aCnt > 0 ? ' • $aCnt A' : ''}';
          }
        }
      } catch (_) {}
      final branding=(await FirebaseFirestore.instance.collection('school_config').doc('school_profile_cache').get()).data();
      final local = await FirebaseFirestore.instance.localPersistenceEnabled();
      final closed=await StaffPayroll.monthClosed(_profile,month);
      StaffPayroll._sameSchool(_profile);
      if (mounted && generation == _loadGeneration) setState(() {
        _schoolName=branding?['schoolName']?.toString()??'';
        _staff = people; _rows = salary.docs.map((d) => {...d.data(), 'id': d.id}).toList(); _structures = structureMap; _attendanceSummaryByStaff = attSummary; _contractAlerts=alerts; _local = local; _monthClosed=closed;
      });
      if(mounted&&generation==_loadGeneration){
        _monthSubscription=FirebaseFirestore.instance.collection('school_settings').doc(StaffPayroll.monthControlId(month)).snapshots().listen((snapshot){
          if(mounted&&generation==_loadGeneration&&FirebaseFirestore.instance.activeProfileId==_profile)setState(()=>_monthClosed=snapshot.data()?['closed']==true);
        },onError:(Object error){if(mounted&&generation==_loadGeneration)setState(()=>_error='Month control refresh failed: $error');});
        _salarySubscription=query.snapshots().listen((snapshot){
          if(!mounted||generation!=_loadGeneration||FirebaseFirestore.instance.activeProfileId!=_profile)return;
          setState(()=>_rows=snapshot.docs.map((d)=>{...d.data(),'id':d.id}).toList());
        },onError:(Object error){
          if(mounted&&generation==_loadGeneration)setState(()=>_error='Salary live refresh unavailable: $error');
        });
      }
    } catch (e) { if (mounted && generation == _loadGeneration) setState(() => _error = '$e'); }
    finally { if (mounted && generation == _loadGeneration) setState(() => _loading = false); }
  }
  Future<void> _editor(String title, List<Widget> Function(StateSetter) fields, Future<void> Function() save, {String? paymentName, String Function()? paymentAmount}) async {
    bool saving = false; String? error;
    final changed = await showDialog<bool>(context: context, barrierDismissible: false, builder: (ctx) { WindowsAppearance.watch(ctx); return  StatefulBuilder(builder: (ctx, setD) { WindowsAppearance.watch(ctx); return  PopScope(
      canPop: !saving, child: AlertDialog(title: Text(title), content: SizedBox(width: 470,
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [...fields(setD).expand((w) => [w, SizedBox(height: 14)]),
            if (error != null) Text(error!, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent)))]))),
        actions: [TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: Text('Cancel')),
          FilledButton(onPressed: saving ? null : () async {
            setD(() { saving = true; error = null; });
            try {
              if (paymentName != null) {
                final confirmed = await confirmSchoolPayment(ctx, name: paymentName,
                  collecting: false, amount: paymentAmount!());
                if (!confirmed) {
                  if (ctx.mounted) setD(() => saving = false);
                  return;
                }
                StaffPayroll._sameSchool(_profile);
              }
              await save(); if (ctx.mounted) Navigator.pop(ctx, true);
            }
            catch (e) { if (ctx.mounted) setD(() { saving = false; error = '$e'; }); }
          }, child: Text(saving ? 'Saving…' : paymentName == null ? 'Save' : 'Pay'))])); }); });
    if (changed == true && mounted) await _load();
  }
  Future<void> _salary(Map<String, dynamic> person, Map<String, dynamic>? old) async {
    final month = StaffPayroll.monthKey(_month);
    var adminPassword = old == null ? null : await _adminAuthorization('Edit Salary');
    if ((old != null && adminPassword == null) || !mounted) return;
    const keys = ['basicPaise', 'allowancePaise', 'bonusPaise', 'overtimePaise', 'deductionPaise'];
    const labels = ['Basic salary', 'Allowances', 'Bonus', 'Overtime', 'Deductions / advance adjustment'];
    final template=await StaffPayroll.structure(_profile,person['id'].toString());
    if(!mounted)return;
    final fullWorkingDays=await StaffPayroll.loadWorkingDays(_profile,month);
    final dateProfile=old!=null&&old['salaryProfileSnapshot'] is Map
        ?Map<String,dynamic>.from(old['salaryProfileSnapshot'] as Map)
        :template??<String,dynamic>{
          'joiningDate':person['joiningDate']?.toString()??'',
        };
    final workingDays=WindowsEmploymentSalaryProfile.eligibleWorkingDays(dateProfile,fullWorkingDays);
    if(workingDays.isEmpty){
      setState(()=>_error='This employee has no eligible school working days in $month. Review joining / contract dates.');
      return;
    }
    final fallbackBasic = double.tryParse((person['basicSalary'] ?? person['salary'])?.toString().trim() ?? '') ?? 0;
    final effectiveBasic=template!=null
        ?WindowsEmploymentSalaryProfile.effectiveBasicPaise(template,month)
        :(fallbackBasic*100).round();
    final salaryDefaults=old??<String,dynamic>{
      ...?template,
      'basicPaise':fullWorkingDays.isEmpty
          ?effectiveBasic
          :(effectiveBasic*workingDays.length/fullWorkingDays.length).round(),
      'allowancePaise':fullWorkingDays.isEmpty
          ?0
          :(((template?['allowancePaise'] as num?)?.toInt()??0)*workingDays.length/fullWorkingDays.length).round(),
    };
    final present=await StaffPayroll.verifiedAttendanceDays(_profile,person,month);
    final leave=await StaffPayroll.approvedLeave(_profile,person['id'].toString(),month);
    final approved=StaffPayroll.approvedUnpaidDays(leave,workingDays,present,DateTime.now());
    final verifiedAbsent=await StaffPayroll.verifiedAbsentDays(_profile,person,month);
    final paidLeave=leave.entries.where((e)=>e.value=='paid').map((e)=>e.key).toSet();
    final verifiedAbsentForDeduction=verifiedAbsent.intersection(workingDays).difference(present).difference(paidLeave);
    if(!mounted)return;
    final priorAttendance=old?['attendanceAdjustment'] is Map?Map<String,dynamic>.from(old!['attendanceAdjustment'] as Map):<String,dynamic>{};
    final controllers = [for (final k in keys) TextEditingController(text: StaffPayroll.format(((salaryDefaults[k] as num?)?.toInt() ?? 0)-(k=='deductionPaise'?((priorAttendance['amountPaise'] as num?)?.toInt()??0):0)))];
    final priorDates={...(priorAttendance['unpaidDates'] as List? ?? const []).whereType<String>(),
      ...(priorAttendance['verifiedAbsentDates'] as List? ?? const []).whereType<String>()};
    final unpaid=TextEditingController(text:priorDates.join(', '));
    final rate=TextEditingController(text:StaffPayroll.format((priorAttendance['ratePaise'] as num?)?.toInt()??0));
    final reason=TextEditingController(text:priorAttendance['reason']?.toString()??'');
    Map<String,dynamic>? adjustment(){
      final dates=StaffPayroll.validatedUnpaidDays(month,unpaid.text,present,DateTime.now(),workingDays:workingDays);
      if(!dates.containsAll(approved)||!dates.containsAll(verifiedAbsentForDeduction)||dates.any((d)=>leave[d]=='paid'))throw StateError('Include verified absence and approved unpaid leave; exclude paid leave.');
      if(dates.isEmpty&&priorAttendance.isEmpty)return null;
      final perDay=StaffPayroll.money(rate.text);
      if(dates.isNotEmpty&&perDay<=0)throw StateError('Enter a positive approved deduction per day.');
      if(reason.text.trim().isEmpty)throw StateError('Enter the approved attendance adjustment reason.');
      final absent=dates.intersection(verifiedAbsentForDeduction);
      final unpaidLeave=dates.difference(absent);
      return {'unpaidDates':unpaidLeave.toList()..sort(),'verifiedAbsentDates':absent.toList()..sort(),
        'ratePaise':perDay,'amountPaise':dates.length*perDay,'reason':reason.text.trim()};
    }
    await _editor('${person['name']} • $month', (setD) {
      String net = '—';
      try { final v = controllers.map((c) => StaffPayroll.money(c.text)).toList(); net = StaffPayroll.format(StaffPayroll.net(basic:v[0],allowance:v[1],bonus:v[2],overtime:v[3],deduction:v[4]+((adjustment()?['amountPaise'] as int?)??0))); } catch (_) {}
      return [for (var i = 0; i < controllers.length; i++) TextField(controller: controllers[i],
        keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setD(() {}),
        decoration: InputDecoration(labelText: labels[i], prefixText: '₹ ')),
        Text('School working days: ${workingDays.length} • Present: ${present.intersection(workingDays).length} • Verified absent: ${verifiedAbsentForDeduction.length}. Missing scans do not establish absence; only verified absence and approved unpaid leave are deductible.'),
        Text('Approved paid leave: ${leave.values.where((v)=>v=='paid').length} • Eligible approved unpaid leave: ${approved.length}'),
        OutlinedButton(onPressed:workingDays.isEmpty?null:(){try{final days={...approved,...verifiedAbsentForDeduction}.toList()..sort();final daily=StaffPayroll.proratedDailyRate(StaffPayroll.money(controllers.first.text),workingDays.length);setD((){unpaid.text=days.join(', ');rate.text=StaffPayroll.format(daily);reason.text='Verified absence / approved unpaid leave; basic salary / school working days';});}catch(_){setD(()=>rate.text='');}},child:const Text('Apply verified absence & unpaid leave')),
        TextField(controller:unpaid,onChanged:(_)=>setD((){}),decoration:const InputDecoration(labelText:'Approved unpaid dates (YYYY-MM-DD, comma separated)')),
        TextField(controller:rate,onChanged:(_)=>setD((){}),keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Approved deduction per day',prefixText:'₹ ')),
        OutlinedButton(onPressed:workingDays.isEmpty?null:(){try{final daily=StaffPayroll.proratedDailyRate(StaffPayroll.money(controllers.first.text),workingDays.length);setD(()=>rate.text=StaffPayroll.format(daily));}catch(_){setD(()=>rate.text='');}},child:const Text('Calculate rate from basic salary / working days')),
        TextField(controller:reason,onChanged:(_)=>setD((){}),decoration:const InputDecoration(labelText:'Attendance adjustment approval / reason')),
        Text('Net salary: ₹$net', style: TextStyle(fontFamily: 'Segoe UI', fontSize: 20, fontWeight: FontWeight.bold)),
        Text('Salary changes preserve all recorded payments.')];
    }, () async {
      final v = controllers.map((c) => StaffPayroll.money(c.text)).toList();
      final attendance=adjustment();
      if(attendance!=null&&adminPassword==null){
        adminPassword=await _adminAuthorization('Approve Attendance Deduction');
        if(adminPassword==null)throw StateError('Attendance adjustment was not authorized.');
      }
      await StaffPayroll.save(_profile, person, month, basic:v[0],allowance:v[1],bonus:v[2],overtime:v[3],deduction:v[4]+((attendance?['amountPaise'] as int?)??0),adminPassword:adminPassword,attendanceAdjustment:attendance);
    });
    await Future<void>.delayed(const Duration(milliseconds: 250));
    for (final c in [...controllers,unpaid,rate,reason]) { c.dispose(); }
  }
  Future<void> _payment(Map<String, dynamic> row) async {
    final staffId = row['staffId']?.toString() ?? '';
    final matches = _staff.where((p) => p['id'] == staffId).toList();
    if (matches.length != 1) {
      if (mounted) {
        setState(() => _error = 'Employee profile is unavailable. Refresh before paying salary.');
      }
      return;
    }
    final person = matches.single;
    final month = row['month']?.toString() ?? StaffPayroll.monthKey(_month);
    Map<String, dynamic>? structure;
    Map<String, dynamic>? attendance = row['attendanceSnapshot'] is Map
        ? Map<String, dynamic>.from(row['attendanceSnapshot'] as Map)
        : null;
    try {
      structure = await StaffPayroll.structure(_profile, staffId);
      StaffPayroll._sameSchool(_profile);
      if (attendance == null) {
        final fullWorking = await StaffPayroll.loadWorkingDays(_profile, month);
        final working = WindowsEmploymentSalaryProfile.eligibleWorkingDays(structure ?? const {}, fullWorking);
        final present = await StaffPayroll.verifiedAttendanceDays(_profile, person, month);
        final verifiedAbsent = await StaffPayroll.verifiedAbsentDays(_profile, person, month);
        final leave = await StaffPayroll.approvedLeave(_profile, staffId, month);
        final today = DateTime.now().toIso8601String().substring(0, 10);
        final unpaid = StaffPayroll.approvedUnpaidDays(leave, working, present, DateTime.now());
        final paid = {for (final e in leave.entries) if (e.value == 'paid' && working.contains(e.key) && e.key.compareTo(today) < 0) e.key};
        final absent = {for (final d in verifiedAbsent) if (working.contains(d) && !present.contains(d) && !paid.contains(d) && !unpaid.contains(d)) d};
        final elapsed = working.where((d) => d.compareTo(today) <= 0).toSet();
        final presentDays = present.intersection(working);
        attendance = {
          'workingDays': working.length,
          'elapsedWorkingDays': elapsed.length,
          'presentDays': presentDays.length,
          'verifiedAbsentDays': absent.length,
          'approvedPaidLeaveDays': paid.length,
          'approvedUnpaidLeaveDays': unpaid.length,
          'notMarkedDays': elapsed.difference(presentDays).difference(paid).difference(unpaid).difference(absent).length,
        };
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Attendance could not be verified. Salary payment is paused: $e');
      }
      return;
    }

    final attendanceView = attendance ?? <String, dynamic>{};
    final attendanceAdjustment = row['attendanceAdjustment'] is Map
        ? Map<String, dynamic>.from(row['attendanceAdjustment'] as Map)
        : <String, dynamic>{};
    final attendanceDeduction = (attendanceAdjustment['amountPaise'] as num?)?.toInt() ?? 0;
    final basic = (row['basicPaise'] as num?)?.toInt() ?? 0;
    final recurringAllowance = (row['allowancePaise'] as num?)?.toInt() ?? 0;
    final overtime = (row['overtimePaise'] as num?)?.toInt() ?? 0;
    final existingOtherDed = ((row['deductionPaise'] as num?)?.toInt() ?? 0) - attendanceDeduction;
    final baseOtherDed = existingOtherDed > 0 ? existingOtherDed : 0;
    final absentDays = (attendanceView['verifiedAbsentDays'] as num?)?.toInt() ?? 0;
    final workingDaysCount = (attendanceView['workingDays'] as num?)?.toInt() ?? 0;
    final holidayDaysCount = (workingDaysCount > 0 && workingDaysCount < 30) ? (30 - workingDaysCount) : 0;
    final dailyPaise = workingDaysCount > 0
        ? (basic / workingDaysCount).round()
        : (basic / 30).round();
    final fullHolidayDed = holidayDaysCount * (basic / 30).round();
    final fullAbsentDed = attendanceDeduction > 0 ? attendanceDeduction : (absentDays * dailyPaise);

    var payHoliday = true;
    var waiveAbsent = attendanceDeduction == 0;
    var paymentMode = 'Cash';
    final isDraftPreset = row['isDraftPreset'] == true;
    final bonusCtrl = TextEditingController(
      text: ((row['bonusPaise'] as num?)?.toInt() ?? 0) > 0
          ? StaffPayroll.format((row['bonusPaise'] as num).toInt())
          : '0',
    );
    final extraDedCtrl = TextEditingController(
      text: baseOtherDed > 0 ? StaffPayroll.format(baseOtherDed) : '0',
    );
    final noteCtrl = TextEditingController();
    var saving = false;
    String? modalError;
    final paymentId = 'payment:${SchoolPersonIdentity.newGeneration()}';

    int calcHolidayDed() => payHoliday ? 0 : fullHolidayDed;
    int calcAbsentDed() => waiveAbsent ? 0 : fullAbsentDed;
    int calcBonus() {
      try { return StaffPayroll.money(bonusCtrl.text.trim().isEmpty ? '0' : bonusCtrl.text); } catch (_) { return 0; }
    }
    int calcExtraDed() {
      try { return StaffPayroll.money(extraDedCtrl.text.trim().isEmpty ? '0' : extraDedCtrl.text); } catch (_) { return 0; }
    }
    int calcFinalNet() {
      final raw = basic + recurringAllowance + overtime + calcBonus() - calcHolidayDed() - calcAbsentDed() - calcExtraDed();
      return raw < 0 ? 0 : raw;
    }

    if (!mounted) return;
    final released = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final finalNetPaise = calcFinalNet();
          final payableNowPaise = (finalNetPaise - StaffPayroll.paid(row)) > 0
              ? (finalNetPaise - StaffPayroll.paid(row))
              : 0;
          return AlertDialog(
            backgroundColor: WindowsAppearance.background(const Color(0xFF172030)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text(
              'Release Salary Payment • ${row['name'] ?? ''}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: WindowsAppearance.background(const Color(0xFF0F1622)),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22),
                        ),
                      ),
                      child: Column(
                        children: [
                          _slipRow('Monthly Salary (30 days)', '₹${StaffPayroll.format(basic)}', bold: true),
                          _slipRow('School Holidays', '$holidayDaysCount days'),
                          _slipRow('Personal Leave / Absent', '$absentDays days'),
                          _slipRow('Holiday / Absent Deduction', '-₹${StaffPayroll.format(calcHolidayDed() + calcAbsentDed())}'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (holidayDaysCount > 0)
                      CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        value: payHoliday,
                        title: const Text(
                          'Pay for School Holidays (No Holiday Deduction)',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        onChanged: saving ? null : (v) => setD(() => payHoliday = v ?? true),
                      ),
                    if (fullAbsentDed > 0)
                      CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        value: waiveAbsent,
                        title: const Text(
                          'Waive Absent Deduction (Full Pay / No Deduction)',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        onChanged: saving ? null : (v) => setD(() => waiveAbsent = v ?? false),
                      ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: bonusCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setD(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Bonus / Incentive (₹)',
                              prefixText: '₹ ',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: extraDedCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setD(() {}),
                            decoration: const InputDecoration(
                              labelText: 'Extra Deduction (₹)',
                              prefixText: '₹ ',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: paymentMode,
                      decoration: const InputDecoration(labelText: 'Payment Mode'),
                      items: const [
                        DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                        DropdownMenuItem(value: 'UPI', child: Text('UPI')),
                        DropdownMenuItem(value: 'Bank transfer', child: Text('Bank transfer')),
                        DropdownMenuItem(value: 'Cheque', child: Text('Cheque')),
                      ],
                      onChanged: saving ? null : (v) => setD(() => paymentMode = v ?? 'Cash'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Correction / Payment Note (shown on slip & app)',
                        hintText: 'e.g. Bonus added / Leave waived',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: WindowsAppearance.background(const Color(0xFF0F1622)),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22),
                        ),
                      ),
                      child: _slipRow(
                        'Final Net Payable',
                        '₹${StaffPayroll.format(payableNowPaise)}',
                        highlight: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
                      ),
                      child: const Text(
                        'Are you sure you want to release this salary payment? This will generate the slip and sync to the teacher/staff app.',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFFDE68A)),
                      ),
                    ),
                    if (modalError != null) ...[
                      const SizedBox(height: 8),
                      Text(modalError!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving || payableNowPaise <= 0
                    ? null
                    : () async {
                        setD(() {
                          saving = true;
                          modalError = null;
                        });
                        try {
                          StaffPayroll._sameSchool(_profile);
                          final bonusPaise = calcBonus();
                          final totalDedPaise = calcHolidayDed() + calcAbsentDed() + calcExtraDed();
                          final currentBonus = (row['bonusPaise'] as num?)?.toInt() ?? 0;
                          final currentDed = (row['deductionPaise'] as num?)?.toInt() ?? 0;
                          var targetRowId = row['id']?.toString() ?? '';
                          if (isDraftPreset || bonusPaise != currentBonus || totalDedPaise != currentDed) {
                            final savedRow = await StaffPayroll.save(
                              _profile,
                              person,
                              month,
                              basic: basic,
                              allowance: recurringAllowance,
                              bonus: bonusPaise,
                              overtime: overtime,
                              deduction: totalDedPaise,
                            );
                            targetRowId = savedRow['id']?.toString() ?? targetRowId;
                          }
                          await StaffPayroll.recordPayment(
                            _profile,
                            targetRowId,
                            payableNowPaise,
                            paymentId: paymentId,
                            date: DateTime.now(),
                            mode: paymentMode,
                            reference: noteCtrl.text.trim(),
                          );
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          if (ctx.mounted) {
                            setD(() {
                              saving = false;
                              modalError = '$e';
                            });
                          }
                        }
                      },
                child: Text(saving ? 'Paying...' : 'Yes, Confirm & Pay'),
              ),
            ],
          );
        },
      ),
    );

    bonusCtrl.dispose();
    extraDedCtrl.dispose();
    noteCtrl.dispose();

    if (released == true && mounted) {
      await _load(silent: true);
    }
  }

  Future<String?> _adminAuthorization(String action) async {
    StaffPayroll._sameSchool(_profile);
    final hasAdmin = await WindowsSectionLocks.configured('admin_section') ||
        await WindowsAdminSecurity.configured();
    if (!hasAdmin) {
      if(mounted) setState(() => _error = 'Configure the Admin Password in Password Management before changing financial records.');
      return null;
    }
    if(!mounted) return null;
    final controller = TextEditingController();
    try {
      return await showDialog<String>(context:context,barrierDismissible:false,builder:(dialog){
        String? error;
        bool checking=false;
        return StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
          title:Text('Admin Password • $action'),
          content:Column(mainAxisSize:MainAxisSize.min,children:[
            TextField(controller:controller,obscureText:true,autofocus:true,enableSuggestions:false,autocorrect:false,
              decoration:const InputDecoration(labelText:'Admin Section password')),
            if(error!=null)Text(error!),
          ]),
          actions:[
            TextButton(onPressed:checking?null:()=>Navigator.pop(dialog),child:const Text('Cancel')),
            FilledButton(onPressed:checking?null:()async{
              refresh(()=>checking=true);
              try {
                await StaffPayroll.requireAdmin(_profile,controller.text);
                if(dialog.mounted)Navigator.pop(dialog,controller.text);
              } catch (_) {
                if(ctx.mounted)refresh((){checking=false;error='Admin password incorrect or school changed.';});
              }
            },child:const Text('Verify')),
          ]));
      });
    } finally {
      await Future<void>.delayed(const Duration(milliseconds:250));
      controller.dispose();
    }
  }

  Future<void> _correctPayment(Map<String,dynamic> salary,{bool reverse=false}) async {
    StaffPayroll._sameSchool(_profile);
    final raw = List<dynamic>.from(salary['payments'] as List? ?? []);
    final history = List<dynamic>.from(salary['paymentCorrections'] as List? ?? []);
    final eligible = <Map>[];
    try {
      for(final p in raw.whereType<Map>()) {
        if(p['id'] is String && p['amountPaise'] is num &&
           SalaryPaymentCorrectionPolicy.effectiveAmount(Map<String,dynamic>.from(p),history)>0) eligible.add(p);
      }
    } catch(e) {
      if(mounted)setState(()=>_error='$e');
      return;
    }
    if (eligible.isEmpty) {
      if(mounted)setState(() => _error = 'No active itemized payment available. Legacy balances require manual review.');
      return;
    }
    final password = await _adminAuthorization(reverse?'Reverse Payment':'Correction Payment');
    if(password==null||!mounted)return;
    StaffPayroll._sameSchool(_profile);
    final corrections = List<dynamic>.from(salary['paymentCorrections'] as List? ?? []);
    final choices = <String,Map<String,dynamic>>{};
    for(final rawPayment in eligible) {
      final payment = Map<String,dynamic>.from(rawPayment);
      final id = payment['id'] as String;
      if(choices.containsKey(id)) continue;
      choices[id]=payment;
    }
    var selected = choices.keys.first;
    final amount = TextEditingController();
    final note = TextEditingController();
    int effective(String id) => SalaryPaymentCorrectionPolicy.effectiveAmount(
      choices[id]!,corrections);
    amount.text=reverse?'0.00':StaffPayroll.format(effective(selected));
    final correctionId='correction:${SchoolPersonIdentity.newGeneration()}';
    try {
      await _editor('${reverse?'Reverse Payment':'Correction Payment'} • ${salary['name']}', (setD) => [
        DropdownButtonFormField<String>(
          value:selected,isExpanded:true,
          decoration:const InputDecoration(labelText:'Recorded payment to correct'),
          items:[for(final item in choices.entries)DropdownMenuItem(
            value:item.key,
            child:Text('Original ₹${StaffPayroll.format((item.value['amountPaise'] as num).toInt())} • ${item.key}',
              maxLines:1,overflow:TextOverflow.ellipsis))],
          onChanged:(v){if(v!=null)setD((){
            selected=v;amount.text=reverse?'0.00':StaffPayroll.format(effective(selected));
          });},
        ),
        Text('Previous recorded: ₹${StaffPayroll.format(effective(selected))}'),
        if(reverse) const Text('Reversal cancels the recorded payment amount. It does not refund or transfer money.') else TextField(controller:amount,
          keyboardType:const TextInputType.numberWithOptions(decimal:true),
          decoration:const InputDecoration(labelText:'Corrected recorded amount',prefixText:'₹ '),
          onChanged:(_)=>setD((){})),
        Builder(builder: (_) {
          final candidate=(() {
            try {return StaffPayroll.money(amount.text);} catch (_) {return 0;}
          })();
          final change=candidate-effective(selected);
          return Text('Adjustment: ${change>=0?'+':''}₹${StaffPayroll.format(change)} • Original entry remains in audit history.');
        }),
        TextField(controller:note,minLines:3,maxLines:7,maxLength:3500,
          decoration:const InputDecoration(labelText:'Remarks (Mandatory) *',
            hintText:'Enter reason for correction payment...'),
          onChanged:(_)=>setD((){})),
        Text('Remarks: ${SalaryPaymentCorrectionPolicy.wordCount(note.text)} words (mandatory for correction payment).'),
        const Text('This updates the recorded salary payment, not an actual bank transfer. The original event and every correction remain visible in the payslip and history.'),
      ], () async {
        if (note.text.trim().isEmpty) {
          throw StateError('Remarks are mandatory for correction payment.');
        }
        final expected=effective(selected);
        final corrected=StaffPayroll.money(amount.text);
        await StaffPayroll.correctPayment(_profile,salary['id'].toString(),selected,
          expectedPaise:expected,correctedPaise:corrected,
          reason:note.text,correctionId:correctionId,adminPassword:password,reverse:reverse);
      });
    } finally {
      await Future<void>.delayed(const Duration(milliseconds:250));
      amount.dispose();note.dispose();
    }
  }

  Future<void> _history([Map<String, dynamic>? row]) => Navigator.push<void>(context,
    MaterialPageRoute(builder: (_) => StaffSalaryHistoryScreen(profile: _profile,
      staffId: row == null ? null : row['staffId']?.toString() ?? 'legacy:${row['id']}', salaryRowId: row?['id']?.toString(), teacherId: row?['teacherId']?.toString(),
      staffName: row?['name']?.toString())));
  List<Map<String,dynamic>> get _monthRows => _rows.where((r) =>
      r['deleted'] != true &&
      r['_syncDeleted'] != true &&
      r['month'] == StaffPayroll.monthKey(_month)).toList();
  Future<void> _output({bool csv = false, Map<String,dynamic>? row}) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      StaffPayroll._sameSchool(_profile);
      final rows = row == null ? _monthRows : [row];
      if (rows.isEmpty) throw StateError('Create salary records for this month first.');
      if (csv) {
        String cell(Object? value) {
          var text = value?.toString() ?? '';
          if (RegExp(r'^[=+@\-\t\r]').hasMatch(text)) text = "'$text";
          return '"${text.replaceAll('"', '""')}"';
        }
        final content = ['Name,Employee ID,Role,Month,Basic,Allowances,Bonus,Overtime,Deductions,Net,Paid,Balance,Status',
          for (final r in rows) [r['name'],r['employeeId']??r['teacherId']??r['staffId'],r['role'],r['month'],
            StaffPayroll.format(((r['approvedBasePaise'] ?? r['basicPaise']) as num?)?.toInt() ?? 0),
            StaffPayroll.format((((r['allowancePaise'] as num?)?.toInt() ?? 0) + ((r['additionalAllowancePaise'] as num?)?.toInt() ?? 0))),
            StaffPayroll.format((r['bonusPaise'] as num?)?.toInt() ?? 0),
            StaffPayroll.format((r['overtimePaise'] as num?)?.toInt() ?? 0),
            StaffPayroll.format((r['deductionPaise'] as num?)?.toInt() ?? 0),
            StaffPayroll.format(StaffPayroll.total(r)),StaffPayroll.format(StaffPayroll.paid(r)),
            StaffPayroll.format(StaffPayroll.total(r)-StaffPayroll.paid(r)),r['status']].map(cell).join(',')].join('\r\n');
        await WindowsSavePdf.save(Uint8List.fromList(utf8.encode(content)), 'staff-salary-${StaffPayroll.monthKey(_month)}.csv', csv:true);
      } else {
        final r=rows.single;
        final school=FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'];
        bool current()=>FirebaseFirestore.instance.activeProfileId==_profile &&
          FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']==school;
        Future<Uint8List> prepare() async {
          StaffPayroll._sameSchool(_profile);
          final bytes=await WindowsDocumentTemplates.selected('payslip',{
            ...r,'payslipRecordId':r['id'],'netPaise':StaffPayroll.total(r),'paidPaise':StaffPayroll.paid(r),
          },printOnly:true);
          StaffPayroll._sameSchool(_profile);
          if(bytes==null)throw StateError('Selected payslip template could not be rendered.');
          return bytes;
        }
        if (mounted) await WindowsReceiptPrintDialog.openPrepared(context,
          prepare:prepare,title:'Payslip • ${r['name']}',
          subtitle:'${r['month'] ?? ''} • Staff Salary',isCurrent:current);
      }
    } catch(e) { if(mounted) setState(() => _error='$e'); }
    finally { if(mounted) setState(() => _working=false); }
  }
  Future<void> _leave(Map<String,dynamic> person) async{
    try{
      final month=StaffPayroll.monthKey(_month);
      final leave=await StaffPayroll.approvedLeave(_profile,person['id'].toString(),month);
      if(!mounted)return;
      final password=await _adminAuthorization('Approve Staff Leave');
      if(password==null||!mounted)return;
      final date=TextEditingController(),reason=TextEditingController();
      var kind='paid';final eventId=SchoolPersonIdentity.newGeneration();
      try{
        await _editor('Approved Leave • '+person['name'].toString()+' • '+month,(setD)=>[
          for(final e in leave.entries)Text('${e.key} • ${e.value}'),
          const Divider(),
          TextField(controller:date,decoration:const InputDecoration(labelText:'Leave date (YYYY-MM-DD)')),
          DropdownButtonFormField<String>(initialValue:kind,items:['paid','unpaid','cancelled'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setD(()=>kind=v!)),
          TextField(controller:reason,decoration:const InputDecoration(labelText:'Approval reason / reference')),
          const Text('Record an approved decision only. Existing payroll and payments are not changed until the salary is reviewed or generated.'),
        ],()=>StaffPayroll.recordLeave(_profile,person,month,date:date.text.trim(),kind:kind,reason:reason.text,eventId:eventId,adminPassword:password));
      }finally{
        await Future<void>.delayed(const Duration(milliseconds:250));date.dispose();reason.dispose();
      }
    }catch(e){if(mounted)setState(()=>_error='$e');}
  }
  Future<void> _recovery(Map<String,dynamic> row)async{
    try{
      if(!WindowsPayrollRecoveryPilot.enabled)return;
      final password=await _adminAuthorization('TEST Salary Advance Recovery');
      if(password==null||!mounted)return;
      final amount=TextEditingController(),reference=TextEditingController();
      try{
        await _editor('TEST Salary Advance Recovery',(setD)=>[
          const Text('Isolated TEST only. The original paired request is retained locally before Cloudflare publication. No money is transferred.'),
          TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Approved deduction',prefixText:'₹ ')),
          TextField(controller:reference,decoration:const InputDecoration(labelText:'Approval reference')),
        ],()=>StaffPayroll._serial(()async{
          await StaffPayroll.requireAdmin(_profile,password);
          final school=FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']?.toString()??'';
          await StaffPayroll._requireMonthOpen(_profile,row['month'].toString());
          await WindowsPayrollRecoveryPilot.prepare(_profile,school,salaryId:row['id'].toString(),
            advanceId:StaffPayroll.advanceId(row['staffId'].toString()),amountPaise:StaffPayroll.money(amount.text),reference:reference.text);
          WindowsSyncEngine.instance.scheduleSoon(localMutation:true);
        }));
      }finally{
        await Future<void>.delayed(const Duration(milliseconds:250));amount.dispose();reference.dispose();
      }
    }catch(e){if(mounted)setState(()=>_error='$e');}
  }
  Future<void> _recoveryVerification()async{
    try{
      final db=FirebaseFirestore.instance;
      final school=db.activeProfileIdentity['schoolSyncId'];
      final rows=(await db.collection(WindowsPayrollRecoveryPilot.journal).get()).docs.where((r)=>r.data()['schoolId']==school).toList();
      StaffPayroll._sameSchool(_profile);
      if(!mounted)return;
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('TEST Recovery Verification'),
        content:SizedBox(width:560,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(rows.isEmpty)const Text('No original paired recovery recorded.'),
          for(final r in rows)ListTile(title:Text(r.data()['bundleId'].toString()),subtitle:Text('₹${StaffPayroll.format((r.data()['amountPaise'] as int?)??0)} • ${r.data()['state']}')),
          const Text('Cloud committed and Drive verified are separate states. Missing evidence retains the original request.'),
        ]))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
      WindowsSyncEngine.instance.scheduleSoon(localMutation:true);
    }catch(e){if(mounted)setState(()=>_error='$e');}
  }
  Future<void> _advance(Map<String,dynamic> person) async{
    try{
      final staffId=(person['staffId']??person['id']).toString();
      final ledger=await StaffPayroll.advanceLedger(_profile,staffId);
      if(!mounted)return;
      final events=(ledger?['events'] as List? ?? []).whereType<Map>().toList();
      final password=await _adminAuthorization('Advance / Loan Ledger');
      if(password==null||!mounted)return;
      final amount=TextEditingController(),reference=TextEditingController();
      var type='advance';
      final id=SchoolPersonIdentity.newGeneration();
      try{
        await _editor('Advance / Loan • '+(person['name']?.toString()??staffId),(setD)=>[
          Text('Outstanding: ₹'+StaffPayroll.format((ledger?['balancePaise'] as int?)??0)),
          for(final e in events.reversed) Text('${e['type']} • ₹${StaffPayroll.format(e['amountPaise'] as int)} • ${e['reference']}'),
          const Divider(),
          DropdownButtonFormField<String>(initialValue:type,items:['advance','loan','repayment'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>setD(()=>type=v!)),
          TextField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount',prefixText:'₹ ')),
          TextField(controller:reference,decoration:const InputDecoration(labelText:'Actual payment reference / evidence')),
          const Text('Record only an actual advance, loan or separate repayment. This does not transfer money or automatically deduct salary. Do not record the same repayment twice.'),
        ],()=>StaffPayroll.recordAdvance(_profile,staffId,type:type,amount:StaffPayroll.money(amount.text),eventId:id,reference:reference.text,adminPassword:password));
      }finally{
        await Future<void>.delayed(const Duration(milliseconds:250));
        amount.dispose();reference.dispose();
      }
    }catch(e){if(mounted)setState(()=>_error='$e');}
  }
  Future<void> _editStructure(Map<String,dynamic> person) async {
    try{
      final password=await _adminAuthorization('Employment & Salary Structure');
      if(password==null||!mounted)return;
      final staffId=person['id'].toString();
      final old=await StaffPayroll.structure(_profile,staffId);
      if(!mounted)return;
      final joiningDate=WindowsEmploymentSalaryProfile.parseDate(old?['joiningDate']??person['joiningDate']);
      final joining=TextEditingController(text:joiningDate==null?'':WindowsEmploymentSalaryProfile.formatDate(joiningDate));
      final contractEndDate=WindowsEmploymentSalaryProfile.parseDate(old?['contractEndDate']??person['contractEndDate']);
      final contractEnd=TextEditingController(text:contractEndDate==null?'':WindowsEmploymentSalaryProfile.formatDate(contractEndDate));
      var employmentType='';
      try{employmentType=WindowsEmploymentSalaryProfile.normalizeEmploymentType(old?['employmentType']?.toString()??person['employmentType']?.toString()??'');}catch(_){}
      var incrementType='';
      try{incrementType=WindowsEmploymentSalaryProfile.normalizeIncrementType(old?['incrementType']?.toString()??'');}catch(_){}
      final incrementValue=TextEditingController(text:incrementType=='Percentage'
        ?(((old?['incrementPercentBps'] as num?)?.toInt()??0)/100).toStringAsFixed(2)
        :incrementType=='Fixed Amount'
          ?WindowsEmploymentSalaryProfile.formatPaise((old?['incrementAmountPaise'] as num?)?.toInt()??0):'');
      final firstDate=WindowsEmploymentSalaryProfile.parseDate(old?['firstIncrementDate']) ??
          (joiningDate==null?null:DateTime(joiningDate.year+1,joiningDate.month,joiningDate.day));
      final firstIncrement=TextEditingController(text:firstDate==null?'':WindowsEmploymentSalaryProfile.formatDate(firstDate));
      final c=[
        TextEditingController(text:StaffPayroll.format((old?['basicPaise'] as num?)?.toInt()??0)),
        TextEditingController(text:StaffPayroll.format((old?['allowancePaise'] as num?)?.toInt()??0)),
        TextEditingController(text:StaffPayroll.format((old?['deductionPaise'] as num?)?.toInt()??0)),
      ];
      try{
        await _editor('Employment & Salary Structure • ${person['name']}',(setD)=>[
          DropdownButtonFormField<String>(value:employmentType.isEmpty?null:employmentType,
            decoration:const InputDecoration(labelText:'Employment Type *'),hint:const Text('Select employment type'),
            items:WindowsEmploymentSalaryProfile.employmentTypes.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),
            onChanged:(v)=>setD(()=>employmentType=v??employmentType)),
          WindowsDateOfBirthField(controller:joining,isBirthDate:false,
            decoration:const InputDecoration(labelText:'Joining Date *')),
          if(employmentType.isNotEmpty&&employmentType!='Permanent')
            WindowsDateOfBirthField(controller:contractEnd,isBirthDate:false,
              decoration:const InputDecoration(labelText:'Contract End Date *')),
          for(int i=0;i<c.length;i++)TextField(controller:c[i],
            keyboardType:const TextInputType.numberWithOptions(decimal:true),
            decoration:InputDecoration(labelText:['Fixed Monthly Salary (₹) *','Monthly Allowance (₹)','Monthly Deduction (₹)'][i],prefixText:'₹ ')),
          DropdownButtonFormField<String>(value:incrementType.isEmpty?null:incrementType,
            decoration:const InputDecoration(labelText:'Yearly Increment Policy *'),hint:const Text('Select increment policy'),
            items:WindowsEmploymentSalaryProfile.incrementTypes.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),
            onChanged:(v)=>setD((){incrementType=v??incrementType;incrementValue.text=incrementType=='Percentage'?'10':'';})),
          if(incrementType.isNotEmpty&&incrementType!='No Increment')...[
            TextField(controller:incrementValue,
              keyboardType:const TextInputType.numberWithOptions(decimal:true),
              decoration:InputDecoration(labelText:incrementType=='Percentage'?'Yearly Increment (%) *':'Yearly Increment Amount (₹) *')),
            WindowsDateOfBirthField(controller:firstIncrement,isBirthDate:false,
              decoration:const InputDecoration(labelText:'First Increment Date *')),
          ],
          const Text('Employment and increment changes apply to future payroll months only. Existing salary rows and payment history are preserved.'),
        ],()async{
          final profile=WindowsEmploymentSalaryProfile.build(
            staffId:staffId,employmentType:employmentType,joiningDate:joining.text,
            contractEndDate:contractEnd.text,basicPaise:StaffPayroll.money(c[0].text),
            allowancePaise:StaffPayroll.money(c[1].text),deductionPaise:StaffPayroll.money(c[2].text),
            incrementType:incrementType,incrementValue:incrementValue.text,
            firstIncrementDate:firstIncrement.text,
          );
          await StaffPayroll.saveStructure(_profile,staffId,basic:StaffPayroll.money(c[0].text),
            allowance:StaffPayroll.money(c[1].text),deduction:StaffPayroll.money(c[2].text),
            employmentProfile:profile,adminPassword:password);
        });
      }finally{
        await Future<void>.delayed(const Duration(milliseconds:250));
        joining.dispose();contractEnd.dispose();incrementValue.dispose();firstIncrement.dispose();
        for(final controller in c)controller.dispose();
      }
    }catch(e){if(mounted)setState(()=>_error='$e');}
  }
  Future<void> _generateMonth() async {
    if(_working)return;
    final month=StaffPayroll.monthKey(_month);
    final password=await _adminAuthorization('Generate Monthly Salary');
    if(password==null||!mounted)return;
    final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text('Generate salary • $month'),
      content:const Text('Create unpaid salary rows using saved salary structures, verified absence and approved elapsed unpaid leave. Missing scans are not deducted. Existing rows are skipped. No payment is recorded. Staff without a structure are skipped.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Generate'))]));
    if(confirmed!=true||!mounted)return;
    setState(()=>_working=true);
    try{
      final result=await StaffPayroll.generateMonth(_profile,month,adminPassword:password);
      if(mounted){
        await _load();
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Created: ${result['created']} • Already exists: ${result['existing']} • Missing structure: ${result['missing']}')));
      }
    }catch(e){if(mounted)setState(()=>_error='$e');}
    finally{if(mounted)setState(()=>_working=false);}
  }
  Future<void> _legacyReview() async{
    try{
      final rows=await StaffPayroll.legacyReview(_profile);
      if(!mounted)return;
      final selected=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Legacy Salary Review'),
        content:SizedBox(width:660,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('${rows.length} records requiring review. Original payment history is retained. No dates, payment IDs or transactions are invented.'),
          for(final row in rows)ListTile(title:Text('${row['name']??row['id']} • ${row['month']??'Unknown month'}'),
            subtitle:Text(row['reviewIssue'].toString()),trailing:row['canNormalize']==true?TextButton(onPressed:()=>Navigator.pop(ctx,row['id'].toString()),child:const Text('Review & normalize')):null),
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
      if(selected==null||!mounted)return;
      final password=await _adminAuthorization('Normalize Verified Legacy Fields');
      if(password==null||!mounted)return;
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Confirm normalization'),
        content:const Text('Confirm that the saved salary amount and status match the original school records. Only derived paise fields are added; no payment is created.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Normalize'))]));
      if(confirmed!=true||!mounted)return;
      await StaffPayroll.normalizeLegacy(_profile,selected,adminPassword:password);
      if(mounted)await _load();
    }catch(e){if(mounted)setState(()=>_error='$e');}
  }
  Future<void> _toggleMonth() async{
    if(_working)return;
    final month=StaffPayroll.monthKey(_month),closed=!_monthClosed;
    try{
      final password=await _adminAuthorization(closed?'Close Payroll Month':'Reopen Payroll Month');
      if(password==null||!mounted)return;
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:Text((closed?'Close ':'Reopen ')+month),
        content:Text(closed?'Block new salary rows, salary edits and corrections for this month. Ordinary payment recording remains available. Cloud acceptance is separate from local save.':'Allow salary changes again. Individual approved salary locks remain in force.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))]));
      if(confirmed!=true||!mounted)return;
      setState(()=>_working=true);
      await StaffPayroll.setMonthClosed(_profile,month,closed:closed,adminPassword:password);
      if(mounted)await _load();
    }catch(e){if(mounted)setState(()=>_error='$e');}
    finally{if(mounted)setState(()=>_working=false);}
  }
  Future<void> _toggleSalaryLock(Map<String,dynamic> row) async {
    try{
      final locked=row['salaryLocked']!=true;
      final password=await _adminAuthorization(locked?'Approve & Lock Salary':'Reopen Salary');
      if(password==null||!mounted)return;
      await StaffPayroll.setSalaryLocked(_profile,row['id'].toString(),locked:locked,adminPassword:password);
      if(mounted)await _load();
    }catch(e){if(mounted)setState(()=>_error='$e');}
  }
  Future<void> _calculatePayroll() async {
    final person = await showDialog<Map<String,dynamic>>(context:context,builder:(ctx){ WindowsAppearance.watch(ctx); return SimpleDialog(title:Text('Select staff to calculate salary'),children:[for(final person in _staff) SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,person),child:Text('${person['name']} • ${person['employeeId']??person['teacherId']??person['id']} • ${person['role']}'))]); });
    if(person != null && mounted) await _salary(person,_monthRows.where((r)=>r['staffId']==person['id']).firstOrNull);
  }
  Future<void> _bulkVerification() async{
    try{
      final batches=await StaffPayroll.bulkVerification(_profile);
      if(!mounted)return;
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Bulk Payment Verification'),
        content:SizedBox(width:650,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('This PC’s durable batches. Verified counts require matching original payment details in a verified record. Missing evidence is not a failed payment. Refresh after school sync.'),
          if(batches.isEmpty)const Text('No bulk payment batches recorded on this PC.'),
          for(final batch in batches.take(50))...[
            const Divider(),
            Text('Batch: '+batch['id'].toString()),
            Text('Local entries: '+(batch['entries'] as List).length.toString()),
            Text('Cloudflare record proof: '+(batch['entries'] as List).where((e)=>e['cloudflareRecordVerified']==true).length.toString()),
            Text('Drive record proof: '+(batch['entries'] as List).where((e)=>e['driveRecordVerified']==true).length.toString()),
            for(final e in (batch['entries'] as List).where((e)=>e['driveRecordVerified']!=true))Text('${e['paymentId']} • Drive not verified'),
          ],
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
    }catch(e){if(mounted)setState(()=>_error='$e');}
  }
  Future<void> _paySelected() async {
    final rows = _monthRows.where((r) => _selected.contains(r['staffId']) && StaffPayroll.paid(r)<StaffPayroll.total(r)).toList();
    if(rows.isEmpty) { setState(() => _error='Select staff with an unpaid salary record first.'); return; }
    if(_working)return;
    final intents=[for(final row in rows) {'id':row['id'],'paymentId':'payment:${SchoolPersonIdentity.newGeneration()}','amountPaise':StaffPayroll.total(row)-StaffPayroll.paid(row)}];
    final total=intents.fold<int>(0,(n,p)=>n+(p['amountPaise'] as int));
    var mode='Cash';
    final date=DateTime.now(),reference=TextEditingController();
    try{
      await _editor('Record Selected Payments • ${rows.length} staff',(setD)=>[
        const Text('Confirm only payments already made. All selected balances will be paid in full. The local save is atomic; cloud backup is verified separately.'),
        for(final row in rows)Text('${row['name']} • ₹${StaffPayroll.format(StaffPayroll.total(row)-StaffPayroll.paid(row))}'),
        Text('Total: ₹${StaffPayroll.format(total)}'),
        DropdownButtonFormField<String>(initialValue:mode,items:['Cash','Bank transfer','UPI','Cheque'].map((m)=>DropdownMenuItem(value:m,child:Text(m))).toList(),onChanged:(v)=>setD(()=>mode=v!)),
        Text('Recorded payment date and time: ${salaryPaymentDate(date)} ${salaryPaymentTime(date)}'),
        TextField(controller:reference,decoration:const InputDecoration(labelText:'Shared payment reference / note')),
      ],() => StaffPayroll.recordBulkPayments(_profile,intents,date:date,mode:mode,reference:reference.text),
        paymentName:'${rows.length} selected staff',paymentAmount:()=> '₹${StaffPayroll.format(total)}');
    }finally{
      await Future<void>.delayed(const Duration(milliseconds:250));
      reference.dispose();
    }
  }
  static const _months=['January','February','March','April','May','June','July','August','September','October','November','December'];
  String get _monthLabel => '${_months[_month.month-1]} ${_month.year}';
  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    final rows=_monthRows;
    var net=rows.fold<int>(0,(v,r)=>v+StaffPayroll.total(r));
    final paid=rows.fold<int>(0,(v,r)=>v+StaffPayroll.paid(r));
    var deductions=rows.fold<int>(0,(v,r)=>v+((r['deductionPaise'] as num?)?.toInt() ?? 0));
    final monthKey = StaffPayroll.monthKey(_month);
    for (final person in _staff) {
      if (rows.any((r) => StaffPayroll._matchesEmployee(r, person))) continue;
      final preset = _structures[person['id']?.toString() ?? ''];
      if (preset == null) continue;
      final raw = WindowsEmploymentSalaryProfile.effectiveBasicPaise(preset, monthKey);
      final basic = raw > 0 ? raw : ((preset['basicPaise'] as num?)?.toInt() ?? 0);
      if (basic <= 0) continue;
      final allow = (preset['allowancePaise'] as num?)?.toInt() ?? 0;
      final ded = (preset['deductionPaise'] as num?)?.toInt() ?? 0;
      net += (basic + allow - ded) < 0 ? 0 : (basic + allow - ded);
      deductions += ded;
    }
    final paidCount=rows.where((r)=>StaffPayroll.paid(r)>=StaffPayroll.total(r)).length;
    bool isPersonPaid(Map<String, dynamic> s) {
      final matches = rows.where((r) => StaffPayroll._matchesEmployee(r, s)).toList();
      return matches.isNotEmpty &&
          matches.every((r) => StaffPayroll.paid(r) >= StaffPayroll.total(r));
    }
    final rolePeople = _staff.where((s){
      final cat = StaffPayroll.displayCategory(s);
      final matchesRole = _role == 'Teacher' ? cat == 'Teacher' : cat != 'Teacher';
      return matchesRole && '${s['name']} ${s['employeeId']} ${s['id']} ${s['designation']}'.toLowerCase().contains(_search.toLowerCase());
    }).toList();
    final availableCount = rolePeople.where((s) => !isPersonPaid(s)).length;
    final paidListCount = rolePeople.length - availableCount;
    final people = rolePeople.where((s) => _paymentFilter == 'Paid' ? isPersonPaid(s) : !isPersonPaid(s)).toList();
    final teacherCount = _staff.where((s) => StaffPayroll.displayCategory(s) == 'Teacher').length;
    final otherStaffCount = _staff.length - teacherCount;
    final dark=Theme.of(context);
    return Theme(data:dark,child:Scaffold(appBar:AppBar(
      backgroundColor:WindowsAppearance.resolve(const Color(0xff0c233e)),
      automaticallyImplyLeading: windowsAdminLeadingButton(context) == null,
      leadingWidth: windowsAdminLeadingButton(context) != null ? 64 : null,
      leading: windowsAdminLeadingButton(context),
      title: Row(children:[Icon(Icons.account_balance_wallet,color: WindowsAppearance.primary),SizedBox(width:14),
        Expanded(child: Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Staff Salary',overflow: TextOverflow.ellipsis,style:TextStyle(fontFamily: 'Segoe UI', fontSize:22,fontWeight:FontWeight.bold)),
          Text('Monthly payroll for teachers, office staff & workers.',overflow: TextOverflow.ellipsis,style:TextStyle(fontFamily: 'Segoe UI', fontSize:12,color:WindowsAppearance.foreground(Colors.white70)))]))]),
      actions:[
        IconButton(tooltip:'Previous month',onPressed:()=>_changeMonth(DateTime(_month.year,_month.month-1)),icon:const Icon(Icons.chevron_left)),
        OutlinedButton.icon(icon:const Icon(Icons.calendar_month, size: 16),label:Text(_monthLabel),onPressed:() async {
          final day=await showDatePicker(context:context,initialDate:_month,firstDate:DateTime(2000),lastDate:DateTime(2100));
          if(day!=null&&mounted)_changeMonth(day);
        }),
        IconButton(tooltip:'Next month',onPressed:()=>_changeMonth(DateTime(_month.year,_month.month+1)),icon:const Icon(Icons.chevron_right)),
        const SizedBox(width: 6),
        PopupMenuButton<String>(
          tooltip: 'More actions',
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (v) {
            if (v == 'close' && !_working) _toggleMonth();
            if (v == 'history') _history();
            if (v == 'csv' && !_working) _output(csv: true);
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'close', enabled: !_working, child: Text(_monthClosed ? 'Reopen Month' : 'Close Month')),
            const PopupMenuItem(value: 'history', child: Text('Payment History')),
            PopupMenuItem(value: 'csv', enabled: !_working, child: const Text('Export CSV')),
          ],
        ),
        IconButton(tooltip:'Refresh',onPressed:_load,icon:const Icon(Icons.refresh)),
        const SizedBox(width: 6),
      ]),
      body:_loading ? Center(child:CircularProgressIndicator()) : LayoutBuilder(builder:(context,constraints){ WindowsAppearance.watch(context); return
        ListView(padding:const EdgeInsets.all(20),children:[
          Wrap(spacing:12,runSpacing:12,children:[
            _metric('Total Staff','${_staff.length}',WindowsAppearance.primary,Icons.groups_outlined,'$teacherCount Teachers • $otherStaffCount Staff'),
            _metric('Net Payroll','₹${StaffPayroll.format(net)}',WindowsAppearance.primary,Icons.currency_rupee,'Gross ₹${StaffPayroll.format(net+deductions)} • Ded ₹${StaffPayroll.format(deductions)}'),
            _metric('Paid','₹${StaffPayroll.format(paid)}',Colors.green,Icons.check_circle_outline,'$paidCount staff paid'),
            _metric('Pending','₹${StaffPayroll.format(net-paid)}',Colors.orange,Icons.hourglass_empty,'Remaining balance'),
          ]),SizedBox(height:16),
          if(_monthClosed) const Text('Payroll month closed • salary changes blocked • payments still allowed'),
          if(!_local) Padding(padding:EdgeInsets.all(12),child:Text('Salary changes require durable school storage. The app will enable protected storage for this school before saving; if that fails no payment is recorded.')),
          if(_error!=null) Padding(padding:const EdgeInsets.all(12),child:Text(_error!,style:TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent)))),
          SizedBox(height:16),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: WindowsAppearance.background(const Color(0xFF131A26)),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.18)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final tab in [('Teacher', 'Teachers ($teacherCount)'), ('Other', 'Other Office Staff ($otherStaffCount)')])
                      InkWell(
                        borderRadius: BorderRadius.circular(7),
                        onTap: () => setState(() => _role = tab.$1),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(7),
                            gradient: _role == tab.$1
                                ? const LinearGradient(colors: [Color(0xFF744032), Color(0xFF582F24)])
                                : null,
                          ),
                          child: Text(
                            tab.$2,
                            style: TextStyle(
                              fontFamily: 'Segoe UI',
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: _role == tab.$1
                                  ? const Color(0xFFFFF6F3)
                                  : WindowsAppearance.foreground(Colors.white60),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: WindowsAppearance.background(const Color(0xFF131A26)),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.18)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final f in [('Available', 'Available ($availableCount)'), ('Paid', 'Paid ($paidListCount)')])
                      InkWell(
                        borderRadius: BorderRadius.circular(7),
                        onTap: () => setState(() => _paymentFilter = f.$1),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(7),
                            color: _paymentFilter == f.$1
                                ? (f.$1 == 'Paid' ? const Color(0xFF14312B) : const Color(0xFF1D3557))
                                : null,
                          ),
                          child: Text(
                            f.$2,
                            style: TextStyle(
                              fontFamily: 'Segoe UI',
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: _paymentFilter == f.$1
                                  ? (f.$1 == 'Paid' ? const Color(0xFF00D9A5) : Colors.white)
                                  : WindowsAppearance.foreground(Colors.white60),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const Spacer(),
              SizedBox(
                width: 280,
                child: TextField(
                  onChanged: (v) => _searchDebouncer.run(() {
                    if (mounted) setState(() => _search = v);
                  }),
                  decoration: const InputDecoration(
                    hintText: 'Search staff...',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if(people.isEmpty) Padding(padding:const EdgeInsets.all(30),child:Text(_paymentFilter == 'Paid' ? 'No paid staff for this month yet.' : 'All staff for this category have been paid for this month.')),
          Container(
            width: double.infinity,
            decoration:BoxDecoration(
              color:WindowsAppearance.background(const Color(0xFF131A26)),
              borderRadius:BorderRadius.circular(14),
              border:Border.all(color:WindowsAppearance.outline(Colors.white).withValues(alpha:0.22)),
            ),
            clipBehavior:Clip.antiAlias,
            child:LayoutBuilder(
              builder:(context, box)=>SingleChildScrollView(
                scrollDirection:Axis.horizontal,
                child:ConstrainedBox(
                  constraints:BoxConstraints(minWidth:box.maxWidth),
                  child:DataTable(
                    showCheckboxColumn:false,
                    headingRowColor:WidgetStateProperty.all(WindowsAppearance.resolve(const Color(0xff141c2a))),
                    columnSpacing:18,dataRowMinHeight:64,dataRowMaxHeight:72,
                    columns:[for(final label in ['Staff Member','Attendance (30d)','Gross Pay','Deductions','Net Salary','Status','Action'])DataColumn(label:Text(label))],
                    rows:[for(final person in people)_tableRow(person,rows)],
                  ),
                ),
              ),
            ),
          ),
        ]); })));
  }
  Widget _metric(String label,String value,Color color,IconData icon,String detail)=>SizedBox(width:265,child:Container(
    padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:color.withValues(alpha:.10),border:Border.all(color:color.withValues(alpha:.32)),borderRadius:BorderRadius.circular(14)),
    child:Row(children:[CircleAvatar(backgroundColor:color.withValues(alpha:.6),child:Icon(icon,color:WindowsAppearance.onColor(color.withValues(alpha:.6)))),SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(label,style: TextStyle(fontFamily: 'Segoe UI', fontSize:12,color:WindowsAppearance.foreground(Colors.white70))),SizedBox(height:8),FittedBox(child:Text(value,style:TextStyle(fontFamily: 'Segoe UI', fontSize:22,fontWeight:FontWeight.bold))),SizedBox(height:8),Text(detail,style: TextStyle(fontFamily: 'Segoe UI', fontSize:10,color:WindowsAppearance.foreground(Colors.white54)))]))])));
  Widget _monthSummary(int net,int paid,int deductions,int count,int total)=>Card(child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('$_monthLabel Summary',style:TextStyle(fontFamily: 'Segoe UI', fontSize:18,fontWeight:FontWeight.bold)),SizedBox(height:20),
    Center(child:SizedBox(width:110,height:110,child:Stack(alignment:Alignment.center,children:[
      SizedBox.expand(child:CircularProgressIndicator(value:net==0?0:paid/net,strokeWidth:14,backgroundColor: WindowsAppearance.background(Colors.orange),color: WindowsAppearance.foreground(Colors.cyan))),Text('$total\nSalary records',textAlign:TextAlign.center)]))),
    SizedBox(height:24),Text('Paid staff: $count'),const Divider(),Text('Gross Salary: ₹${StaffPayroll.format(net+deductions)}'),
    SizedBox(height:10),Text('Total Deductions: ₹${StaffPayroll.format(deductions)}'),const Divider(),Text('Net Payable: ₹${StaffPayroll.format(net)}'),
    SizedBox(height:10),Text('Paid Amount: ₹${StaffPayroll.format(paid)}',style:TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.greenAccent))),
    SizedBox(height:10),Text('Pending Amount: ₹${StaffPayroll.format(net-paid)}',style:TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.orangeAccent))),
  ])));
  Future<void> _showSlipModal(Map<String, dynamic> row) async {
    final basicPaise = ((row['approvedBasePaise'] ?? row['basicPaise']) as num?)?.toInt() ?? 0;
    final bonusPaise = (((row['allowancePaise'] as num?)?.toInt() ?? 0) +
        ((row['additionalAllowancePaise'] as num?)?.toInt() ?? 0) +
        ((row['bonusPaise'] as num?)?.toInt() ?? 0) +
        ((row['overtimePaise'] as num?)?.toInt() ?? 0));
    final dedPaise = (row['deductionPaise'] as num?)?.toInt() ?? 0;
    final netPaise = StaffPayroll.total(row);
    final isCorrected = (row['paymentCorrections'] as List?)?.isNotEmpty == true;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: WindowsAppearance.background(const Color(0xFF172030)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Expanded(child: Text('Salary Payment Slip')),
            if (isCorrected)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.lightBlueAccent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.lightBlueAccent.withValues(alpha: 0.38)),
                ),
                child: const Text('Salary Corrected', style: TextStyle(fontSize: 11, color: Colors.lightBlueAccent)),
              ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: WindowsAppearance.background(const Color(0xFF0F1622)),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.18)),
                ),
                child: Column(
                  children: [
                    _slipRow('Staff', '${row['name'] ?? ''} (${row['role'] ?? ''})', bold: true),
                    _slipRow('Month', _monthLabel),
                    _slipRow('Base Salary (30d)', '₹${StaffPayroll.format(basicPaise)}'),
                    _slipRow('Bonus / Allowances', '+₹${StaffPayroll.format(bonusPaise)}'),
                    _slipRow('Deductions', '-₹${StaffPayroll.format(dedPaise)}'),
                    const Divider(),
                    _slipRow('Net Paid', '₹${StaffPayroll.format(netPaise)}', highlight: true),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '✓ Synced to Teacher / Staff Android App',
                style: TextStyle(fontSize: 12, color: Color(0xFF2DD4BF)),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              _output(row: row);
            },
            icon: const Icon(Icons.print_outlined, size: 16),
            label: const Text('Print Payment Slip'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Widget _slipRow(String label, String value, {bool bold = false, bool highlight = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: TextStyle(color: WindowsAppearance.foreground(Colors.white60), fontSize: 13)),
            Text(
              value,
              style: TextStyle(
                fontSize: highlight ? 16 : 13,
                fontWeight: (bold || highlight) ? FontWeight.w800 : FontWeight.w600,
                color: highlight ? const Color(0xFF4ADE80) : WindowsAppearance.foreground(Colors.white),
              ),
            ),
          ],
        ),
      );

  Future<void> _payPreset(Map<String, dynamic> person, Map<String, dynamic> preset) async {
    if (_working || _monthClosed) return;
    final month = StaffPayroll.monthKey(_month);
    final effective = WindowsEmploymentSalaryProfile.effectiveBasicPaise(preset, month);
    final basic = effective > 0 ? effective : ((preset['basicPaise'] as num?)?.toInt() ?? 0);
    if (basic <= 0) {
      await _salary(person, null);
      return;
    }
    final allow = (preset['allowancePaise'] as num?)?.toInt() ?? 0;
    final ded = (preset['deductionPaise'] as num?)?.toInt() ?? 0;
    final draftRow = <String, dynamic>{
      'id': '',
      'isDraftPreset': true,
      'staffId': person['id']?.toString() ?? '',
      'name': person['name']?.toString() ?? '',
      'role': StaffPayroll.displayCategory(person),
      'month': month,
      'basicPaise': basic,
      'allowancePaise': allow,
      'bonusPaise': 0,
      'overtimePaise': 0,
      'deductionPaise': ded,
      'paidPaise': 0,
    };
    await _payment(draftRow);
  }

  DataRow _tableRow(Map<String,dynamic> person,List<Map<String,dynamic>> rows) {
    final row=rows.where((r)=>StaffPayroll._matchesEmployee(r,person)).firstOrNull;
    final monthKey = StaffPayroll.monthKey(_month);
    final preset = row == null ? _structures[person['id']?.toString() ?? ''] : null;
    final presetBasicRaw = preset == null ? 0 : WindowsEmploymentSalaryProfile.effectiveBasicPaise(preset, monthKey);
    final presetBasic = presetBasicRaw > 0 ? presetBasicRaw : ((preset?['basicPaise'] as num?)?.toInt() ?? 0);
    final hasPreset = row == null && preset != null && presetBasic > 0;
    final presetAllow = hasPreset ? ((preset['allowancePaise'] as num?)?.toInt() ?? 0) : 0;
    final presetDed = hasPreset ? ((preset['deductionPaise'] as num?)?.toInt() ?? 0) : 0;
    final presetNet = hasPreset ? ((presetBasic + presetAllow - presetDed) < 0 ? 0 : (presetBasic + presetAllow - presetDed)) : 0;

    String amountVal(int paise)=>(row==null && !hasPreset)?'—':'₹${StaffPayroll.format(paise)}';
    final basicPaise=row!=null?((row['approvedBasePaise']??row['basicPaise']) as num?)?.toInt()??0:(hasPreset?presetBasic:0);
    final allowancesPaise=row!=null?(((row['allowancePaise'] as num?)?.toInt()??0)+((row['additionalAllowancePaise'] as num?)?.toInt()??0)+((row['bonusPaise'] as num?)?.toInt()??0)+((row['overtimePaise'] as num?)?.toInt()??0)):(hasPreset?presetAllow:0);
    final grossPaise=basicPaise+allowancesPaise;
    final deductionPaise=row!=null?(row['deductionPaise'] as num?)?.toInt()??0:(hasPreset?presetDed:0);
    final netPaise=row!=null?StaffPayroll.total(row):(hasPreset?presetNet:0);
    final status=row?['status']?.toString()??(hasPreset?'Pending':'Not set');
    final isCorrected=((row?['paymentCorrections'] as List?)?.isNotEmpty==true);
    final color=status=='Paid'?Colors.green:Colors.orange;
    final canPay=row!=null&&row['salaryLocked']!=true&&StaffPayroll.paid(row)<StaffPayroll.total(row);
    final cat=StaffPayroll.displayCategory(person);
    final desig=OtherStaffDirectory.suggestedDesignation(person);
    final roleLine=(desig.isNotEmpty&&desig.toLowerCase()!=cat.toLowerCase())?'$cat • $desig':cat;
    return DataRow(cells:[
      DataCell(Row(mainAxisSize:MainAxisSize.min,children:[
        Container(
          width:36,height:36,
          padding:const EdgeInsets.all(1.5),
          decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:WindowsAppearance.primary.withValues(alpha:.65),width:1.4)),
          child:ClipOval(child:(person['photoUrl']?.toString().trim().isNotEmpty??false)
            ? schoolNetworkImage(person['photoUrl'].toString().trim(),width:34,height:34,fit:BoxFit.cover)
            : Container(color:WindowsAppearance.primary.withValues(alpha:.16),child:Icon(Icons.person,size:18,color:WindowsAppearance.primary))),
        ),
        const SizedBox(width:12),
        Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(person['name'].toString(),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontFamily:'Segoe UI',fontWeight:FontWeight.bold)),
          Text(roleLine,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontFamily:'Segoe UI',fontSize:11,color:WindowsAppearance.foreground(Colors.white54))),
        ]),
      ])),
      DataCell(Tooltip(message:'Read-only verified attendance summary. Missing scans are not treated as absence.',child:Text(row?['attendanceSummary']?.toString() ?? _attendanceSummaryByStaff[person['id']?.toString() ?? ''] ?? '—',maxLines:1))),
      DataCell(Text(amountVal(grossPaise))),DataCell(Text(amountVal(deductionPaise))),DataCell(Text((row==null && !hasPreset)?'—':'₹${StaffPayroll.format(netPaise)}',style:const TextStyle(fontWeight:FontWeight.bold))),
      DataCell(Row(mainAxisSize:MainAxisSize.min,children:[
        Chip(label:Text(row?['salaryLocked']==true?'$status • Locked':status),backgroundColor:color.withValues(alpha:.2)),
        if(isCorrected)...[const SizedBox(width:6),Chip(label:const Text('Salary Corrected',style:TextStyle(fontSize:10.5)),backgroundColor:Colors.lightBlueAccent.withValues(alpha:.18))],
      ])),
      DataCell(Row(mainAxisSize:MainAxisSize.min,children:[
        if(hasPreset)
          FilledButton.tonal(
            onPressed:(_working||_monthClosed)?null:()=>_payPreset(person,preset),
            child:const Text('Pay Now'),
          )
        else if(row==null)
          FilledButton.tonal(
            onPressed:_monthClosed?null:()=>_salary(person,null),
            child:const Text('Set Salary'),
          )
        else if(canPay)
          FilledButton.tonal(
            onPressed:_working?null:()=>_payment(row),
            child:const Text('Pay Now'),
          )
        else
          OutlinedButton(
            onPressed:_working?null:()=>_showSlipModal(row),
            child:const Text('View Slip'),
          ),
        const SizedBox(width:4),
        PopupMenuButton<String>(
          tooltip: 'Staff Actions',
          icon: const Icon(Icons.more_vert_rounded, size: 19),
          enabled: !_working,
          onSelected: (value) {
            if (value == 'edit') _salary(person, row);
            if (value == 'correct' && row != null) _correctPayment(row);
            if (value == 'reverse' && row != null) _correctPayment(row, reverse: true);
            if (value == 'structure') _editStructure(person);
            if (value == 'advance') _advance(person);
            if (value == 'history') _history(row ?? {'staffId': person['id'], 'name': person['name'], 'teacherId': person['teacherId']});
            if (value == 'lock' && row != null) _toggleSalaryLock(row);
            if (value == 'print' && row != null) _output(row: row);
          },
          itemBuilder: (_) => [
            if (!_monthClosed && (row == null || (row['salaryLocked'] != true && StaffPayroll.paid(row) == 0)))
              PopupMenuItem(value: 'edit', child: Text(row == null ? 'Set Salary' : 'Edit Salary')),
            if (!_monthClosed && row != null && StaffPayroll.paid(row) > 0) ...[
              const PopupMenuItem(value: 'correct', child: Text('Correction Payment')),
              const PopupMenuItem(value: 'reverse', child: Text('Reverse Payment')),
            ],
            const PopupMenuItem(value: 'structure', child: Text('Employment & Structure')),
            const PopupMenuItem(value: 'advance', child: Text('Advance / Loan Ledger')),
            const PopupMenuItem(value: 'history', child: Text('Payment History')),
            if (row != null)
              PopupMenuItem(value: 'lock', child: Text(row['salaryLocked'] == true ? 'Unlock Salary' : 'Approve & Lock Salary')),
            if (row != null)
              const PopupMenuItem(value: 'print', child: Text('Print Payslip')),
          ],
        ),
      ])),
    ]);
  }
}
