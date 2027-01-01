import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'windows_gender_ratio.dart';
import 'package:image_picker/image_picker.dart';

import 'windows_appearance.dart';
import '../shared/aadhaar_input_field.dart';
import '../shared/aadhaar_validator.dart';
import '../shared/india_address_fields.dart';
import '../windows_connect/school_drive_images.dart';
import 'windows_document_templates.dart';
import 'windows_employment_salary_profile.dart';
import '../windows_local_firestore.dart';
import 'windows_local_settings.dart';
import 'windows_person_fields.dart';
import 'windows_school_image_cache.dart';
import 'windows_staff_payroll.dart';
import '../windows_sync_engine.dart';

/// Admin-only Management & Principal Access screen.
/// Issues QR-linked ID cards for Principal (with school-radius attendance)
/// and School Committee members (read-only mobile monitor, no OTP needed).
class WindowsManagementAccessScreen extends StatefulWidget {
  const WindowsManagementAccessScreen({super.key});

  @override
  State<WindowsManagementAccessScreen> createState() =>
      _WindowsManagementAccessScreenState();
}

class _WindowsManagementAccessScreenState
    extends State<WindowsManagementAccessScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _members = const [];

  static const _roles = <String>[
    'Principal',
    'President',
    'Secretary',
    'Treasurer',
    'Trustee',
    'Committee Member',
  ];
  static const _notAssignedRole = 'Not Assigned';

  String _canonicalRole(dynamic raw) {
    final clean = (raw ?? '').toString().trim().toLowerCase();
    if (clean.isEmpty || clean == 'not assigned') return _notAssignedRole;
    for (final r in _roles) {
      if (r.toLowerCase() == clean) return r;
    }
    return _notAssignedRole;
  }

  List<String> _availableRolesFor(Map<String, dynamic>? existing) {
    final existingId = existing?['id']?.toString();
    final currentRole = _canonicalRole(existing?['designation']);
    final taken = <String>{};
    for (final m in _members) {
      if (m['deleted'] == true || m['active'] == false) continue;
      if (existingId != null && m['id']?.toString() == existingId) continue;
      final r = _canonicalRole(m['designation']);
      if (r != _notAssignedRole) taken.add(r);
    }
    return <String>[
      for (final r in _roles)
        if (!taken.contains(r) || r == currentRole) r,
      _notAssignedRole,
    ];
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _newToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final doc = await FirebaseFirestore.instance
          .collection('school_settings')
          .doc('management_access_directory')
          .get();
      final list = (doc.data()?['members'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((m) => m['deleted'] != true)
          .toList();
      if (!mounted) return;
      setState(() {
        _members = list;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveAll(List<Map<String, dynamic>> next) async {
    await WindowsLocalFirestoreSyncControl.runDirectorySave(() async {
      await FirebaseFirestore.instance
          .collection('school_settings')
          .doc('management_access_directory')
          .set({
        'members': next,
        'updatedAt': DateTime.now().toIso8601String(),
      });
    });
    try {
      WindowsSyncEngine.instance.scheduleSoon();
    } catch (_) {}
    await _load();
  }

  String _buildQrPayload(Map<String, dynamic> m) {
    final schoolId = FirebaseFirestore
            .instance
            .activeProfileIdentity['schoolSyncId']
            ?.toString() ??
        '';
    final isPrincipal = m['role'] == 'Principal';
    return jsonEncode({
      'v': 1,
      'type': isPrincipal ? 'principal_pass' : 'committee_pass',
      'schoolId': schoolId,
      'memberId': m['id'],
      'name': m['name'],
      'designation': m['designation'],
      'token': m['accessToken'],
      'noOtp': true,
      'deviceBind': true,
      'geofenceAttendance': isPrincipal,
    });
  }

  Future<void> _openForm([Map<String, dynamic>? existing]) async {
    final availableRoles = _availableRolesFor(existing);
    final initialRole = existing == null
        ? availableRoles.first
        : _canonicalRole(existing['designation']);
    var role = availableRoles.contains(initialRole)
        ? initialRole
        : availableRoles.first;

    final memberId = existing?['id']?.toString().trim().isNotEmpty == true
        ? existing!['id'].toString().trim()
        : 'MGT-${DateTime.now().millisecondsSinceEpoch}';
    Map<String, dynamic>? oldSalary;
    if (existing != null) {
      try {
        final sDoc = await FirebaseFirestore.instance
            .collection('school_settings')
            .doc(WindowsEmploymentSalaryProfile.structureId(memberId))
            .get();
        oldSalary = sDoc.data();
      } catch (_) {}
      if (!mounted) return;
    }

    final nameCtrl =
        TextEditingController(text: existing?['name']?.toString() ?? '');
    final fatherCtrl =
        TextEditingController(text: existing?['fatherName']?.toString() ?? '');
    final subjectCtrl =
        TextEditingController(text: existing?['subject']?.toString() ?? '');
    final qualCtrl = TextEditingController(
        text: existing?['qualification']?.toString() ?? '');
    final pinCodeCtrl = TextEditingController(
        text: (existing?['pinCode'] ?? existing?['pincode'] ?? '').toString());
    final assignedClassesCtrl = TextEditingController(
        text: existing?['assignedClasses']?.toString() ?? '');
    final mobileCtrl = TextEditingController(
        text: (existing?['mobile'] ?? existing?['phone'] ?? '').toString());
    final emailCtrl =
        TextEditingController(text: existing?['email']?.toString() ?? '');
    final dobCtrl = TextEditingController(
        text: (existing?['dateOfBirth'] ?? existing?['dob'] ?? '').toString());
    final nowDate = DateTime.now();
    final todayStr =
        '${nowDate.day.toString().padLeft(2, '0')}/${nowDate.month.toString().padLeft(2, '0')}/${nowDate.year}';
    final joiningCtrl = TextEditingController(
        text: (existing?['joiningDate']?.toString().trim().isNotEmpty ?? false)
            ? existing!['joiningDate'].toString().trim()
            : todayStr);
    final empIdCtrl =
        TextEditingController(text: existing?['employeeId']?.toString() ?? '');
    final addressCtrl =
        TextEditingController(text: existing?['address']?.toString() ?? '');
    final religionCtrl =
        TextEditingController(text: existing?['religion']?.toString() ?? '');
    final casteCtrl =
        TextEditingController(text: existing?['caste']?.toString() ?? '');
    final aadhaarCtrl = TextEditingController(
        text: (existing?['aadhaarNumber'] ?? existing?['aadharNumber'] ?? '')
            .toString());
    final panCtrl =
        TextEditingController(text: existing?['panNumber']?.toString() ?? '');

    final countryCtrl = TextEditingController(
      text: (existing?['country']?.toString().trim().isNotEmpty ?? false)
          ? existing!['country'].toString().trim()
          : 'India',
    );
    final stateCtrl =
        TextEditingController(text: existing?['state']?.toString() ?? '');
    final districtCtrl =
        TextEditingController(text: existing?['district']?.toString() ?? '');

    final defaultIncrement =
        DateTime(nowDate.year + 1, nowDate.month, nowDate.day);
    final contractEndCtrl = TextEditingController(
      text: WindowsEmploymentSalaryProfile.parseDate(
                  oldSalary?['contractEndDate']) ==
              null
          ? ''
          : WindowsEmploymentSalaryProfile.formatDate(
              WindowsEmploymentSalaryProfile.parseDate(
                  oldSalary?['contractEndDate'])!),
    );
    final existingBasicStr = oldSalary?['basicPaise'] is int
        ? WindowsEmploymentSalaryProfile.formatPaise(
            oldSalary!['basicPaise'] as int)
        : (existing?['basicSalary']?.toString() ?? '');
    final salaryBasicCtrl = TextEditingController(text: existingBasicStr);
    final incrementValueCtrl = TextEditingController(
      text: oldSalary?['incrementType'] == 'Fixed Amount'
          ? WindowsEmploymentSalaryProfile.formatPaise(
              (oldSalary?['incrementAmountPaise'] as num?)?.toInt() ?? 0)
          : oldSalary?['incrementType'] == 'Percentage'
              ? (((oldSalary?['incrementPercentBps'] as num?)?.toInt() ??
                          1000) /
                      100)
                  .toStringAsFixed(2)
              : (existing?['incrementValue']?.toString().trim().isNotEmpty ??
                      false)
                  ? existing!['incrementValue'].toString().trim()
                  : '10',
    );
    final firstIncrementCtrl = TextEditingController(
      text: WindowsEmploymentSalaryProfile.parseDate(
                  oldSalary?['firstIncrementDate']) ==
              null
          ? WindowsEmploymentSalaryProfile.formatDate(defaultIncrement)
          : WindowsEmploymentSalaryProfile.formatDate(
              WindowsEmploymentSalaryProfile.parseDate(
                  oldSalary?['firstIncrementDate'])!),
    );
    var employmentType = '';
    try {
      employmentType = WindowsEmploymentSalaryProfile.normalizeEmploymentType(
        (oldSalary?['employmentType'] ?? existing?['employmentType'] ?? '')
            .toString(),
      );
    } catch (_) {}
    var incrementType = '';
    try {
      incrementType = WindowsEmploymentSalaryProfile.normalizeIncrementType(
        (oldSalary?['incrementType'] ?? existing?['incrementType'] ?? '')
            .toString(),
      );
    } catch (_) {}

    var gender = windowsNormalizeGender(existing?['gender']);
    var photoUrl = existing?['photoUrl']?.toString() ?? '';
    var saving = false;
    String? err;

    Future<void> pickDate(
      BuildContext dlgCtx,
      TextEditingController target,
      StateSetter setDlg,
    ) async {
      final now = DateTime.now();
      final picked = await showDatePicker(
        context: dlgCtx,
        initialDate: DateTime(now.year - 25),
        firstDate: DateTime(1945),
        lastDate: now,
      );
      if (picked != null) {
        setDlg(() {
          target.text =
              '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
        });
      }
    }

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final isPrincipal = role == 'Principal';
          return AlertDialog(
            backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: Row(
              children: [
                Icon(Icons.verified_user_outlined,
                    color: WindowsAppearance.primary, size: 22),
                const SizedBox(width: 10),
                Text(
                  existing == null
                      ? (isPrincipal
                          ? 'Add Principal (Teacher Form)'
                          : 'Add Committee Member (Staff Form)')
                      : 'Edit ${existing['name'] ?? 'Member'}',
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
                    fillColor:
                        WindowsAppearance.background(const Color(0xFF10191F)),
                    border:
                        OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(
                        color: WindowsAppearance.outline(Colors.white)
                            .withValues(alpha: 0.22),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide:
                          BorderSide(color: WindowsAppearance.primary, width: 1.5),
                    ),
                  ),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          if (photoUrl.isNotEmpty)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: schoolNetworkImage(
                                photoUrl,
                                width: 52,
                                height: 58,
                                fit: BoxFit.cover,
                              ),
                            )
                          else
                            Container(
                              width: 52,
                              height: 58,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.12)),
                              ),
                              child: const Icon(Icons.person_outline,
                                  color: Colors.white54),
                            ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isPrincipal
                                      ? 'Principal photo (optional)'
                                      : 'Member photo (optional)',
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.white60),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: saving
                                ? null
                                : () async {
                                    final picked = await ImagePicker().pickImage(
                                      source: ImageSource.gallery,
                                      maxWidth: 600,
                                      imageQuality: 80,
                                    );
                                    if (picked == null) return;
                                    final bytes = await picked.readAsBytes();
                                    if (bytes.length > 5 * 1024 * 1024) {
                                      setDlg(() => err =
                                          'Photo must be smaller than 5 MB.');
                                      return;
                                    }
                                    setDlg(() {
                                      photoUrl =
                                          WindowsSchoolImageCache.dataUrl(bytes);
                                    });
                                  },
                            icon: const Icon(Icons.photo_camera_outlined,
                                size: 17),
                            label: Text(photoUrl.isEmpty
                                ? 'Upload Photo'
                                : 'Change Photo'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      IndiaAddressFields(
                        country: countryCtrl,
                        state: stateCtrl,
                        district: districtCtrl,
                        builder: (countryField, stateField, districtField,
                            helper) {
                          final designationSplit = Expanded(
                            child: Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    initialValue: role,
                                    decoration: const InputDecoration(
                                      labelText: 'Designation *',
                                    ),
                                    items: [
                                      for (final r in availableRoles)
                                        DropdownMenuItem(
                                            value: r, child: Text(r)),
                                    ],
                                    onChanged: saving
                                        ? null
                                        : (v) {
                                            if (v != null) {
                                              setDlg(() => role = v);
                                            }
                                          },
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: pinCodeCtrl,
                                    keyboardType: TextInputType.number,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      LengthLimitingTextInputFormatter(6),
                                    ],
                                    decoration: const InputDecoration(
                                        labelText: 'PIN Code'),
                                  ),
                                ),
                              ],
                            ),
                          );
                          final religionCasteSplit = Expanded(
                            child: Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    initialValue: const [
                                      'Hindu',
                                      'Muslim',
                                      'Christian',
                                      'Sikh',
                                      'Buddhist',
                                      'Jain',
                                      'Other'
                                    ].contains(religionCtrl.text.trim())
                                        ? religionCtrl.text.trim()
                                        : null,
                                    decoration: const InputDecoration(
                                        labelText: 'Religion'),
                                    items: [
                                      for (final r in const [
                                        'Hindu',
                                        'Muslim',
                                        'Christian',
                                        'Sikh',
                                        'Buddhist',
                                        'Jain',
                                        'Other'
                                      ])
                                        DropdownMenuItem(
                                            value: r, child: Text(r)),
                                    ],
                                    onChanged: saving
                                        ? null
                                        : (v) => setDlg(
                                            () => religionCtrl.text = v ?? ''),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    initialValue: const [
                                      'General',
                                      'OBC',
                                      'SC',
                                      'ST',
                                      'EWS',
                                      'Other'
                                    ].contains(casteCtrl.text.trim())
                                        ? casteCtrl.text.trim()
                                        : null,
                                    decoration:
                                        const InputDecoration(labelText: 'Caste'),
                                    items: [
                                      for (final c in const [
                                        'General',
                                        'OBC',
                                        'SC',
                                        'ST',
                                        'EWS',
                                        'Other'
                                      ])
                                        DropdownMenuItem(
                                            value: c, child: Text(c)),
                                    ],
                                    onChanged: saving
                                        ? null
                                        : (v) => setDlg(
                                            () => casteCtrl.text = v ?? ''),
                                  ),
                                ),
                              ],
                            ),
                          );
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: nameCtrl,
                                      inputFormatters: const [
                                        UpperCaseTextFormatter()
                                      ],
                                      decoration: const InputDecoration(
                                          labelText: 'Full Name *'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: isPrincipal
                                        ? TextField(
                                            controller: subjectCtrl,
                                            inputFormatters: const [
                                              UpperCaseTextFormatter()
                                            ],
                                            decoration: const InputDecoration(
                                                labelText:
                                                    'Subject / Department *'),
                                          )
                                        : TextField(
                                            controller: fatherCtrl,
                                            inputFormatters: const [
                                              UpperCaseTextFormatter()
                                            ],
                                            decoration: const InputDecoration(
                                                labelText: 'Father Name'),
                                          ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: TextField(
                                      controller: dobCtrl,
                                      readOnly: true,
                                      onTap: () => pickDate(ctx, dobCtrl, setDlg),
                                      decoration: const InputDecoration(
                                        labelText: 'Date of Birth (Calendar)',
                                        suffixIcon: Icon(Icons.calendar_today,
                                            size: 16),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              if (isPrincipal) ...[
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: fatherCtrl,
                                        inputFormatters: const [
                                          UpperCaseTextFormatter()
                                        ],
                                        decoration: const InputDecoration(
                                            labelText: 'Father Name'),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: TextField(
                                        controller: qualCtrl,
                                        inputFormatters: const [
                                          UpperCaseTextFormatter()
                                        ],
                                        decoration: const InputDecoration(
                                            labelText: 'Qualification'),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: WindowsGenderDropdownField(
                                        value: gender,
                                        enabled: !saving,
                                        onChanged: (v) =>
                                            setDlg(() => gender = v),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    designationSplit,
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: TextField(
                                        controller: mobileCtrl,
                                        keyboardType: TextInputType.phone,
                                        inputFormatters:
                                            phoneTenDigitInputFormatters,
                                        decoration: const InputDecoration(
                                            labelText:
                                                'Mobile Number (10 digits) *'),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: TextField(
                                        controller: assignedClassesCtrl,
                                        inputFormatters: const [
                                          UpperCaseTextFormatter()
                                        ],
                                        decoration: const InputDecoration(
                                            labelText: 'Assigned Classes'),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                              ] else ...[
                                Row(
                                  children: [
                                    designationSplit,
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: TextField(
                                        controller: mobileCtrl,
                                        keyboardType: TextInputType.phone,
                                        inputFormatters:
                                            phoneTenDigitInputFormatters,
                                        decoration: const InputDecoration(
                                            labelText:
                                                'Mobile Number (10 digits)'),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: WindowsGenderDropdownField(
                                        value: gender,
                                        enabled: !saving,
                                        onChanged: (v) =>
                                            setDlg(() => gender = v),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                              ],
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: addressCtrl,
                                      inputFormatters: const [
                                        UpperCaseTextFormatter()
                                      ],
                                      decoration: const InputDecoration(
                                          labelText: 'Address'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: TextField(
                                      controller: emailCtrl,
                                      keyboardType: TextInputType.emailAddress,
                                      decoration: const InputDecoration(
                                          labelText: 'Email Address'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(child: countryField),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  religionCasteSplit,
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: AadhaarInputField(
                                      controller: aadhaarCtrl,
                                      decorationBuilder: (err, valid) => InputDecoration(
                                        labelText: 'Aadhaar Number',
                                        errorText: err,
                                        suffixIcon: valid
                                            ? const Icon(Icons.verified_outlined, color: Color(0xFF00D9A5), size: 18)
                                            : null,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(child: stateField),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: joiningCtrl,
                                      readOnly: true,
                                      onTap: () =>
                                          pickDate(ctx, joiningCtrl, setDlg),
                                      decoration: const InputDecoration(
                                        labelText: 'Joining Date (Calendar)',
                                        suffixIcon: Icon(Icons.calendar_today,
                                            size: 16),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: TextField(
                                      controller: panCtrl,
                                      inputFormatters: [
                                        const UpperCaseTextFormatter(),
                                        LengthLimitingTextInputFormatter(10),
                                      ],
                                      decoration: const InputDecoration(
                                          labelText: 'PAN Number'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(child: districtField),
                                ],
                              ),
                              if (helper != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  helper,
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.white54),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.025),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: WindowsAppearance.outline(Colors.white)
                                .withValues(alpha: 0.16),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              isPrincipal
                                  ? 'Employment & Salary Details *'
                                  : 'Employment & Salary Details (Optional)',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    initialValue: employmentType.isEmpty
                                        ? null
                                        : employmentType,
                                    decoration: InputDecoration(
                                      labelText: isPrincipal
                                          ? 'Employment Type *'
                                          : 'Employment Type',
                                    ),
                                    items: const [
                                      DropdownMenuItem(
                                          value: 'Permanent',
                                          child: Text('Permanent')),
                                      DropdownMenuItem(
                                          value: 'Contractual',
                                          child: Text('Contractual')),
                                      DropdownMenuItem(
                                          value: 'Guest', child: Text('Guest')),
                                    ],
                                    onChanged: saving
                                        ? null
                                        : (v) => setDlg(
                                            () => employmentType = v ?? ''),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextField(
                                    controller: salaryBasicCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                            decimal: true),
                                    decoration: InputDecoration(
                                      labelText: isPrincipal
                                          ? 'Fixed Monthly Salary (₹) *'
                                          : 'Fixed Monthly Salary (₹)',
                                      prefixText: '₹ ',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    initialValue: incrementType.isEmpty
                                        ? null
                                        : incrementType,
                                    decoration: InputDecoration(
                                      labelText: isPrincipal
                                          ? 'Yearly Increment Policy *'
                                          : 'Yearly Increment Policy',
                                    ),
                                    items: const [
                                      DropdownMenuItem(
                                          value: 'Percentage',
                                          child: Text('Percentage')),
                                      DropdownMenuItem(
                                          value: 'Fixed Amount',
                                          child: Text('Fixed Amount')),
                                      DropdownMenuItem(
                                          value: 'No Increment',
                                          child: Text('No Increment')),
                                    ],
                                    onChanged: saving
                                        ? null
                                        : (v) => setDlg(
                                            () => incrementType = v ?? ''),
                                  ),
                                ),
                              ],
                            ),
                            if (employmentType == 'Contractual' ||
                                employmentType == 'Guest' ||
                                incrementType == 'Percentage' ||
                                incrementType == 'Fixed Amount') ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  if (employmentType == 'Contractual' ||
                                      employmentType == 'Guest')
                                    Expanded(
                                      child: TextField(
                                        controller: contractEndCtrl,
                                        readOnly: true,
                                        onTap: () => pickDate(
                                            ctx, contractEndCtrl, setDlg),
                                        decoration: const InputDecoration(
                                          labelText: 'Contract End Date *',
                                          suffixIcon: Icon(Icons.calendar_today,
                                              size: 16),
                                        ),
                                      ),
                                    ),
                                  if ((employmentType == 'Contractual' ||
                                          employmentType == 'Guest') &&
                                      (incrementType == 'Percentage' ||
                                          incrementType == 'Fixed Amount'))
                                    const SizedBox(width: 12),
                                  if (incrementType == 'Percentage' ||
                                      incrementType == 'Fixed Amount') ...[
                                    Expanded(
                                      child: TextField(
                                        controller: incrementValueCtrl,
                                        keyboardType: const TextInputType
                                            .numberWithOptions(decimal: true),
                                        decoration: InputDecoration(
                                          labelText:
                                              incrementType == 'Percentage'
                                                  ? 'Yearly Increment (%) *'
                                                  : 'Yearly Increment (₹) *',
                                          prefixText:
                                              incrementType == 'Fixed Amount'
                                                  ? '₹ '
                                                  : null,
                                          suffixText:
                                              incrementType == 'Percentage'
                                                  ? '%'
                                                  : null,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: TextField(
                                        controller: firstIncrementCtrl,
                                        readOnly: true,
                                        onTap: () => pickDate(
                                            ctx, firstIncrementCtrl, setDlg),
                                        decoration: const InputDecoration(
                                          labelText: 'First Increment Date *',
                                          suffixIcon: Icon(Icons.calendar_today,
                                              size: 16),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: WindowsAppearance.primary.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          isPrincipal
                              ? 'Principal: Teacher form + Teacher ID template. QR scan opens Admin Monitor + Radius Attendance (no OTP).'
                              : role == _notAssignedRole
                                  ? 'Not Assigned: Designation is currently unassigned; you can assign it later by editing.'
                                  : '$role: Staff form + Staff ID template. QR scan opens read-only school monitor (no OTP).',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      if (err != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          err!,
                          style: const TextStyle(
                              color: Colors.redAccent, fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () {
                        final cleanName = toUpperPersonField(nameCtrl.text);
                        final cleanMobile = mobileCtrl.text.trim();
                        if (cleanName.isEmpty) {
                          setDlg(() => err = 'Full Name is required.');
                          return;
                        }
                        if (isPrincipal && cleanMobile.length != 10) {
                          setDlg(() => err =
                              'Principal mobile number must be 10 digits.');
                          return;
                        }
                        if (!isPrincipal &&
                            cleanMobile.isNotEmpty &&
                            cleanMobile.length != 10) {
                          setDlg(() =>
                              err = 'Mobile number must be 10 digits.');
                          return;
                        }
                        final hasSalaryInput =
                            salaryBasicCtrl.text.trim().isNotEmpty ||
                                employmentType.isNotEmpty ||
                                incrementType.isNotEmpty;
                        if (isPrincipal || hasSalaryInput) {
                          try {
                            final basicPaise =
                                StaffPayroll.money(salaryBasicCtrl.text);
                            if (basicPaise <= 0 && isPrincipal) {
                              setDlg(() => err =
                                  'Enter Fixed Monthly Salary (greater than 0).');
                              return;
                            }
                            WindowsEmploymentSalaryProfile.build(
                              staffId: memberId,
                              employmentType: employmentType,
                              joiningDate: joiningCtrl.text,
                              contractEndDate: contractEndCtrl.text,
                              basicPaise: basicPaise,
                              allowancePaise:
                                  (oldSalary?['allowancePaise'] as num?)
                                          ?.toInt() ??
                                      0,
                              deductionPaise:
                                  (oldSalary?['deductionPaise'] as num?)
                                          ?.toInt() ??
                                      0,
                              incrementType: incrementType,
                              incrementValue: incrementValueCtrl.text,
                              firstIncrementDate: firstIncrementCtrl.text,
                            );
                          } catch (e) {
                            setDlg(() => err = '$e');
                            return;
                          }
                        }
                        final cleanAadhaarCheck = aadhaarCtrl.text.trim();
                        if (cleanAadhaarCheck.isNotEmpty &&
                            !AadhaarValidator.isValid(cleanAadhaarCheck)) {
                          setDlg(() => err = 'Enter a valid 12-digit Aadhaar Number.');
                          return;
                        }
                        Navigator.pop(ctx, true);
                      },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );

    final cleanName = toUpperPersonField(nameCtrl.text);
    final cleanFather = toUpperPersonField(fatherCtrl.text);
    final cleanSubject = toUpperPersonField(subjectCtrl.text);
    final cleanQual = toUpperPersonField(qualCtrl.text);
    final cleanMobile = mobileCtrl.text.trim();
    final cleanEmail = emailCtrl.text.trim();
    final cleanDob = dobCtrl.text.trim();
    final cleanJoining = joiningCtrl.text.trim();
    final cleanEmpId = empIdCtrl.text.trim();
    final cleanPinCode = pinCodeCtrl.text.trim();
    final cleanAssignedClasses = toUpperPersonField(assignedClassesCtrl.text);
    final cleanSalaryBasic = salaryBasicCtrl.text.trim();
    final cleanContractEnd = contractEndCtrl.text.trim();
    final cleanIncrementValue = incrementValueCtrl.text.trim();
    final cleanFirstIncrement = firstIncrementCtrl.text.trim();
    final cleanAddress = toUpperPersonField(addressCtrl.text);
    final cleanReligion = religionCtrl.text.trim();
    final cleanCaste = casteCtrl.text.trim();
    final cleanAadhaar = aadhaarCtrl.text.trim();
    final cleanPan = toUpperPersonField(panCtrl.text);
    final cleanCountry = toUpperPersonField(countryCtrl.text);
    final cleanState = toUpperPersonField(stateCtrl.text);
    final cleanDistrict = toUpperPersonField(districtCtrl.text);
    nameCtrl.dispose();
    fatherCtrl.dispose();
    subjectCtrl.dispose();
    qualCtrl.dispose();
    pinCodeCtrl.dispose();
    assignedClassesCtrl.dispose();
    mobileCtrl.dispose();
    emailCtrl.dispose();
    dobCtrl.dispose();
    joiningCtrl.dispose();
    empIdCtrl.dispose();
    salaryBasicCtrl.dispose();
    contractEndCtrl.dispose();
    incrementValueCtrl.dispose();
    firstIncrementCtrl.dispose();
    addressCtrl.dispose();
    religionCtrl.dispose();
    casteCtrl.dispose();
    aadhaarCtrl.dispose();
    panCtrl.dispose();
    countryCtrl.dispose();
    stateCtrl.dispose();
    districtCtrl.dispose();
    if (saved != true || !mounted) return;

    Map<String, dynamic>? salaryPayload;
    if (role == 'Principal' ||
        cleanSalaryBasic.isNotEmpty ||
        employmentType.isNotEmpty ||
        incrementType.isNotEmpty) {
      try {
        salaryPayload = WindowsEmploymentSalaryProfile.build(
          staffId: memberId,
          employmentType: employmentType,
          joiningDate: cleanJoining,
          contractEndDate: cleanContractEnd,
          basicPaise: StaffPayroll.money(cleanSalaryBasic),
          allowancePaise:
              (oldSalary?['allowancePaise'] as num?)?.toInt() ?? 0,
          deductionPaise:
              (oldSalary?['deductionPaise'] as num?)?.toInt() ?? 0,
          incrementType:
              incrementType.isEmpty ? 'No Increment' : incrementType,
          incrementValue: cleanIncrementValue,
          firstIncrementDate: cleanFirstIncrement,
        );
      } catch (_) {}
    }

    final next = _members.map((e) => Map<String, dynamic>.from(e)).toList();
    final isPrincipal = role == 'Principal';
    final recordFields = <String, dynamic>{
      'name': cleanName,
      'role': isPrincipal ? 'Principal' : 'Committee',
      'designation':
          role == _notAssignedRole ? 'NOT ASSIGNED' : role.toUpperCase(),
      if (gender.isNotEmpty) 'gender': gender,
      'fatherName': cleanFather,
      'pinCode': cleanPinCode,
      'mobile': cleanMobile,
      'phone': cleanMobile,
      'email': cleanEmail,
      'dateOfBirth': cleanDob,
      'dob': cleanDob,
      'joiningDate': cleanJoining,
      'address': cleanAddress,
      'country': cleanCountry.isNotEmpty ? cleanCountry : 'India',
      'state': cleanState,
      'district': cleanDistrict,
      'religion': cleanReligion,
      'caste': cleanCaste,
      'aadhaarNumber': cleanAadhaar,
      'panNumber': cleanPan,
      'photoUrl': photoUrl,
      if (cleanSalaryBasic.isNotEmpty) 'basicSalary': cleanSalaryBasic,
      if (employmentType.isNotEmpty) 'employmentType': employmentType,
      if (incrementType.isNotEmpty) 'incrementType': incrementType,
      if (cleanIncrementValue.isNotEmpty) 'incrementValue': cleanIncrementValue,
      if (cleanFirstIncrement.isNotEmpty)
        'firstIncrementDate': cleanFirstIncrement,
      if (cleanContractEnd.isNotEmpty) 'contractEndDate': cleanContractEnd,
      if (isPrincipal) ...{
        'subject': cleanSubject,
        'qualification': cleanQual,
        'assignedClasses': cleanAssignedClasses,
      } else ...{
        'employeeId': cleanEmpId.isNotEmpty
            ? cleanEmpId
            : (existing?['employeeId']?.toString().isNotEmpty == true
                ? existing!['employeeId']
                : 'CMT-${DateTime.now().millisecondsSinceEpoch}'),
      },
      'allowGeofenceAttendance': isPrincipal,
    };
    if (existing == null) {
      next.add({
        'id': memberId,
        ...recordFields,
        'accessToken': _newToken(),
        'active': true,
        'createdAt': DateTime.now().toIso8601String(),
      });
    } else {
      final idx = next.indexWhere((e) => e['id'] == existing['id']);
      if (idx >= 0) {
        next[idx] = {
          ...next[idx],
          ...recordFields,
          'updatedAt': DateTime.now().toIso8601String(),
        };
      }
    }
    if (salaryPayload != null) {
      await WindowsLocalFirestoreSyncControl.runDirectorySave(() async {
        await FirebaseFirestore.instance
            .collection('school_settings')
            .doc(WindowsEmploymentSalaryProfile.structureId(memberId))
            .set(salaryPayload!);
      });
    }
    await _saveAll(next);
  }

  Future<void> _previewIdCard(Map<String, dynamic> m) async {
    final isPrincipal = _canonicalRole(m['designation']) == 'Principal' ||
        m['role'] == 'Principal';
    final templateKind = isPrincipal ? 'teacherId' : 'otherStaffId';
    final qrPayload = _buildQrPayload(m);
    final payload = <String, dynamic>{
      ...m,
      'id': m['id'] ?? '',
      'teacherId': m['id'] ?? '',
      'contact': m['mobile'] ?? m['phone'] ?? '',
      'phone': m['mobile'] ?? m['phone'] ?? '',
      'rollNo': m['employeeId'] ?? m['id'] ?? '',
      'qrData': qrPayload,
    };
    final cleanFile =
        '${(m['name'] ?? 'Management').toString().replaceAll(' ', '_')}_ID_Card.pdf';
    final opened = await WindowsDocumentTemplates.previewNativePerson(
      context,
      templateKind,
      payload,
      qr: qrPayload,
      filename: cleanFile,
    );
    if (opened || !mounted) return;
    final bytes = await WindowsDocumentTemplates.selected(
      templateKind,
      payload,
      qr: qrPayload,
      previewOnly: true,
      printOnly: true,
    );
    if (bytes != null && mounted) {
      await WindowsDocumentTemplates.preview(
        context,
        bytes,
        title: '${m['name']} • ID Card',
      );
    }
  }

  Future<void> _deleteMember(Map<String, dynamic> m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${m['name']}?'),
        content: const Text(
          'Inka mobile access QR band ho jayega. Are you sure?',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await WindowsLocalSecurity.initialize();
    if (!mounted) return;
    if (WindowsLocalSecurity.configured) {
      final passCtrl = TextEditingController();
      String? err;
      final unlocked = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            title: const Text('App Lock Verification'),
            content: TextField(
              controller: passCtrl,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'App Lock Password',
                errorText: err,
                border: const OutlineInputBorder(),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                onPressed: () {
                  if (WindowsLocalSecurity.verifyPassword(passCtrl.text)) {
                    Navigator.pop(ctx, true);
                  } else {
                    setDlg(() => err = 'Galat password.');
                  }
                },
                child: const Text('Verify & Remove'),
              ),
            ],
          ),
        ),
      );
      passCtrl.dispose();
      if (unlocked != true || !mounted) return;
    }

    final next = _members.map((e) => Map<String, dynamic>.from(e)).toList();
    next.removeWhere((e) => e['id'] == m['id']);
    await _saveAll(next);
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    final bg = WindowsAppearance.background(const Color(0xFF0B141A));
    final cardBg = WindowsAppearance.background(const Color(0xFF172229));
    final primary = WindowsAppearance.primary;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: cardBg,
        title: const Text('Principal & Committee Access'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
            child: FilledButton.icon(
              onPressed: () => _openForm(),
              icon: const Icon(Icons.person_add_alt_1, size: 17),
              label: const Text('Add Member'),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _members.isEmpty
              ? Center(
                  child: Text(
                    'No Principal or Committee Member added yet.\nClick "Add Member" above to create an ID Card & QR.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: WindowsAppearance.foreground(Colors.white60),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _members.length,
                  itemBuilder: (ctx, idx) {
                    final m = _members[idx];
                    final active = m['active'] != false;
                    final isPrincipal = m['role'] == 'Principal';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 24,
                            backgroundColor: primary.withValues(alpha: 0.16),
                            child: Icon(
                              isPrincipal
                                  ? Icons.school_rounded
                                  : Icons.groups_rounded,
                              color: primary,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m['name']?.toString() ?? '',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: WindowsAppearance.foreground(
                                        Colors.white),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '${m['designation'] ?? ''} • ${isPrincipal ? 'Monitor + Radius Attendance' : 'Read-Only Monitor'} • ${active ? 'Active' : 'Blocked'}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: active
                                        ? WindowsAppearance.foreground(
                                            Colors.white70)
                                        : Colors.redAccent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: active ? () => _previewIdCard(m) : null,
                            icon: const Icon(Icons.qr_code_2, size: 17),
                            label: const Text('ID Card & QR'),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: active ? 'Block Access' : 'Unblock Access',
                            icon: Icon(
                              active
                                  ? Icons.block_outlined
                                  : Icons.check_circle_outline,
                              color: active
                                  ? Colors.orangeAccent
                                  : Colors.greenAccent,
                            ),
                            onPressed: () {
                              final next = _members
                                  .map((e) => Map<String, dynamic>.from(e))
                                  .toList();
                              next[idx]['active'] = !active;
                              _saveAll(next);
                            },
                          ),
                          IconButton(
                            tooltip: 'Edit',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () => _openForm(m),
                          ),
                          IconButton(
                            tooltip: 'Delete',
                            icon: const Icon(Icons.delete_outline,
                                color: Colors.redAccent),
                            onPressed: () => _deleteMember(m),
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}
