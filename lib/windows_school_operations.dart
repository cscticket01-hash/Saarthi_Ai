import 'windows_support_history.dart';
import 'cloud_transfer_status.dart';
import 'windows_sync_engine.dart';
import 'attendance_schedule.dart';
import 'windows_class_teacher_assignment.dart';
import 'windows_attendance_report.dart';
import 'windows_staff_payroll.dart' show StaffPayroll;
import 'windows_save_pdf.dart';
import 'windows_receipt_print_dialog.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:flutter/services.dart' show rootBundle;
import 'windows_firebase_sync.dart';
import 'dart:io' show Platform;
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart' as support_files;
import 'package:image/image.dart' as support_image;
import 'notice_time.dart';
import 'windows_appearance.dart';
import 'promotion_session_policy.dart';
import 'windows_admin_security.dart';
import 'windows_connect/central_school_cloud.dart';
import 'windows_connect/managed_school_session.dart';
import 'windows_ui_localization.dart';

import 'dart:convert';
import 'dart:async';
import 'windows_developer_notifications.dart';

import 'package:flutter/material.dart' hide Text, InputDecoration;
import 'package:crypto/crypto.dart';

import 'windows_local_firestore.dart';
import 'windows_local_auth.dart';
import 'windows_backend_bridge.dart';
import 'windows_connection_center.dart';
import 'windows_platform_client.dart';
import 'windows_school_identity.dart';
import 'windows_local_settings.dart';

String schoolDateKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class SchoolAttendanceOverview extends StatefulWidget {
  const SchoolAttendanceOverview({super.key});
  @override
  State<SchoolAttendanceOverview> createState() =>
      _SchoolAttendanceOverviewState();
}

class _SchoolAttendanceOverviewState extends State<SchoolAttendanceOverview> {
  late final String _profileId;
  DateTime _day = DateTime.parse(attendanceDay(DateTime.now()));
  String _role = 'student';
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _records = [];
  Map<String, dynamic> _calendar = {};
  List<int> _closedWeekdays = [0];
  final _attendanceSubscriptions = <StreamSubscription<void>>[];
  Timer? _attendanceReload, _classReceiptTimer;
  List<Map<String,dynamic>> _pendingClassRecords = [];
  String? _pendingClassDay, _pendingClassError;
  bool _pendingClassLoading=false, _pendingClassAvailable=false;
  int _loadGeneration = 0;
  bool _calendarSaving = false, _scheduleSaving = false, _weekSaving = false;
  String _search = '';
  String _period = 'day', _classFilter = '', _sectionFilter = '', _statusFilter = '', _personFilter = '';
  int _pageIndex = 0;
  static const _pageSize = 50;
  bool _exporting = false, _studentLeaveSaving = false;
  bool _studentLeaveReady = false;
  bool _absenceSaving = false, _correctionSaving = false;
  List<Map<String,dynamic>> _studentLeaveRequests = [];
  Map<String,dynamic>? _syncStatus;
  bool _syncStatusLoading = false;
  String? _syncStatusError;
  List<Map<String, dynamic>> _roster = [];
  bool _rosterReady = false;
  bool _leaveReady = false;
  bool get _todayView => _period == 'day' && schoolDateKey(_day) == attendanceDay(DateTime.now());
  bool get _sameProfile => FirebaseFirestore.instance.activeProfileId == _profileId;
  bool get _schoolOpen => _calendar['isOpen'] is bool
      ? _calendar['isOpen'] as bool
      : !_closedWeekdays.contains(_day.weekday % 7);
  @override
  void initState() {
    super.initState();
    final db = FirebaseFirestore.instance;
    _profileId = db.activeProfileId;
    for (final collection in ['attendance_records', 'school_calendar', 'school_settings', 'students_directory', 'teachers_directory']) {
      _attendanceSubscriptions.add(db.watchCollectionChanges(collection).listen((_) {
        if (!mounted || !_sameProfile) return;
        _attendanceReload?.cancel();
        _attendanceReload = Timer(const Duration(milliseconds: 60), () {
          if (mounted && _sameProfile) unawaited(_load());
        });
      }));
    }
    _load();
    // This is a read-only, page-local receipt poll, not another sync engine.
    // No full attendance history download and no new local outbound writes.
    _classReceiptTimer=Timer.periodic(const Duration(seconds:20), (_){
      if(mounted&&_sameProfile&&_role=='student'&&_todayView&&!_loading)unawaited(_refreshPendingClasses());
    });
  }

  @override
  void dispose() {
    _classReceiptTimer?.cancel();
    _attendanceReload?.cancel();
    for (final subscription in _attendanceSubscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted || !_sameProfile) return;
    final generation = ++_loadGeneration;
    setState(() { _loading = true; _error = null; });
    final day = _day, role = _role, period = _period;
    final now = DateTime.now();
    bool current() => mounted && _sameProfile && generation == _loadGeneration;
    try {
      final db = FirebaseFirestore.instance;
      final first = period == 'year' ? DateTime(day.year)
          : period == 'month' ? DateTime(day.year,day.month) : day;
      final next = period == 'year' ? DateTime(day.year+1)
          : period == 'month' ? DateTime(day.year,day.month+1)
          : DateTime(day.year,day.month,day.day+1);
      final records = await db.readAttendanceRange(role,schoolDateKey(first),schoolDateKey(next));
      if (!current()) return;
      final calendar = await FirebaseFirestore.instance
          .collection('school_calendar')
          .doc(schoolDateKey(day))
          .get();
      if (!current()) return;
      final config = await FirebaseFirestore.instance.collection('school_settings').doc('calendar').get();
      final closed = config.data()?['closedWeekdays'] ?? [0];
      if (closed is! List || closed.any((v) => v is! int || v < 0 || v > 6)) {
        throw StateError('School calendar settings require review.');
      }
      if (!current()) return;
      final roster = <Map<String, dynamic>>[];
      var leaveReady = false;
      var studentLeaveReady = false;
      final studentLeaveRequests = <Map<String,dynamic>>[];
      final todayView = period == 'day' && schoolDateKey(day) == attendanceDay(now);
      if (todayView && (role == 'student' || role == 'teacher')) {
        final directory = await db.collection(role == 'student' ? 'students_directory' : 'teachers_directory').get();
        if (!current()) return;
        for (final d in directory.docs) {
          final p = d.data();
          if (p['_syncDeleted'] == true || p['active'] == false || p['inactive'] == true) continue;
          final stable = p['mobileStableId']?.toString().trim() ?? '';
          roster.add({
            'personId': stable.isEmpty ? d.id : stable, 'documentId': d.id,
            'name': p['name'] ?? p['studentName'] ?? p['teacherName'] ?? d.id,
            'studentClass': p['class'] ?? p['studentClass'],
            'section': p['section'], 'rollNo': p['rollNo'],
            'displayId': p['uid'] ?? p['studentUid'] ?? p['teacherId'] ?? d.id,
            'date': schoolDateKey(day), 'role': role, '_localUnrecorded': true,
          });
        }
      }
      if (todayView && (role == 'office_staff' || role == 'other_staff')) {
        final directory = await db.collection('school_settings').doc('staff_payroll_directory').get();
        if (!current()) return;
        final people = (directory.data()?['staff'] as List? ?? []).whereType<Map>()
            .map((row) => Map<String,dynamic>.from(row));
        for (final person in people) {
          final office = person['role'] == 'Office staff';
          final other = const ['Other staff','Driver','Guard','Support staff','Other'].contains(person['role']);
          if (person['active'] == false || (role == 'office_staff' ? !office : !other)) continue;
          final stable = person['mobileStableId']?.toString().trim() ?? '';
          roster.add({
            'personId': stable, 'documentId': person['id'],
            'name': person['name'] ?? person['employeeId'] ?? person['id'],
            'employeeId': person['employeeId'], 'designation': person['designation'],
            'displayId': person['employeeId'] ?? person['id'],
            'date': schoolDateKey(day), 'role': role, '_localUnrecorded': true,
          });
        }
      }
      if (role == 'student') {
        // Index once rather than scanning every pupil for each leave request.
        final rosterByPerson=<String,List<Map<String,dynamic>>>{};
        for(final person in roster){
          final id=attendanceReportIdentity(person);
          if(id.isNotEmpty)(rosterByPerson[id]??=<Map<String,dynamic>>[]).add(person);
        }
        final leaveDocs = await db.collection('school_settings')
            .where('requestType', isEqualTo: 'student_leave').get();
        if (!current()) return;
        for (final d in leaveDocs.docs) {
          final row = d.data();
          if (row['_syncDeleted'] == true || row['requestType'] != 'student_leave') continue;
          final request = {...row, 'id':d.id};
          studentLeaveRequests.add(request);
          if (todayView && row['personId'] is String &&
              row['startDate'] is String && row['endDate'] is String &&
              row['startDate'].toString().compareTo(schoolDateKey(day)) <= 0 &&
              row['endDate'].toString().compareTo(schoolDateKey(day)) >= 0) {
            final person=rosterByPerson[row['personId']];
            if(person!=null&&person.length==1){
              if (row['status'] == 'approved') person.single['_approvedLeave'] = 'approved';
              else if (row['status'] == 'pending') person.single['_leaveReview'] = true;
            }
          }
        }
        studentLeaveRequests.sort((a,b) =>
          _timestampMillis(b['submittedAt']).compareTo(_timestampMillis(a['submittedAt'])));
        studentLeaveReady = true;
      }
      if (todayView && role != 'student') {
        final month = schoolDateKey(day).substring(0,7);
        // Reuse the approved payroll decision history; never infer unpaid leave from missing scans.
        final decisions = await db.collection('school_settings').where('month', isEqualTo: month).get();
        if (!current()) return;
        final byId = {for (final d in decisions.docs) d.id: d.data()};
        for (final p in roster) {
          final staffId = role == 'teacher' ? 'teacher:${p['documentId']}' : p['documentId'].toString();
          final row = byId[StaffPayroll.leaveId(staffId,month)];
          if (row == null) continue;
          try {
            if (row['staffId'] != staffId || row['month'] != month || row['events'] is! List || row['_syncDeleted'] == true) {
              throw StateError('Leave identity needs review.');
            }
            final leave = StaffPayroll.effectiveLeave(month,row['events'] as List)[schoolDateKey(day)];
            if (leave == 'paid' || leave == 'unpaid') p['_approvedLeave'] = leave;
          } catch (_) { p['_leaveReview'] = true; }
        }
        leaveReady = true;
      }
      if (current())
        setState(() {
          _leaveReady = leaveReady;
          _studentLeaveReady = studentLeaveReady;
          _studentLeaveRequests = studentLeaveRequests;
          _roster = roster;
          _rosterReady = todayView;
          _records = records.where(
                (d) => attendanceReportIncludes(d['date'], day, period, now) &&
                    d['role'] == role && d['_syncDeleted'] != true,
              )
              .toList();
          _calendar = calendar.data() ?? {};
          _closedWeekdays = List<int>.from(closed);
          // Live record refresh must not send the operator back to page one.
          _error = null;
        });
      if(current()&&role=='student'&&todayView)unawaited(_refreshPendingClasses());
    } catch (e) {
      if (current()) setState(() => _error = '$e');
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _refreshPendingClasses() async {
    if(_pendingClassLoading||!mounted||!_sameProfile||_role!='student'||!_todayView)return;
    final db=FirebaseFirestore.instance,school=db.activeProfileIdentity['schoolSyncId']?.toString()??'';
    if(!RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(school))return;
    final day=schoolDateKey(_day),profile=_profileId;
    bool current()=>mounted&&_sameProfile&&db.activeProfileId==profile&&
      db.activeProfileIdentity['schoolSyncId']==school&&_role=='student'&&_todayView&&schoolDateKey(_day)==day;
    final classes=_roster.map((r)=>_value(r,'studentClass'))
      .where((c)=>RegExp(r'^Class (?:[1-9]|1[0-2])$').hasMatch(c)).map((c)=>c.substring(6)).toSet().toList();
    if(classes.isEmpty)return;
    setState(()=>_pendingClassLoading=true);
    try{
      final rows=<Map<String,dynamic>>[],seen=<String>{};
      final completed=<String,String>{};
      for(var start=0;start<classes.length;start+=4){
        if(!current())return;
        final chunk=classes.skip(start).take(4).toList();
        final result=await ManagedSchoolSession.callForSchool(school,'managed/attendance/classPending',{
          'day':day,'classes':chunk,
        });
        if(!current())return;
        if(result['success']!=true||result['schoolId']!=school||result['day']!=day||
          result['classes'] is! List||!(result['classes'] as List).every(chunk.contains)||
          (result['classes'] as List).length!=chunk.length||result['rows'] is! List||
          result['available'] is! bool)throw StateError('Class receipt response could not be verified.');
        if(result['available']==true){
          final receipts=result['receipts'];
          if(receipts is! List||receipts.length!=chunk.length)throw StateError('Incomplete class receipt inventory.');
          final receiptClasses=<String>{};
          for(final receipt in receipts){
            if(receipt is! Map||receipt['classId'] is! String||
              !chunk.contains(receipt['classId'])||!receiptClasses.add(receipt['classId'] as String)||
              !['notSubmitted','staging','pending','processing','retry','needsAttention','completed'].contains(receipt['state']))
              throw StateError('Class receipt inventory mismatch.');
            if(receipt['state']=='completed'){
              final op=sha256.convert(utf8.encode(jsonEncode([school,'teacher','class:${receipt['classId']}',day,'class']))).toString();
              if(receipt['operationId']!=op||!RegExp(r'^[a-f0-9]{64}$').hasMatch(receipt['submissionHash']?.toString()??''))
                throw StateError('Class completion identity mismatch.');
              completed[op]=receipt['submissionHash'] as String;
            }
          }
        }else if(_pendingClassRecords.isNotEmpty){
          throw StateError('Cloudflare class receipts unavailable.');
        }
        final values=result['rows'] as List;
        if(values.length>chunk.length*500)throw StateError('Class receipt response exceeds its limit.');
        for(final value in values){
          if(value is! Map||value['schoolId']!=school||value['role']!='student'||value['date']!=day||
            value['source']!='CLASS_TEACHER'||!['present','absent','leave'].contains(value['attendanceStatus'])||
            !['pending','retry','processing','needsAttention'].contains(value['cloudflareState'])||
            value['personId'] is! String||(value['personId'] as String).isEmpty||
            value['documentId'] is! String||value['cloudflareAcceptedAt'] is! num)
            throw StateError('Class receipt row could not be verified.');
          final cls=value['studentClass']?.toString()??'';
          if(!chunk.any((c)=>cls=='Class $c'))throw StateError('Foreign class receipt.');
          final op=sha256.convert(utf8.encode(jsonEncode([school,'teacher','class:${cls.substring(6)}',day,'class']))).toString();
          if(value['classOperationId']!=op||!RegExp(r'^[a-f0-9]{64}$').hasMatch(value['classSubmissionHash']?.toString()??'')||
              !seen.add(value['personId'] as String))throw StateError('Duplicate or mismatched class receipt.');
          rows.add({...Map<String,dynamic>.from(value),'_cloudflarePending':true});
        }
      }
      if(!current())return;
      // Preserve a previously verified view during the short handover from
      // a purged Cloudflare payload to the local Drive-backed record.
      if(_pendingClassDay==day){
        final localIds=_records.map(attendanceReportIdentity).toSet();
        for(final prior in _pendingClassRecords){
          final op=prior['classOperationId']?.toString()??'',id=attendanceReportIdentity(prior);
          if(completed[op]!=null&&completed[op]==prior['classSubmissionHash']&&
            !localIds.contains(id)&&seen.add(id)){
            rows.add({...prior,'cloudflareState':'completed'});
          }
        }
      }
      setState((){
        _pendingClassDay=day;
        _pendingClassRecords=rows;
        _pendingClassAvailable=result['available']==true;
        _pendingClassError=null;
      });
    }catch(error){
      if(current()){
        final detail=error.toString()
          .replaceFirst(RegExp(r'^(Bad state: |Exception: )'),'')
          .replaceAll(RegExp(r'https?://\S+'),'[school server]');
        final safe=detail.length>180?detail.substring(0,180):detail;
        setState(()=>_pendingClassError=detail.isEmpty
          ?'Class receipt refresh unavailable. Local school records retained.'
          :'Class receipt refresh failed: $safe');
      }
    }finally{
      _pendingClassLoading=false;
      if(mounted&&_sameProfile)setState((){});
    }
  }

  Future<bool> _authorizeAttendanceSetting(String target) async {
    if (!mounted || !_sameProfile) return false;
    // Reuse the independent, school-bound Admin Password, not the App Lock.
    final token = await requestWindowsAdminApproval(context,
        scope: 'protected-settings', target: target);
    if (token == null || !mounted || !_sameProfile) return false;
    await WindowsAdminSecurity.consumeApproval(token: token,
        scope: 'protected-settings', target: target);
    return mounted && _sameProfile;
  }

  Future<void> _showAttendanceAuditHistory(Map<String,dynamic> row) async {
    final events=(row['auditHistory'] as List? ?? []).whereType<Map>()
        .map((v)=>Map<String,dynamic>.from(v)).toList();
    if(!mounted)return;
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
      title:Text('Attendance audit • ${row['name'] ?? 'Person'}'),
      content:SizedBox(width:520,child:events.isEmpty
        ? const Text('No correction or verification events are recorded.')
        : SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
            for(final event in events.reversed)
              ListTile(dense:true,title:Text(event['action']?.toString() ?? 'Updated'),
                subtitle:Text([
                  if((event['by']??'').toString().isNotEmpty) 'By: ${event['by']}',
                  if((event['reason']??'').toString().isNotEmpty) 'Reason: ${event['reason']}',
                  if(event['previousStatus']!=null) 'Previous: ${event['previousStatus']}',
                  if(event['status']!=null) 'Status: ${event['status']}',
                ].join(' • ')),
                trailing:Text(event['at'] is num ? _time(event['at']) : '—')),
          ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))],
    ));
  }

  Future<void> _showMobileOperationStatus(Map<String,dynamic> row) async {
    final school=FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']?.toString()??'';
    if (!_sameProfile || !RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(school)) return;
    final ids=<String,String>{};
    final classOperation=row['classOperationId']?.toString()??'';
    if(RegExp(r'^[a-f0-9]{64}$').hasMatch(classOperation))ids['class']=classOperation;
    for(final mode in ['entry','exit']){
      final id=row['${mode}OperationId']?.toString()??'';
      if(RegExp(r'^[a-f0-9]{64}$').hasMatch(id))ids[mode]=id;
    }
    if(ids.isEmpty){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('No exact mobile operation receipt is linked to this record.')));
      return;
    }
    try{
      final result=await ManagedSchoolSession.callForSchool(school,'managed/attendance/status',{'operationIds':ids.values.toSet().toList()});
      if(!mounted||!_sameProfile||FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']!=school)return;
      if(result['schoolId']!=school||result['operations'] is! List)throw StateError('Unverified attendance response.');
      final operations=(result['operations'] as List).whereType<Map>().toList();
      final labels=<String>[];
      for(final entry in ids.entries){
        final matches=operations.where((r)=>r['operationId']==entry.value).toList();
        if(matches.length!=1)throw StateError('Unverified operation receipt.');
        final r=matches.single,state=r['state']?.toString()??'unknown';
        final ack=r['source']=='cloudflare'&&r['cloudflareAcceptedAt'] is num?'Cloudflare accepted':r['source']=='firebase'?'Legacy server queue':'Cloudflare receipt unavailable';
        final drive=r['driveProofVerified']==true?'Verified Drive receipt':state=='completed'?'School storage ACK; separate Drive proof unavailable':'Drive completion not verified';
        labels.add('${entry.key=='class'?'Class submission':entry.key=='entry'?'Check-in':'Check-out'}: $state\n$ack\n$drive');
      }
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Mobile operation sync status'),content:SingleChildScrollView(child:Text(labels.join('\n\n'))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
    }catch(e){
      if(mounted&&_sameProfile)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Operation status unavailable: $e')));
    }
  }

  Future<void> _refreshSyncStatus() async {
    if(_syncStatusLoading||!_sameProfile)return;
    final profile=_profileId;
    final school=FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']?.toString()??'';
    setState(() {
      _syncStatusLoading=true;
      _syncStatus=null;
      _syncStatusError=null;
    });
    try{
      final engine=WindowsSyncEngine.instance;
      final transfer=await engine.refreshTransferStatus();
      await engine.refreshDetails();
      if(!mounted||!_sameProfile||FirebaseFirestore.instance.activeProfileId!=profile)return;
      final scoped=school.isNotEmpty&&engine.activeProfileId==profile&&engine.activeSchoolSyncId==school;
      final local=scoped?Map<String,dynamic>.from(engine.details.value):<String,dynamic>{};
      setState((){
        _syncStatus={
          if(transfer!=null)...transfer,
          'scopeVerified':scoped,'statusSchoolId':school,'statusProfileId':profile,
          'lastCloudAckMillis':local['lastCloudAckMillis']??0,
          'cloudflareOwnedPendingDrive':local['cloudflareOwnedPendingDrive'],
          'driveSaveHistory':transfer?['driveSaveHistory']??const [],
        };
        _syncStatusError=null;
      });
    }catch(e){
      if(mounted&&_sameProfile)setState(()=>_syncStatusError=e.toString().replaceFirst('Bad state: ',''));
    }finally{
      if(mounted)setState(()=>_syncStatusLoading=false);
    }
  }

  Future<void> _reviewHalfDay(Map<String,dynamic> row,String decision) async {
    if(_correctionSaving||!_sameProfile||!['approved','rejected'].contains(decision)||
        row['shortScanInterval']!=true)return;
    final role=_role,date=_value(row,'date'),personId=attendanceReportIdentity(row);
    if(personId.isEmpty||date.isEmpty)return;
    setState(()=>_correctionSaving=true);
    final note=TextEditingController();
    try{
      final id=sha256.convert(utf8.encode('$role/$personId/$date')).toString();
      final ref=FirebaseFirestore.instance.collection('attendance_records').doc(id);
      final before=(await ref.get()).data();
      if(before==null||before['personId']!=personId||before['role']!=role||
          before['date']!=date||before['shortScanInterval']!=true||before['halfDayVerified']==true)
        throw StateError('Half-day record changed. Refresh and review again.');
      final saved=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:Text(decision=='approved'?'Approve half-day':'Reject half-day'),
        content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('${row['name'] ?? 'Person'} • $date'),
          const Text('A short scan interval is only a review flag. It does not automatically reduce attendance or salary.'),
          TextField(controller:note,minLines:2,maxLines:4,maxLength:250,
            decoration:const InputDecoration(labelText:'Review reason (required)')),
        ]),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(decision=='approved'?'Approve half-day':'Reject half-day')),
        ],
      ));
      if(saved!=true||!mounted||!_sameProfile)return;
      final reason=note.text.trim();if(reason.length<3||reason.length>250)throw StateError('Enter a review reason.');
      if(!await _authorizeAttendanceSetting('attendance_records/$id'))return;
      if(!_sameProfile)return;
      final email=FirebaseAuth.instance.currentUser?.email??'Admin';
      final history=(before['auditHistory'] as List? ?? []).whereType<Map>()
          .map((v)=>Map<String,dynamic>.from(v)).toList();
      if(history.length>=1000)throw StateError('Audit history limit reached; archive the record before another review.');
      history.add({'action':decision=='approved'?'half_day_approved':'half_day_rejected',
        'previousStatus':'half_day_review','status':decision,'reason':reason,
        'by':email,'at':DateTime.now().millisecondsSinceEpoch});
      final batch=FirebaseFirestore.instance.batch();
      batch.requireUnchanged(ref,before);
      batch.set(ref,{
        'halfDayVerified':true,'halfDayDecision':decision,'halfDayReason':reason,
        'halfDayReviewedBy':email,'halfDayReviewedAt':FieldValue.serverTimestamp(),
        'auditHistory':history,'updatedAt':FieldValue.serverTimestamp(),
      },const SetOptions(merge:true));
      await batch.commit();
      if(!mounted||!_sameProfile)return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Half-day $decision.')));
      await _load();
      await WindowsConnectionCenter.refreshProfileAndSync();
    }catch(e){
      if(mounted&&_sameProfile)ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('Half-day review failed: ${e.toString().replaceFirst('Bad state: ', '')}')));
    }finally{
      note.dispose();
      if(mounted)setState(()=>_correctionSaving=false);
    }
  }

  Future<void> _correctAttendance(Map<String,dynamic> row) async {
    if(_correctionSaving||!_sameProfile||row['_localUnrecorded']==true)return;
    if(row['source']=='CLASS_TEACHER'){
      await _correctClassAttendance(row);
      return;
    }
    final role=_role,date=_value(row,'date'),personId=attendanceReportIdentity(row);
    if(personId.isEmpty||date.isEmpty) return;
    final day=DateTime.tryParse(date);if(day==null) return;
    final oldEntry=_timestampMillis(row['entryCapturedAt']??row['checkIn']);
    final oldExit=_timestampMillis(row['exitCapturedAt']??row['checkOut']);
    TimeOfDay? entry=oldEntry>0?TimeOfDay.fromDateTime(attendanceIndiaTime(DateTime.fromMillisecondsSinceEpoch(oldEntry))):null;
    TimeOfDay? exit=oldExit>0?TimeOfDay.fromDateTime(attendanceIndiaTime(DateTime.fromMillisecondsSinceEpoch(oldExit))):null;
    final reason=TextEditingController();
    setState(()=>_correctionSaving=true);
    try{
      final saved=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
        title:const Text('Correct attendance record'),
        content:SizedBox(width:420,child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text('${row['name'] ?? 'Person'} • $date • $role'),
          ListTile(title:const Text('Check-in'),subtitle:Text(entry?.format(ctx)??'Not recorded'),
            trailing:const Icon(Icons.access_time),onTap:()async{final v=await showTimePicker(context:ctx,initialTime:entry??const TimeOfDay(hour:9,minute:0));if(v!=null&&ctx.mounted)update(()=>entry=v);}),
          ListTile(title:const Text('Check-out'),subtitle:Text(exit?.format(ctx)??'Not recorded'),
            trailing:const Icon(Icons.access_time),onTap:()async{final v=await showTimePicker(context:ctx,initialTime:exit??const TimeOfDay(hour:15,minute:0));if(v!=null&&ctx.mounted)update(()=>exit=v);}),
          TextField(controller:reason,minLines:2,maxLines:4,maxLength:250,
            decoration:const InputDecoration(labelText:'Correction reason (required)')),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save correction')),
        ],
      )));
      if(saved!=true||!mounted||!_sameProfile)return;
      final note=reason.text.trim();
      if(entry==null||note.length<3||note.length>250)throw StateError('Check-in and a reason are required.');
      int millis(TimeOfDay t)=>DateTime.utc(day.year,day.month,day.day,t.hour,t.minute)
          .subtract(const Duration(hours:5,minutes:30)).millisecondsSinceEpoch;
      final entryMs=millis(entry!),exitMs=exit==null?0:millis(exit!);
      if(exitMs>0&&(exitMs<entryMs||exitMs-entryMs>=const Duration(days:1).inMilliseconds))
        throw StateError('Check-out must be after check-in on the same school day.');
      final id=sha256.convert(utf8.encode('$role/$personId/$date')).toString();
      final ref=FirebaseFirestore.instance.collection('attendance_records').doc(id);
      final before=(await ref.get()).data();
      if(before==null||before['schoolId']!=FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']||
          before['personId']!=personId||before['role']!=role||before['date']!=date)
        throw StateError('Attendance owner changed. Refresh and review again.');
      if(!await _authorizeAttendanceSetting('attendance_records/$id'))return;
      if(!_sameProfile)return;
      final email=FirebaseAuth.instance.currentUser?.email??'Admin';
      final history=(before['auditHistory'] as List? ?? []).whereType<Map>()
          .map((v)=>Map<String,dynamic>.from(v)).toList();
      if(history.length>=1000)throw StateError('Audit history limit reached; archive the record before another correction.');
      history.add({'action':'corrected','previousStatus':before['status']??(before['verifiedAbsent']==true?'verified_absent':'present'),
        'status':exitMs>0?'checked_out':'checked_in','by':email,'at':DateTime.now().millisecondsSinceEpoch,
        'reason':note,'previous':{'entryCapturedAt':oldEntry,'exitCapturedAt':oldExit,'verifiedAbsent':before['verifiedAbsent']==true,'halfDayVerified':before['halfDayVerified']==true,'halfDayDecision':before['halfDayDecision']},
        'corrected':{'entryCapturedAt':entryMs,'exitCapturedAt':exitMs}});
      final policy=before['classificationPolicy'] is Map?Map<String,dynamic>.from(before['classificationPolicy'] as Map):<String,dynamic>{};
      final localEntry=DateTime.fromMillisecondsSinceEpoch(entryMs+19800000,isUtc:true);
      final minute=localEntry.hour*60+localEntry.minute;
      final short=exitMs>0&&policy['minimumFullDayMinutes'] is int&&
          exitMs-entryMs<(policy['minimumFullDayMinutes'] as int)*60000;
      final late=policy['lateMinute'] is int&&minute>=(policy['lateMinute'] as int);
      final batch=FirebaseFirestore.instance.batch();
      batch.requireUnchanged(ref,before);
      batch.set(ref,{
        'entryCapturedAt':entryMs,'exitCapturedAt':exitMs>0?exitMs:null,
        'checkIn':entryMs,'checkOut':exitMs>0?exitMs:null,
        'verifiedAbsent':false,'halfDayVerified':false,'halfDayDecision':null,'halfDayReason':null,'halfDayReviewedBy':null,'halfDayReviewedAt':null,'status':exitMs>0?'checked_out':'checked_in',
        'lateArrival':late,'shortScanInterval':short,
        'lastCorrectionReason':note,'lastCorrectedBy':email,
        'lastCorrectedAt':FieldValue.serverTimestamp(),'auditHistory':history,
        'updatedAt':FieldValue.serverTimestamp(),
      },const SetOptions(merge:true));
      await batch.commit();
      if(!mounted||!_sameProfile)return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Attendance corrected. Full audit history retained.')));
      await _load();
      await WindowsConnectionCenter.refreshProfileAndSync();
    }catch(e){
      if(mounted&&_sameProfile)ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('Attendance correction failed: ${e.toString().replaceFirst('Bad state: ', '')}')));
    }finally{
      reason.dispose();
      if(mounted)setState(()=>_correctionSaving=false);
    }
  }

  Future<void> _correctClassAttendance(Map<String,dynamic> row) async {
    final db=FirebaseFirestore.instance,school=db.activeProfileIdentity['schoolSyncId']?.toString()??'';
    final person=attendanceReportIdentity(row),date=_value(row,'date'),op=_value(row,'classOperationId');
    if(!_sameProfile||!RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(school)||
       !RegExp(r'^[a-f0-9]{64}$').hasMatch(op)||person.isEmpty||date.isEmpty)return;
    final reason=TextEditingController();
    setState(()=>_correctionSaving=true);
    try{
      final result=await ManagedSchoolSession.callForSchool(school,'managed/attendance/status',{'operationIds':[op]});
      if(!mounted||!_sameProfile||db.activeProfileIdentity['schoolSyncId']!=school)return;
      final operations=result['operations'];
      if(result['schoolId']!=school||operations is! List||operations.length!=1||operations.single is! Map||
         operations.single['operationId']!=op||operations.single['state']!='completed'||operations.single['driveProofVerified']!=true)
        throw StateError('Wait for the verified original class receipt before correcting it.');
      final id=sha256.convert(utf8.encode('student/$person/$date')).toString(),ref=db.collection('attendance_records').doc(id);
      final before=(await ref.get()).data();
      if(!mounted||!_sameProfile)return;
      if(before==null||before['schoolId']!=school||before['personId']!=person||before['date']!=date||
         before['classOperationId']!=op||before['source']!='CLASS_TEACHER')throw StateError('Attendance identity changed.');
      var status=before['attendanceStatus']?.toString()??'';
      if(!['present','absent','leave'].contains(status))throw StateError('Original status needs review.');
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
        title:const Text('Correct class attendance'),
        content:SizedBox(width:400,child:Column(mainAxisSize:MainAxisSize.min,children:[
          Text('${row['name']} • $date'),
          DropdownButtonFormField<String>(value:status,items:const [
            DropdownMenuItem(value:'present',child:Text('Present')),
            DropdownMenuItem(value:'absent',child:Text('Absent')),
            DropdownMenuItem(value:'leave',child:Text('Leave')),
          ],onChanged:(v){if(v!=null)update(()=>status=v);}),
          TextField(controller:reason,maxLength:250,minLines:2,maxLines:4,decoration:const InputDecoration(labelText:'Correction reason')),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save correction'))],
      )));
      if(confirmed!=true||!mounted||!_sameProfile||status==before['attendanceStatus'])return;
      final note=reason.text.trim();
      if(note.length<3||note.length>250)throw StateError('Enter a correction reason.');
      if(!await _authorizeAttendanceSetting('attendance_records/$id')||!mounted||!_sameProfile)return;
      final history=(before['auditHistory'] as List? ?? []).whereType<Map>().map((v)=>Map<String,dynamic>.from(v)).toList();
      if(history.length>=1000)throw StateError('Audit history limit reached.');
      history.add({'action':'class_status_corrected','previousStatus':before['attendanceStatus'],'status':status,
        'reason':note,'by':FirebaseAuth.instance.currentUser?.email??'Admin','at':DateTime.now().millisecondsSinceEpoch});
      final batch=db.batch();batch.requireUnchanged(ref,before);
      batch.set(ref,{'attendanceStatus':status,'verifiedAbsent':status=='absent','auditHistory':history,
        'lastCorrectionReason':note,'updatedAt':FieldValue.serverTimestamp()},const SetOptions(merge:true));
      await batch.commit();
      if(!mounted||!_sameProfile)return;
      await _load();
      await WindowsConnectionCenter.refreshProfileAndSync();
    }catch(e){if(mounted&&_sameProfile)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Correction needs review: $e')));}
    finally{reason.dispose();if(mounted)setState(()=>_correctionSaving=false);}
  }

  Future<void> _markVerifiedAbsent(Map<String,dynamic> row) async {
    if (_role=='student') return;
    if (_absenceSaving || !_sameProfile || !_todayView || !_schoolOpen || row['_localUnrecorded']!=true) return;
    final reasonController=TextEditingController();
    var busy=false;
    try{
      final role=_role,date=_value(row,'date'),personId=attendanceReportIdentity(row);
      if(personId.isEmpty||date!=attendanceDay(DateTime.now()))
        throw StateError('Select today’s school day and verify the person identity.');
      if(row['_approvedLeave']!=null||row['_leaveReview']==true)
        throw StateError('Resolve the leave request before recording absence.');
      if((role=='office_staff'||role=='other_staff')&&
          !RegExp(r'^p-[a-f0-9]{32,64}$').hasMatch(personId))
        throw StateError('Issue the staff mobile attendance QR before verifying absence.');
      if(date==attendanceDay(DateTime.now())){
        final setting=role=='student'?'attendance_schedule':role=='teacher'?'teacher_attendance_schedule':
            role=='office_staff'?'office_staff_attendance_schedule':'other_staff_attendance_schedule';
        final policy=(await FirebaseFirestore.instance.collection('school_settings').doc(setting).get()).data();
        if(policy?['enabled']!=true||policy?['endMinute'] is! int)
          throw StateError('Today’s absence can only be verified after a configured attendance window closes.');
        final india=attendanceIndiaTime(DateTime.now()),minute=india.hour*60+india.minute;
        if(minute<(policy!['endMinute'] as int))
          throw StateError('Attendance window is still open. Verify absence after it closes.');
      }
      setState(()=>_absenceSaving=true);busy=true;
      final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Verify absence'),
        content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('${row['name'] ?? 'School member'} • $date'),
          const Text('This is a manual, admin-verified decision. Missing scans alone never mark a person absent.'),
          TextField(controller:reasonController,minLines:2,maxLines:4,maxLength:250,
            decoration:const InputDecoration(labelText:'Verification reason (required)')),
        ]),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm absent')),
        ],
      ));
      if(confirmed!=true||!mounted||!_sameProfile)return;
      final reason=reasonController.text.trim();
      if(reason.length<3||reason.length>250)throw StateError('Enter a verification reason.');
      final id=sha256.convert(utf8.encode('$role/$personId/$date')).toString();
      final ref=FirebaseFirestore.instance.collection('attendance_records').doc(id);
      final before=(await ref.get()).data();
      if(before!=null&&(_timestampMillis(before['checkIn'])>0||_timestampMillis(before['checkOut'])>0))
        throw StateError('Attendance is already recorded. Use correction history instead.');
      if(before?['verifiedAbsent']==true)throw StateError('This absence is already verified.');
      if(!await _authorizeAttendanceSetting('attendance_records/$id'))return;
      if(!_sameProfile)return;
      final email=FirebaseAuth.instance.currentUser?.email??'Admin';
      final at=DateTime.now().millisecondsSinceEpoch;
      final history=(before?['auditHistory'] as List? ?? []).whereType<Map>()
          .map((v)=>Map<String,dynamic>.from(v)).toList();
      if(history.length>=1000)throw StateError('Audit history limit reached; archive the record before another change.');
      history.add({'action':'verified_absent','previousStatus':before?['status']??'unmarked',
        'status':'verified_absent','reason':reason,'by':email,'at':at});
      final batch=FirebaseFirestore.instance.batch();
      batch.requireUnchanged(ref,before);
      batch.set(ref,{
        'schoolId':FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'],
        'role':role,'ownerRole':role,'personId':personId,
        'documentId':row['documentId'],'name':row['name']??'',
        'studentClass':row['studentClass']??'','section':row['section']??'',
        'rollNo':row['rollNo']??'','employeeId':row['employeeId']??'',
        'designation':row['designation']??'','date':date,
        'status':'verified_absent','verifiedAbsent':true,'lateArrival':false,'shortScanInterval':false,'halfDayVerified':false,'halfDayDecision':null,'absenceReason':reason,
        'verifiedBy':email,'verifiedAt':FieldValue.serverTimestamp(),
        'source':'WINDOWS_ADMIN_VERIFIED_ABSENT','auditHistory':history,
        'updatedAt':FieldValue.serverTimestamp(),
      },const SetOptions(merge:true));
      await batch.commit();
      if(!mounted||!_sameProfile)return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Absence verified. School sync pending.')));
      await _load();
      await WindowsConnectionCenter.refreshProfileAndSync();
    }catch(e){
      if(mounted&&_sameProfile)ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('Absence verification failed: ${e.toString().replaceFirst('Bad state: ', '')}')));
    }finally{
      reasonController.dispose();
      if(busy&&mounted)setState(()=>_absenceSaving=false);
    }
  }

  Future<void> _reviewStudentLeave(Map<String,dynamic> request,String decision) async {
    if (_studentLeaveSaving || !_sameProfile || !['approved','rejected'].contains(decision)) return;
    final profile=_profileId,id=request['id']?.toString() ?? '';
    if (id.isEmpty || !id.startsWith('student_leave_')) return;
    setState(()=>_studentLeaveSaving=true);
    final note=TextEditingController();
    try {
      final ref=FirebaseFirestore.instance.collection('school_settings').doc(id);
      final before=(await ref.get()).data();
      if (!mounted || !_sameProfile || FirebaseFirestore.instance.activeProfileId!=profile) return;
      if (before==null || before['requestType']!='student_leave' ||
          before['personId']!=request['personId'] || before['status']!='pending' ||
          before['role']!='student' || before['startDate'] is! String || before['endDate'] is! String)
        throw StateError('Leave request changed. Refresh and review again.');
      final student=await FirebaseFirestore.instance.collection('students_directory').doc(before['documentId']?.toString() ?? '').get();
      if(!student.exists || student.data()?['active']==false ||
          (student.data()?['mobileStableId']!=null && student.data()?['mobileStableId']!=before['personId']))
        throw StateError('Student identity is no longer active. Review the request manually.');
      final saved=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:Text(decision=='approved'?'Approve student leave':'Reject student leave'),
        content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('${before['studentName'] ?? 'Student'} • ${before['startDate']} to ${before['endDate']}'),
          TextField(controller:note,maxLength:250,minLines:2,maxLines:3,
            decoration:InputDecoration(labelText:decision=='rejected'?'Reason (required)':'Review note (optional)')),
        ]),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(decision=='approved'?'Approve':'Reject')),
        ],
      ));
      if (saved!=true || !mounted || !_sameProfile) return;
      final reason=note.text.trim();
      if(decision=='rejected'&&reason.length<3)throw StateError('Enter a rejection reason.');
      if(reason.length>250)throw StateError('Review note is too long.');
      if(!await _authorizeAttendanceSetting('school_settings/$id'))return;
      if(!_sameProfile || FirebaseFirestore.instance.activeProfileId!=profile) return;
      final history=(before['auditHistory'] as List? ?? []).whereType<Map>()
          .map((v)=>Map<String,dynamic>.from(v)).toList();
      if(history.length>=1000)throw StateError('Audit history limit reached; archive the request before another review.');
      history.add({'action':decision,'previousStatus':'pending','status':decision,
        'by':FirebaseAuth.instance.currentUser?.email ?? 'Admin',
        'at':DateTime.now().millisecondsSinceEpoch,'reason':reason});
      final batch=FirebaseFirestore.instance.batch();
      batch.requireUnchanged(ref,before);
      batch.set(ref,{
        'status':decision,'reviewReason':reason,
        'reviewedBy':FirebaseAuth.instance.currentUser?.email ?? 'Admin',
        'reviewedAt':FieldValue.serverTimestamp(),'updatedAt':FieldValue.serverTimestamp(),
        'auditHistory':history,
      },const SetOptions(merge:true));
      await batch.commit();
      if(!mounted || !_sameProfile)return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Student leave request $decision. School sync pending.')));
      await _load();
      await WindowsConnectionCenter.refreshProfileAndSync();
    } catch(e) {
      if(mounted && _sameProfile)ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text('Leave review failed: ${e.toString().replaceFirst('Bad state: ', '')}')));
    } finally {
      note.dispose();
      if(mounted)setState(()=>_studentLeaveSaving=false);
    }
  }

  Future<void> _editWeeklyHolidays() async {
    if (!_sameProfile || _weekSaving || _loading || _error != null) return;
    setState(() => _weekSaving = true);
    try {
      final db = FirebaseFirestore.instance;
      final ref = db.collection('school_settings').doc('calendar');
      final before = (await ref.get()).data();
      if (!mounted || !_sameProfile) return;
      final original = before?['closedWeekdays'] ?? [0];
      if (original is! List || original.any((v) => v is! int || v < 0 || v > 6)) {
        throw StateError('Invalid existing calendar; review required.');
      }
      final selected = Set<int>.from(original);
      const labels = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
      final saved = await showDialog<bool>(context: context, builder: (ctx) =>
        StatefulBuilder(builder: (ctx, update) => AlertDialog(
          title: const Text('Weekly school holidays'),
          content: SizedBox(width: 360, child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min, children: [
              const Text('These are default closures. Explicit dates override them. Changes also affect calendar-based historical estimates.'),
              for (var i = 0; i < 7; i++) CheckboxListTile(
                title: Text(labels[i]), value: selected.contains(i),
                onChanged: (v) => update(() { if (v == true) { selected.add(i); } else { selected.remove(i); } }),
              ),
            ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save weekly holidays')),
          ],
        )));
      if (saved != true || !mounted || !_sameProfile) return;
      if (!await _authorizeAttendanceSetting('school_settings/calendar')) return;
      final days = selected.toList()..sort();
      final batch = db.batch();
      batch.requireUnchanged(ref, before);
      batch.set(ref, {'closedWeekdays': days,
        'previousClosedWeekdays': List<int>.from(original),
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': FirebaseAuth.instance.currentUser?.email ?? 'Admin'}, const SetOptions(merge: true));
      await batch.commit();
      if (!mounted || !_sameProfile) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Weekly holidays saved locally. School sync pending.')));
      await _load();
      if (_sameProfile) await WindowsConnectionCenter.refreshProfileAndSync();
    } catch (e) {
      if (mounted && _sameProfile) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Weekly holiday save needs attention: $e')));
    } finally {
      if (mounted) setState(() => _weekSaving = false);
    }
  }

  Future<void> _editSchedule() async {
    final profile = _profileId;
    bool sameSchool() => FirebaseFirestore.instance.activeProfileId == profile;
    if (!sameSchool() || _scheduleSaving) return;
    setState(() => _scheduleSaving = true);
    try {
      final db = FirebaseFirestore.instance;
      final role = _role;
      final roleLabel = role == 'student' ? 'Student' : role == 'teacher' ? 'Teacher' :
          role == 'office_staff' ? 'Office Staff' : 'Other Staff';
      final setting = role == 'student' ? 'attendance_schedule' :
          role == 'teacher' ? 'teacher_attendance_schedule' :
          role == 'office_staff' ? 'office_staff_attendance_schedule' : 'other_staff_attendance_schedule';
      final ref = db.collection('school_settings').doc(setting);
      final doc = await ref.get();
      if (!mounted || !sameSchool()) return;
      final data = doc.data() ?? {};
      var enabled = data['enabled'] == true;
      var checkoutEnabled = data['checkoutEnabled'] != false;
      TimeOfDay fromMinute(dynamic n, int fallback) {
        final m = n is int && n >= 0 && n < 1440 ? n : fallback;
        return TimeOfDay(hour: m ~/ 60, minute: m % 60);
      }
      var start = fromMinute(data['startMinute'], 8 * 60);
      var end = fromMinute(data['endMinute'], 10 * 60);
      var lateEnabled = data['lateMinute'] is int;
      var late = fromMinute(data['lateMinute'], 9 * 60);
      var minEnabled = data['minimumFullDayMinutes'] is int;
      var minimum = data['minimumFullDayMinutes'] is int ? data['minimumFullDayMinutes'] as int : 240;
      int minute(TimeOfDay t) => t.hour * 60 + t.minute;
      final save = await showDialog<bool>(context: context, builder: (ctx) =>
        StatefulBuilder(builder: (ctx, update) {
          WindowsAppearance.watch(ctx);
          return AlertDialog(
            title: Text('$roleLabel attendance schedule'),
            content: SizedBox(width: 380, child: SingleChildScrollView(child: Column(
              mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Only this school • $roleLabel mobile app • Every day • India time (IST).'),
                SwitchListTile(contentPadding: EdgeInsets.zero,
                  title: Text('Limit $roleLabel attendance time'), value: enabled,
                  onChanged: (v) => update(() => enabled = v)),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('$roleLabel check-out'),
                  subtitle: Text(checkoutEnabled ? 'Check-in and check-out' : 'Check-in only in mobile app'),
                  value: checkoutEnabled,
                  onChanged: (v) => update(() => checkoutEnabled = v),
                ),
                ListTile(title: const Text('Opens at'), trailing: Text(start.format(ctx)),
                  enabled: enabled, onTap: !enabled ? null : () async {
                    final t = await showTimePicker(context: ctx, initialTime: start);
                    if (t != null && ctx.mounted) update(() => start = t);
                  }),
                ListTile(title: const Text('Locks at'), trailing: Text(end.format(ctx)),
                  enabled: enabled, onTap: !enabled ? null : () async {
                    final t = await showTimePicker(context: ctx, initialTime: end);
                    if (t != null && ctx.mounted) update(() => end = t);
                  }),
                if (enabled && minute(start) >= minute(end))
                  Text('Lock time must be after opening time on the same day.',
                    style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent))),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Late arrival classification'),
                  value: lateEnabled, onChanged: (v) => update(() => lateEnabled = v)),
                if (lateEnabled) ListTile(title: const Text('Late at or after'), trailing: Text(late.format(ctx)),
                  onTap: () async {
                    final t = await showTimePicker(context: ctx, initialTime: late);
                    if (t != null && ctx.mounted) update(() => late = t);
                  }),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Half-day review threshold'),
                  value: minEnabled, onChanged: (v) => update(() => minEnabled = v)),
                if (minEnabled) TextFormField(initialValue: minimum > 0 ? '$minimum' : '',
                  decoration: const InputDecoration(labelText: 'Minimum full-day scan interval (minutes)'),
                  keyboardType: TextInputType.number,
                  onChanged: (v) => update(() => minimum = int.tryParse(v) ?? 0)),
                if (minEnabled && (!checkoutEnabled || minimum < 1 || minimum >= 1440))
                  const Text('Enable check-out and use 1–1439 minutes.'),
                const Text('Short scan intervals are for review, not automatic half-day salary deductions. Thresholds apply to newly confirmed entries.'),
                const Text('Pending captures stay locked and continue syncing after the window closes.'),
              ],
            ))),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: (enabled && minute(start) >= minute(end)) || (minEnabled && (!checkoutEnabled || minimum < 1 || minimum >= 1440)) ? null :
                () => Navigator.pop(ctx, true), child: const Text('Save schedule')),
            ],
          );
        }));
      if (save != true || !mounted || !sameSchool()) return;
      if (!await _authorizeAttendanceSetting('school_settings/$setting')) return;
      final batch = db.batch();
      batch.requireUnchanged(ref, doc.data());
      batch.set(ref, {
        'enabled': enabled, 'startMinute': minute(start), 'endMinute': minute(end),
        'checkoutEnabled': checkoutEnabled,
        'lateMinute': lateEnabled ? minute(late) : null,
        'minimumFullDayMinutes': minEnabled ? minimum : null,
        'timeZone': 'Asia/Kolkata', 'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': FirebaseAuth.instance.currentUser?.email ?? 'Admin',
        'previousPolicy': {
          for (final key in ['enabled','startMinute','endMinute','checkoutEnabled','lateMinute','minimumFullDayMinutes']) key: data[key],
        },
      }, const SetOptions(merge: true));
      await batch.commit();
      if (!mounted || !sameSchool()) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Schedule saved locally. School sync pending…')));
      await WindowsConnectionCenter.refreshProfileAndSync();
    } catch (e) {
      if (mounted && sameSchool()) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Schedule save/sync failed: $e')));
    } finally {
      if (mounted) setState(() => _scheduleSaving = false);
    }
  }

  int _timestampMillis(dynamic t) => t is Timestamp
      ? t.millisecondsSinceEpoch
      : t is num && t.isFinite ? t.toInt() : 0;
  int _uniqueCount(String field) => attendanceReportCount(_records, field, (v) => _timestampMillis(v) > 0);
  List<Map<String, dynamic>> get _displayRows {
    if (!_todayView || !_rosterReady) return _records;
    final people = <String, Map<String, dynamic>>{};
    for (final r in _roster) {
      final id = attendanceReportIdentity(r);
      if (id.isNotEmpty) people[id] = r;
    }
    final seen = <String>{};
    final documentIds = <String>{};
    final rows = <Map<String, dynamic>>[];
    for (final r in _records) {
      final id = attendanceReportIdentity(r);
      if (id.isNotEmpty) seen.add(id);
      final document = r['documentId']?.toString() ?? '';
      if (document.isNotEmpty) documentIds.add(document);
      final p = people[id];
      rows.add(p == null ? r : {
        ...r, 'displayId': r['displayId'] ?? p['displayId'],
        'studentClass': r['studentClass'] ?? p['studentClass'],
        'section': r['section'] ?? p['section'],
        'rollNo': r['rollNo'] ?? p['rollNo'],
        if (p['_approvedLeave'] != null) '_approvedLeave': p['_approvedLeave'],
        if (p['_leaveReview'] == true) '_leaveReview': true,
      });
    }
    // Cloudflare pending rows are a transient verified view, never written
    // to the local sync store. Confirmed local records take precedence.
    // Require current roster generation; a deleted/replaced student cannot
    // be reintroduced by an old pending payload.
    if(_role=='student'&&_pendingClassDay==schoolDateKey(_day)){
      for(final pending in _pendingClassRecords){
        final id=attendanceReportIdentity(pending),person=people[id];
        if(person==null||seen.contains(id)||documentIds.contains(pending['documentId'])||
          person['documentId']!=pending['documentId']||
          _value(person,'studentClass')!=_value(pending,'studentClass'))continue;
        seen.add(id);rows.add({...person,...pending,'_localUnrecorded':false});
      }
    }
    for (final p in people.values) {
      if (seen.contains(attendanceReportIdentity(p))) continue;
      rows.add({
        ...p,
        if (documentIds.contains(p['documentId'])) '_identityReview': true,
      });
    }
    return rows;
  }

  String _rowStatus(Map<String, dynamic> r) {
    if(r['_cloudflarePending']==true){
      final status=r['attendanceStatus'];
      final label=status=='present'?'Present':status=='absent'?'Absent':'Leave';
      return r['cloudflareState']=='needsAttention'?'$label · school review':r['cloudflareState']=='completed'?'$label · Drive verified, local pending':'$label · Cloudflare saved';
    }
    if (r['source']=='CLASS_TEACHER') {
      switch(r['attendanceStatus']){
        case 'present': return 'Present';
        case 'absent': return 'Absent';
        case 'leave': return 'Leave';
        default: return 'Review record';
      }
    }
    if (r['verifiedAbsent'] == true) return 'Verified absent';
    if (r['halfDayVerified'] == true) return r['halfDayDecision']=='approved'?'Half-day verified':'Half-day not approved';
    if (r['shortScanInterval'] == true) return 'Half-day review';
    if (r['lateArrival'] == true) return 'Late';
    if (r['_identityReview'] == true) return 'Identity review';
    if (r['_leaveReview'] == true) return 'Leave review';
    if (r['_approvedLeave'] != null) {
      if (r['_localUnrecorded'] != true || !_schoolOpen) return 'Leave / attendance review';
      if (r['_approvedLeave'] == 'approved') return 'Approved leave';
      return r['_approvedLeave'] == 'paid' ? 'Approved paid leave' : 'Approved unpaid leave';
    }
    if (r['_localUnrecorded'] == true) return _schoolOpen ? 'Not marked locally' : 'School closed';
    if (_timestampMillis(r['checkIn']) <= 0) return 'Review record';
    if (r['shortScanInterval'] == true && _timestampMillis(r['checkOut']) > 0) return 'Half-day review';
    if (r['lateArrival'] == true) return 'Late';
    return _timestampMillis(r['checkOut']) > 0 ? 'Checked out' : 'Checked in';
  }

  String _value(Map<String, dynamic> r, String key) {
    final raw=r[key]?.toString().trim() ?? '';
    if(key!='studentClass')return raw;
    final text=raw.toUpperCase().replaceFirst(RegExp(r'^CLASS\s*'),'');
    final romans=['I','II','III','IV','V','VI','VII','VIII','IX','X','XI','XII'];
    final number=romans.contains(text)?romans.indexOf(text)+1:int.tryParse(text);
    return number!=null&&number>=1&&number<=12?'Class $number':raw;
  }
  String _markedBy(Map<String,dynamic> r) {
    if(r['source']!='CLASS_TEACHER')return '—';
    final name=_value(r,'markedByName').isNotEmpty?_value(r,'markedByName'):_value(r,'markedByPersonId');
    return '$name · ${r['markedByKind']=='proxy'?'Proxy':'Class Teacher'}';
  }
  List<Map<String,dynamic>> get _visibleRecords => _filterRecords(_displayRows);
  List<Map<String,dynamic>> _filterRecords(List<Map<String,dynamic>> rows) => rows.where((r) {
    return (_search.isEmpty || ['name','studentClass','section','rollNo','personId','documentId','displayId']
      .any((key) => _value(r,key).toLowerCase().contains(_search))) &&
      (_classFilter.isEmpty || _value(r,'studentClass') == _classFilter) &&
      (_sectionFilter.isEmpty || _value(r,'section') == _sectionFilter) &&
      (_statusFilter.isEmpty || _rowStatus(r) == _statusFilter) &&
      (_personFilter.isEmpty || attendanceReportIdentity(r) == _personFilter);
  }).toList()..sort((a,b) {
    final byDate = _value(b,'date').compareTo(_value(a,'date'));
    return byDate != 0 ? byDate : _value(a,'name').toLowerCase().compareTo(_value(b,'name').toLowerCase());
  });

  void _changePeriod(String period) {
    if (period == _period) return;
    setState(() {
      _period = period; _records = []; _roster = []; _rosterReady = false;
      _pageIndex = 0; _statusFilter = '';
    });
    unawaited(_load());
  }

  void _personHistory(Map<String, dynamic> row) {
    final id = attendanceReportIdentity(row);
    if (id.isEmpty) return;
    setState(() {
      _personFilter = id; _period = 'year'; _classFilter = ''; _sectionFilter = '';
      _statusFilter = ''; _records = []; _roster = []; _rosterReady = false; _pageIndex = 0;
    });
    unawaited(_load());
  }

  String _capturedDuration(Map<String,dynamic> row) {
    // Do not report paid working hours from upload/ACK latency or a single scan.
    final entry = _timestampMillis(row['entryCapturedAt']);
    final exit = _timestampMillis(row['exitCapturedAt']);
    if (entry <= 0 || exit < entry || exit-entry >= const Duration(days: 1).inMilliseconds) return '—';
    final minutes = (exit-entry) ~/ 60000;
    return '${minutes ~/ 60}h ${(minutes % 60).toString().padLeft(2,'0')}m';
  }

  static const _reportHeaders = ['Name','Class / Designation','Roll / Employee ID','Date','Check-in IST','Check-out IST','Status','Marked by','Marked at IST'];
  List<String> _reportRow(Map<String, dynamic> r) => [
    _value(r,'name'), _value(r,'studentClass').isNotEmpty ? _value(r,'studentClass') : _value(r,'designation'),
    _value(r,'displayId').isNotEmpty ? _value(r,'displayId') :
      (_role == 'student' && _value(r,'rollNo').isNotEmpty ? _value(r,'rollNo') : attendanceReportIdentity(r)),
    _value(r,'date'), _time(r['entryCapturedAt'] ?? r['checkIn']),
    _time(r['exitCapturedAt'] ?? r['checkOut']), _rowStatus(r), _markedBy(r), _time(r['markedAt']),
  ];

  Future<void> _export(bool csv, {bool xlsx = false}) async {
    if (_loading || _error != null || _exporting || !_sameProfile) return;
    final selected = _visibleRecords.where((r)=>r['_cloudflarePending']!=true).toList();
    if (selected.isEmpty) return;
    final rows = selected.map(_reportRow).toList();
    final period = attendanceReportPeriod(_day, _period);
    final role = _role == 'student' ? 'Students' : _role == 'teacher' ? 'Teachers' : _role == 'office_staff' ? 'Office-Staff' : 'Other-Staff';
    final identity = FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'];
    bool current() => mounted && _sameProfile &&
        FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] == identity;
    setState(() => _exporting = true);
    try {
      if (xlsx) {
        final bytes = attendanceXlsx([_reportHeaders, ...rows]);
        final saved = await WindowsSavePdf.save(bytes,
          'attendance-${role.toLowerCase()}-$period.xlsx', xlsx: true, isCurrent: current);
        if (saved != null && current()) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Attendance Excel workbook saved.')));
      } else if (csv) {
        final text = [_reportHeaders, ...rows].map((r) => r.map(attendanceCsvCell).join(',')).join('\r\n');
        final saved = await WindowsSavePdf.save(Uint8List.fromList([0xef, 0xbb, 0xbf, ...utf8.encode(text)]),
          'attendance-${role.toLowerCase()}-$period.csv', csv: true, isCurrent: current);
        if (saved != null && current()) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Attendance CSV saved.')));
      } else {
        if (rows.length > 1000) throw StateError('Filter to 1000 rows for PDF, or export all rows as CSV.');
        if (!current()) return;
        await WindowsReceiptPrintDialog.openPrepared(context,
          title: 'Attendance • $role', subtitle: '$period • Local school records • IST', isCurrent: current,
          prepare: () async {
            final font = pw.Font.ttf(await rootBundle.load('assets/id_card_regular.ttf'));
            final bold = pw.Font.ttf(await rootBundle.load('assets/id_card_bold.ttf'));
            final fallback = [
              pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSansBengali[wdth,wght].ttf')),
              pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSansDevanagari[wdth,wght].ttf')),
            ];
            if (!current()) throw StateError('School changed. Reopen attendance.');
            final pdf = pw.Document();
            pw.Widget cell(String text, bool header) => pw.Padding(
              padding: const pw.EdgeInsets.all(4),
              child: pw.Text(text, maxLines: 3, style: pw.TextStyle(
                font: header ? bold : font, fontFallback: fallback, fontSize: 8)),
            );
            pdf.addPage(pw.MultiPage(pageFormat: PdfPageFormat.a4, maxPages: 100,
              build: (_) => [
                pw.Text('Attendance register - $role', style: pw.TextStyle(font: bold, fontSize: 16)),
                pw.Text('$period | Local school records | IST', style: pw.TextStyle(font: font, fontSize: 10)),
                pw.SizedBox(height: 8),
                pw.Text('A missing local record does not confirm absence.', style: pw.TextStyle(font: font, fontSize: 9)),
                pw.SizedBox(height: 10),
                pw.Table(border: pw.TableBorder.all(width: .4), children: [
                  pw.TableRow(repeat: true, children: _reportHeaders.map((v) => cell(v,true)).toList()),
                  for (final row in rows) pw.TableRow(children: row.map((v) => cell(v,false)).toList()),
                ]),
              ],
            ));
            return pdf.save();
          },
        );
      }
    } catch (e) {
      if (current()) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Attendance export failed: $e')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }
  String _time(dynamic t) {
    final n = _timestampMillis(t);
    if (n <= 0) return '—';
    final d = attendanceIndiaTime(DateTime.fromMillisecondsSinceEpoch(n));
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _calendarEdit() async {
    final origin = _profileId, day = _day;
    if (!_sameProfile || _loading || _error != null || _calendarSaving) return;
    setState(() => _calendarSaving = true);
    bool open = _schoolOpen;
    var lastDay = day;
    final reason = TextEditingController(
      text: _calendar['reason']?.toString() ?? '',
    );
    try {
    final db = FirebaseFirestore.instance;
    final originalRef = db.collection('school_calendar').doc(schoolDateKey(day));
    final original = (await originalRef.get()).data();
    if (!mounted || !_sameProfile || day != _day) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) { WindowsAppearance.watch(ctx); return  StatefulBuilder(
        builder: (ctx, setD) { WindowsAppearance.watch(ctx); return  AlertDialog(
          title: Text('School calendar • ${schoolDateKey(day)}'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  value: open,
                  onChanged: (v) => setD(() => open = v),
                  title: Text(open ? 'School open' : 'School closed'),
                  subtitle: const Text(
                    'Closed days block attendance for students and teachers.',
                  ),
                ),
                TextField(
                  controller: reason, maxLength: 250,
                  decoration: const InputDecoration(labelText: 'Reason / holiday name'),
                ),
                ListTile(title: const Text('Through date'),
                  subtitle: Text(schoolDateKey(lastDay)),
                  trailing: const Icon(Icons.date_range),
                  onTap: () async {
                    final chosen = await showDatePicker(context: ctx, initialDate: lastDay,
                      firstDate: day, lastDate: DateTime(day.year,day.month,day.day + 61));
                    if (chosen != null && ctx.mounted) setD(() => lastDay = chosen);
                  }),
                const Text('Up to 62 dates. Each date is stored individually. Existing mobile attendance records are never deleted.'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save date'),
            ),
          ],
        ); },
      ); },
    );
    if (!mounted || FirebaseFirestore.instance.activeProfileId != origin || day != _day) return;
    if (saved == true) {
      final note = reason.text.trim();
      if (note.length > 250 || note.isEmpty) throw StateError('Enter a reason for the calendar change.');
      final dates = <String>[];
      final expected = <String,Map<String,dynamic>?>{};
      for (var date = day; !date.isAfter(lastDay); date = DateTime(date.year,date.month,date.day+1)) {
        final key = schoolDateKey(date);
        dates.add(key);
        expected[key] = date == day ? original : (await db.collection('school_calendar').doc(key).get()).data();
        if (!mounted || !_sameProfile || day != _day) return;
      }
      if (!await _authorizeAttendanceSetting('school_calendar/${dates.first}/${dates.last}')) return;
      if (day != _day) return;
      final batch = db.batch();
      for (final key in dates) {
        final ref = db.collection('school_calendar').doc(key);
        final before = expected[key];
        batch.requireUnchanged(ref, before);
        batch.set(ref, {
          'date': key, 'isOpen': open, 'reason': note,
          'previousCalendarPolicy': {'isOpen': before?['isOpen'], 'reason': before?['reason']},
          'updatedAt': FieldValue.serverTimestamp(),
          'updatedBy': FirebaseAuth.instance.currentUser?.email ?? 'Admin',
        }, const SetOptions(merge: true));
      }
      await batch.commit();
      if (mounted && _sameProfile) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Calendar saved locally. School sync pending.')));
        await _load();
      }
      if (_sameProfile) await WindowsConnectionCenter.refreshProfileAndSync();
    }
    } catch (e) {
      if (mounted && _sameProfile) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Calendar save/sync needs attention: $e')));
    } finally {
      reason.dispose();
      if (mounted) setState(() => _calendarSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) { WindowsAppearance.watch(context);
    if (FirebaseFirestore.instance.activeProfileId != _profileId) {
      return const Scaffold(body: Center(child: Text('School changed. Reopen Attendance.')));
    }
    return Scaffold(
    appBar: AppBar(
      title: const Text('Attendance & school calendar'),
      actions: [IconButton(tooltip: 'Refresh local attendance', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh))],
    ),
    body: LayoutBuilder(
      builder: (ctx, c) {WindowsAppearance.watch(ctx);
        final desktop = c.maxWidth >= 1100 && c.maxHeight >= 750;
        final allRows = _displayRows;
        final visibleRecords = _filterRecords(allRows);
        final pages = visibleRecords.isEmpty ? 1 : (visibleRecords.length + _pageSize - 1) ~/ _pageSize;
        final page = _pageIndex >= pages ? pages - 1 : _pageIndex;
        final pageRows = visibleRecords.skip(page * _pageSize).take(_pageSize);
        final classReceiptReady = _pendingClassDay == schoolDateKey(_day) && _pendingClassAvailable && _pendingClassError == null;
        final pendingClassCount = classReceiptReady
            ? _pendingClassRecords.where((r) => r['cloudflareState'] != 'completed').length
            : null;
        final classNames = _roster
            .map((r) => _value(r, 'studentClass'))
            .where((v) => RegExp(r'^Class (?:[1-9]|1[0-2])        Widget filter(String label, String value, Iterable<String> options, ValueChanged<String> change) {
          final values = options.where((v) => v.isNotEmpty).toSet().toList()..sort();
          return SizedBox(width: 155, child: DropdownButtonFormField<String>(
            value: values.contains(value) ? value : '',
            isExpanded: true, decoration: InputDecoration(labelText: label),
            items: [const DropdownMenuItem(value: '', child: Text('All')),
              for (final v in values) DropdownMenuItem(value: v, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() { change(v ?? ''); _pageIndex = 0; }),
          ));
        }
        final cal = Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'School calendar',
                  style: TextStyle(fontFamily: 'Segoe UI', fontSize: 18, fontWeight: FontWeight.w700),
                ),
                CalendarDatePicker(
                  initialDate: _day,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                  onDateChanged: (d) {
                    setState(() { _day = d; _records = []; _calendar = {}; _roster = []; _rosterReady = false; _pageIndex = 0;
                      _classFilter = ''; _sectionFilter = ''; _statusFilter = ''; _pendingClassRecords = []; _pendingClassDay = null; _pendingClassAvailable = false; _pendingClassError = null; });
                    _load();
                  },
                ),
                Text(
                  _loading ? 'Reading calendar…' : _error != null ? 'Calendar status unavailable' :
                    _schoolOpen ? 'School open' : 'School closed',
                  style: const TextStyle(fontFamily: 'Segoe UI', fontWeight: FontWeight.bold),
                ),
                if ((_calendar['reason']?.toString() ?? '').isNotEmpty)
                  Text(_calendar['reason'].toString()),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _loading || _error != null || _calendarSaving ? null : _calendarEdit,
                  icon: const Icon(Icons.edit_calendar),
                  label: const Text('Set open / closed'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _loading || _error != null || _weekSaving ? null : _editWeeklyHolidays,
                  icon: const Icon(Icons.date_range), label: const Text('Weekly holidays'),
                ),
              ],
            ),
          ),
        );
        final ready = !_loading && _error == null;
        Widget metric(String label, Object? count, IconData icon) => Card(
          margin: EdgeInsets.zero,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9), child: Row(
            mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 22), const SizedBox(width: 9),
              Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(label, style: const TextStyle(fontSize: 11)),
                Text(ready ? (count?.toString() ?? '—') : '—',
                  style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
              ]),
            ],
          )),
        );
        Color rowStatusColor(String status) {
          final value = status.toLowerCase();
          if (value.contains('present') || value == 'checked in' || value == 'checked out') return Colors.green;
          if (value.contains('absent')) return Colors.redAccent;
          if (value.contains('leave')) return Colors.lightBlueAccent;
          if (value.contains('review')) return Colors.deepOrangeAccent;
          if (value.contains('pending') || value.contains('processing') || value.contains('retry')) return Colors.orangeAccent;
          if (value.contains('verified') || value.contains('saved')) return Colors.green;
          if (value.contains('not marked') || value.contains('school closed')) return Colors.orangeAccent;
          if (value.contains('late')) return Colors.amber;
          return WindowsAppearance.foreground(Colors.white70);
        }
        Widget rowBadge(String label) {
          final color = rowStatusColor(label);
          final lower = label.toLowerCase();
          final icon = lower.contains('present') ? Icons.check_circle_outline
              : lower.contains('absent') ? Icons.person_off_outlined
              : lower.contains('leave') ? Icons.event_available
              : lower.contains('pending') ? Icons.cloud_upload_outlined
              : lower.contains('review') ? Icons.rule
              : Icons.info_outline;
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: color.withOpacity(.12),
              border: Border.all(color: color.withOpacity(.4)),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 5),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w700)),
            ]),
          );
        }
        String rowSyncStatus(Map<String, dynamic> row) {
          if (row['_cloudflarePending'] == true) {
            switch (row['cloudflareState']) {
              case 'completed': return 'Drive verified · local pending';
              case 'needsAttention': return 'Needs review';
              case 'processing': return 'Cloudflare processing';
              case 'retry': return 'Cloudflare retry';
              default: return 'Cloudflare pending';
            }
          }
          if (row['driveProofVerified'] == true) return 'Drive verified';
          if (row['cloudflareAcceptedAt'] is num) return 'Cloudflare saved';
          if (row['source'] == 'CLASS_TEACHER') return 'School record';
          if (row['_localUnrecorded'] == true) return 'Not submitted';
          return 'Local record';
        }
        Widget rowActions(Map<String, dynamic> row) => PopupMenuButton<String>(
          tooltip: 'Attendance actions',
          onSelected: (action) {
            if (action == 'person_history') _personHistory(row);
            if (action == 'audit') _showAttendanceAuditHistory(row);
            if (action == 'mobile_sync') _showMobileOperationStatus(row);
            if (action == 'correct') _correctAttendance(row);
            if (action == 'half_day_approved') _reviewHalfDay(row, 'approved');
            if (action == 'half_day_rejected') _reviewHalfDay(row, 'rejected');
            if (action == 'absent') _markVerifiedAbsent(row);
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'person_history', child: Text('Person history')),
            const PopupMenuItem(value: 'audit', child: Text('Correction audit history')),
            const PopupMenuItem(value: 'mobile_sync', child: Text('Mobile operation sync status')),
            if (row['_localUnrecorded'] != true && row['_cloudflarePending'] != true)
              const PopupMenuItem(value: 'correct', child: Text('Correct attendance')),
            if (_role != 'student' && row['_localUnrecorded'] == true && _rowStatus(row) == 'Not marked locally')
              const PopupMenuItem(value: 'absent', child: Text('Mark verified absent')),
            if (row['shortScanInterval'] == true && row['halfDayVerified'] != true) ...[
              const PopupMenuItem(value: 'half_day_approved', child: Text('Approve half-day')),
              const PopupMenuItem(value: 'half_day_rejected', child: Text('Reject half-day')),
            ],
          ],
          child: const Icon(Icons.more_horiz),
        );
        final recordsTable = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 42,
            dataRowMinHeight: 42,
            dataRowMaxHeight: 50,
            horizontalMargin: 12,
            columnSpacing: 20,
            columns: _role == 'student'
                ? const [
                    DataColumn(label: Text('Student name')),
                    DataColumn(label: Text('Class / ID')),
                    DataColumn(label: Text('Attendance status')),
                    DataColumn(label: Text('Marked by')),
                    DataColumn(label: Text('Marked at IST')),
                    DataColumn(label: Text('Sync status')),
                    DataColumn(label: Text('Actions')),
                  ]
                : const [
                    DataColumn(label: Text('Name')),
                    DataColumn(label: Text('ID / Designation')),
                    DataColumn(label: Text('Check-in')),
                    DataColumn(label: Text('Check-out')),
                    DataColumn(label: Text('Date')),
                    DataColumn(label: Text('Status')),
                    DataColumn(label: Text('Scan interval')),
                    DataColumn(label: Text('History')),
                  ],
            rows: pageRows.map((r) {
              if (_role == 'student') {
                final id = _value(r, 'displayId').isNotEmpty ? _value(r, 'displayId') : _value(r, 'rollNo');
                final classId = [_value(r, 'studentClass'), id].where((v) => v.isNotEmpty).join(' • ');
                final status = r['_cloudflarePending'] == true
                    ? (r['attendanceStatus'] == 'present' ? 'Present' : r['attendanceStatus'] == 'absent' ? 'Absent' : 'Leave')
                    : _rowStatus(r);
                final markedTime = _time(r['markedAt']);
                final markedAt = markedTime == '—' ? '—' : (r['date']?.toString() ?? schoolDateKey(_day)) + ' ' + markedTime;
                final sync = rowSyncStatus(r);
                return DataRow(cells: [
                  DataCell(Text(r['name']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DataCell(Text(classId, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DataCell(rowBadge(status)),
                  DataCell(Text(_markedBy(r), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DataCell(Text(markedAt, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DataCell(rowBadge(sync)),
                  DataCell(rowActions(r)),
                ]);
              }
              return DataRow(cells: [
                DataCell(Text(r['name']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis)),
                DataCell(Text(
                  _value(r, 'displayId').isNotEmpty ? _value(r, 'displayId') : _value(r, 'designation'),
                  maxLines: 1, overflow: TextOverflow.ellipsis)),
                DataCell(Text(_time(r['entryCapturedAt'] ?? r['checkIn']))),
                DataCell(Text(_time(r['exitCapturedAt'] ?? r['checkOut']))),
                DataCell(Text(r['date'].toString())),
                DataCell(rowBadge(_rowStatus(r))),
                DataCell(Tooltip(message: 'Time between device-reported captures; not payroll working hours.', child: Text(_capturedDuration(r)))),
                DataCell(rowActions(r)),
              ]);
            }).toList(),
          ),
        );
        final table = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 10,
              children: [
                Text(
                  attendanceReportPeriod(_day, _period),
                  style: const TextStyle(fontFamily: 'Segoe UI', 
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Row(mainAxisSize: MainAxisSize.min, children: [
                PopupMenuButton<String>(
                  tooltip: 'Attendance options', icon: const Icon(Icons.more_vert),
                  enabled: !_scheduleSaving,
                  onSelected: (action) {
                    if (action == 'schedule') unawaited(_editSchedule());
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'schedule', child: Text('Attendance schedule')),
                  ],
                ),
                Wrap(spacing:6,children:[
                  for(final option in const <List<String>>[
                    ['student','Students'],['teacher','Teachers'],
                    ['office_staff','Office Staff'],['other_staff','Other Staff'],
                  ])
                    ChoiceChip(label:Text(option[1]),selected:_role==option[0],
                      onSelected:(_){
                        setState((){
                          _role=option[0];_records=[];_roster=[];_rosterReady=false;_pageIndex=0;
                          _pendingClassRecords=[];_pendingClassDay=null;_pendingClassAvailable=false;_pendingClassError=null;
                          _classFilter='';_sectionFilter='';_statusFilter='';_personFilter='';
                        });
                        unawaited(_load());
                      }),
                ]),
                ]),
              ],
            ),
            const SizedBox(height: 12),
            if (_role == 'student') Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: !_sameProfile ? null : () => showWindowsClassTeacherAssignment(context,
                  profileId: _profileId, proxy: false, authorize: _authorizeAttendanceSetting),
                icon: const Icon(Icons.groups), label: const Text('Class Teacher Assignment')),
              OutlinedButton.icon(
                onPressed: !_sameProfile ? null : () => showWindowsClassTeacherAssignment(context,
                  profileId: _profileId, proxy: true, authorize: _authorizeAttendanceSetting),
                icon: const Icon(Icons.person_add_alt_1), label: const Text('Proxy Teacher (Today)')),
            ]),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'day', label: Text('Daily')),
                  ButtonSegment(value: 'month', label: Text('Monthly')), ButtonSegment(value: 'year', label: Text('Yearly'))],
                selected: {_period}, onSelectionChanged: (v) => _changePeriod(v.first)),
              OutlinedButton.icon(onPressed: !ready || _exporting || visibleRecords.isEmpty ? null : () => _export(false),
                icon: const Icon(Icons.print), label: const Text('A4 preview / PDF')),
              OutlinedButton.icon(onPressed: !ready || _exporting || visibleRecords.isEmpty ? null : () => _export(false, xlsx: true),
                icon: const Icon(Icons.table_chart), label: const Text('Excel XLSX')),
              OutlinedButton.icon(onPressed: !ready || _exporting || visibleRecords.isEmpty ? null : () => _export(true),
                icon: const Icon(Icons.download), label: const Text('CSV')),
              if (_personFilter.isNotEmpty) TextButton.icon(onPressed: () => setState(() { _personFilter = ''; _pageIndex = 0; }),
                icon: const Icon(Icons.close), label: const Text('Clear person history filter')),
            ]),
            const SizedBox(height: 18),
            if (_role == 'student')
              Text(
                _loading ? 'Loading class attendance…' : _error != null ? 'Attendance read needs attention'
                    : 'Verified class marks: ' + attendanceStatusCount(allRows, 'present').toString()
                      + ' present / ' + attendanceStatusCount(allRows, 'absent').toString()
                      + ' absent / ' + attendanceStatusCount(allRows, 'leave').toString() + ' leave',
                style: TextStyle(fontSize: 11, color: WindowsAppearance.foreground(Colors.white54)),
              )
            else
              Text(
                _loading ? 'Loading attendance…' : _error != null ? 'Attendance read needs attention' :
                'Recorded check-ins: ' + _uniqueCount('checkIn').toString() + ' • Recorded check-outs: ' + _uniqueCount('checkOut').toString(),
                style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54)),
              ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if(_role=='student') ...[
                metric('Present',attendanceStatusCount(allRows,'present'),Icons.check_circle_outline),
                metric('Absent',attendanceStatusCount(allRows,'absent'),Icons.person_off_outlined),
                metric('Leave',attendanceStatusCount(allRows,'leave'),Icons.event_available),
                if (_todayView && _rosterReady) ...[
                  metric('Local directory', _roster.length, Icons.groups),
                  if (_schoolOpen) metric('Not marked locally', allRows.where((r) => r['_localUnrecorded'] == true).length, Icons.pending_actions),
                  metric('Cloudflare pending', pendingClassCount, Icons.cloud_upload_outlined),
                ],
              ]else ...[
                metric('Recorded check-ins', _uniqueCount('checkIn'), Icons.login),
                metric('Recorded check-outs', _uniqueCount('checkOut'), Icons.logout),
              ],
              if (allRows.any((r) => r['lateArrival'] is bool)) metric('Late', allRows.where((r) => r['lateArrival'] == true).length, Icons.schedule),
              if (allRows.any((r) => r['shortScanInterval'] is bool)) metric('Half-day review', allRows.where((r) => r['shortScanInterval'] == true).length, Icons.timelapse),
              if (_role != 'student' && _todayView && _rosterReady) ...[
                metric('Local directory', _roster.length, Icons.groups),
                if (_schoolOpen) metric('Not marked locally', allRows.where((r) => r['_localUnrecorded'] == true).length, Icons.pending_actions),
                if (_leaveReady) metric('Approved leave', allRows.where((r) => _rowStatus(r).startsWith('Approved ')).length, Icons.event_available),
              ],
            ]),
            if (!_todayView) const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('Historical report: recorded evidence only. Historical roster membership is not verified.')),
            if (_role == 'student' && _todayView && _rosterReady)
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        const Expanded(child: Text('Class-wise attendance', style: TextStyle(fontWeight: FontWeight.w700))),
                        Text(classNames.length.toString() + ' classes', style: const TextStyle(fontSize: 11)),
                      ]),
                      const SizedBox(height: 7),
                      if (classCards.isEmpty)
                        const Text('No valid class assignments found in the student directory.')
                      else
                        SizedBox(
                          height: 74,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(children: classCards),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (_role == 'student' && _studentLeaveReady)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: desktop ? 520 : c.maxWidth - 28,
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(children: [
                              const Expanded(child: Text('School sync status', style: TextStyle(fontWeight: FontWeight.w700))),
                              TextButton.icon(
                                onPressed: _syncStatusLoading ? null : _refreshSyncStatus,
                                icon: _syncStatusLoading
                                    ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
                                    : const Icon(Icons.refresh, size: 15),
                                label: const Text('Refresh'),
                              ),
                            ]),
                            Row(children: [
                              Expanded(child: Text(
                                'Cloudflare ACK\n' + (_syncStatusLoading ? 'Checking…' : _syncStatusError != null ? 'Unavailable'
                                  : _syncStatus == null ? 'Not checked'
                                  : _syncStatus!['scopeVerified'] != true ? 'Not verified'
                                  : _syncStatus!['lastCloudAckMillis'] is int && (_syncStatus!['lastCloudAckMillis'] as int) > 0
                                      ? 'Verified ' + _time(_syncStatus!['lastCloudAckMillis']) + ' IST'
                                      : 'No verified ACK'),
                                maxLines: 2, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              )),
                              const SizedBox(width: 8),
                              Expanded(child: Text(
                                'Google Drive\n' + (_syncStatusLoading ? 'Checking…' : _syncStatusError != null ? 'Unavailable'
                                  : _syncStatus == null ? 'Not checked'
                                  : measuredDriveProgress(_syncStatus)?['state'] == 'uploading'
                                      ? 'Uploading ' + measuredDriveProgress(_syncStatus)!['percent'].toString() + '%'
                                      : measuredDriveProgress(_syncStatus)?['state'] == 'verifying' ? 'Verifying receipt'
                                      : measuredDriveProgress(_syncStatus)?['state'] == 'completed' ? 'Latest receipt verified'
                                      : driveSaveMessages(_syncStatus).isNotEmpty ? 'Save pending'
                                      : 'No measured progress'),
                                maxLines: 2, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              )),
                              const SizedBox(width: 8),
                              Expanded(child: Text(
                                'Local records\n' + (_loading ? 'Loading' : _error != null ? 'Read needs attention' : 'Records loaded'),
                                maxLines: 2, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              )),
                            ]),
                            if (_syncStatusError != null)
                              Text(_syncStatusError!, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10, color: WindowsAppearance.foreground(Colors.redAccent))),
                            if (measuredDriveProgress(_syncStatus)?['state'] == 'uploading'
                                && measuredDriveProgress(_syncStatus)?['percent'] is num)
                              LinearProgressIndicator(
                                value: ((measuredDriveProgress(_syncStatus)!['percent'] as num).toDouble() / 100).clamp(0, 1),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: desktop ? 215 : c.maxWidth - 28,
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: ExpansionTile(
                        tilePadding: const EdgeInsets.symmetric(horizontal: 10),
                        childrenPadding: const EdgeInsets.symmetric(horizontal: 8),
                        title: const Text('Student leave requests', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          _studentLeaveRequests.where((r) => r['status'] == 'pending').length.toString()
                            + ' pending • ' + _studentLeaveRequests.length.toString() + ' total',
                          style: const TextStyle(fontSize: 11),
                        ),
                        children: _studentLeaveRequests.isEmpty
                            ? [const ListTile(title: Text('No student leave requests.'))]
                            : _studentLeaveRequests.take(30).map((request) => ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(request['studentName']?.toString() ?? 'Student', maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  (request['startDate']?.toString() ?? '') + ' – ' + (request['endDate']?.toString() ?? '')
                                    + ' • ' + (request['status']?.toString() ?? 'pending'),
                                  maxLines: 2, overflow: TextOverflow.ellipsis,
                                ),
                                trailing: request['status'] == 'pending'
                                    ? Wrap(mainAxisSize: MainAxisSize.min, children: [
                                        IconButton(tooltip: 'Approve leave', onPressed: _studentLeaveSaving ? null : () => _reviewStudentLeave(request, 'approved'),
                                          icon: const Icon(Icons.check_circle_outline, size: 18)),
                                        IconButton(tooltip: 'Reject leave', onPressed: _studentLeaveSaving ? null : () => _reviewStudentLeave(request, 'rejected'),
                                          icon: const Icon(Icons.cancel_outlined, size: 18)),
                                      ])
                                    : Text(request['status'].toString().toUpperCase()),
                              )).toList(),
                      ),
                    ),
                  ),
                ],
              )
            else
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  child: Row(children: [
                    const Expanded(child: Text('School sync status', style: TextStyle(fontWeight: FontWeight.w700))),
                    if (_syncStatusError != null)
                      Expanded(child: Text(_syncStatusError!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    TextButton.icon(onPressed: _syncStatusLoading ? null : _refreshSyncStatus,
                      icon: const Icon(Icons.refresh, size: 15), label: const Text('Refresh')),
                    const SizedBox(width: 8),
                    Text(_syncStatus == null ? 'Not checked' : (_syncStatus!['scopeVerified'] == true ? 'School scope verified' : 'Not verified'),
                      style: const TextStyle(fontSize: 11)),
                  ]),
                ),
              ),
            if (_role == 'student' && _todayView && _pendingClassError != null)
              Card(
                margin: const EdgeInsets.only(top: 6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(children: [
                    const Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent, size: 18),
                    const SizedBox(width: 7),
                    Expanded(child: Text(_pendingClassError!, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11))),
                    TextButton.icon(
                      onPressed: _pendingClassLoading ? null : () => unawaited(_refreshPendingClasses()),
                      icon: _pendingClassLoading
                        ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh, size: 15),
                      label: const Text('Retry'),
                    ),
                  ]),
                ),
              ),
            if (_role == 'student' && _todayView && allRows.any((r) => r['_cloudflarePending'] == true))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  allRows.where((r) => r['_cloudflarePending'] == true).length.toString()
                    + ' verified Cloudflare rows awaiting local records. Official reports exclude these rows.',
                  style: const TextStyle(fontSize: 10),
                ),
              ),
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('Mobile attendance • local school records • India time (IST). Missing records do not confirm absence.',
                style: TextStyle(fontSize: 10)),
            ),
            const SizedBox(height: 10),
            TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search name / class / ID'),
              onChanged: (v) => setState(() { _search = v.trim().toLowerCase(); _pageIndex = 0; }),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 8, children: [
              if (_role == 'student') ...[
                filter('Class', _classFilter, allRows.map((r) => _value(r,'studentClass')), (v) { _classFilter = v; _sectionFilter = ''; }),
                filter('Section', _sectionFilter, allRows.where((r) => _classFilter.isEmpty || _value(r,'studentClass') == _classFilter).map((r) => _value(r,'section')), (v) => _sectionFilter = v),
              ],
              filter('Status', _statusFilter, allRows.map(_rowStatus), (v) => _statusFilter = v),
            ]),
            const SizedBox(height: 16),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent))),
            if (ready && allRows.isNotEmpty && visibleRecords.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('No records match your search.')),
            if (ready && allRows.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 35),
                child: Text('No attendance records for this period.'),
              ),
            if (desktop) Expanded(child: SingleChildScrollView(child: recordsTable))
            else recordsTable,
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              Text('${visibleRecords.length} rows • Page ${page + 1} of $pages'),
              IconButton(tooltip: 'Previous page', onPressed: page == 0 ? null : () => setState(() => _pageIndex = page - 1),
                icon: const Icon(Icons.chevron_left)),
              IconButton(tooltip: 'Next page', onPressed: page + 1 >= pages ? null : () => setState(() => _pageIndex = page + 1),
                icon: const Icon(Icons.chevron_right)),
            ]),
          ],
        );
        if (desktop) {
          return Padding(padding: const EdgeInsets.all(20), child: Row(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 320, child: SingleChildScrollView(child: cal)),
              const SizedBox(width: 12),
              Expanded(child: table),
            ],
          ));
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: c.maxWidth < 950
              ? Column(children: [cal, const SizedBox(height: 20), table])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 350, child: cal),
                    const SizedBox(width: 24),
                    Expanded(child: table),
                  ],
                ),
        );
      },
    ),
  ); }
}

class WindowsSupportScreen extends StatefulWidget {
  const WindowsSupportScreen({super.key, this.inbox});
  final DeveloperInbox? inbox;
  @override
  State<WindowsSupportScreen> createState() => _WindowsSupportScreenState();
}

class _WindowsSupportScreenState extends State<WindowsSupportScreen> {
  final _message = TextEditingController();
  final _subject = TextEditingController();
  Uint8List? _screenshot;
  bool _choosingScreenshot = false;
  String? _resolvingTicket;
  String _category = 'General';
  final _support = SchoolSupportClient();
  late final DeveloperInbox _inbox = widget.inbox ?? DeveloperInbox();
  bool get _ownsInbox => widget.inbox == null;
  Timer? _inboxTimer;
  @override
  void initState() {
    super.initState();
    if (_ownsInbox) {
      unawaited(_inbox.initialize());
      _inboxTimer = Timer.periodic(const Duration(seconds: 15), (_) => unawaited(_inbox.tick()));
      unawaited(_inbox.flushSupport());
    }
  }
  bool _busy = false;
  String? _error;
  @override
  void dispose() {
    _inboxTimer?.cancel();
    if (_ownsInbox) _inbox.dispose();
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _resolveRecentTicket(Map<String,dynamic> ticket) async {
    if (_resolvingTicket != null || !_support.current || ticket['status'] == 'resolved') return;
    if (!await confirmSupportResolution(context) || !mounted || _resolvingTicket != null) return;
    setState(() => _resolvingTicket = ticket['id'] as String);
    try {
      final row = await _support.markResolved(ticket);
      if (!mounted || !_support.current) return;
      _inbox.acceptResolvedTicket(row);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ticket resolved. Saved in Complaint history.')));
      unawaited(_inbox.refresh());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))));
    } finally {
      if (mounted) setState(() => _resolvingTicket = null);
    }
  }

  Future<void> _chooseScreenshot() async {
    if (_busy || _choosingScreenshot) return;
    setState(()=>_choosingScreenshot=true);
    try {
      final account=await CentralSchoolCloud.saved();
      if(account.isEmpty){
        final remote=await WindowsFirebaseRemote.status();
        if(!remote.authenticated||remote.schoolIdentity!=remote.projectId)throw StateError('Connect the original school administrator before attaching a screenshot.');
      }
      final file=await support_files.openFile(acceptedTypeGroups:[const support_files.XTypeGroup(label:'PNG screenshot',extensions:['png'])]);
      if(file==null || !mounted) return;
      if(await file.length()>5*1024*1024) throw StateError('Choose a PNG under 5 MB.');
      final bytes=await file.readAsBytes();
      if(bytes.length<33 || bytes.length>5*1024*1024 || bytes[0]!=137 || bytes[1]!=80 || bytes[2]!=78 || bytes[3]!=71) throw StateError('Choose a PNG screenshot.');
      final header=ByteData.sublistView(bytes);
      final w=header.getUint32(16),h=header.getUint32(20);
      if(w<1||h<1||w>4096||h>4096) throw StateError('Use a screenshot no larger than 4096 × 4096.');
      final decoded=support_image.decodePng(bytes);
      if(decoded==null) throw StateError('PNG could not be read.');
      Uint8List? safe;
      for(final limit in [1280,960,720,480]){
        final resized=w>limit||h>limit ? support_image.copyResize(decoded,width:w>=h?limit:null,height:h>w?limit:null) : decoded;
        final clean=support_image.Image(width:resized.width,height:resized.height,numChannels:3);
        support_image.compositeImage(clean,resized);
        final png=support_image.encodePng(clean);
        if(png.length<=98304){safe=png;break;}
      }
      if(safe==null) throw StateError('Screenshot is too detailed. Crop it to the relevant error and try again.');
      final preview=safe;
      if(!mounted) return;
      final approved=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Review screenshot before attaching'),
        content:SizedBox(width:680,child:Column(mainAxisSize:MainAxisSize.min,children:[
          Flexible(child:Image.memory(preview,fit:BoxFit.contain)),
          const SizedBox(height:12),
          const Text('Only attach the relevant error. Remove passwords, student names, IDs, photos and other private information first. This image will be visible to the developer.'),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Attach screenshot'))],
      ));
      if(mounted && approved==true) setState(()=>_screenshot=preview);
    }catch(e){if(mounted)setState(()=>_error=e.toString().replaceFirst('Bad state: ',''));}
    finally{if(mounted)setState(()=>_choosingScreenshot=false);}
  }

  Future<void> _send() async {
    if (_busy || _choosingScreenshot) return;
    final body = _message.text.trim();
    final subject = _subject.text.trim();
    if (subject.isEmpty || body.length < 10) {
      setState(
        () => _error = 'Enter a subject and describe the problem in at least 10 characters.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final account = await CentralSchoolCloud.saved();
      String os = 'Windows';
      try { if (Platform.isWindows) os = Platform.operatingSystemVersion; } catch (_) {}
      final text = 'Subject: $subject\nCategory: $_category\nApp: ${WindowsPlatformClient.version}\nOS: $os\n\n$body';
      if (text.length > 3000) throw StateError('Total complaint is too long.');
      if(account.isNotEmpty&&(account['uid'] is! String||account['schoolId']!=FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']))throw StateError('School account changed.');
      final sent=await _support.send(text,WindowsPlatformClient.version,screenshot:_screenshot==null?null:base64Encode(_screenshot!));
      if (!mounted) return;
      _message.clear();
      _subject.clear();
      _screenshot=null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sent
          ? 'Complaint sent to the developer.'
          : 'Complaint saved locally. Delivery pending — see Complaint history.')));
      unawaited(_inbox.refresh());
    } catch (e) {
      if (mounted)
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) { WindowsAppearance.watch(context); return  Scaffold(
    appBar: AppBar(title: const Text('App Support'), actions: [TextButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => WindowsComplaintHistory(onResolved: _inbox.acceptResolvedTicket))), icon: const Icon(Icons.history), label: const Text('Complaint history'))]),
    body: Stack(children: [SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(28, 28, 92, 28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Contact the developer',
                style: TextStyle(fontFamily: 'Segoe UI', fontSize: 25, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              const Text(
                'Tell us which screen had a problem and what happened.',
              ),
              const SizedBox(height: 16),
              AnimatedBuilder(animation: _inbox, builder: (context, _) {
                final tickets = _inbox.supportTickets;
                final activeTickets = tickets?.where((r) => r['status'] == 'open' || r['status'] == 'in_progress').toList() ?? <Map<String,dynamic>>[];
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final entry in ['Total','Open','In progress','Resolved'])
                      SizedBox(width: 145, child: Card(child: Padding(
                        padding: const EdgeInsets.all(12), child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(entry),
                            Text(tickets == null ? '—' : '${entry == 'Total' ? tickets.length : tickets.where((r) => r['status'] == entry.toLowerCase().replaceAll(' ','_')).length}',
                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ))),
                  ]),
                  if (tickets == null || _inbox.error != null)
                    const Text('Ticket totals require a verified refresh; cached information may be stale.'),
                  if (tickets != null) ...[
                    const SizedBox(height: 8),
                    Row(children: [
                      const Expanded(child: Text('Recent tickets', style: TextStyle(fontWeight: FontWeight.bold))),
                      TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => WindowsComplaintHistory(onResolved: _inbox.acceptResolvedTicket))), child: const Text('View history')),
                    ]),
                    if (activeTickets.isEmpty) const Text('No active support tickets.'),
                    for (final ticket in activeTickets.take(3))
                      Card(child: ListTile(
                        title: Text(ticket['message']?.toString().split('\n').first ?? 'Support ticket', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${ticket['status']} • ${formatNoticeIst(noticeMillis(ticket['createdAt']))}'),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          TextButton.icon(
                            onPressed: _resolvingTicket != null ? null : () => _resolveRecentTicket(ticket),
                            icon: const Icon(Icons.check_circle_outline),
                            label: Text(_resolvingTicket == ticket['id'] ? 'Resolving…' : 'Mark as Resolved'),
                          ),
                          const Icon(Icons.chevron_right),
                        ]),
                        onTap: () async {
                          await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                            WindowsComplaintThread(client: SchoolSupportClient(), complaint: ticket,
                              onResolved: _inbox.acceptResolvedTicket)));
                          if (mounted) unawaited(_inbox.refresh());
                        },
                      )),
                  ],
                ]);
              }),
              const SizedBox(height: 22),
              TextField(controller: _subject, enabled: !_busy, maxLength: 120,
                decoration: const InputDecoration(labelText: 'Subject')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [for (final c in ['General','Sync Engine','Student Records','Fees','Exam Center','Attendance','Staff salary','App update','Other'])
                  DropdownMenuItem(value: c, child: Text(c))],
                onChanged: _busy ? null : (v) => setState(() => _category = v ?? 'General')),
              const SizedBox(height: 12),
              TextField(
                controller: _message,
                enabled: !_busy,
                minLines: 7,
                maxLines: 12,
                maxLength: 2800,
                decoration: const InputDecoration(
                  labelText: 'Your complaint',
                  hintText: 'Describe the issue. Do not include passwords or student personal data.',
                ),
              ),
              Wrap(spacing:8,runSpacing:8,children:[
                OutlinedButton.icon(onPressed:_busy||_choosingScreenshot?null:_chooseScreenshot,
                  icon:const Icon(Icons.attach_file),label:Text(_choosingScreenshot?'Preparing…':_screenshot==null?'Attach PNG screenshot':'Replace screenshot')),
                if(_screenshot!=null) TextButton.icon(onPressed:_busy?null:()=>setState(()=>_screenshot=null),
                  icon:const Icon(Icons.close),label:const Text('Remove screenshot')),
              ]),
              if(_screenshot!=null) Align(alignment:Alignment.centerLeft,child:SizedBox(height:100,child:Image.memory(_screenshot!,fit:BoxFit.contain))),
              const Text('App version and Windows version are included. Do not include credentials or private school records.'),
              if (_error != null)
                Text(_error!, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent))),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _busy ? null : _send,
                icon: const Icon(Icons.send_outlined),
                label: Text(_busy ? 'Sending…' : 'Send complaint'),
              ),
            ],
          ),
        ),
      ),
    ),
      Positioned(top: 28, right: 28, child: AnimatedBuilder(
        animation: _inbox,
        builder: (context, _) { WindowsAppearance.watch(context); return  IconButton(
          tooltip: 'Notifications',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  DeveloperInboxScreen(inbox: _inbox); })),
          icon: Badge(isLabelVisible: _inbox.unread > 0,
            label: Text('${_inbox.unread}'), child: const Icon(Icons.notifications_outlined)),
        ); },
      )),
    ]),
  ); }
}

class SchoolPromotionService {
  static int? nextClassNumber(int current) {
    if (current < 1 || current > 12)
      throw ArgumentError('Invalid student class.');
    return current == 12 ? null : current + 1;
  }

  static Future<bool> forceEnabled() async =>
      (await FirebaseFirestore.instance
              .collection('school_settings')
              .doc('promotion_policy')
              .get())
          .data()?['allowForcedPromotion'] ==
      true;
  static Future<bool> isFinal(
    Map<String, dynamic> exam, {
    DateTime? now,
    int? rolloverMonth,
    bool allowPreviousSession = false,
  }) async {
    final db = FirebaseFirestore.instance,
        profile = FirebaseFirestore.instance.activeProfileId;
    final id = exam['examId']?.toString() ?? '';
    if (id.isEmpty) return false;
    final definitions = await Future.wait([
      db.collection('exams').doc(id).get(),
      db.collection('_local_exam_center_exams').doc(id).get(),
      db.collection('school_settings').doc('exam_$id').get(),
    ]);
    if (db.activeProfileId != profile)
      throw StateError('School changed during final-exam verification.');
    final month = rolloverMonth ?? await PromotionSessionPolicy.rolloverMonth();
    final existing = definitions.where((d) => d.exists).toList();
    final definition = existing.isEmpty ? null : existing.first.data();
    return definition?['isFinal'] == true &&
        PromotionSessionPolicy.matches(
          definition!,
          now ?? DateTime.now(),
          month,
          allowPreviousSession: allowPreviousSession,
        );
  }

  /// A promotion is a stable-person class update, never a delete/create.
  /// The durable local student + audit batch is sent by the existing Sync Engine.
  static Future<String> apply({
    required String studentId,
    required Map<String, dynamic> student,
    required Map<String, dynamic> exam,
    required String result,
    bool force = false,
    String reason = '',
  }) async {
    final db = FirebaseFirestore.instance;
    final profile = db.activeProfileId;
    final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
    void own() {
      if (db.activeProfileId != profile ||
          (db.activeProfileIdentity['schoolSyncId']?.toString() ?? '') != school) {
        throw StateError('School changed during promotion. Reopen Exam Center.');
      }
    }

    final examId = exam['examId']?.toString().trim() ?? '';
    if (studentId.isEmpty || examId.isEmpty || studentId.contains('/')) {
      throw StateError('Valid exam and student IDs are required.');
    }
    if (force) {
      await WindowsAdminSecurity.requireConsumedAction(
        scope:'force-promotion',target:'$studentId/$examId');
      own();
    }
    if (!await isFinal(exam, allowPreviousSession: force)) {
      throw StateError('Only a verified completed Final Exam can change class.');
    }
    own();
    final definition =
        (await db.collection('exams').doc(examId).get()).data() ??
        (await db.collection('_local_exam_center_exams').doc(examId).get()).data();
    own();
    if (definition == null || definition['isFinal'] != true) {
      throw StateError('Final Exam definition is unavailable.');
    }
    final verifiedResult =
        (await db.collection('exam_center_results')
                .doc('${examId}_$studentId').get()).data() ??
        (await db.collection('exam_results')
                .doc('${examId}_$studentId').get()).data() ??
        (await db.collection('_local_exam_center_results')
                .doc('${examId}_$studentId').get()).data();
    own();
    if (verifiedResult == null ||
        verifiedResult['examId'] != null && verifiedResult['examId'] != examId ||
        verifiedResult['studentId'] != null &&
            verifiedResult['studentId'] != studentId ||
        verifiedResult['result'] != result ||
        !{'PASS', 'FAIL'}.contains(result)) {
      throw StateError('Save a matching verified final result before approval.');
    }
    final session = definition['academicSession']?.toString() ?? '';
    final resultSession = verifiedResult['academicSession']?.toString() ?? '';
    if (session != resultSession) {
      throw StateError('Result and Final Exam academic sessions differ.');
    }
    final subjects = (definition['subjects'] as List? ?? [])
        .map((s) => s.toString()).toList();
    if (subjects.isEmpty ||
        subjects.any((subject) => subject.trim().isEmpty) ||
        subjects.map((s) => s.toLowerCase().trim()).toSet().length !=
            subjects.length) {
      throw StateError('Valid Final Exam subjects are required before promotion.');
    }
    {
      final marks = verifiedResult['marks'];
      final maximum = definition['fullMarks'] ?? verifiedResult['fullMarks'];
      final pass = definition['passMarks'] ?? verifiedResult['passMarks'];
      if (marks is! Map || maximum is! num || pass is! num ||
          !maximum.isFinite || maximum <= 0 || !pass.isFinite ||
          pass < 0 || pass > maximum ||
          marks.length != subjects.length ||
          marks.keys.any((k) => !subjects.contains(k)) ||
          subjects.any((s) => marks[s] is! num ||
              !(marks[s] as num).isFinite ||
              (marks[s] as num) < 0 || (marks[s] as num) > maximum)) {
        throw StateError('Final Exam subject marks must be complete and valid.');
      }
      final computed = subjects.every((s) => (marks[s] as num) >= pass)
          ? 'PASS' : 'FAIL';
      if (computed != result) {
        throw StateError('Final result disagrees with saved marks.');
      }
    }
    if (force && (reason.trim().isEmpty || reason.trim().length > 500)) {
      throw StateError('Enter an admin override reason (maximum 500 characters).');
    }
    if (force && !await forceEnabled()) {
      throw StateError('Administrator force-promotion policy is disabled.');
    }
    own();

    final ref = db.collection('students_directory').doc(studentId);
    final live = (await ref.get()).data();
    own();
    if (live == null) throw StateError('Student changed. Refresh Exam Center.');
    if (live['deleted'] == true || live['_syncDeleted'] == true ||
        live['active'] == false ||
        live['status']?.toString().toLowerCase() == 'inactive') {
      throw StateError('Inactive/deleted student cannot be promoted.');
    }
    if (live['schoolId'] != null && live['schoolId'] != school) {
      throw StateError('This student belongs to another school.');
    }
    if (definition['schoolId'] != null && definition['schoolId'] != school ||
        verifiedResult['schoolId'] != null && verifiedResult['schoolId'] != school) {
      throw StateError('Foreign final exam or result.');
    }
    final stableId = live['mobileStableId'] ?? studentId;
    if (verifiedResult['personId'] != null &&
        verifiedResult['personId'] != stableId) {
      throw StateError('Result belongs to a previous student identity.');
    }
    if (live['classMovement'] == 'GRADUATED') {
      throw StateError('A graduated student cannot be promoted again.');
    }
    if (live['promotionExamId'] == examId) {
      if (live['classMovement'] == 'RETAINED' &&
          result == 'FAIL' && !force) return 'Already retained';
      if (live['classMovement'] != 'RETAINED') return 'Already processed';
    }
    if (force && (result != 'FAIL' ||
        live['classMovement'] != 'RETAINED' ||
        live['promotionExamId'] != examId)) {
      throw StateError('Override is allowed only for this retained Final Exam.');
    }
    int classNo(dynamic v) => int.tryParse(
        v?.toString().replaceAll(RegExp(r'[^0-9]'), '') ?? '') ?? 0;
    final currentClass = classNo(live['class']);
    if (currentClass < 1 || currentClass > 12) {
      throw StateError('Invalid current student class.');
    }
    final definedClass = classNo(definition['studentClass']);
    final resultClass = classNo(verifiedResult['studentClass']);
    if (live['studentClass'] != null &&
        classNo(live['studentClass']) != currentClass) {
      throw StateError('Conflicting student class fields; reconcile before promotion.');
    }
    if ((definedClass != 0 && definedClass != currentClass) ||
        (resultClass != 0 && resultClass != currentClass)) {
      throw StateError('Student class changed since the Final Exam result.');
    }
    final movement = result == 'FAIL' && !force ? 'RETAINED' :
        currentClass == 12 ? 'GRADUATED' :
        force ? 'FORCE_PROMOTED' : 'PROMOTED';
    final nextClass = movement == 'PROMOTED' || movement == 'FORCE_PROMOTED'
        ? 'Class ${currentClass + 1}' : live['class']?.toString() ?? '';
    final roll = live['rollNo']?.toString() ?? '';
    if (nextClass != live['class']) {
      // Reject occupied slots; never generate a replacement student ID.
      final directory = await db.collection('students_directory').get();
      own();
      if (directory.docs.any((row) =>
          row.id != studentId &&
          row.data()['class'] == nextClass &&
          row.data()['rollNo']?.toString() == roll &&
          (row.data()['section']?.toString().trim() ?? '') ==
              (live['section']?.toString().trim() ?? '') &&
          row.data()['deleted'] != true &&
          row.data()['_syncDeleted'] != true)) {
        throw StateError('Roll $roll in $nextClass is occupied. Resolve before promotion.');
      }
    }
    own();
    final now = DateTime.now().millisecondsSinceEpoch;
    final shared = <String, dynamic>{
      'promotionExamId': examId,
      'lastExamResult': result,
      'lastExamName': definition['examName'] ?? 'Final exam',
      'lastExamTimestamp': now,
      'classChangedBy': FirebaseAuth.instance.currentUser?.email ?? 'Admin',
      'promotionPending': true,
      'promotionSyncState': 'Pending',
      'promotionError': '',
      'classChangedAt': FieldValue.serverTimestamp(),
      'classMovement': movement,
      'promotionTransactionId': 'promotion:$examId:$studentId',
      if (force) 'promotionOverrideReason': reason.trim(),
    };
    final batch = db.batch();
    // Local serialized compare-and-swap blocks stale/duplicate approvals.
    batch.requireUnchanged(ref, live);
    batch.set(ref, {
      ...live, ...shared,
      if (school.isNotEmpty) 'schoolId': school,
      if (nextClass != live['class']) 'previousClass': live['class'],
      'class': nextClass,
      if (live.containsKey('studentClass')) 'studentClass': nextClass,
    });
    final eventRef = db.collection('school_settings')
        .doc('promotion_event_${examId}_${studentId}_$movement');
    if (eventRef.id.length > 200) {
      throw StateError('Promotion audit identity too long; student needs review.');
    }
    batch.requireUnchanged(eventRef, null);
    batch.set(
      eventRef,
      {
        'schoolId': school,
        'studentId': studentId, 'personId': stableId,
        'examId': examId, 'academicSession': session,
        'fromClass': live['class'], 'toClass': nextClass,
        'result': result, 'movement': movement, 'at': now,
        'reason': reason.trim(), 'manualAdminOverride': force,
        'actor': FirebaseAuth.instance.currentUser?.email ?? 'Admin',
      },
    );
    batch.set(
      db.collection('school_settings').doc('promotion_audit_${examId}_$studentId'),
      {
        'schoolId': school,
        'studentId': studentId,
        'personId': stableId,
        'fromClass': live['class'],
        'toClass': nextClass,
        'examId': examId,
        'academicSession': session,
        'result': result,
        'movement': movement,
        'at': now,
        'reason': reason.trim(),
        'manualAdminOverride': force,
        'actor': FirebaseAuth.instance.currentUser?.email ?? 'Admin',
        'syncState': 'Pending',
        'transactionId': 'promotion:$examId:$studentId',
      },
    );
    own();
    await batch.commit();
    own();
    if (movement == 'RETAINED') return 'Retained in $nextClass';
    if (movement == 'GRADUATED') return 'Completed Class 12';
    return 'Promoted to $nextClass • Roll $roll (sync pending)';
  }
}

class PromotionPolicySwitch extends StatefulWidget {
  const PromotionPolicySwitch({super.key});
  @override
  State<PromotionPolicySwitch> createState() => _PromotionPolicySwitchState();
}

class _PromotionPolicySwitchState extends State<PromotionPolicySwitch> {
  bool _enabled = false;
  @override
  void initState() {
    super.initState();
    SchoolPromotionService.forceEnabled().then((v) {
      if (mounted) setState(() => _enabled = v);
    });
  }

  @override
  Widget build(BuildContext context) { WindowsAppearance.watch(context); return  SwitchListTile(
    value: _enabled,
    title: const Text('Allow force promotion of retained students'),
    subtitle: const Text(
      'Final-exam FAIL normally keeps a student in the same class. This switch enables an administrator override.',
    ),
    onChanged: (v) async {
      final db = FirebaseFirestore.instance;
      final profile = db.activeProfileId;
      try {
        final approved=await requestWindowsAdminApproval(context,
          scope:'protected-settings',target:'school_settings/promotion_policy');
        if(approved==null || !mounted || db.activeProfileId!=profile)return;
        await WindowsAdminSecurity.consumeApproval(token:approved,
          scope:'protected-settings',target:'school_settings/promotion_policy');
        if(!mounted || db.activeProfileId!=profile)return;
        await db.collection('school_settings').doc('promotion_policy').set({
          'allowForcedPromotion':v,
          'updatedBy':FirebaseAuth.instance.currentUser?.email ?? 'Admin',
          'updatedAt':FieldValue.serverTimestamp(),
        });
        if(mounted && db.activeProfileId==profile)setState(()=>_enabled=v);
      }catch(error){
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content:Text('Administrator approval failed: $error')));
      }
    },
  ); }
}
).hasMatch(v))
            .toSet()
            .toList()
          ..sort((a, b) => (int.tryParse(a.substring(6)) ?? 0).compareTo(int.tryParse(b.substring(6)) ?? 0));
        final classCards = <Widget>[];
        for (final className in classNames) {
          final members = allRows.where((r) => _value(r, 'studentClass') == className).toList();
          final submitted = members.where((r) => r['source'] == 'CLASS_TEACHER' || r['_cloudflarePending'] == true).length;
          final notMarked = members.where((r) => r['_localUnrecorded'] == true).length;
          final needsReview = members.where((r) => r['cloudflareState'] == 'needsAttention').length;
          classCards.add(Container(
            width: 145,
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              border: Border.all(color: WindowsAppearance.foreground(Colors.white24)),
              borderRadius: BorderRadius.circular(10),
              color: WindowsAppearance.foreground(Colors.white).withOpacity(.035),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(className, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('Submitted: ' + submitted.toString() + ' / ' + members.length.toString(),
                  style: const TextStyle(fontSize: 11)),
                Text(
                  needsReview > 0 ? needsReview.toString() + ' need review' : 'Not marked: ' + notMarked.toString(),
                  style: TextStyle(fontSize: 11, color: needsReview > 0 ? Colors.orangeAccent : WindowsAppearance.foreground(Colors.white70)),
                ),
              ],
            ),
          ));
        }
        Widget filter(String label, String value, Iterable<String> options, ValueChanged<String> change) {
          final values = options.where((v) => v.isNotEmpty).toSet().toList()..sort();
          return SizedBox(width: 155, child: DropdownButtonFormField<String>(
            value: values.contains(value) ? value : '',
            isExpanded: true, decoration: InputDecoration(labelText: label),
            items: [const DropdownMenuItem(value: '', child: Text('All')),
              for (final v in values) DropdownMenuItem(value: v, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() { change(v ?? ''); _pageIndex = 0; }),
          ));
        }
        final cal = Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'School calendar',
                  style: TextStyle(fontFamily: 'Segoe UI', fontSize: 18, fontWeight: FontWeight.w700),
                ),
                CalendarDatePicker(
                  initialDate: _day,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                  onDateChanged: (d) {
                    setState(() { _day = d; _records = []; _calendar = {}; _roster = []; _rosterReady = false; _pageIndex = 0;
                      _classFilter = ''; _sectionFilter = ''; _statusFilter = ''; });
                    _load();
                  },
                ),
                Text(
                  _loading ? 'Reading calendar…' : _error != null ? 'Calendar status unavailable' :
                    _schoolOpen ? 'School open' : 'School closed',
                  style: const TextStyle(fontFamily: 'Segoe UI', fontWeight: FontWeight.bold),
                ),
                if ((_calendar['reason']?.toString() ?? '').isNotEmpty)
                  Text(_calendar['reason'].toString()),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _loading || _error != null || _calendarSaving ? null : _calendarEdit,
                  icon: const Icon(Icons.edit_calendar),
                  label: const Text('Set open / closed'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _loading || _error != null || _weekSaving ? null : _editWeeklyHolidays,
                  icon: const Icon(Icons.date_range), label: const Text('Weekly holidays'),
                ),
              ],
            ),
          ),
        );
        final ready = !_loading && _error == null;
        Widget metric(String label, int count, IconData icon) => Card(
          child: Padding(padding: const EdgeInsets.all(12), child: Row(
            mainAxisSize: MainAxisSize.min, children: [
              Icon(icon), const SizedBox(width: 12),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label), Text(ready ? '$count' : '—',
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              ]),
            ],
          )),
        );
        final recordsTable = SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: [
                  const DataColumn(label: Text('Name')),
                  DataColumn(label: Text('Class / ID')),
                  DataColumn(label: Text('Check-in')),
                  DataColumn(label: Text('Check-out')),
                  DataColumn(label: Text('Date')),
                  DataColumn(label: Text('Status')),
                  if(_role=='student') const DataColumn(label: Text('Marked by')),
                  if(_role=='student') const DataColumn(label: Text('Marked at IST')),
                  const DataColumn(label: Text('Scan interval')),
                  const DataColumn(label: Text('History')),
                ],
                rows: pageRows
                    .map(
                      (r) => DataRow(
                        cells: [
                          DataCell(Text(r['name']?.toString() ?? '')),
                          DataCell(
                            Text(
                              _role == 'student'
                                  ? [_value(r,'studentClass'), _value(r,'rollNo')].where((v) => v.isNotEmpty).join(' • ')
                                  : (_value(r,'displayId').isNotEmpty ? _value(r,'displayId') : attendanceReportIdentity(r)),
                            ),
                          ),
                          DataCell(Text(_time(r['entryCapturedAt'] ?? r['checkIn']))),
                          DataCell(Text(_time(r['exitCapturedAt'] ?? r['checkOut']))),
                          DataCell(Text(r['date'].toString())),
                          DataCell(Text(_rowStatus(r))),
                          if(_role=='student') DataCell(Text(_markedBy(r))),
                          if(_role=='student') DataCell(Text(_time(r['markedAt']))),
                          DataCell(Tooltip(message: 'Time between device-reported captures; not payroll working hours.', child: Text(_capturedDuration(r)))),
                          DataCell(PopupMenuButton<String>(
                            tooltip:'Attendance actions',
                            onSelected:(action){
                              if(action=='person_history')_personHistory(r);
                              if(action=='audit')_showAttendanceAuditHistory(r);
                              if(action=='mobile_sync')_showMobileOperationStatus(r);
                              if(action=='correct')_correctAttendance(r);
                              if(action=='half_day_approved')_reviewHalfDay(r,'approved');
                              if(action=='half_day_rejected')_reviewHalfDay(r,'rejected');
                              if(action=='absent')_markVerifiedAbsent(r);
                            },
                            itemBuilder:(_)=>[
                              const PopupMenuItem(value:'person_history',child:Text('Person history')),
                              const PopupMenuItem(value:'audit',child:Text('Correction audit history')),
                              const PopupMenuItem(value:'mobile_sync',child:Text('Mobile operation sync status')),
                              if(r['_localUnrecorded']!=true&&r['_cloudflarePending']!=true)
                                const PopupMenuItem(value:'correct',child:Text('Correct attendance')),
                              if(_role!='student'&&r['_localUnrecorded']==true&&_rowStatus(r)=='Not marked locally')
                                const PopupMenuItem(value:'absent',child:Text('Mark verified absent')),
                              if(r['shortScanInterval']==true&&r['halfDayVerified']!=true) ...[
                                const PopupMenuItem(value:'half_day_approved',child:Text('Approve half-day')),
                                const PopupMenuItem(value:'half_day_rejected',child:Text('Reject half-day')),
                              ],
                            ],
                            child:const Icon(Icons.more_horiz),
                          )),
                        ],
                      ),
                    )
                    .toList(),
              ),
            );
        final table = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 10,
              children: [
                Text(
                  attendanceReportPeriod(_day, _period),
                  style: const TextStyle(fontFamily: 'Segoe UI', 
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Row(mainAxisSize: MainAxisSize.min, children: [
                PopupMenuButton<String>(
                  tooltip: 'Attendance options', icon: const Icon(Icons.more_vert),
                  enabled: !_scheduleSaving,
                  onSelected: (action) {
                    if (action == 'schedule') unawaited(_editSchedule());
                    if (action == 'class_teacher' || action == 'proxy_teacher') {
                      unawaited(showWindowsClassTeacherAssignment(context,
                        profileId: _profileId, proxy: action == 'proxy_teacher',
                        authorize: _authorizeAttendanceSetting));
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'schedule', child: Text('Schedule')),
                    PopupMenuItem(value: 'class_teacher', child: Text('Class Teacher Assignment')),
                    PopupMenuItem(value: 'proxy_teacher', child: Text('Proxy Teacher Assignment (Today)')),
                  ],
                ),
                Wrap(spacing:6,children:[
                  for(final option in const <List<String>>[
                    ['student','Students'],['teacher','Teachers'],
                    ['office_staff','Office Staff'],['other_staff','Other Staff'],
                  ])
                    ChoiceChip(label:Text(option[1]),selected:_role==option[0],
                      onSelected:(_){
                        setState((){
                          _role=option[0];_records=[];_roster=[];_rosterReady=false;_pageIndex=0;
                          _classFilter='';_sectionFilter='';_statusFilter='';_personFilter='';
                        });
                        unawaited(_load());
                      }),
                ]),
                ]),
              ],
            ),
            const SizedBox(height: 12),
            if (_role == 'student') Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: !_sameProfile ? null : () => showWindowsClassTeacherAssignment(context,
                  profileId: _profileId, proxy: false, authorize: _authorizeAttendanceSetting),
                icon: const Icon(Icons.groups), label: const Text('Class Teacher Assignment')),
              OutlinedButton.icon(
                onPressed: !_sameProfile ? null : () => showWindowsClassTeacherAssignment(context,
                  profileId: _profileId, proxy: true, authorize: _authorizeAttendanceSetting),
                icon: const Icon(Icons.person_add_alt_1), label: const Text('Proxy Teacher (Today)')),
            ]),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SegmentedButton<String>(
                segments: const [ButtonSegment(value: 'day', label: Text('Daily')),
                  ButtonSegment(value: 'month', label: Text('Monthly')), ButtonSegment(value: 'year', label: Text('Yearly'))],
                selected: {_period}, onSelectionChanged: (v) => _changePeriod(v.first)),
              OutlinedButton.icon(onPressed: !ready || _exporting || visibleRecords.isEmpty ? null : () => _export(false),
                icon: const Icon(Icons.print), label: const Text('A4 preview / PDF')),
              OutlinedButton.icon(onPressed: !ready || _exporting || visibleRecords.isEmpty ? null : () => _export(false, xlsx: true),
                icon: const Icon(Icons.table_chart), label: const Text('Excel XLSX')),
              OutlinedButton.icon(onPressed: !ready || _exporting || visibleRecords.isEmpty ? null : () => _export(true),
                icon: const Icon(Icons.download), label: const Text('CSV')),
              if (_personFilter.isNotEmpty) TextButton.icon(onPressed: () => setState(() { _personFilter = ''; _pageIndex = 0; }),
                icon: const Icon(Icons.close), label: const Text('Clear person history filter')),
            ]),
            const SizedBox(height: 18),
            Text(
              _loading ? 'Loading attendance…' : _error != null ? 'Attendance read needs attention' :
              '${_uniqueCount('checkIn')} recorded check-ins • ${_uniqueCount('checkOut')} recorded check-outs',
              style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54)),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if(_role=='student') ...[
                metric('Present',attendanceStatusCount(allRows,'present'),Icons.check_circle_outline),
                metric('Absent',attendanceStatusCount(allRows,'absent'),Icons.person_off_outlined),
                metric('Leave',attendanceStatusCount(allRows,'leave'),Icons.event_available),
              ]else ...[
                metric('Recorded check-ins', _uniqueCount('checkIn'), Icons.login),
                metric('Recorded check-outs', _uniqueCount('checkOut'), Icons.logout),
              ],
              if (allRows.any((r) => r['lateArrival'] is bool)) metric('Late', allRows.where((r) => r['lateArrival'] == true).length, Icons.schedule),
              if (allRows.any((r) => r['shortScanInterval'] is bool)) metric('Half-day review', allRows.where((r) => r['shortScanInterval'] == true).length, Icons.timelapse),
              if (_todayView && _rosterReady) ...[
                metric('Local directory', _roster.length, Icons.groups),
                if (_schoolOpen) metric('Not marked locally', allRows.where((r) => _rowStatus(r) == 'Not marked locally').length, Icons.pending_actions),
                if (_role != 'student' && _leaveReady)
                  metric('Approved leave', allRows.where((r) => _rowStatus(r).startsWith('Approved ')).length, Icons.event_available),
              ],
            ]),
            if (!_todayView) const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('Historical report: recorded evidence only. Historical roster membership is not verified.')),
            if (_role == 'student' && _studentLeaveReady)
              Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
                crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  Row(children:[
                    const Expanded(child:Text('Student leave requests',style:TextStyle(fontWeight:FontWeight.bold))),
                    Text('${_studentLeaveRequests.where((r)=>r['status']=='pending').length} pending'),
                  ]),
                  if(_studentLeaveRequests.isEmpty) const Text('No student leave requests.')
                  else for(final request in _studentLeaveRequests.take(30))
                    ListTile(contentPadding:EdgeInsets.zero,
                      title:Text('${request['studentName'] ?? 'Student'} • ${request['startDate']} – ${request['endDate']}'),
                      subtitle:Text('${request['reason'] ?? ''} • ${request['status'] ?? 'pending'}'),
                      trailing:request['status']=='pending'
                        ?Wrap(children:[
                          IconButton(tooltip:'Approve leave',onPressed:_studentLeaveSaving?null:()=>_reviewStudentLeave(request,'approved'),icon:const Icon(Icons.check_circle_outline)),
                          IconButton(tooltip:'Reject leave',onPressed:_studentLeaveSaving?null:()=>_reviewStudentLeave(request,'rejected'),icon:const Icon(Icons.cancel_outlined)),
                        ])
                        :Text(request['status'].toString().toUpperCase()),
                    ),
                ],
              ))),
            const SizedBox(height: 12),
            const Text('Sync details: open the Sync Engine page for verified Cloudflare ACK and Google Drive delivery status.'),
            Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
              crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                Row(children:[
                  const Expanded(child:Text('School sync status',style:TextStyle(fontWeight:FontWeight.bold))),
                  TextButton.icon(onPressed:_syncStatusLoading?null:_refreshSyncStatus,
                    icon:_syncStatusLoading?const SizedBox(width:14,height:14,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.refresh),
                    label:const Text('Refresh')),
                ]),
                if(_syncStatus==null&&!_syncStatusLoading)
                  const Text('Refresh to read the latest verified Cloudflare ACK and Google Drive delivery status.'),
                if(_syncStatusError!=null)Text('Status refresh failed: $_syncStatusError'),
                if(_syncStatus!=null)...[
                  Text('Last verified school-data Cloudflare ACK (this PC): ${_syncStatus!['scopeVerified']==true&&_syncStatus!['lastCloudAckMillis'] is int&&(_syncStatus!['lastCloudAckMillis'] as int)>0
                    ? '${schoolDateKey(attendanceIndiaTime(DateTime.fromMillisecondsSinceEpoch(_syncStatus!['lastCloudAckMillis'] as int)))} ${_time(_syncStatus!['lastCloudAckMillis'])} IST'
                    : 'Not available for this school/device scope'}'),
                  Text('Cloudflare-owned Drive pending: ${_syncStatus!['scopeVerified']==true?_syncStatus!['cloudflareOwnedPendingDrive']??'Unavailable':'Unavailable'}'),
                  if(_syncStatus!['enabled']==true)
                    Text(cloudTransferMessage(_syncStatus!)??'Cloudflare background queues clear; latest device ACK shown above.'),
                  if(_syncStatus!['enabled']==false)
                    const Text('Cloudflare live status is disabled for this school connection.'),
                  if(!_syncStatus!.containsKey('enabled'))
                    const Text('Cloudflare server queue status is unavailable; local verified receipts remain separate.'),
                  for(final message in driveSaveMessages(_syncStatus!).take(3))
                    Text(message),
                  if(measuredDriveProgress(_syncStatus!) case final progress?)
                    if(progress['state']=='uploading'&&progress['percent'] is num)...[
                      Text('Google Drive upload: ${(progress['percent'] as num).toStringAsFixed(0)}%'),
                      LinearProgressIndicator(value:((progress['percent'] as num).toDouble()/100).clamp(0,1)),
                    ]else if(progress['state']=='verifying')
                      const Text('Google Drive: verifying stored bytes and receipt…')
                    else if(progress['state']=='completed')
                      const Text('Google Drive: latest recorded delivery is complete; check history for its receipt.'),
                ],
              ],
            ))),
            if(_role=='student'&&_todayView) ...[
              if(_pendingClassError!=null) Text(_pendingClassError!),
              if(allRows.any((r)=>r['_cloudflarePending']==true))
                Text('${allRows.where((r)=>r['_cloudflarePending']==true).length} verified Cloudflare rows awaiting local records. Official reports exclude these rows.'),
            ],
            const Text('Mobile attendance • local school records • India time (IST)'),
            const Text('Missing records do not confirm absence.'),
            const SizedBox(height: 10),
            TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search name / class / ID'),
              onChanged: (v) => setState(() { _search = v.trim().toLowerCase(); _pageIndex = 0; }),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 10, runSpacing: 8, children: [
              if (_role == 'student') ...[
                filter('Class', _classFilter, allRows.map((r) => _value(r,'studentClass')), (v) { _classFilter = v; _sectionFilter = ''; }),
                filter('Section', _sectionFilter, allRows.where((r) => _classFilter.isEmpty || _value(r,'studentClass') == _classFilter).map((r) => _value(r,'section')), (v) => _sectionFilter = v),
              ],
              filter('Status', _statusFilter, allRows.map(_rowStatus), (v) => _statusFilter = v),
            ]),
            const SizedBox(height: 16),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent))),
            if (ready && allRows.isNotEmpty && visibleRecords.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('No records match your search.')),
            if (ready && allRows.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 35),
                child: Text('No attendance records for this period.'),
              ),
            if (desktop) Expanded(child: SingleChildScrollView(child: recordsTable))
            else recordsTable,
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              Text('${visibleRecords.length} rows • Page ${page + 1} of $pages'),
              IconButton(tooltip: 'Previous page', onPressed: page == 0 ? null : () => setState(() => _pageIndex = page - 1),
                icon: const Icon(Icons.chevron_left)),
              IconButton(tooltip: 'Next page', onPressed: page + 1 >= pages ? null : () => setState(() => _pageIndex = page + 1),
                icon: const Icon(Icons.chevron_right)),
            ]),
          ],
        );
        if (desktop) {
          return Padding(padding: const EdgeInsets.all(20), child: Row(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 330, child: SingleChildScrollView(child: cal)),
              const SizedBox(width: 20),
              Expanded(child: table),
            ],
          ));
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: c.maxWidth < 950
              ? Column(children: [cal, const SizedBox(height: 20), table])
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 350, child: cal),
                    const SizedBox(width: 24),
                    Expanded(child: table),
                  ],
                ),
        );
      },
    ),
  ); }
}

class WindowsSupportScreen extends StatefulWidget {
  const WindowsSupportScreen({super.key, this.inbox});
  final DeveloperInbox? inbox;
  @override
  State<WindowsSupportScreen> createState() => _WindowsSupportScreenState();
}

class _WindowsSupportScreenState extends State<WindowsSupportScreen> {
  final _message = TextEditingController();
  final _subject = TextEditingController();
  Uint8List? _screenshot;
  bool _choosingScreenshot = false;
  String? _resolvingTicket;
  String _category = 'General';
  final _support = SchoolSupportClient();
  late final DeveloperInbox _inbox = widget.inbox ?? DeveloperInbox();
  bool get _ownsInbox => widget.inbox == null;
  Timer? _inboxTimer;
  @override
  void initState() {
    super.initState();
    if (_ownsInbox) {
      unawaited(_inbox.initialize());
      _inboxTimer = Timer.periodic(const Duration(seconds: 15), (_) => unawaited(_inbox.tick()));
      unawaited(_inbox.flushSupport());
    }
  }
  bool _busy = false;
  String? _error;
  @override
  void dispose() {
    _inboxTimer?.cancel();
    if (_ownsInbox) _inbox.dispose();
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _resolveRecentTicket(Map<String,dynamic> ticket) async {
    if (_resolvingTicket != null || !_support.current || ticket['status'] == 'resolved') return;
    if (!await confirmSupportResolution(context) || !mounted || _resolvingTicket != null) return;
    setState(() => _resolvingTicket = ticket['id'] as String);
    try {
      final row = await _support.markResolved(ticket);
      if (!mounted || !_support.current) return;
      _inbox.acceptResolvedTicket(row);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ticket resolved. Saved in Complaint history.')));
      unawaited(_inbox.refresh());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))));
    } finally {
      if (mounted) setState(() => _resolvingTicket = null);
    }
  }

  Future<void> _chooseScreenshot() async {
    if (_busy || _choosingScreenshot) return;
    setState(()=>_choosingScreenshot=true);
    try {
      final account=await CentralSchoolCloud.saved();
      if(account.isEmpty){
        final remote=await WindowsFirebaseRemote.status();
        if(!remote.authenticated||remote.schoolIdentity!=remote.projectId)throw StateError('Connect the original school administrator before attaching a screenshot.');
      }
      final file=await support_files.openFile(acceptedTypeGroups:[const support_files.XTypeGroup(label:'PNG screenshot',extensions:['png'])]);
      if(file==null || !mounted) return;
      if(await file.length()>5*1024*1024) throw StateError('Choose a PNG under 5 MB.');
      final bytes=await file.readAsBytes();
      if(bytes.length<33 || bytes.length>5*1024*1024 || bytes[0]!=137 || bytes[1]!=80 || bytes[2]!=78 || bytes[3]!=71) throw StateError('Choose a PNG screenshot.');
      final header=ByteData.sublistView(bytes);
      final w=header.getUint32(16),h=header.getUint32(20);
      if(w<1||h<1||w>4096||h>4096) throw StateError('Use a screenshot no larger than 4096 × 4096.');
      final decoded=support_image.decodePng(bytes);
      if(decoded==null) throw StateError('PNG could not be read.');
      Uint8List? safe;
      for(final limit in [1280,960,720,480]){
        final resized=w>limit||h>limit ? support_image.copyResize(decoded,width:w>=h?limit:null,height:h>w?limit:null) : decoded;
        final clean=support_image.Image(width:resized.width,height:resized.height,numChannels:3);
        support_image.compositeImage(clean,resized);
        final png=support_image.encodePng(clean);
        if(png.length<=98304){safe=png;break;}
      }
      if(safe==null) throw StateError('Screenshot is too detailed. Crop it to the relevant error and try again.');
      final preview=safe;
      if(!mounted) return;
      final approved=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Review screenshot before attaching'),
        content:SizedBox(width:680,child:Column(mainAxisSize:MainAxisSize.min,children:[
          Flexible(child:Image.memory(preview,fit:BoxFit.contain)),
          const SizedBox(height:12),
          const Text('Only attach the relevant error. Remove passwords, student names, IDs, photos and other private information first. This image will be visible to the developer.'),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Attach screenshot'))],
      ));
      if(mounted && approved==true) setState(()=>_screenshot=preview);
    }catch(e){if(mounted)setState(()=>_error=e.toString().replaceFirst('Bad state: ',''));}
    finally{if(mounted)setState(()=>_choosingScreenshot=false);}
  }

  Future<void> _send() async {
    if (_busy || _choosingScreenshot) return;
    final body = _message.text.trim();
    final subject = _subject.text.trim();
    if (subject.isEmpty || body.length < 10) {
      setState(
        () => _error = 'Enter a subject and describe the problem in at least 10 characters.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final account = await CentralSchoolCloud.saved();
      String os = 'Windows';
      try { if (Platform.isWindows) os = Platform.operatingSystemVersion; } catch (_) {}
      final text = 'Subject: $subject\nCategory: $_category\nApp: ${WindowsPlatformClient.version}\nOS: $os\n\n$body';
      if (text.length > 3000) throw StateError('Total complaint is too long.');
      if(account.isNotEmpty&&(account['uid'] is! String||account['schoolId']!=FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']))throw StateError('School account changed.');
      final sent=await _support.send(text,WindowsPlatformClient.version,screenshot:_screenshot==null?null:base64Encode(_screenshot!));
      if (!mounted) return;
      _message.clear();
      _subject.clear();
      _screenshot=null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sent
          ? 'Complaint sent to the developer.'
          : 'Complaint saved locally. Delivery pending — see Complaint history.')));
      unawaited(_inbox.refresh());
    } catch (e) {
      if (mounted)
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) { WindowsAppearance.watch(context); return  Scaffold(
    appBar: AppBar(title: const Text('App Support'), actions: [TextButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => WindowsComplaintHistory(onResolved: _inbox.acceptResolvedTicket))), icon: const Icon(Icons.history), label: const Text('Complaint history'))]),
    body: Stack(children: [SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(28, 28, 92, 28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Contact the developer',
                style: TextStyle(fontFamily: 'Segoe UI', fontSize: 25, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              const Text(
                'Tell us which screen had a problem and what happened.',
              ),
              const SizedBox(height: 16),
              AnimatedBuilder(animation: _inbox, builder: (context, _) {
                final tickets = _inbox.supportTickets;
                final activeTickets = tickets?.where((r) => r['status'] == 'open' || r['status'] == 'in_progress').toList() ?? <Map<String,dynamic>>[];
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final entry in ['Total','Open','In progress','Resolved'])
                      SizedBox(width: 145, child: Card(child: Padding(
                        padding: const EdgeInsets.all(12), child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(entry),
                            Text(tickets == null ? '—' : '${entry == 'Total' ? tickets.length : tickets.where((r) => r['status'] == entry.toLowerCase().replaceAll(' ','_')).length}',
                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ))),
                  ]),
                  if (tickets == null || _inbox.error != null)
                    const Text('Ticket totals require a verified refresh; cached information may be stale.'),
                  if (tickets != null) ...[
                    const SizedBox(height: 8),
                    Row(children: [
                      const Expanded(child: Text('Recent tickets', style: TextStyle(fontWeight: FontWeight.bold))),
                      TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => WindowsComplaintHistory(onResolved: _inbox.acceptResolvedTicket))), child: const Text('View history')),
                    ]),
                    if (activeTickets.isEmpty) const Text('No active support tickets.'),
                    for (final ticket in activeTickets.take(3))
                      Card(child: ListTile(
                        title: Text(ticket['message']?.toString().split('\n').first ?? 'Support ticket', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${ticket['status']} • ${formatNoticeIst(noticeMillis(ticket['createdAt']))}'),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          TextButton.icon(
                            onPressed: _resolvingTicket != null ? null : () => _resolveRecentTicket(ticket),
                            icon: const Icon(Icons.check_circle_outline),
                            label: Text(_resolvingTicket == ticket['id'] ? 'Resolving…' : 'Mark as Resolved'),
                          ),
                          const Icon(Icons.chevron_right),
                        ]),
                        onTap: () async {
                          await Navigator.push(context, MaterialPageRoute(builder: (_) =>
                            WindowsComplaintThread(client: SchoolSupportClient(), complaint: ticket,
                              onResolved: _inbox.acceptResolvedTicket)));
                          if (mounted) unawaited(_inbox.refresh());
                        },
                      )),
                  ],
                ]);
              }),
              const SizedBox(height: 22),
              TextField(controller: _subject, enabled: !_busy, maxLength: 120,
                decoration: const InputDecoration(labelText: 'Subject')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [for (final c in ['General','Sync Engine','Student Records','Fees','Exam Center','Attendance','Staff salary','App update','Other'])
                  DropdownMenuItem(value: c, child: Text(c))],
                onChanged: _busy ? null : (v) => setState(() => _category = v ?? 'General')),
              const SizedBox(height: 12),
              TextField(
                controller: _message,
                enabled: !_busy,
                minLines: 7,
                maxLines: 12,
                maxLength: 2800,
                decoration: const InputDecoration(
                  labelText: 'Your complaint',
                  hintText: 'Describe the issue. Do not include passwords or student personal data.',
                ),
              ),
              Wrap(spacing:8,runSpacing:8,children:[
                OutlinedButton.icon(onPressed:_busy||_choosingScreenshot?null:_chooseScreenshot,
                  icon:const Icon(Icons.attach_file),label:Text(_choosingScreenshot?'Preparing…':_screenshot==null?'Attach PNG screenshot':'Replace screenshot')),
                if(_screenshot!=null) TextButton.icon(onPressed:_busy?null:()=>setState(()=>_screenshot=null),
                  icon:const Icon(Icons.close),label:const Text('Remove screenshot')),
              ]),
              if(_screenshot!=null) Align(alignment:Alignment.centerLeft,child:SizedBox(height:100,child:Image.memory(_screenshot!,fit:BoxFit.contain))),
              const Text('App version and Windows version are included. Do not include credentials or private school records.'),
              if (_error != null)
                Text(_error!, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent))),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _busy ? null : _send,
                icon: const Icon(Icons.send_outlined),
                label: Text(_busy ? 'Sending…' : 'Send complaint'),
              ),
            ],
          ),
        ),
      ),
    ),
      Positioned(top: 28, right: 28, child: AnimatedBuilder(
        animation: _inbox,
        builder: (context, _) { WindowsAppearance.watch(context); return  IconButton(
          tooltip: 'Notifications',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  DeveloperInboxScreen(inbox: _inbox); })),
          icon: Badge(isLabelVisible: _inbox.unread > 0,
            label: Text('${_inbox.unread}'), child: const Icon(Icons.notifications_outlined)),
        ); },
      )),
    ]),
  ); }
}

class SchoolPromotionService {
  static int? nextClassNumber(int current) {
    if (current < 1 || current > 12)
      throw ArgumentError('Invalid student class.');
    return current == 12 ? null : current + 1;
  }

  static Future<bool> forceEnabled() async =>
      (await FirebaseFirestore.instance
              .collection('school_settings')
              .doc('promotion_policy')
              .get())
          .data()?['allowForcedPromotion'] ==
      true;
  static Future<bool> isFinal(
    Map<String, dynamic> exam, {
    DateTime? now,
    int? rolloverMonth,
    bool allowPreviousSession = false,
  }) async {
    final db = FirebaseFirestore.instance,
        profile = FirebaseFirestore.instance.activeProfileId;
    final id = exam['examId']?.toString() ?? '';
    if (id.isEmpty) return false;
    final definitions = await Future.wait([
      db.collection('exams').doc(id).get(),
      db.collection('_local_exam_center_exams').doc(id).get(),
      db.collection('school_settings').doc('exam_$id').get(),
    ]);
    if (db.activeProfileId != profile)
      throw StateError('School changed during final-exam verification.');
    final month = rolloverMonth ?? await PromotionSessionPolicy.rolloverMonth();
    final existing = definitions.where((d) => d.exists).toList();
    final definition = existing.isEmpty ? null : existing.first.data();
    return definition?['isFinal'] == true &&
        PromotionSessionPolicy.matches(
          definition!,
          now ?? DateTime.now(),
          month,
          allowPreviousSession: allowPreviousSession,
        );
  }

  /// A promotion is a stable-person class update, never a delete/create.
  /// The durable local student + audit batch is sent by the existing Sync Engine.
  static Future<String> apply({
    required String studentId,
    required Map<String, dynamic> student,
    required Map<String, dynamic> exam,
    required String result,
    bool force = false,
    String reason = '',
  }) async {
    final db = FirebaseFirestore.instance;
    final profile = db.activeProfileId;
    final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
    void own() {
      if (db.activeProfileId != profile ||
          (db.activeProfileIdentity['schoolSyncId']?.toString() ?? '') != school) {
        throw StateError('School changed during promotion. Reopen Exam Center.');
      }
    }

    final examId = exam['examId']?.toString().trim() ?? '';
    if (studentId.isEmpty || examId.isEmpty || studentId.contains('/')) {
      throw StateError('Valid exam and student IDs are required.');
    }
    if (force) {
      await WindowsAdminSecurity.requireConsumedAction(
        scope:'force-promotion',target:'$studentId/$examId');
      own();
    }
    if (!await isFinal(exam, allowPreviousSession: force)) {
      throw StateError('Only a verified completed Final Exam can change class.');
    }
    own();
    final definition =
        (await db.collection('exams').doc(examId).get()).data() ??
        (await db.collection('_local_exam_center_exams').doc(examId).get()).data();
    own();
    if (definition == null || definition['isFinal'] != true) {
      throw StateError('Final Exam definition is unavailable.');
    }
    final verifiedResult =
        (await db.collection('exam_center_results')
                .doc('${examId}_$studentId').get()).data() ??
        (await db.collection('exam_results')
                .doc('${examId}_$studentId').get()).data() ??
        (await db.collection('_local_exam_center_results')
                .doc('${examId}_$studentId').get()).data();
    own();
    if (verifiedResult == null ||
        verifiedResult['examId'] != null && verifiedResult['examId'] != examId ||
        verifiedResult['studentId'] != null &&
            verifiedResult['studentId'] != studentId ||
        verifiedResult['result'] != result ||
        !{'PASS', 'FAIL'}.contains(result)) {
      throw StateError('Save a matching verified final result before approval.');
    }
    final session = definition['academicSession']?.toString() ?? '';
    final resultSession = verifiedResult['academicSession']?.toString() ?? '';
    if (session != resultSession) {
      throw StateError('Result and Final Exam academic sessions differ.');
    }
    final subjects = (definition['subjects'] as List? ?? [])
        .map((s) => s.toString()).toList();
    if (subjects.isEmpty ||
        subjects.any((subject) => subject.trim().isEmpty) ||
        subjects.map((s) => s.toLowerCase().trim()).toSet().length !=
            subjects.length) {
      throw StateError('Valid Final Exam subjects are required before promotion.');
    }
    {
      final marks = verifiedResult['marks'];
      final maximum = definition['fullMarks'] ?? verifiedResult['fullMarks'];
      final pass = definition['passMarks'] ?? verifiedResult['passMarks'];
      if (marks is! Map || maximum is! num || pass is! num ||
          !maximum.isFinite || maximum <= 0 || !pass.isFinite ||
          pass < 0 || pass > maximum ||
          marks.length != subjects.length ||
          marks.keys.any((k) => !subjects.contains(k)) ||
          subjects.any((s) => marks[s] is! num ||
              !(marks[s] as num).isFinite ||
              (marks[s] as num) < 0 || (marks[s] as num) > maximum)) {
        throw StateError('Final Exam subject marks must be complete and valid.');
      }
      final computed = subjects.every((s) => (marks[s] as num) >= pass)
          ? 'PASS' : 'FAIL';
      if (computed != result) {
        throw StateError('Final result disagrees with saved marks.');
      }
    }
    if (force && (reason.trim().isEmpty || reason.trim().length > 500)) {
      throw StateError('Enter an admin override reason (maximum 500 characters).');
    }
    if (force && !await forceEnabled()) {
      throw StateError('Administrator force-promotion policy is disabled.');
    }
    own();

    final ref = db.collection('students_directory').doc(studentId);
    final live = (await ref.get()).data();
    own();
    if (live == null) throw StateError('Student changed. Refresh Exam Center.');
    if (live['deleted'] == true || live['_syncDeleted'] == true ||
        live['active'] == false ||
        live['status']?.toString().toLowerCase() == 'inactive') {
      throw StateError('Inactive/deleted student cannot be promoted.');
    }
    if (live['schoolId'] != null && live['schoolId'] != school) {
      throw StateError('This student belongs to another school.');
    }
    if (definition['schoolId'] != null && definition['schoolId'] != school ||
        verifiedResult['schoolId'] != null && verifiedResult['schoolId'] != school) {
      throw StateError('Foreign final exam or result.');
    }
    final stableId = live['mobileStableId'] ?? studentId;
    if (verifiedResult['personId'] != null &&
        verifiedResult['personId'] != stableId) {
      throw StateError('Result belongs to a previous student identity.');
    }
    if (live['classMovement'] == 'GRADUATED') {
      throw StateError('A graduated student cannot be promoted again.');
    }
    if (live['promotionExamId'] == examId) {
      if (live['classMovement'] == 'RETAINED' &&
          result == 'FAIL' && !force) return 'Already retained';
      if (live['classMovement'] != 'RETAINED') return 'Already processed';
    }
    if (force && (result != 'FAIL' ||
        live['classMovement'] != 'RETAINED' ||
        live['promotionExamId'] != examId)) {
      throw StateError('Override is allowed only for this retained Final Exam.');
    }
    int classNo(dynamic v) => int.tryParse(
        v?.toString().replaceAll(RegExp(r'[^0-9]'), '') ?? '') ?? 0;
    final currentClass = classNo(live['class']);
    if (currentClass < 1 || currentClass > 12) {
      throw StateError('Invalid current student class.');
    }
    final definedClass = classNo(definition['studentClass']);
    final resultClass = classNo(verifiedResult['studentClass']);
    if (live['studentClass'] != null &&
        classNo(live['studentClass']) != currentClass) {
      throw StateError('Conflicting student class fields; reconcile before promotion.');
    }
    if ((definedClass != 0 && definedClass != currentClass) ||
        (resultClass != 0 && resultClass != currentClass)) {
      throw StateError('Student class changed since the Final Exam result.');
    }
    final movement = result == 'FAIL' && !force ? 'RETAINED' :
        currentClass == 12 ? 'GRADUATED' :
        force ? 'FORCE_PROMOTED' : 'PROMOTED';
    final nextClass = movement == 'PROMOTED' || movement == 'FORCE_PROMOTED'
        ? 'Class ${currentClass + 1}' : live['class']?.toString() ?? '';
    final roll = live['rollNo']?.toString() ?? '';
    if (nextClass != live['class']) {
      // Reject occupied slots; never generate a replacement student ID.
      final directory = await db.collection('students_directory').get();
      own();
      if (directory.docs.any((row) =>
          row.id != studentId &&
          row.data()['class'] == nextClass &&
          row.data()['rollNo']?.toString() == roll &&
          (row.data()['section']?.toString().trim() ?? '') ==
              (live['section']?.toString().trim() ?? '') &&
          row.data()['deleted'] != true &&
          row.data()['_syncDeleted'] != true)) {
        throw StateError('Roll $roll in $nextClass is occupied. Resolve before promotion.');
      }
    }
    own();
    final now = DateTime.now().millisecondsSinceEpoch;
    final shared = <String, dynamic>{
      'promotionExamId': examId,
      'lastExamResult': result,
      'lastExamName': definition['examName'] ?? 'Final exam',
      'lastExamTimestamp': now,
      'classChangedBy': FirebaseAuth.instance.currentUser?.email ?? 'Admin',
      'promotionPending': true,
      'promotionSyncState': 'Pending',
      'promotionError': '',
      'classChangedAt': FieldValue.serverTimestamp(),
      'classMovement': movement,
      'promotionTransactionId': 'promotion:$examId:$studentId',
      if (force) 'promotionOverrideReason': reason.trim(),
    };
    final batch = db.batch();
    // Local serialized compare-and-swap blocks stale/duplicate approvals.
    batch.requireUnchanged(ref, live);
    batch.set(ref, {
      ...live, ...shared,
      if (school.isNotEmpty) 'schoolId': school,
      if (nextClass != live['class']) 'previousClass': live['class'],
      'class': nextClass,
      if (live.containsKey('studentClass')) 'studentClass': nextClass,
    });
    final eventRef = db.collection('school_settings')
        .doc('promotion_event_${examId}_${studentId}_$movement');
    if (eventRef.id.length > 200) {
      throw StateError('Promotion audit identity too long; student needs review.');
    }
    batch.requireUnchanged(eventRef, null);
    batch.set(
      eventRef,
      {
        'schoolId': school,
        'studentId': studentId, 'personId': stableId,
        'examId': examId, 'academicSession': session,
        'fromClass': live['class'], 'toClass': nextClass,
        'result': result, 'movement': movement, 'at': now,
        'reason': reason.trim(), 'manualAdminOverride': force,
        'actor': FirebaseAuth.instance.currentUser?.email ?? 'Admin',
      },
    );
    batch.set(
      db.collection('school_settings').doc('promotion_audit_${examId}_$studentId'),
      {
        'schoolId': school,
        'studentId': studentId,
        'personId': stableId,
        'fromClass': live['class'],
        'toClass': nextClass,
        'examId': examId,
        'academicSession': session,
        'result': result,
        'movement': movement,
        'at': now,
        'reason': reason.trim(),
        'manualAdminOverride': force,
        'actor': FirebaseAuth.instance.currentUser?.email ?? 'Admin',
        'syncState': 'Pending',
        'transactionId': 'promotion:$examId:$studentId',
      },
    );
    own();
    await batch.commit();
    own();
    if (movement == 'RETAINED') return 'Retained in $nextClass';
    if (movement == 'GRADUATED') return 'Completed Class 12';
    return 'Promoted to $nextClass • Roll $roll (sync pending)';
  }
}

class PromotionPolicySwitch extends StatefulWidget {
  const PromotionPolicySwitch({super.key});
  @override
  State<PromotionPolicySwitch> createState() => _PromotionPolicySwitchState();
}

class _PromotionPolicySwitchState extends State<PromotionPolicySwitch> {
  bool _enabled = false;
  @override
  void initState() {
    super.initState();
    SchoolPromotionService.forceEnabled().then((v) {
      if (mounted) setState(() => _enabled = v);
    });
  }

  @override
  Widget build(BuildContext context) { WindowsAppearance.watch(context); return  SwitchListTile(
    value: _enabled,
    title: const Text('Allow force promotion of retained students'),
    subtitle: const Text(
      'Final-exam FAIL normally keeps a student in the same class. This switch enables an administrator override.',
    ),
    onChanged: (v) async {
      final db = FirebaseFirestore.instance;
      final profile = db.activeProfileId;
      try {
        final approved=await requestWindowsAdminApproval(context,
          scope:'protected-settings',target:'school_settings/promotion_policy');
        if(approved==null || !mounted || db.activeProfileId!=profile)return;
        await WindowsAdminSecurity.consumeApproval(token:approved,
          scope:'protected-settings',target:'school_settings/promotion_policy');
        if(!mounted || db.activeProfileId!=profile)return;
        await db.collection('school_settings').doc('promotion_policy').set({
          'allowForcedPromotion':v,
          'updatedBy':FirebaseAuth.instance.currentUser?.email ?? 'Admin',
          'updatedAt':FieldValue.serverTimestamp(),
        });
        if(mounted && db.activeProfileId==profile)setState(()=>_enabled=v);
      }catch(error){
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content:Text('Administrator approval failed: $error')));
      }
    },
  ); }
}
