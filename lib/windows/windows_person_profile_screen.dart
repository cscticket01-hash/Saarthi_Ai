import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../shared/aadhaar_input_field.dart';
import '../shared/aadhaar_validator.dart';
import '../shared/india_address_fields.dart';
import 'windows_appearance.dart';
import 'windows_gender_ratio.dart';
import 'windows_delete_password.dart';
import 'windows_calculation_engine.dart';
import '../windows_connect/school_drive_images.dart';
import 'windows_document_templates.dart';
import 'windows_fee_receipt_preview.dart';
import '../windows_local_firestore.dart';
import 'windows_local_settings.dart';
import 'windows_person_fields.dart';
import 'windows_employment_salary_profile.dart';
import 'windows_staff_payroll.dart';
import 'windows_salary_history.dart';
import '../windows_sync_engine.dart';

enum WindowsPersonProfileKind { student, teacher, staff }

class WindowsPersonProfileScreen extends StatefulWidget {
  const WindowsPersonProfileScreen({
    super.key,
    required this.kind,
    required this.personId,
    required this.personData,
    this.onOpenDocuments,
    this.onBuildQr,
    this.onShowAttendanceQr,
  });

  final WindowsPersonProfileKind kind;
  final String personId;
  final Map<String, dynamic> personData;
  final VoidCallback? onOpenDocuments;
  final Future<String> Function()? onBuildQr;
  final Future<void> Function()? onShowAttendanceQr;

  @override
  State<WindowsPersonProfileScreen> createState() =>
      _WindowsPersonProfileScreenState();
}

class _WindowsPersonProfileScreenState extends State<WindowsPersonProfileScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late Map<String, dynamic> _person;

  bool _loading = true;
  bool _openingIdCard = false;
  List<Map<String, dynamic>> _feeLedgers = const [];
  List<Map<String, dynamic>> _feePayments = const [];
  List<Map<String, dynamic>> _storeSales = const [];
  List<Map<String, dynamic>> _examResults = const [];
  List<Map<String, dynamic>> _salaryEntries = const [];
  List<Map<String, dynamic>> _attendanceRows = const [];
  List<Map<String, dynamic>> _documents = const [];
  List<Map<String, dynamic>> _teacherSchedules = const [];
  Map<String, dynamic>? _salaryStructure;
  String _classTeacherOf = '';

  @override
  void initState() {
    super.initState();
    _person = Map<String, dynamic>.from(widget.personData);
    final tabCount = widget.kind == WindowsPersonProfileKind.student ? 5 : 3;
    _tabController = TabController(length: tabCount, vsync: this);
    _loadProfileData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  String get _personName {
    final name = _person['name']?.toString().trim() ?? '';
    if (name.isNotEmpty) return name;
    return switch (widget.kind) {
      WindowsPersonProfileKind.student => 'Student',
      WindowsPersonProfileKind.teacher => 'Teacher',
      WindowsPersonProfileKind.staff => 'Staff Member',
    };
  }

  bool get _hasActiveUid {
    for (final k in const ['universalUid', 'studentUid', 'studentUidTest', 'uid']) {
      final v = _person[k]?.toString().trim() ?? '';
      if (v.isNotEmpty) return true;
    }
    return false;
  }

  String _formatClassLabel(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return '';
    return t.toLowerCase().startsWith('class ') ? t : 'Class $t';
  }

  String get _headerBadgeLabel {
    if (widget.kind == WindowsPersonProfileKind.staff) {
      final d = _person['designation']?.toString().trim() ?? '';
      if (d.isNotEmpty) return d.toUpperCase();
      final r = _person['role']?.toString().trim() ?? '';
      if (r.isNotEmpty) return r.toUpperCase();
    }
    return widget.kind.name.toUpperCase();
  }

  String get _subtitle {
    return switch (widget.kind) {
      WindowsPersonProfileKind.student => [
          if ((_person['class']?.toString().trim() ?? '').isNotEmpty)
            _formatClassLabel(_person['class'].toString()),
          if ((_person['rollNo']?.toString().trim() ?? '').isNotEmpty)
            'Roll ${_person['rollNo']}',
          if ((_person['admissionNo']?.toString().trim() ?? '').isNotEmpty)
            'Adm ${_person['admissionNo']}',
        ].join(' • '),
      WindowsPersonProfileKind.teacher => [
          if ((_person['subject']?.toString().trim() ?? '').isNotEmpty)
            _person['subject'].toString().trim(),
          if ((_person['qualification']?.toString().trim() ?? '').isNotEmpty)
            _person['qualification'].toString().trim(),
          if (_hasActiveUid && (_person['teacherId']?.toString().trim() ?? '').isNotEmpty)
            'ID ${_person['teacherId']}',
        ].join(' • '),
      WindowsPersonProfileKind.staff => [
          if ((_person['designation']?.toString().trim() ?? '').isNotEmpty)
            _person['designation'].toString().trim(),
          if ((_person['role']?.toString().trim() ?? '').isNotEmpty &&
              _person['role']?.toString().trim().toUpperCase() !=
                  _person['designation']?.toString().trim().toUpperCase())
            _person['role'].toString().trim(),
          if (_hasActiveUid && (_person['employeeId']?.toString().trim() ?? '').isNotEmpty)
            'ID ${_person['employeeId']}',
        ].join(' • '),
    };
  }

  Future<void> _loadProfileData() async {
    if (mounted) setState(() => _loading = true);
    final db = FirebaseFirestore.instance;
    final schoolId = db.activeProfileIdentity['schoolSyncId']?.toString();
    try {
      if (widget.kind == WindowsPersonProfileKind.student &&
          widget.personId.isNotEmpty) {
        final doc =
            await db.collection('students_directory').doc(widget.personId).get();
        if (doc.exists && doc.data() != null) {
          _person = {'id': doc.id, ...doc.data()!};
        }
      } else if (widget.kind == WindowsPersonProfileKind.teacher &&
          widget.personId.isNotEmpty) {
        final doc =
            await db.collection('teachers_directory').doc(widget.personId).get();
        if (doc.exists && doc.data() != null) {
          _person = {'id': doc.id, ...doc.data()!};
        }
      }

      final attSnap = await db.collection('attendance_records').get();
      final candidateIds = <String>{
        widget.personId,
        _person['id']?.toString() ?? '',
        _person['teacherId']?.toString() ?? '',
        _person['employeeId']?.toString() ?? '',
        _person['studentId']?.toString() ?? '',
      }..removeWhere((e) => e.trim().isEmpty);

      final attRows = <Map<String, dynamic>>[];
      for (final d in attSnap.docs) {
        final data = d.data();
        if (data['deleted'] == true || data['_syncDeleted'] == true) continue;
        final pid = data['personId']?.toString() ??
            data['studentId']?.toString() ??
            data['teacherId']?.toString() ??
            data['staffId']?.toString() ??
            '';
        if (candidateIds.contains(pid)) {
          attRows.add({'id': d.id, ...data});
        }
      }
      attRows.sort((a, b) =>
          (b['date']?.toString() ?? '').compareTo(a['date']?.toString() ?? ''));

      final docsSnap = await db.collection('documents').get();
      final localDocsSnap =
          await db.collection('_local_student_documents').get();
      final docMap = <String, Map<String, dynamic>>{};
      for (final d in docsSnap.docs) {
        final data = d.data();
        if (data['deleted'] == true || data['_syncDeleted'] == true) continue;
        final owner = data['studentId']?.toString() ??
            data['personId']?.toString() ??
            data['teacherId']?.toString() ??
            data['staffId']?.toString() ??
            '';
        if (candidateIds.contains(owner)) {
          docMap[d.id] = {'id': d.id, '_collection': 'documents', ...data};
        }
      }
      for (final d in localDocsSnap.docs) {
        final data = d.data();
        if (data['deleted'] == true || data['_syncDeleted'] == true) continue;
        final owner = data['studentId']?.toString() ??
            data['personId']?.toString() ??
            data['teacherId']?.toString() ??
            data['staffId']?.toString() ??
            '';
        if (candidateIds.contains(owner)) {
          docMap[d.id] = {
            'id': d.id,
            '_collection': '_local_student_documents',
            ...data,
          };
        }
      }

      List<Map<String, dynamic>> ledgers = const [];
      List<Map<String, dynamic>> payments = const [];
      List<Map<String, dynamic>> storeSales = const [];
      List<Map<String, dynamic>> results = const [];
      List<Map<String, dynamic>> salaries = const [];
      List<Map<String, dynamic>> schedules = const [];

      if (widget.kind == WindowsPersonProfileKind.student) {
        final ledgerSnap = await db.collection('fee_ledger').get();
        ledgers = ledgerSnap.docs
            .map((d) => {'id': d.id, ...d.data()})
            .where((r) =>
                r['deleted'] != true &&
                r['_syncDeleted'] != true &&
                candidateIds.contains(r['studentId']?.toString() ?? ''))
            .toList()
          ..sort((a, b) => (b['monthKey']?.toString() ??
                  b['month']?.toString() ??
                  '')
              .compareTo(
                  a['monthKey']?.toString() ?? a['month']?.toString() ?? ''));

        final paySnap = await db.collection('fee_payments').get();
        final allStudentPayments = paySnap.docs
            .map((d) => {'id': d.id, ...d.data()})
            .where((r) =>
                r['deleted'] != true &&
                r['_syncDeleted'] != true &&
                candidateIds.contains(r['studentId']?.toString() ?? ''))
            .toList();

        payments = allStudentPayments
            .where((r) => r['paymentCategory'] != 'store_extra')
            .toList()
          ..sort((a, b) => (b['paymentDate']?.toString() ??
                  b['timestamp']?.toString() ??
                  '')
              .compareTo(a['paymentDate']?.toString() ??
                  a['timestamp']?.toString() ??
                  ''));

        storeSales = allStudentPayments
            .where((r) => r['paymentCategory'] == 'store_extra')
            .toList()
          ..sort((a, b) => (b['createdAtIso']?.toString() ??
                  b['paymentDate']?.toString() ??
                  '')
              .compareTo(a['createdAtIso']?.toString() ??
                  a['paymentDate']?.toString() ??
                  ''));

        final examsSnap = await db.collection('exams').get();
        final examNames = <String, String>{};
        for (final e in examsSnap.docs) {
          examNames[e.id] =
              e.data()['examName']?.toString() ?? e.data()['name']?.toString() ?? 'Exam';
        }
        final resSnap = await db.collection('exam_center_results').get();
        results = resSnap.docs
            .map((d) => {'id': d.id, ...d.data()})
            .where((r) =>
                r['deleted'] != true &&
                r['_syncDeleted'] != true &&
                candidateIds.contains(r['studentId']?.toString() ?? ''))
            .map((r) {
          final eid = r['examId']?.toString() ?? '';
          if ((r['examName']?.toString().trim() ?? '').isEmpty &&
              examNames.containsKey(eid)) {
            r['examName'] = examNames[eid];
          }
          return r;
        }).toList()
          ..sort((a, b) =>
              (b['timestamp']?.toString() ?? '').compareTo(a['timestamp']?.toString() ?? ''));
      } else {
        final salarySnap = await db.collection('teacher_salary').get();
        final rawRows = salarySnap.docs
            .map((d) => {'id': d.id, ...d.data()})
            .where((r) =>
                r['deleted'] != true &&
                r['_syncDeleted'] != true &&
                (r['schoolId'] == null ||
                    schoolId == null ||
                    r['schoolId'] == schoolId))
            .toList();
        salaries = salaryPaymentHistory(
          rawRows,
          staffId: widget.kind == WindowsPersonProfileKind.staff
              ? widget.personId
              : null,
          teacherId: widget.kind == WindowsPersonProfileKind.teacher
              ? (_person['teacherId']?.toString() ?? widget.personId)
              : null,
        );
        if (widget.kind == WindowsPersonProfileKind.teacher) {
          final schedSnap = await db.collection('teacher_schedules').get();
          schedules = schedSnap.docs
              .map((d) => {'id': d.id, ...d.data()})
              .where((r) =>
                  r['deleted'] != true &&
                  r['_syncDeleted'] != true &&
                  candidateIds.contains(r['teacherId']?.toString() ?? ''))
              .toList();
        }
      }

      String classTeacherOf = '';
      if (widget.kind == WindowsPersonProfileKind.teacher) {
        try {
          final ctDoc = await db.collection('school_settings').doc('attendance_class_teachers').get();
          final rawAssignments = ctDoc.data()?['assignments'];
          if (rawAssignments is Map) {
            final assignedClasses = <String>[];
            final teacherKeys = <String>{
              widget.personId,
              _person['id']?.toString() ?? '',
              _person['mobileStableId']?.toString() ?? '',
              _person['teacherId']?.toString() ?? '',
            }..removeWhere((e) => e.trim().isEmpty);
            for (final entry in rawAssignments.entries) {
              final val = entry.value;
              if (val is Map) {
                final docId = val['documentId']?.toString().trim() ?? '';
                final pId = val['personId']?.toString().trim() ?? '';
                if (teacherKeys.contains(docId) || teacherKeys.contains(pId)) {
                  assignedClasses.add(_formatClassLabel(entry.key.toString()));
                }
              }
            }
            if (assignedClasses.isNotEmpty) {
              classTeacherOf = assignedClasses.join(', ');
            }
          }
        } catch (_) {}
      }

      Map<String, dynamic>? loadedStructure;
      if (widget.kind != WindowsPersonProfileKind.student) {
        try {
          final staffKey = widget.kind == WindowsPersonProfileKind.teacher
              ? 'teacher:${widget.personId}'
              : widget.personId;
          loadedStructure = await StaffPayroll.structure(db.activeProfileId, staffKey);
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _attendanceRows = attRows;
        _documents = docMap.values.toList();
        _feeLedgers = ledgers;
        _feePayments = payments;
        _storeSales = storeSales;
        _examResults = results;
        _salaryEntries = salaries;
        _teacherSchedules = schedules;
        _salaryStructure = loadedStructure;
        _classTeacherOf = classTeacherOf;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<String> _resolveQrPayload() async {
    if (widget.onBuildQr != null) {
      try {
        final built = (await widget.onBuildQr!()).trim();
        if (built.isNotEmpty) return built;
      } catch (_) {}
    }
    for (final key in ['qrData', 'qrCode', 'mobileStableId']) {
      final v = _person[key]?.toString().trim() ?? '';
      if (v.isNotEmpty) return v;
    }
    return widget.personId;
  }

  Future<void> _openIdCard() async {
    if (_openingIdCard) return;
    if (mounted) setState(() => _openingIdCard = true);
    try {
      final templateKind = switch (widget.kind) {
        WindowsPersonProfileKind.student => 'studentId',
        WindowsPersonProfileKind.teacher => 'teacherId',
        WindowsPersonProfileKind.staff => 'otherStaffId',
      };
      final qr = await _resolveQrPayload();
      if (!mounted) return;
      final payload = <String, dynamic>{
        ..._person,
        'id': widget.personId,
        'qrData': qr,
        if (widget.kind == WindowsPersonProfileKind.student) ...{
          'studentId': _person['studentId'] ?? widget.personId,
          'roll': _person['roll'] ?? _person['rollNo'] ?? '',
          'displayRoll': _person['displayRoll'] ?? _person['rollNo'] ?? '',
          'parentName': _person['parentName'] ?? _person['fatherName'] ?? '',
          'contact': _person['contact'] ?? _person['phone'] ?? '',
          'dob': _person['dob'] ?? _person['dateOfBirth'] ?? '',
        },
        if (widget.kind == WindowsPersonProfileKind.teacher) ...{
          'teacherId': _person['teacherId'] ?? widget.personId,
          'contact': _person['contact'] ?? _person['phone'] ?? '',
        },
        if (widget.kind == WindowsPersonProfileKind.staff) ...{
          'contact': _person['mobile'] ?? _person['phone'] ?? '',
          'rollNo': _person['employeeId'] ?? '',
        },
      };
      final filename = '${_personName.replaceAll(' ', '_')}_id_card.pdf';
      final opened = await WindowsDocumentTemplates.previewNativePerson(
        context,
        templateKind,
        payload,
        qr: qr,
        filename: filename,
      );
      if (opened || !mounted) return;
      final bytes = await WindowsDocumentTemplates.selected(
        templateKind,
        payload,
        qr: qr,
        previewOnly: true,
        printOnly: true,
      );
      if (bytes != null && mounted) {
        await WindowsDocumentTemplates.preview(
          context,
          bytes,
          title: '$_personName • ID Card',
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ID Card Not Selected')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ID card unavailable: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _openingIdCard = false);
    }
  }

  Future<void> _showAttendanceQr() async {
    if (widget.onShowAttendanceQr != null) {
      await widget.onShowAttendanceQr!();
      return;
    }
    final qr = await _resolveQrPayload();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$_personName • Attendance QR'),
        content: SizedBox(
          width: 300,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              QrImageView(
                data: qr,
                size: 220,
                backgroundColor: Colors.white,
                padding: const EdgeInsets.all(10),
              ),
              const SizedBox(height: 10),
              Text(
                _subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _deletePerson() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $_personName?'),
        content: Text(
          'Are you sure you want to delete $_personName? Recycle Bin me 30 din tak safe rahega.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    if (!await WindowsDeletePassword.verifyWithDialog(context) || !mounted) {
      return;
    }
    final db = FirebaseFirestore.instance;
    final now = DateTime.now().toIso8601String();
    await WindowsLocalFirestoreSyncControl.runDirectorySave(() async {
      if (widget.kind == WindowsPersonProfileKind.student) {
        await db.collection('students_directory').doc(widget.personId).update({
          'deleted': true,
          'deletedAt': now,
          'updatedAt': now,
        });
      } else if (widget.kind == WindowsPersonProfileKind.teacher) {
        await db.collection('teachers_directory').doc(widget.personId).update({
          'deleted': true,
          'deletedAt': now,
          'updatedAt': now,
        });
      } else {
        final doc = await db.collection('school_settings').doc('staff_payroll_directory').get();
        final rows = (doc.data()?['staff'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        for (final row in rows) {
          if (row['id']?.toString() == widget.personId) {
            row['deleted'] = true;
            row['active'] = false;
            row['deletedAt'] = now;
          }
        }
        await db.collection('school_settings').doc('staff_payroll_directory').set({'staff': rows});
      }
    });
    try { WindowsSyncEngine.instance.scheduleSoon(); } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _openInlineEditDialog() async {
    final nameCtrl = TextEditingController(text: (_person['name'] ?? '').toString().toUpperCase());
    final phoneCtrl = TextEditingController(
      text: (_person['parentContact'] ?? _person['phone'] ?? _person['mobile'] ?? '').toString(),
    );
    final emailCtrl = TextEditingController(
      text: (_person['guardianEmail'] ?? _person['parentEmail'] ?? _person['email'] ?? '').toString().toLowerCase(),
    );
    final addressCtrl = TextEditingController(
      text: toTitleCaseAddress((_person['address'] ?? _person['streetAddress'] ?? '').toString()),
    );
    final dobCtrl = TextEditingController(text: (_person['dateOfBirth'] ?? _person['dob'] ?? '').toString());
    final joiningCtrl = TextEditingController(text: (_person['joiningDate'] ?? _person['admissionDate'] ?? '').toString());
    final countryCtrl = TextEditingController(
      text: (_person['country']?.toString().trim().isNotEmpty == true)
          ? _person['country'].toString()
          : 'India',
    );
    final districtCtrl = TextEditingController(text: (_person['district'] ?? '').toString());
    final stateCtrl = TextEditingController(text: (_person['state'] ?? '').toString());
    final pinCtrl = TextEditingController(text: (_person['pinCode'] ?? _person['pin'] ?? _person['pincode'] ?? '').toString());
    final hostelRemarksCtrl = TextEditingController(text: (_person['hostelRemarks'] ?? '').toString());
    final religionCtrl = TextEditingController(text: (_person['religion'] ?? '').toString());
    final casteCtrl = TextEditingController(text: (_person['caste'] ?? '').toString());
    final aadhaarCtrl = TextEditingController(text: (_person['aadhaarNumber'] ?? '').toString());
    final panCtrl = TextEditingController(text: (_person['panNumber'] ?? '').toString());
    final rawHostel = (_person['hostelFacility']?.toString().trim() ?? '').toLowerCase();
    var hostelFacility = rawHostel == 'yes' ? 'Yes' : 'No';
    var gender = windowsNormalizeGender(_person['gender']);

    const studentClasses = <String>[
      'Class 1', 'Class 2', 'Class 3', 'Class 4', 'Class 5', 'Class 6',
      'Class 7', 'Class 8', 'Class 9', 'Class 10', 'Class 11', 'Class 12',
    ];
    final rawClass = (_person['class'] ?? 'Class 1').toString().trim();
    var selectedClass = studentClasses.firstWhere(
      (c) => c.toUpperCase() == rawClass.toUpperCase(),
      orElse: () => rawClass.isEmpty ? 'Class 1' : rawClass,
    );
    final classOptions = <String>[
      ...studentClasses,
      if (!studentClasses.contains(selectedClass)) selectedClass,
    ];
    final rollCtrl = TextEditingController(text: (_person['rollNo'] ?? '').toString().toUpperCase());
    final fatherCtrl = TextEditingController(text: (_person['fatherName'] ?? _person['parentName'] ?? '').toString().toUpperCase());
    final motherCtrl = TextEditingController(text: (_person['motherName'] ?? '').toString().toUpperCase());
    final customFeeCtrl = TextEditingController(text: (_person['customMonthlyFee'] ?? '').toString());

    final designationCtrl = TextEditingController(
      text: (_person['designation']?.toString().trim().isNotEmpty == true)
          ? _person['designation'].toString().toUpperCase()
          : 'TEACHER',
    );
    final subjectCtrl = TextEditingController(text: (_person['subject'] ?? '').toString().toUpperCase());
    final qualCtrl = TextEditingController(text: (_person['qualification'] ?? '').toString().toUpperCase());
    final classesCtrl = TextEditingController(text: (_person['assignedClasses'] ?? '').toString().toUpperCase());
    final initialBasicPaise = (_salaryStructure?['basicPaise'] as num?)?.toInt();
    final salaryBasicCtrl = TextEditingController(
      text: initialBasicPaise != null && initialBasicPaise > 0
          ? (initialBasicPaise / 100).toStringAsFixed(initialBasicPaise % 100 == 0 ? 0 : 2)
          : (_person['basicSalary'] ?? _person['salary'] ?? '').toString(),
    );
    final contractEndCtrl = TextEditingController(
      text: (_salaryStructure?['contractEndDate'] ?? _person['contractEndDate'] ?? '').toString(),
    );
    var incrementType = (_salaryStructure?['incrementType'] ?? _person['incrementType'] ?? '').toString().trim();
    if (!const ['Percentage', 'Fixed Amount', 'No Increment'].contains(incrementType)) {
      incrementType = '';
    }
    final percentBps = (_salaryStructure?['incrementPercentBps'] as num?)?.toInt() ?? 0;
    final amountPaise = (_salaryStructure?['incrementAmountPaise'] as num?)?.toInt() ?? 0;
    final incrementValueCtrl = TextEditingController(
      text: percentBps > 0
          ? (percentBps / 100).toStringAsFixed(percentBps % 100 == 0 ? 0 : 2)
          : amountPaise > 0
              ? (amountPaise / 100).toStringAsFixed(amountPaise % 100 == 0 ? 0 : 2)
              : (_person['incrementValue'] ?? '').toString(),
    );
    final firstIncrementCtrl = TextEditingController(
      text: (_salaryStructure?['firstIncrementDate'] ?? _person['firstIncrementDate'] ?? '').toString(),
    );
    var employmentType = (_salaryStructure?['employmentType']?.toString().trim().isNotEmpty == true)
        ? _salaryStructure!['employmentType'].toString().trim()
        : (_person['employmentType']?.toString().trim().isNotEmpty == true)
            ? _person['employmentType'].toString().trim()
            : 'Permanent';
    if (employmentType == 'Contract') employmentType = 'Contractual';
    if (!const ['Permanent', 'Contractual', 'Guest'].contains(employmentType)) {
      employmentType = 'Permanent';
    }
    var teacherStatus = (_person['status']?.toString().trim().isNotEmpty == true)
        ? _person['status'].toString().trim()
        : 'Active';
    if (!const ['Active', 'On Leave', 'Inactive'].contains(teacherStatus)) {
      teacherStatus = 'Active';
    }
    const staffDesignations = <String>[
      'Office Staff', 'Other Staff', 'Driver', 'Peon', 'Guard', 'Support Staff', 'Other',
    ];
    final rawStaffDesig = (_person['designation'] ?? '').toString().trim();
    var staffDesignation = staffDesignations.firstWhere(
      (d) => d.toLowerCase() == rawStaffDesig.toLowerCase(),
      orElse: () => rawStaffDesig.isNotEmpty
          ? rawStaffDesig
          : ((_person['role'] == 'Office staff') ? 'Office Staff' : 'Other Staff'),
    );
    final staffDesignationOptions = <String>[
      ...staffDesignations,
      if (!staffDesignations.contains(staffDesignation)) staffDesignation,
    ];
    var staffRole = staffDesignation == 'Office Staff' ? 'Office staff' : 'Other staff';

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Row(
            children: [
              Icon(Icons.edit_outlined, color: WindowsAppearance.primary, size: 22),
              const SizedBox(width: 10),
              Text(
                'Edit $_personName',
                style: TextStyle(
                  fontFamily: 'Segoe UI',
                  color: WindowsAppearance.foreground(Colors.white),
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 1020,
            child: Theme(
              data: Theme.of(ctx).copyWith(
                inputDecorationTheme: InputDecorationTheme(
                  filled: true,
                  fillColor: WindowsAppearance.background(const Color(0xFF10191F)),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: WindowsAppearance.primary, width: 1.5),
                  ),
                ),
              ),
              child: IndiaAddressFields(
                country: countryCtrl,
                state: stateCtrl,
                district: districtCtrl,
                builder: (countryField, stateField, districtField, helperText) => SingleChildScrollView(
                  child: widget.kind == WindowsPersonProfileKind.student
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          value: selectedClass,
                                          decoration: const InputDecoration(labelText: 'Class'),
                                          items: [
                                            for (final c in classOptions)
                                              DropdownMenuItem(value: c, child: Text(c)),
                                          ],
                                          onChanged: (v) {
                                            if (v != null) setDlg(() => selectedClass = v);
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: TextField(
                                          controller: rollCtrl,
                                          keyboardType: TextInputType.number,
                                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                          decoration: const InputDecoration(labelText: 'Roll No *'),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: nameCtrl,
                                    inputFormatters: const [UpperCaseTextFormatter()],
                                    decoration: const InputDecoration(labelText: 'Full Name'),
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: fatherCtrl,
                                    inputFormatters: const [UpperCaseTextFormatter()],
                                    decoration: const InputDecoration(labelText: "Parent's / Guardian Name *"),
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: addressCtrl,
                                    inputFormatters: const [TitleCaseAddressFormatter()],
                                    decoration: const InputDecoration(labelText: 'Address'),
                                  ),
                                  const SizedBox(height: 10),
                                  countryField,
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextField(
                                    controller: motherCtrl,
                                    inputFormatters: const [UpperCaseTextFormatter()],
                                    decoration: const InputDecoration(labelText: 'Mother Name'),
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: phoneCtrl,
                                    keyboardType: TextInputType.phone,
                                    inputFormatters: phoneTenDigitInputFormatters,
                                    decoration: const InputDecoration(labelText: 'Phone / Mobile (10 digits)'),
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: emailCtrl,
                                    keyboardType: TextInputType.emailAddress,
                                    decoration: const InputDecoration(labelText: 'Email'),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: WindowsGenderDropdownField(
                                          value: gender,
                                          onChanged: (v) => setDlg(() => gender = v),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: WindowsDateOfBirthField(
                                          controller: dobCtrl,
                                          decoration: const InputDecoration(labelText: 'Date of Birth (DD/MM/YYYY)'),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(child: stateField),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: WindowsDateOfBirthField(
                                          controller: joiningCtrl,
                                          isBirthDate: false,
                                          decoration: const InputDecoration(labelText: 'Admission Date'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    value: hostelFacility,
                                    decoration: const InputDecoration(labelText: 'Hostel Facility'),
                                    items: const [
                                      DropdownMenuItem(value: 'No', child: Text('Hostel Facility: No')),
                                      DropdownMenuItem(value: 'Yes', child: Text('Hostel Facility: Yes')),
                                    ],
                                    onChanged: (v) {
                                      if (v != null) setDlg(() => hostelFacility = v);
                                    },
                                  ),
                                  if (hostelFacility == 'Yes') ...[
                                    const SizedBox(height: 10),
                                    TextField(
                                      controller: hostelRemarksCtrl,
                                      decoration: const InputDecoration(labelText: 'Hostel Remarks (Optional)'),
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: pinCtrl,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: postalPinInputFormatters,
                                    decoration: const InputDecoration(labelText: 'PIN Code (6 digits)'),
                                  ),
                                  const SizedBox(height: 10),
                                  districtField,
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          initialValue: const ['Hindu', 'Muslim', 'Christian', 'Sikh', 'Buddhist', 'Jain', 'Other'].contains(religionCtrl.text.trim())
                                              ? religionCtrl.text.trim()
                                              : null,
                                          dropdownColor: WindowsAppearance.resolve(const Color(0xFF1F2C34)),
                                          decoration: const InputDecoration(labelText: 'Religion'),
                                          items: const [
                                            DropdownMenuItem(value: 'Hindu', child: Text('Hindu')),
                                            DropdownMenuItem(value: 'Muslim', child: Text('Muslim')),
                                            DropdownMenuItem(value: 'Christian', child: Text('Christian')),
                                            DropdownMenuItem(value: 'Sikh', child: Text('Sikh')),
                                            DropdownMenuItem(value: 'Buddhist', child: Text('Buddhist')),
                                            DropdownMenuItem(value: 'Jain', child: Text('Jain')),
                                            DropdownMenuItem(value: 'Other', child: Text('Other')),
                                          ],
                                          onChanged: (v) => setDlg(() => religionCtrl.text = v ?? ''),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          initialValue: const ['General', 'OBC', 'SC', 'ST', 'EWS', 'Other'].contains(casteCtrl.text.trim())
                                              ? casteCtrl.text.trim()
                                              : null,
                                          dropdownColor: WindowsAppearance.resolve(const Color(0xFF1F2C34)),
                                          decoration: const InputDecoration(labelText: 'Caste'),
                                          items: const [
                                            DropdownMenuItem(value: 'General', child: Text('General')),
                                            DropdownMenuItem(value: 'OBC', child: Text('OBC')),
                                            DropdownMenuItem(value: 'SC', child: Text('SC')),
                                            DropdownMenuItem(value: 'ST', child: Text('ST')),
                                            DropdownMenuItem(value: 'EWS', child: Text('EWS')),
                                            DropdownMenuItem(value: 'Other', child: Text('Other')),
                                          ],
                                          onChanged: (v) => setDlg(() => casteCtrl.text = v ?? ''),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  AadhaarInputField(
                                    controller: aadhaarCtrl,
                                    decorationBuilder: (err, valid) => InputDecoration(
                                      labelText: 'Aadhaar Number',
                                      errorText: err,
                                      suffixIcon: valid
                                          ? const Icon(Icons.verified_outlined, color: Color(0xFF00D9A5), size: 18)
                                          : null,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: customFeeCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: const InputDecoration(labelText: 'Custom Monthly Fee (Optional, ₹)'),
                                  ),
                                  if (helperText != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                        helperText,
                                        style: TextStyle(fontSize: 11, color: WindowsAppearance.foreground(Colors.white54)),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : widget.kind == WindowsPersonProfileKind.teacher
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          TextField(
                                            controller: nameCtrl,
                                            inputFormatters: const [UpperCaseTextFormatter()],
                                            decoration: const InputDecoration(labelText: 'Teacher Full Name *'),
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: fatherCtrl,
                                            inputFormatters: const [UpperCaseTextFormatter()],
                                            decoration: const InputDecoration(labelText: 'Father Name'),
                                          ),
                                          const SizedBox(height: 10),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: TextField(
                                                  controller: designationCtrl,
                                                  readOnly: true,
                                                  decoration: const InputDecoration(labelText: 'Designation'),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: TextField(
                                                  controller: pinCtrl,
                                                  keyboardType: TextInputType.number,
                                                  inputFormatters: postalPinInputFormatters,
                                                  decoration: const InputDecoration(labelText: 'PIN Code'),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: addressCtrl,
                                            inputFormatters: const [TitleCaseAddressFormatter()],
                                            decoration: const InputDecoration(labelText: 'Address'),
                                          ),
                                          const SizedBox(height: 10),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: DropdownButtonFormField<String>(
                                                  isExpanded: true,
                                                  initialValue: const ['Hindu', 'Muslim', 'Christian', 'Sikh', 'Buddhist', 'Jain', 'Other'].contains(religionCtrl.text.trim())
                                                      ? religionCtrl.text.trim()
                                                      : null,
                                                  decoration: const InputDecoration(labelText: 'Religion'),
                                                  items: [
                                                    for (final r in ['Hindu', 'Muslim', 'Christian', 'Sikh', 'Buddhist', 'Jain', 'Other'])
                                                      DropdownMenuItem(value: r, child: Text(r)),
                                                  ],
                                                  onChanged: (v) => setDlg(() => religionCtrl.text = v ?? ''),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: DropdownButtonFormField<String>(
                                                  isExpanded: true,
                                                  initialValue: const ['General', 'OBC', 'SC', 'ST', 'EWS', 'Other'].contains(casteCtrl.text.trim())
                                                      ? casteCtrl.text.trim()
                                                      : null,
                                                  decoration: const InputDecoration(labelText: 'Caste'),
                                                  items: [
                                                    for (final c in ['General', 'OBC', 'SC', 'ST', 'EWS', 'Other'])
                                                      DropdownMenuItem(value: c, child: Text(c)),
                                                  ],
                                                  onChanged: (v) => setDlg(() => casteCtrl.text = v ?? ''),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          WindowsDateOfBirthField(
                                            controller: joiningCtrl,
                                            isBirthDate: false,
                                            decoration: const InputDecoration(labelText: 'Joining Date'),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          TextField(
                                            controller: subjectCtrl,
                                            inputFormatters: const [UpperCaseTextFormatter()],
                                            decoration: const InputDecoration(labelText: 'Subject / Department *'),
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: qualCtrl,
                                            inputFormatters: const [UpperCaseTextFormatter()],
                                            decoration: const InputDecoration(labelText: 'Qualification'),
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: phoneCtrl,
                                            keyboardType: TextInputType.phone,
                                            inputFormatters: phoneTenDigitInputFormatters,
                                            decoration: const InputDecoration(labelText: 'Mobile Number *'),
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: emailCtrl,
                                            keyboardType: TextInputType.emailAddress,
                                            decoration: const InputDecoration(labelText: 'Email Address'),
                                          ),
                                          const SizedBox(height: 10),
                                          AadhaarInputField(
                                            controller: aadhaarCtrl,
                                            decorationBuilder: (err, valid) => InputDecoration(
                                              labelText: 'Aadhaar Number',
                                              errorText: err,
                                              suffixIcon: valid
                                                  ? const Icon(Icons.verified_outlined, color: Color(0xFF00D9A5), size: 18)
                                                  : null,
                                            ),
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: panCtrl,
                                            inputFormatters: [
                                              const UpperCaseTextFormatter(),
                                              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                                              LengthLimitingTextInputFormatter(10),
                                            ],
                                            decoration: const InputDecoration(labelText: 'PAN Number'),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          WindowsDateOfBirthField(
                                            controller: dobCtrl,
                                            decoration: const InputDecoration(labelText: 'Date of Birth'),
                                          ),
                                          const SizedBox(height: 10),
                                          WindowsGenderDropdownField(
                                            value: gender,
                                            onChanged: (v) => setDlg(() => gender = v),
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: classesCtrl,
                                            inputFormatters: const [UpperCaseTextFormatter()],
                                            decoration: const InputDecoration(labelText: 'Assigned Classes'),
                                          ),
                                          const SizedBox(height: 10),
                                          countryField,
                                          const SizedBox(height: 10),
                                          stateField,
                                          const SizedBox(height: 10),
                                          districtField,
                                          if (helperText != null)
                                            Padding(
                                              padding: const EdgeInsets.only(top: 6),
                                              child: Text(
                                                helperText,
                                                style: TextStyle(fontSize: 11, color: WindowsAppearance.foreground(Colors.white54)),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: WindowsAppearance.background(const Color(0xFF10191F)),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.16),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      const Text(
                                        'Employment & Salary Details *',
                                        style: TextStyle(fontWeight: FontWeight.w800),
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: DropdownButtonFormField<String>(
                                              isExpanded: true,
                                              initialValue: employmentType,
                                              decoration: const InputDecoration(labelText: 'Employment Type *'),
                                              items: const [
                                                DropdownMenuItem(value: 'Permanent', child: Text('Permanent')),
                                                DropdownMenuItem(value: 'Contractual', child: Text('Contractual')),
                                                DropdownMenuItem(value: 'Guest', child: Text('Guest')),
                                              ],
                                              onChanged: (v) {
                                                if (v != null) setDlg(() => employmentType = v);
                                              },
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: TextField(
                                              controller: salaryBasicCtrl,
                                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                              decoration: const InputDecoration(labelText: 'Fixed Monthly Salary (₹) *'),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: DropdownButtonFormField<String>(
                                              isExpanded: true,
                                              initialValue: incrementType.isEmpty ? null : incrementType,
                                              hint: const Text('Select increment policy'),
                                              decoration: const InputDecoration(labelText: 'Yearly Increment Policy *'),
                                              items: const [
                                                DropdownMenuItem(value: 'Percentage', child: Text('Percentage')),
                                                DropdownMenuItem(value: 'Fixed Amount', child: Text('Fixed Amount')),
                                                DropdownMenuItem(value: 'No Increment', child: Text('No Increment')),
                                              ],
                                              onChanged: (v) => setDlg(() {
                                                incrementType = v ?? incrementType;
                                                if (incrementType == 'Percentage' && incrementValueCtrl.text.trim().isEmpty) {
                                                  incrementValueCtrl.text = '10';
                                                }
                                              }),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (employmentType != 'Permanent' ||
                                          (incrementType.isNotEmpty && incrementType != 'No Increment')) ...[
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            if (employmentType != 'Permanent') ...[
                                              Expanded(
                                                child: WindowsDateOfBirthField(
                                                  isBirthDate: false,
                                                  controller: contractEndCtrl,
                                                  decoration: const InputDecoration(labelText: 'Contract End Date *'),
                                                ),
                                              ),
                                              if (incrementType.isNotEmpty && incrementType != 'No Increment')
                                                const SizedBox(width: 12),
                                            ],
                                            if (incrementType.isNotEmpty && incrementType != 'No Increment') ...[
                                              Expanded(
                                                child: TextField(
                                                  controller: incrementValueCtrl,
                                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                                  inputFormatters: incrementType == 'Percentage'
                                                      ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)]
                                                      : null,
                                                  decoration: InputDecoration(
                                                    labelText: incrementType == 'Percentage'
                                                        ? 'Yearly Increment (%) *'
                                                        : 'Yearly Increment Amount (₹) *',
                                                    suffixText: incrementType == 'Percentage' ? '%' : null,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: WindowsDateOfBirthField(
                                                  isBirthDate: false,
                                                  controller: firstIncrementCtrl,
                                                  decoration: const InputDecoration(labelText: 'First Increment Date *'),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          TextField(
                                            controller: nameCtrl,
                                            inputFormatters: const [UpperCaseTextFormatter()],
                                            decoration: const InputDecoration(labelText: 'Staff Full Name *'),
                                          ),
                                          const SizedBox(height: 10),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: DropdownButtonFormField<String>(
                                                  isExpanded: true,
                                                  initialValue: staffDesignation,
                                                  decoration: const InputDecoration(labelText: 'Designation *'),
                                                  items: [
                                                    for (final d in staffDesignationOptions)
                                                      DropdownMenuItem(value: d, child: Text(d)),
                                                  ],
                                                  onChanged: (v) {
                                                    if (v == null) return;
                                                    setDlg(() {
                                                      staffDesignation = v;
                                                      staffRole = v == 'Office Staff' ? 'Office staff' : 'Other staff';
                                                    });
                                                  },
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: TextField(
                                                  controller: pinCtrl,
                                                  keyboardType: TextInputType.number,
                                                  inputFormatters: postalPinInputFormatters,
                                                  decoration: const InputDecoration(labelText: 'PIN Code (6 digits)'),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: addressCtrl,
                                            inputFormatters: const [TitleCaseAddressFormatter()],
                                            decoration: const InputDecoration(labelText: 'Address'),
                                          ),
                                          const SizedBox(height: 10),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: DropdownButtonFormField<String>(
                                                  isExpanded: true,
                                                  initialValue: const ['Hindu', 'Muslim', 'Christian', 'Sikh', 'Buddhist', 'Jain', 'Other'].contains(religionCtrl.text.trim())
                                                      ? religionCtrl.text.trim()
                                                      : null,
                                                  decoration: const InputDecoration(labelText: 'Religion'),
                                                  items: [
                                                    for (final r in ['Hindu', 'Muslim', 'Christian', 'Sikh', 'Buddhist', 'Jain', 'Other'])
                                                      DropdownMenuItem(value: r, child: Text(r)),
                                                  ],
                                                  onChanged: (v) => setDlg(() => religionCtrl.text = v ?? ''),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: DropdownButtonFormField<String>(
                                                  isExpanded: true,
                                                  initialValue: const ['General', 'OBC', 'SC', 'ST', 'EWS', 'Other'].contains(casteCtrl.text.trim())
                                                      ? casteCtrl.text.trim()
                                                      : null,
                                                  decoration: const InputDecoration(labelText: 'Caste'),
                                                  items: [
                                                    for (final c in ['General', 'OBC', 'SC', 'ST', 'EWS', 'Other'])
                                                      DropdownMenuItem(value: c, child: Text(c)),
                                                  ],
                                                  onChanged: (v) => setDlg(() => casteCtrl.text = v ?? ''),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          WindowsDateOfBirthField(
                                            controller: joiningCtrl,
                                            isBirthDate: false,
                                            decoration: const InputDecoration(labelText: 'Joining Date *'),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          TextField(
                                            controller: fatherCtrl,
                                            inputFormatters: const [UpperCaseTextFormatter()],
                                            decoration: const InputDecoration(labelText: 'Father Name'),
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: phoneCtrl,
                                            keyboardType: TextInputType.phone,
                                            inputFormatters: phoneTenDigitInputFormatters,
                                            decoration: const InputDecoration(labelText: 'Mobile (10 digits)'),
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: emailCtrl,
                                            keyboardType: TextInputType.emailAddress,
                                            decoration: const InputDecoration(labelText: 'Email Address (for OTP)'),
                                          ),
                                          const SizedBox(height: 10),
                                          AadhaarInputField(
                                            controller: aadhaarCtrl,
                                            decorationBuilder: (err, valid) => InputDecoration(
                                              labelText: 'Aadhaar Number',
                                              errorText: err,
                                              suffixIcon: valid
                                                  ? const Icon(Icons.verified_outlined, color: Color(0xFF00D9A5), size: 18)
                                                  : null,
                                            ),
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                            controller: panCtrl,
                                            inputFormatters: [
                                              const UpperCaseTextFormatter(),
                                              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                                              LengthLimitingTextInputFormatter(10),
                                            ],
                                            decoration: const InputDecoration(labelText: 'PAN Number'),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          WindowsDateOfBirthField(
                                            controller: dobCtrl,
                                            decoration: const InputDecoration(labelText: 'Date of Birth'),
                                          ),
                                          const SizedBox(height: 10),
                                          WindowsGenderDropdownField(
                                            value: gender,
                                            onChanged: (v) => setDlg(() => gender = v),
                                          ),
                                          const SizedBox(height: 10),
                                          countryField,
                                          const SizedBox(height: 10),
                                          stateField,
                                          const SizedBox(height: 10),
                                          districtField,
                                          if (helperText != null)
                                            Padding(
                                              padding: const EdgeInsets.only(top: 6),
                                              child: Text(
                                                helperText,
                                                style: TextStyle(fontSize: 11, color: WindowsAppearance.foreground(Colors.white54)),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: WindowsAppearance.background(const Color(0xFF10191F)),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.16),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      const Text(
                                        'Employment & Salary Details *',
                                        style: TextStyle(fontWeight: FontWeight.w800),
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: DropdownButtonFormField<String>(
                                              isExpanded: true,
                                              initialValue: employmentType,
                                              decoration: const InputDecoration(labelText: 'Employment Type *'),
                                              items: const [
                                                DropdownMenuItem(value: 'Permanent', child: Text('Permanent')),
                                                DropdownMenuItem(value: 'Contractual', child: Text('Contractual')),
                                                DropdownMenuItem(value: 'Guest', child: Text('Guest')),
                                              ],
                                              onChanged: (v) {
                                                if (v != null) setDlg(() => employmentType = v);
                                              },
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: TextField(
                                              controller: salaryBasicCtrl,
                                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                              decoration: const InputDecoration(labelText: 'Fixed Monthly Salary (₹) *'),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: DropdownButtonFormField<String>(
                                              isExpanded: true,
                                              initialValue: incrementType.isEmpty ? null : incrementType,
                                              hint: const Text('Select increment policy'),
                                              decoration: const InputDecoration(labelText: 'Yearly Increment Policy *'),
                                              items: const [
                                                DropdownMenuItem(value: 'Percentage', child: Text('Percentage')),
                                                DropdownMenuItem(value: 'Fixed Amount', child: Text('Fixed Amount')),
                                                DropdownMenuItem(value: 'No Increment', child: Text('No Increment')),
                                              ],
                                              onChanged: (v) => setDlg(() {
                                                incrementType = v ?? incrementType;
                                                if (incrementType == 'Percentage' && incrementValueCtrl.text.trim().isEmpty) {
                                                  incrementValueCtrl.text = '10';
                                                }
                                              }),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (employmentType != 'Permanent' ||
                                          (incrementType.isNotEmpty && incrementType != 'No Increment')) ...[
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            if (employmentType != 'Permanent') ...[
                                              Expanded(
                                                child: WindowsDateOfBirthField(
                                                  isBirthDate: false,
                                                  controller: contractEndCtrl,
                                                  decoration: const InputDecoration(labelText: 'Contract End Date *'),
                                                ),
                                              ),
                                              if (incrementType.isNotEmpty && incrementType != 'No Increment')
                                                const SizedBox(width: 12),
                                            ],
                                            if (incrementType.isNotEmpty && incrementType != 'No Increment') ...[
                                              Expanded(
                                                child: TextField(
                                                  controller: incrementValueCtrl,
                                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                                  inputFormatters: incrementType == 'Percentage'
                                                      ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)]
                                                      : null,
                                                  decoration: InputDecoration(
                                                    labelText: incrementType == 'Percentage'
                                                        ? 'Yearly Increment (%) *'
                                                        : 'Yearly Increment Amount (₹) *',
                                                    suffixText: incrementType == 'Percentage' ? '%' : null,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: WindowsDateOfBirthField(
                                                  isBirthDate: false,
                                                  controller: firstIncrementCtrl,
                                                  decoration: const InputDecoration(labelText: 'First Increment Date *'),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                ),
              ),
            ),
          ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final cleanName = toUpperPersonField(nameCtrl.text);
              if (cleanName.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('Full Name is required.')),
                );
                return;
              }
              final cleanPhone = phoneCtrl.text.trim();
              if (cleanPhone.isNotEmpty && cleanPhone.length != 10) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('Mobile number must be exactly 10 digits.')),
                );
                return;
              }
              final aadhaarText = aadhaarCtrl.text.trim();
              if (aadhaarText.isNotEmpty && !AadhaarValidator.isValid(aadhaarText)) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('Enter a valid 12-digit Aadhaar Number (Verhoeff checksum).')),
                );
                return;
              }
              if (widget.kind == WindowsPersonProfileKind.student) {
                final rawCustomFee = customFeeCtrl.text.trim();
                final parsedCustomFee = rawCustomFee.isEmpty ? null : double.tryParse(rawCustomFee);
                if (rawCustomFee.isNotEmpty &&
                    (parsedCustomFee == null ||
                        !parsedCustomFee.isFinite ||
                        parsedCustomFee <= 0 ||
                        (parsedCustomFee * 100 - (parsedCustomFee * 100).round()).abs() > .000001)) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('Enter a valid Custom Monthly Fee (> 0, max 2 decimals).')),
                  );
                  return;
                }
              }
              final panText = panCtrl.text.trim().toUpperCase();
              if (widget.kind != WindowsPersonProfileKind.student &&
                  panText.isNotEmpty &&
                  !RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$').hasMatch(panText)) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('Enter a valid 10-character PAN Number (e.g. ABCDE1234F).')),
                );
                return;
              }
              if (widget.kind != WindowsPersonProfileKind.student) {
                if (widget.kind == WindowsPersonProfileKind.teacher) {
                  if (toUpperPersonField(subjectCtrl.text).isEmpty) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Subject / Department is required.')),
                    );
                    return;
                  }
                  if (cleanPhone.length != 10) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Please enter a valid 10-digit Mobile Number.')),
                    );
                    return;
                  }
                }
                final staffKey = widget.kind == WindowsPersonProfileKind.teacher
                    ? 'teacher:${widget.personId}'
                    : widget.personId;
                try {
                  WindowsEmploymentSalaryProfile.build(
                    staffId: staffKey,
                    employmentType: employmentType,
                    joiningDate: joiningCtrl.text,
                    contractEndDate: contractEndCtrl.text,
                    basicPaise: StaffPayroll.money(salaryBasicCtrl.text),
                    allowancePaise: (_salaryStructure?['allowancePaise'] as num?)?.toInt() ?? 0,
                    deductionPaise: (_salaryStructure?['deductionPaise'] as num?)?.toInt() ?? 0,
                    incrementType: incrementType.isEmpty ? 'No Increment' : incrementType,
                    incrementValue: incrementValueCtrl.text,
                    firstIncrementDate: firstIncrementCtrl.text,
                  );
                } catch (e) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))),
                  );
                  return;
                }
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Save Changes'),
          ),
        ],
      ),
    ),
    );
    if (saved != true || !mounted) return;
    final cleanPhone = phoneCtrl.text.trim();
    final aadhaarText = aadhaarCtrl.text.trim();
    final panText = panCtrl.text.trim().toUpperCase();
    final db = FirebaseFirestore.instance;
    final cleanAddr = toTitleCaseAddress(addressCtrl.text);
    final updates = <String, dynamic>{
      'name': toUpperPersonField(nameCtrl.text),
      if (gender.isNotEmpty) 'gender': gender,
      if (widget.kind == WindowsPersonProfileKind.student) ...{
        'class': selectedClass,
        'rollNo': toUpperPersonField(rollCtrl.text),
        'fatherName': toUpperPersonField(fatherCtrl.text),
        'parentName': toUpperPersonField(fatherCtrl.text),
        'motherName': toUpperPersonField(motherCtrl.text),
        'hostelFacility': hostelFacility,
        'hostelRemarks': hostelFacility == 'Yes' ? hostelRemarksCtrl.text.trim() : '',
        'phone': cleanPhone,
        'parentContact': cleanPhone,
        'guardianEmail': emailCtrl.text.trim().toLowerCase(),
        'parentEmail': emailCtrl.text.trim().toLowerCase(),
        'dob': dobCtrl.text.trim(),
        'dateOfBirth': dobCtrl.text.trim(),
        'admissionDate': joiningCtrl.text.trim(),
        'joiningDate': joiningCtrl.text.trim(),
        'pinCode': pinCtrl.text.trim(),
        if (customFeeCtrl.text.trim().isNotEmpty && double.tryParse(customFeeCtrl.text.trim()) != null)
          'customMonthlyFee': double.parse(customFeeCtrl.text.trim())
        else
          'customMonthlyFee': FieldValue.delete(),
      } else if (widget.kind == WindowsPersonProfileKind.teacher) ...{
        'fatherName': toUpperPersonField(fatherCtrl.text),
        'designation': toUpperPersonField(designationCtrl.text),
        'subject': toUpperPersonField(subjectCtrl.text),
        'qualification': toUpperPersonField(qualCtrl.text),
        'assignedClasses': toUpperPersonField(classesCtrl.text),
        'employmentType': employmentType,
        'status': teacherStatus,
        'phone': cleanPhone,
        'dateOfBirth': dobCtrl.text.trim(),
        'joiningDate': joiningCtrl.text.trim(),
        'pinCode': pinCtrl.text.trim(),
        if (customFeeCtrl.text.trim().isNotEmpty && double.tryParse(customFeeCtrl.text.trim()) != null)
          'customMonthlyFee': double.parse(customFeeCtrl.text.trim())
        else
          'customMonthlyFee': FieldValue.delete(),
        'basicSalary': salaryBasicCtrl.text.trim(),
        'incrementType': incrementType.isEmpty ? 'No Increment' : incrementType,
        'incrementValue': incrementValueCtrl.text.trim(),
        'firstIncrementDate': firstIncrementCtrl.text.trim(),
        'contractEndDate': contractEndCtrl.text.trim(),
      } else ...{
        'role': staffRole,
        'fatherName': toUpperPersonField(fatherCtrl.text),
        'designation': toUpperPersonField(staffDesignation),
        'employmentType': employmentType,
        'mobile': cleanPhone,
        'dateOfBirth': dobCtrl.text.trim(),
        'joiningDate': joiningCtrl.text.trim(),
        'pinCode': pinCtrl.text.trim(),
        if (customFeeCtrl.text.trim().isNotEmpty && double.tryParse(customFeeCtrl.text.trim()) != null)
          'customMonthlyFee': double.parse(customFeeCtrl.text.trim())
        else
          'customMonthlyFee': FieldValue.delete(),
        'basicSalary': salaryBasicCtrl.text.trim(),
        'incrementType': incrementType.isEmpty ? 'No Increment' : incrementType,
        'incrementValue': incrementValueCtrl.text.trim(),
        'firstIncrementDate': firstIncrementCtrl.text.trim(),
        'contractEndDate': contractEndCtrl.text.trim(),
      },
      'email': emailCtrl.text.trim().toLowerCase(),
      'address': cleanAddr,
      'streetAddress': cleanAddr,
      'country': countryCtrl.text.trim(),
      'district': toUpperPersonField(districtCtrl.text),
      'state': toUpperPersonField(stateCtrl.text),
      if (religionCtrl.text.trim().isNotEmpty) 'religion': religionCtrl.text.trim(),
      if (casteCtrl.text.trim().isNotEmpty) 'caste': casteCtrl.text.trim(),
      if (aadhaarText.isNotEmpty) 'aadhaarNumber': aadhaarText,
      if (widget.kind != WindowsPersonProfileKind.student && panText.isNotEmpty) 'panNumber': panText,
      'updatedAt': DateTime.now().toIso8601String(),
    };
    await WindowsLocalFirestoreSyncControl.runDirectorySave(() async {
      if (widget.kind == WindowsPersonProfileKind.student) {
        await db.collection('students_directory').doc(widget.personId).update(updates);
      } else if (widget.kind == WindowsPersonProfileKind.teacher) {
        final salaryPayload = WindowsEmploymentSalaryProfile.build(
          staffId: 'teacher:${widget.personId}',
          employmentType: employmentType,
          joiningDate: joiningCtrl.text,
          contractEndDate: contractEndCtrl.text,
          basicPaise: StaffPayroll.money(salaryBasicCtrl.text),
          allowancePaise: (_salaryStructure?['allowancePaise'] as num?)?.toInt() ?? 0,
          deductionPaise: (_salaryStructure?['deductionPaise'] as num?)?.toInt() ?? 0,
          incrementType: incrementType.isEmpty ? 'No Increment' : incrementType,
          incrementValue: incrementValueCtrl.text,
          firstIncrementDate: firstIncrementCtrl.text,
        );
        final salaryRef = db
            .collection('school_settings')
            .doc(WindowsEmploymentSalaryProfile.structureId('teacher:${widget.personId}'));
        await db.collection('teachers_directory').doc(widget.personId).update(updates);
        await salaryRef.set(salaryPayload);
      } else {
        final salaryPayload = WindowsEmploymentSalaryProfile.build(
          staffId: widget.personId,
          employmentType: employmentType,
          joiningDate: joiningCtrl.text,
          contractEndDate: contractEndCtrl.text,
          basicPaise: StaffPayroll.money(salaryBasicCtrl.text),
          allowancePaise: (_salaryStructure?['allowancePaise'] as num?)?.toInt() ?? 0,
          deductionPaise: (_salaryStructure?['deductionPaise'] as num?)?.toInt() ?? 0,
          incrementType: incrementType.isEmpty ? 'No Increment' : incrementType,
          incrementValue: incrementValueCtrl.text,
          firstIncrementDate: firstIncrementCtrl.text,
        );
        final salaryRef = db
            .collection('school_settings')
            .doc(WindowsEmploymentSalaryProfile.structureId(widget.personId));
        final doc = await db.collection('school_settings').doc('staff_payroll_directory').get();
        final rows = (doc.data()?['staff'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        for (final row in rows) {
          if (row['id']?.toString() == widget.personId) {
            row.addAll(updates);
          }
        }
        await db.collection('school_settings').doc('staff_payroll_directory').set({'staff': rows});
        await salaryRef.set(salaryPayload);
      }
    });
    try { WindowsSyncEngine.instance.scheduleSoon(); } catch (_) {}
    await _loadProfileData();
  }

  Future<void> _changePhoto() async {
    final picked = await fs.openFile(
      acceptedTypeGroups: const [
        fs.XTypeGroup(
          label: 'Photos',
          extensions: ['png', 'jpg', 'jpeg', 'webp'],
        ),
      ],
    );
    if (picked == null) return;
    final file = File(picked.path);
    if (!await file.exists()) return;
    final rawBytes = await file.readAsBytes();
    Uint8List compressed = rawBytes;
    try {
      final decoded = img.decodeImage(rawBytes);
      if (decoded != null) {
        final resized = decoded.width > 480
            ? img.copyResize(decoded, width: 480)
            : decoded;
        compressed = Uint8List.fromList(img.encodeJpg(resized, quality: 82));
      }
    } catch (_) {}

    final dataUri = 'data:image/jpeg;base64,${base64Encode(compressed)}';
    final updates = <String, dynamic>{
      'photoBase64': dataUri,
      'photoUrl': '',
      'photoSourceHash': '',
      'photoFileId': '',
      'updatedAt': DateTime.now().toIso8601String(),
    };
    final db = FirebaseFirestore.instance;
    await WindowsLocalFirestoreSyncControl.runDirectorySave(() async {
      if (widget.kind == WindowsPersonProfileKind.student) {
        await db.collection('students_directory').doc(widget.personId).update(updates);
      } else if (widget.kind == WindowsPersonProfileKind.teacher) {
        await db.collection('teachers_directory').doc(widget.personId).update(updates);
      } else {
        final doc = await db.collection('school_settings').doc('staff_payroll_directory').get();
        final rows = (doc.data()?['staff'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        for (final row in rows) {
          if (row['id']?.toString() == widget.personId) {
            row.addAll(updates);
          }
        }
        await db.collection('school_settings').doc('staff_payroll_directory').set({'staff': rows});
      }
    });
    try { WindowsSyncEngine.instance.scheduleSoon(); } catch (_) {}
    if (!mounted) return;
    setState(() {
      _person = {..._person, ...updates};
    });
  }

  Widget _buildPersonPhotoBox(Color primary, Color cardBg) {
    final url = _person['photoUrl']?.toString().trim() ?? '';
    final raw = _person['photoBase64']?.toString().trim() ?? '';
    Widget inner;
    if (url.isNotEmpty) {
      inner = schoolNetworkImage(
        url,
        width: 98,
        height: 98,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _photoPlaceholder(primary),
      );
    } else if (raw.isNotEmpty) {
      try {
        final bytes = raw.startsWith('data:image/')
            ? UriData.parse(raw).contentAsBytes()
            : base64Decode(raw);
        inner = Image.memory(
          bytes,
          width: 98,
          height: 98,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _photoPlaceholder(primary),
        );
      } catch (_) {
        inner = _photoPlaceholder(primary);
      }
    } else {
      inner = _photoPlaceholder(primary);
    }

    return SizedBox(
      width: 104,
      height: 104,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 98,
            height: 98,
            decoration: BoxDecoration(
              color: cardBg,
              shape: BoxShape.circle,
              border: Border.all(color: primary.withValues(alpha: 0.65), width: 2.5),
              boxShadow: [
                BoxShadow(
                  color: primary.withValues(alpha: 0.14),
                  blurRadius: 12,
                  spreadRadius: 2,
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: ClipOval(child: inner),
          ),
          Positioned(
            right: 2,
            bottom: 2,
            child: Material(
              color: WindowsAppearance.background(const Color(0xFF222C3E)),
              shape: CircleBorder(
                side: BorderSide(color: primary.withValues(alpha: 0.6), width: 1.5),
              ),
              elevation: 3,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _changePhoto,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(Icons.photo_camera_outlined, size: 15, color: primary),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _photoPlaceholder(Color primary) => ColoredBox(
        color: WindowsAppearance.background(const Color(0xFF0D171C)),
        child: Center(
          child: Icon(Icons.person_rounded, size: 42, color: primary.withValues(alpha: 0.7)),
        ),
      );

  Future<void> _uploadStaffOrTeacherDocument() async {
    if (widget.kind == WindowsPersonProfileKind.student &&
        widget.onOpenDocuments != null) {
      widget.onOpenDocuments!();
      return;
    }
    final picked = await fs.openFile(
      acceptedTypeGroups: const [
        fs.XTypeGroup(
          label: 'Documents',
          extensions: ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
        ),
      ],
    );
    if (picked == null) return;
    final file = File(picked.path);
    if (!await file.exists()) return;
    final bytes = await file.readAsBytes();
    final appDir = await getApplicationSupportDirectory();
    final destDir = Directory(p.join(appDir.path, 'person_documents', widget.personId));
    if (!await destDir.exists()) {
      await destDir.create(recursive: true);
    }
    final fileName = p.basename(picked.path);
    final destFile = File(p.join(destDir.path, '${DateTime.now().millisecondsSinceEpoch}_$fileName'));
    await destFile.writeAsBytes(bytes);

    final docId = '${widget.kind.name}_${widget.personId}_${DateTime.now().millisecondsSinceEpoch}';
    await FirebaseFirestore.instance.collection('documents').doc(docId).set({
      'id': docId,
      'personId': widget.personId,
      'personKind': widget.kind.name,
      'personName': _personName,
      'title': fileName,
      'fileName': fileName,
      'localPath': destFile.path,
      'sizeBytes': bytes.length,
      'contentBase64': bytes.length <= 262144 ? base64Encode(bytes) : null,
      'createdAt': DateTime.now().toIso8601String(),
    });
    await _loadProfileData();
  }

  Future<void> _previewDocument(Map<String, dynamic> doc) async {
    final title = doc['title']?.toString() ?? doc['fileName']?.toString() ?? 'Document';
    final localPath = doc['localPath']?.toString() ?? '';
    Uint8List? bytes;
    if (localPath.isNotEmpty && File(localPath).existsSync()) {
      bytes = await File(localPath).readAsBytes();
    } else if ((doc['contentBase64']?.toString() ?? '').isNotEmpty) {
      try {
        bytes = base64Decode(doc['contentBase64'].toString());
      } catch (_) {}
    }
    if (!mounted) return;
    if (bytes == null) {
      if (widget.onOpenDocuments != null) {
        widget.onOpenDocuments!();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Document file local preview unavailable.')),
        );
      }
      return;
    }
    final isPdf = title.toLowerCase().endsWith('.pdf');
    if (isPdf) {
      await WindowsDocumentTemplates.preview(context, bytes, title: title);
    } else {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 520,
            height: 440,
            child: InteractiveViewer(
              child: Image.memory(bytes!, fit: BoxFit.contain),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      );
    }
  }

  Future<void> _deleteDocument(Map<String, dynamic> doc) async {
    final id = doc['id']?.toString() ?? '';
    final coll = doc['_collection']?.toString() ?? 'documents';
    if (id.isEmpty) return;
    await FirebaseFirestore.instance.collection(coll).doc(id).update({
      'deleted': true,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    await _loadProfileData();
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    final bg = WindowsAppearance.background(const Color(0xFF0B141A));
    final cardBg = WindowsAppearance.background(const Color(0xFF172229));
    final primary = WindowsAppearance.primary;

    final attSummary = WindowsCalculationEngine.calculateAttendance(_attendanceRows);
    final presentCount = attSummary.present;
    final absentCount = attSummary.absent;
    final attPercent = attSummary.totalDays == 0 ? '—' : attSummary.percentageLabel;

    final feeSummary = WindowsCalculationEngine.summarizeFeeRecords(
      ledgers: _feeLedgers,
      payments: _feePayments,
    );
    final totalFeePaid = feeSummary.paidPaise / 100.0;
    final storeSummary = WindowsCalculationEngine.summarizeFeeRecords(
      payments: _storeSales,
    );
    final totalStorePaid = storeSummary.paidPaise / 100.0;
    final salarySummary = WindowsCalculationEngine.summarizeSalaryEntries(_salaryEntries);
    final totalSalaryPaid = salarySummary.totalPaidPaise / 100.0;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: cardBg,
        elevation: 0,
        title: Text(
          'Profile',
          style: TextStyle(
            fontFamily: 'Segoe UI',
            color: WindowsAppearance.foreground(Colors.white),
            fontWeight: FontWeight.w800,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh Profile',
            onPressed: _loadProfileData,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        child: Column(
          children: [
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      _buildPersonPhotoBox(primary, cardBg),
                      const SizedBox(width: 20),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  _personName,
                                  style: TextStyle(
                                    fontFamily: 'Segoe UI',
                                    color: WindowsAppearance.foreground(Colors.white),
                                    fontSize: 23,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: primary.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(color: primary.withValues(alpha: 0.35)),
                                  ),
                                  child: Text(
                                    _headerBadgeLabel,
                                    style: TextStyle(
                                      color: primary,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981).withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
                                  ),
                                  child: Text(
                                    (_person['status']?.toString().trim().isNotEmpty == true)
                                        ? _person['status'].toString().trim()
                                        : (_person['active'] == false ? 'Inactive' : 'Active'),
                                    style: const TextStyle(
                                      color: Color(0xFF34D399),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (_subtitle.isNotEmpty) ...[
                              const SizedBox(height: 5),
                              Text(
                                _subtitle,
                                style: TextStyle(
                                  color: WindowsAppearance.foreground(Colors.white70),
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            if ([
                              _person['address']?.toString().trim() ?? '',
                              _person['district']?.toString().trim() ?? '',
                              _person['state']?.toString().trim() ?? '',
                            ].where((s) => s.isNotEmpty).isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Icon(Icons.location_on_outlined, size: 14, color: WindowsAppearance.foreground(Colors.white54)),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      [
                                        _person['address']?.toString().trim() ?? '',
                                        _person['district']?.toString().trim() ?? '',
                                        _person['state']?.toString().trim() ?? '',
                                      ].where((s) => s.isNotEmpty).join(', '),
                                      style: TextStyle(
                                        color: WindowsAppearance.foreground(Colors.white60),
                                        fontSize: 12,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                            ),
                            onPressed: _openingIdCard ? null : _openIdCard,
                            icon: _openingIdCard
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.badge_outlined, size: 17),
                            label: Text(_openingIdCard ? 'Opening...' : 'ID Card'),
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: primary,
                              foregroundColor: WindowsAppearance.onPrimary,
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                              elevation: 2,
                            ),
                            onPressed: _openInlineEditDialog,
                            icon: const Icon(Icons.edit_rounded, size: 16),
                            label: const Text('Edit Profile', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          IconButton.outlined(
                            tooltip: 'Delete Record',
                            onPressed: _deletePerson,
                            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Divider(height: 1, color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.08)),
                  TabBar(
                    controller: _tabController,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    indicatorColor: primary,
                    labelColor: primary,
                    unselectedLabelColor: WindowsAppearance.foreground(Colors.white60),
                    tabs: widget.kind == WindowsPersonProfileKind.student
                        ? const [
                            Tab(icon: Icon(Icons.person_outline, size: 18), text: 'Overview'),
                            Tab(icon: Icon(Icons.payments_outlined, size: 18), text: 'Fees & Receipts'),
                            Tab(icon: Icon(Icons.shopping_bag_outlined, size: 18), text: 'Store & Events'),
                            Tab(icon: Icon(Icons.school_outlined, size: 18), text: 'Marksheets & Exams'),
                            Tab(icon: Icon(Icons.folder_copy_outlined, size: 18), text: 'Documents'),
                          ]
                        : const [
                            Tab(icon: Icon(Icons.person_outline, size: 18), text: 'Overview'),
                            Tab(icon: Icon(Icons.account_balance_wallet_outlined, size: 18), text: 'Salary History'),
                            Tab(icon: Icon(Icons.folder_copy_outlined, size: 18), text: 'Documents'),
                          ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: _loading
                  ? Center(child: CircularProgressIndicator(color: primary))
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final wide = constraints.maxWidth >= 880;
                        final leftSidebar = Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Summary',
                                    style: TextStyle(
                                      color: WindowsAppearance.foreground(Colors.white),
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  _statPill('Attendance', '$attPercent ($presentCount P / $absentCount A)'),
                                  const SizedBox(height: 8),
                                  if (widget.kind == WindowsPersonProfileKind.student) ...[
                                    _statPill('Fees Paid', '₹${totalFeePaid.toStringAsFixed(0)} (${_feePayments.length} receipts)'),
                                    const SizedBox(height: 8),
                                    _statPill('Store & Events', '₹${totalStorePaid.toStringAsFixed(0)} (${_storeSales.length} bills)'),
                                    const SizedBox(height: 8),
                                    _statPill('Exam Results', '${_examResults.length} records'),
                                  ] else ...[
                                    _statPill('Salary Paid', '₹${totalSalaryPaid.toStringAsFixed(0)} (${_salaryEntries.length} txns)'),
                                  ],
                                  const SizedBox(height: 8),
                                  _statPill('Documents', '${_documents.length} files'),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),
                            _buildIntroCard(cardBg, primary),
                          ],
                        );
                        final tabContent = TabBarView(
                          controller: _tabController,
                          children: widget.kind == WindowsPersonProfileKind.student
                              ? [
                                  _buildOverviewTab(cardBg, compactSidebar: wide ? null : leftSidebar),
                                  _buildFeesTab(cardBg, primary),
                                  _buildStoreEventsTab(cardBg, primary),
                                  _buildExamsTab(cardBg, primary),
                                  _buildDocumentsTab(cardBg, primary),
                                ]
                              : [
                                  _buildOverviewTab(cardBg, compactSidebar: wide ? null : leftSidebar),
                                  _buildSalaryTab(cardBg, primary),
                                  _buildDocumentsTab(cardBg, primary),
                                ],
                        );
                        if (wide) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 315,
                                child: SingleChildScrollView(child: leftSidebar),
                              ),
                              const SizedBox(width: 18),
                              Expanded(child: tabContent),
                            ],
                          );
                        }
                        return Column(
                          children: [
                            Expanded(child: tabContent),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIntroCard(Color cardBg, Color primary) {
    final phone = (_person['parentContact'] ?? _person['phone'] ?? _person['mobile'] ?? '').toString().trim();
    final joining = (_person['joiningDate'] ?? _person['admissionDate'] ?? '').toString().trim();
    final salaryPaise = (_salaryStructure?['basicPaise'] as num?)?.toInt();
    final fallbackSalary = (_person['basicSalary'] ?? _person['salary'] ?? '').toString().trim();
    final salaryText = salaryPaise != null && salaryPaise > 0
        ? '₹${StaffPayroll.format(salaryPaise)} / month'
        : (fallbackSalary.isNotEmpty ? '₹$fallbackSalary / month' : '');
    final items = <(IconData, String)>[
      if (widget.kind == WindowsPersonProfileKind.teacher) ...[
        (Icons.workspace_premium_outlined, 'Class Teacher: ${_classTeacherOf.isNotEmpty ? _classTeacherOf : 'Not Assigned'}'),
        if ((_person['assignedClasses']?.toString().trim() ?? '').isNotEmpty)
          (Icons.class_outlined, 'Assigned Classes: ${_person['assignedClasses'].toString().trim()}'),
        if ((_person['qualification']?.toString().trim() ?? '').isNotEmpty)
          (Icons.school_outlined, 'Qualification: ${_person['qualification'].toString().trim()}'),
        if (salaryText.isNotEmpty)
          (Icons.currency_rupee_rounded, 'Salary: $salaryText'),
      ] else if (widget.kind == WindowsPersonProfileKind.staff) ...[
        if ((_person['role']?.toString().trim() ?? '').isNotEmpty)
          (Icons.work_outline_rounded, 'Role: ${_person['role'].toString().trim()}'),
        if (salaryText.isNotEmpty)
          (Icons.currency_rupee_rounded, 'Salary: $salaryText'),
      ] else ...[
        if ((_person['fatherName'] ?? _person['parentName'] ?? '').toString().trim().isNotEmpty)
          (Icons.family_restroom_outlined, 'Parent: ${(_person['fatherName'] ?? _person['parentName']).toString().trim()}'),
        if ((_person['admissionNo']?.toString().trim() ?? '').isNotEmpty)
          (Icons.confirmation_number_outlined, 'Admission No: ${_person['admissionNo'].toString().trim()}'),
      ],
      if (phone.isNotEmpty) (Icons.phone_outlined, phone),
      if (joining.isNotEmpty) (Icons.calendar_today_outlined, 'Joined $joining'),
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Intro',
            style: TextStyle(
              color: WindowsAppearance.foreground(Colors.white),
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(item.$1, size: 15, color: primary),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      item.$2,
                      style: TextStyle(
                        color: WindowsAppearance.foreground(Colors.white70),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStoreEventsTab(Color cardBg, Color primary) {
    if (_storeSales.isEmpty) {
      return Center(
        child: Text(
          'No Store purchase or Event fee records found yet.',
          style: TextStyle(color: WindowsAppearance.foreground(Colors.white60)),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        for (final s in _storeSales)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.shopping_bag_outlined, color: primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${s['itemsSummary'] ?? 'Store / Event Fee'}',
                        style: TextStyle(
                          color: WindowsAppearance.foreground(Colors.white),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Receipt: ${s['receiptNumber'] ?? ''} • ${s['paymentDate'] ?? ''} • ${s['paymentMode'] ?? 'Cash'}',
                        style: TextStyle(
                          fontSize: 12,
                          color: WindowsAppearance.foreground(Colors.white60),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  WindowsCalculationEngine.formatPaiseToRupees(
                    WindowsCalculationEngine.parseRupeesToPaise(s['amount']),
                  ),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: WindowsAppearance.foreground(Colors.greenAccent),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _statPill(String label, String value) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF0D171C)),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.20),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: WindowsAppearance.foreground(Colors.white54),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: WindowsAppearance.foreground(Colors.white),
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewTab(Color cardBg, {Widget? compactSidebar}) {
    final fields = <(String, String)>[
      if (widget.kind == WindowsPersonProfileKind.student) ...[
        ('Gender', (_person['gender'] ?? '').toString()),
        ('Mother Name', (_person['motherName'] ?? '').toString()),
        ('Hostel Facility', (_person['hostelFacility']?.toString().trim().isNotEmpty == true ? _person['hostelFacility'] : 'No').toString()),
      ] else if (widget.kind == WindowsPersonProfileKind.teacher) ...[
        if (_hasActiveUid) ('Teacher ID', (_person['teacherId'] ?? '').toString()),
        ('Father\'s Name', (_person['fatherName'] ?? _person['parentName'] ?? '').toString()),
        ('Subject / Department', (_person['subject'] ?? '').toString()),
        ('Qualification', (_person['qualification'] ?? '').toString()),
        ('Designation', (_person['designation'] ?? '').toString()),
        ('Assigned Classes', (_person['assignedClasses'] ?? '').toString()),
        ('Gender', (_person['gender'] ?? '').toString()),
        ('Employment Type', (_salaryStructure?['employmentType'] ?? _person['employmentType'] ?? '').toString()),
        ('Fixed Monthly Salary', () {
          final p = (_salaryStructure?['basicPaise'] as num?)?.toInt();
          if (p != null && p > 0) return '₹${StaffPayroll.format(p)}';
          final raw = (_person['basicSalary'] ?? _person['salary'] ?? '').toString().trim();
          return raw.isNotEmpty ? '₹$raw' : '';
        }()),
        ('Yearly Increment', () {
          final t = (_salaryStructure?['incrementType'] ?? _person['incrementType'] ?? '').toString().trim();
          if (t.isEmpty) return '';
          if (t == 'No Increment') return 'No Increment';
          final bps = (_salaryStructure?['incrementPercentBps'] as num?)?.toInt() ?? 0;
          final amt = (_salaryStructure?['incrementAmountPaise'] as num?)?.toInt() ?? 0;
          final val = bps > 0
              ? '${(bps / 100).toStringAsFixed(bps % 100 == 0 ? 0 : 2)}%'
              : amt > 0
                  ? '₹${StaffPayroll.format(amt)}'
                  : (_person['incrementValue'] ?? '').toString();
          return val.isNotEmpty ? '$t ($val)' : t;
        }()),
        ('Joining Date', (_person['joiningDate'] ?? '').toString()),
      ] else ...[
        if (_hasActiveUid) ('Employee ID', (_person['employeeId'] ?? '').toString()),
        ('Father\'s Name', (_person['fatherName'] ?? _person['parentName'] ?? '').toString()),
        ('Designation', (_person['designation'] ?? '').toString()),
        ('Gender', (_person['gender'] ?? '').toString()),
        ('Employment Type', (_salaryStructure?['employmentType'] ?? _person['employmentType'] ?? '').toString()),
        ('Fixed Monthly Salary', () {
          final p = (_salaryStructure?['basicPaise'] as num?)?.toInt();
          if (p != null && p > 0) return '₹${StaffPayroll.format(p)}';
          final raw = (_person['basicSalary'] ?? _person['salary'] ?? '').toString().trim();
          return raw.isNotEmpty ? '₹$raw' : '';
        }()),
        ('Yearly Increment', () {
          final t = (_salaryStructure?['incrementType'] ?? _person['incrementType'] ?? '').toString().trim();
          if (t.isEmpty) return '';
          if (t == 'No Increment') return 'No Increment';
          final bps = (_salaryStructure?['incrementPercentBps'] as num?)?.toInt() ?? 0;
          final amt = (_salaryStructure?['incrementAmountPaise'] as num?)?.toInt() ?? 0;
          final val = bps > 0
              ? '${(bps / 100).toStringAsFixed(bps % 100 == 0 ? 0 : 2)}%'
              : amt > 0
                  ? '₹${StaffPayroll.format(amt)}'
                  : (_person['incrementValue'] ?? '').toString();
          return val.isNotEmpty ? '$t ($val)' : t;
        }()),
        ('Joining Date', (_person['joiningDate'] ?? '').toString()),
      ],
      ('Date of Birth', (_person['dateOfBirth'] ?? _person['dob'] ?? '').toString()),
      ('Email', (_person['email'] ?? _person['guardianEmail'] ?? _person['parentEmail'] ?? '').toString()),
      ('PIN Code', (_person['pinCode'] ?? _person['pin'] ?? _person['pincode'] ?? '').toString()),
      ('Country', (_person['country'] ?? '').toString()),
      ('Religion', (_person['religion'] ?? '').toString()),
      ('Caste', (_person['caste'] ?? '').toString()),
      ('Aadhaar Number', (_person['aadhaarNumber'] ?? '').toString()),
      if (widget.kind != WindowsPersonProfileKind.student)
        ('PAN Number', (_person['panNumber'] ?? '').toString()),
    ].where((e) => e.$2.trim().isNotEmpty).toList();

    return ListView(
      padding: EdgeInsets.all(compactSidebar != null ? 14 : 20),
      children: [
        if (compactSidebar != null) ...[
          compactSidebar,
          const SizedBox(height: 14),
        ],
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Profile Details',
                style: TextStyle(
                  color: WindowsAppearance.foreground(Colors.white),
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 12,
                children: [
                  for (final f in fields)
                    SizedBox(
                      width: 260,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            f.$1,
                            style: TextStyle(
                              color: WindowsAppearance.foreground(Colors.white54),
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            f.$2,
                            style: TextStyle(
                              color: WindowsAppearance.foreground(Colors.white),
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (widget.kind == WindowsPersonProfileKind.teacher && _teacherSchedules.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Assigned Schedule (${_teacherSchedules.length})',
                  style: TextStyle(
                    color: WindowsAppearance.foreground(Colors.white),
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                for (final s in _teacherSchedules)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.schedule_rounded, size: 18),
                    title: Text('${s['day'] ?? ''} • ${s['class'] ?? s['className'] ?? ''}'),
                    subtitle: Text('${s['subject'] ?? ''} • ${s['time'] ?? s['period'] ?? ''}'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Recent Attendance (${_attendanceRows.length} records)',
                style: TextStyle(
                  color: WindowsAppearance.foreground(Colors.white),
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              if (_attendanceRows.isEmpty)
                Text(
                  'No attendance records found yet.',
                  style: TextStyle(color: WindowsAppearance.foreground(Colors.white54)),
                )
              else
                for (final row in _attendanceRows.take(10))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      (row['status']?.toString().toLowerCase() ?? '') == 'present'
                          ? Icons.check_circle_rounded
                          : Icons.cancel_rounded,
                      color: (row['status']?.toString().toLowerCase() ?? '') == 'present'
                          ? const Color(0xFF00D9A5)
                          : Colors.orangeAccent,
                      size: 18,
                    ),
                    title: Text(row['date']?.toString() ?? ''),
                    trailing: Text(
                      (row['status']?.toString() ?? '').toUpperCase(),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11.5),
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFeesTab(Color cardBg, Color primary) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Monthly Fee Ledger (${_feeLedgers.length})',
          style: TextStyle(
            color: WindowsAppearance.foreground(Colors.white),
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        if (_feeLedgers.isEmpty)
          Text(
            'No monthly fee ledger entries found.',
            style: TextStyle(color: WindowsAppearance.foreground(Colors.white54)),
          )
        else
          for (final l in _feeLedgers)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l['monthLabel']?.toString() ??
                              l['month']?.toString() ??
                              l['monthKey']?.toString() ??
                              'Month',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'Expected: ₹${l['expectedAmount'] ?? l['totalFee'] ?? 0} • Paid: ₹${l['paidAmount'] ?? 0} • Due: ₹${l['dueAmount'] ?? 0}',
                          style: TextStyle(
                            color: WindowsAppearance.foreground(Colors.white70),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Chip(
                    label: Text((l['status']?.toString() ?? 'Pending').toUpperCase()),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 18),
        Text(
          'Payment Receipts (${_feePayments.length})',
          style: TextStyle(
            color: WindowsAppearance.foreground(Colors.white),
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        if (_feePayments.isEmpty)
          Text(
            'No receipts recorded yet.',
            style: TextStyle(color: WindowsAppearance.foreground(Colors.white54)),
          )
        else
          for (final pay in _feePayments)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Receipt: ${pay['receiptNo'] ?? pay['receiptNumber'] ?? pay['id']}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '₹${pay['amount'] ?? pay['installmentAmount'] ?? 0} • ${pay['mode'] ?? pay['paymentMode'] ?? 'Cash'} • ${pay['paymentDate'] ?? ''}',
                          style: TextStyle(
                            color: WindowsAppearance.foreground(Colors.white70),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => WindowsFeeReceiptPreview.open(context, pay),
                    icon: const Icon(Icons.receipt_long_outlined, size: 16),
                    label: const Text('View Receipt'),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildExamsTab(Color cardBg, Color primary) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (_examResults.isEmpty)
          Text(
            'No exam marksheets recorded yet.',
            style: TextStyle(color: WindowsAppearance.foreground(Colors.white54)),
          )
        else
          for (final res in _examResults)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          res['examName']?.toString() ?? 'Exam',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Status: ${res['status'] ?? 'N/A'} • Percentage: ${(res['percentage'] as num?)?.toStringAsFixed(1) ?? '—'}% • Total: ${res['obtainedMarks'] ?? 0}/${res['totalMarks'] ?? 0}',
                          style: TextStyle(
                            color: WindowsAppearance.foreground(Colors.white70),
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () => WindowsDocumentTemplates.previewReport(
                      context,
                      {..._person, ...res},
                    ),
                    icon: const Icon(Icons.print_outlined, size: 16),
                    label: const Text('Marksheet'),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildSalaryTab(Color cardBg, Color primary) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (_salaryEntries.isEmpty)
          Text(
            'No salary transactions recorded yet.',
            style: TextStyle(color: WindowsAppearance.foreground(Colors.white54)),
          )
        else
          for (final entry in _salaryEntries)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${entry['month'] ?? 'Salary'} • ₹${(((entry['amountPaise'] as num?)?.toInt() ?? 0) / 100).toStringAsFixed(2)}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '${entry['mode'] ?? 'Paid'} • ${entry['date'] ?? entry['reference'] ?? ''}',
                          style: TextStyle(
                            color: WindowsAppearance.foreground(Colors.white70),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildDocumentsTab(Color cardBg, Color primary) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Text(
              'Uploaded Documents (${_documents.length})',
              style: TextStyle(
                color: WindowsAppearance.foreground(Colors.white),
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
            const Spacer(),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF2DD4BF),
                foregroundColor: const Color(0xFF042F2E),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                elevation: 2,
              ),
              onPressed: _uploadStaffOrTeacherDocument,
              icon: const Icon(Icons.upload_file_rounded, size: 17),
              label: Text(
                widget.kind == WindowsPersonProfileKind.student &&
                        widget.onOpenDocuments != null
                    ? 'Manage / Upload Documents'
                    : 'Upload Document',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_documents.isEmpty)
          Text(
            'No documents uploaded yet.',
            style: TextStyle(color: WindowsAppearance.foreground(Colors.white54)),
          )
        else
          for (final d in _documents)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  Icon(Icons.description_outlined, color: primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          d['title']?.toString() ?? d['fileName']?.toString() ?? 'Document',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        if ((d['createdAt']?.toString() ?? '').isNotEmpty)
                          Text(
                            d['createdAt'].toString(),
                            style: TextStyle(
                              color: WindowsAppearance.foreground(Colors.white54),
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Preview Document',
                    onPressed: () => _previewDocument(d),
                    icon: const Icon(Icons.visibility_outlined),
                  ),
                  IconButton(
                    tooltip: 'Delete Document',
                    onPressed: () => _deleteDocument(d),
                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
