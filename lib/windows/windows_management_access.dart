import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'windows_gender_ratio.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'windows_appearance.dart';
import 'windows_browser_print.dart';
import '../windows_connect/school_drive_images.dart';
import 'windows_document_templates.dart';
import '../windows_local_firestore.dart';
import 'windows_local_settings.dart';
import 'windows_person_fields.dart';
import 'windows_save_pdf.dart';
import 'windows_school_image_cache.dart';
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
    final nameCtrl =
        TextEditingController(text: existing?['name']?.toString() ?? '');
    final mobileCtrl =
        TextEditingController(text: existing?['mobile']?.toString() ?? '');
    var role = existing?['designation']?.toString() ?? 'Principal';
    if (!_roles.contains(role)) role = 'Committee Member';
    var gender = windowsNormalizeGender(existing?['gender']);
    var photoUrl = existing?['photoUrl']?.toString() ?? '';
    var saving = false;
    String? err;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Row(
            children: [
              Icon(Icons.verified_user_outlined,
                  color: WindowsAppearance.primary, size: 22),
              const SizedBox(width: 10),
              Text(
                existing == null
                    ? 'Add Principal / Committee'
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
            width: 520,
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
                  children: [
                    TextField(
                      controller: nameCtrl,
                      inputFormatters: const [UpperCaseTextFormatter()],
                      decoration: const InputDecoration(labelText: 'Full Name *'),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: role,
                      decoration:
                          const InputDecoration(labelText: 'Role / Designation *'),
                      items: [
                        for (final r in _roles)
                          DropdownMenuItem(value: r, child: Text(r)),
                      ],
                      onChanged: saving
                          ? null
                          : (v) {
                              if (v != null) setDlg(() => role = v);
                            },
                    ),
                    const SizedBox(height: 10),
                    WindowsGenderDropdownField(
                      value: gender,
                      enabled: !saving,
                      onChanged: (v) => setDlg(() => gender = v),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: mobileCtrl,
                      keyboardType: TextInputType.phone,
                      inputFormatters: phoneTenDigitInputFormatters,
                      decoration: const InputDecoration(
                        labelText: 'Mobile Number (10 digits)',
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
                        role == 'Principal'
                            ? 'Principal: QR scan se bina OTP ke mobile monitor khulega (1-device bind), aur sirf school GPS radius ke andar attendance mark hogi.'
                            : 'Committee: QR scan se bina OTP ke ghar baithe read-only school monitor khulega (1-device bind, attendance nahi).',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    if (photoUrl.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: schoolNetworkImage(
                          photoUrl,
                          width: 72,
                          height: 84,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ],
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
                        setDlg(() => err = 'Photo 5 MB se chota hona chahiye.');
                        return;
                      }
                      setDlg(
                        () => photoUrl = WindowsSchoolImageCache.dataUrl(bytes),
                      );
                    },
              icon: const Icon(Icons.photo_camera_outlined, size: 17),
              label: Text(photoUrl.isEmpty ? 'Upload Photo' : 'Photo Selected'),
            ),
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
                        setDlg(() => err = 'Full Name zaroori hai.');
                        return;
                      }
                      if (cleanMobile.isNotEmpty && cleanMobile.length != 10) {
                        setDlg(() =>
                            err = 'Mobile number 10 digits ka hona chahiye.');
                        return;
                      }
                      Navigator.pop(ctx, true);
                    },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    final cleanName = toUpperPersonField(nameCtrl.text);
    final cleanMobile = mobileCtrl.text.trim();
    nameCtrl.dispose();
    mobileCtrl.dispose();
    if (saved != true || !mounted) return;

    final next = _members.map((e) => Map<String, dynamic>.from(e)).toList();
    final isPrincipal = role == 'Principal';
    if (existing == null) {
      next.add({
        'id': 'MGT-${DateTime.now().millisecondsSinceEpoch}',
        'name': cleanName,
        'role': isPrincipal ? 'Principal' : 'Committee',
        'designation': role.toUpperCase(),
        if (gender.isNotEmpty) 'gender': gender,
        'mobile': cleanMobile,
        'photoUrl': photoUrl,
        'accessToken': _newToken(),
        'allowGeofenceAttendance': isPrincipal,
        'active': true,
        'createdAt': DateTime.now().toIso8601String(),
      });
    } else {
      final idx = next.indexWhere((e) => e['id'] == existing['id']);
      if (idx >= 0) {
        next[idx] = {
          ...next[idx],
          'name': cleanName,
          'role': isPrincipal ? 'Principal' : 'Committee',
          'designation': role.toUpperCase(),
          if (gender.isNotEmpty) 'gender': gender,
          'mobile': cleanMobile,
          'photoUrl': photoUrl,
          'allowGeofenceAttendance': isPrincipal,
          'updatedAt': DateTime.now().toIso8601String(),
        };
      }
    }
    await _saveAll(next);
  }

  Future<void> _previewIdCard(Map<String, dynamic> m) async {
    final schoolName = FirebaseFirestore
            .instance
            .activeProfileIdentity['schoolName']
            ?.toString()
            .trim() ??
        'Vidya Saarthi School';
    final qrPayload = _buildQrPayload(m);
    Uint8List? photoBytes;
    final photoRaw = m['photoUrl']?.toString() ?? '';
    if (photoRaw.startsWith('data:image/')) {
      try {
        photoBytes = UriData.parse(photoRaw).contentAsBytes();
      } catch (_) {}
    }

    final doc = pw.Document();
    const cardFormat = PdfPageFormat(85.6 * PdfPageFormat.mm, 54 * PdfPageFormat.mm);
    doc.addPage(
      pw.Page(
        pageFormat: cardFormat,
        margin: const pw.EdgeInsets.all(8),
        build: (_) => pw.Container(
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.teal700, width: 1.4),
            borderRadius: pw.BorderRadius.circular(6),
          ),
          padding: const pw.EdgeInsets.all(8),
          child: pw.Row(
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          schoolName.toUpperCase(),
                          maxLines: 2,
                          style: pw.TextStyle(
                            fontSize: 8.5,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.teal900,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                              horizontal: 4, vertical: 1.5),
                          decoration: pw.BoxDecoration(
                            color: PdfColors.teal700,
                            borderRadius: pw.BorderRadius.circular(3),
                          ),
                          child: pw.Text(
                            m['designation']?.toString() ?? 'MANAGEMENT',
                            style: pw.TextStyle(
                              fontSize: 6.5,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          m['name']?.toString() ?? '',
                          maxLines: 2,
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        if ((m['mobile']?.toString().trim() ?? '').isNotEmpty)
                          pw.Text(
                            'Ph: ${m['mobile']}',
                            style: const pw.TextStyle(fontSize: 7.5),
                          ),
                        pw.Text(
                          m['allowGeofenceAttendance'] == true
                              ? 'App Monitor + Radius Attendance'
                              : 'School Monitor Access Pass',
                          style: const pw.TextStyle(
                            fontSize: 6,
                            color: PdfColors.grey700,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              pw.SizedBox(width: 6),
              pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Container(
                    width: 40,
                    height: 46,
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(color: PdfColors.grey400),
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: photoBytes != null
                        ? pw.Image(pw.MemoryImage(photoBytes), fit: pw.BoxFit.cover)
                        : pw.Center(
                            child: pw.Text('PHOTO',
                                style: const pw.TextStyle(fontSize: 6)),
                          ),
                  ),
                  pw.Container(
                    padding: const pw.EdgeInsets.all(2),
                    color: PdfColors.white,
                    child: pw.BarcodeWidget(
                      barcode: pw.Barcode.qrCode(),
                      data: qrPayload,
                      width: 42,
                      height: 42,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    final bytes = Uint8List.fromList(await doc.save());
    if (!mounted) return;
    final cleanFile =
        '${(m['name'] ?? 'Management').toString().replaceAll(' ', '_')}_Access_Card.pdf';
    await WindowsDocumentTemplates.preview(
      context,
      bytes,
      title: '${m['name']} • ID Card & QR',
      printLabel: 'Print ID Card',
      onPrint: () async {
        if (mounted) {
          await WindowsBrowserPrint.open(
            context,
            bytes,
            title: '${m['name']} • ID Card',
            preserveActualSize: true,
          );
        }
      },
      onDownload: () async {
        await WindowsSavePdf.save(bytes, cleanFile);
      },
    );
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
                    'Abhi koi Principal ya Committee Member add nahi hai.\nUpar "Add Member" dabakar ID Card & QR banayein.',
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
