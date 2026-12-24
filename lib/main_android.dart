import 'package:geolocator/geolocator.dart';
import 'mobile/complaint_screen.dart';
import 'sync/notice_time.dart';
import 'shared/liquid_glass_theme.dart';
import 'id_card/qr_authentication_engine.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'mobile/dob_input_formatter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'mobile/school_session.dart';
import 'mobile/management_pass_session.dart';
import 'mobile/current_id_card.dart';
import 'mobile/attendance_history.dart';
import 'mobile/attendance_summary.dart';
import 'mobile/attendance_location.dart';
import 'mobile/class_attendance_screen.dart';
import 'platform/github_updates.dart';
import 'mobile/settings_screen.dart';
import 'mobile/school_notifications.dart';
import 'mobile/school_messaging.dart';
import 'mobile/startup_gate.dart';
import 'mobile/attendance_background.dart';
import 'sync/attendance_schedule.dart';
import 'documents/school_document_renderer.dart';

@pragma('vm:entry-point')
Future<void> _backgroundNotice(RemoteMessage message) async {
  await SchoolSession.instance.restore();
  if (!SchoolSession.instance.loggedIn) return;
  try {
    await Firebase.initializeApp();
    if (SchoolNotifications.belongsToSession(
      message.data,
      SchoolSession.instance.link?.projectId,
    )) {
      await SchoolNotifications.show(message);
      try {
        await SchoolSession.instance.flushAttendance().timeout(
          const Duration(seconds: 20),
        );
      } catch (_) {}
    }
  } catch (_) {}
}

final _messenger = GlobalKey<ScaffoldMessengerState>();
StreamSubscription<String>? _messagingTokenChanges;
Future<void> _registerManagedNotifications() async {
  if (!SchoolMessaging.ready || SchoolSession.instance.link?.managed != true)
    return;
  _messagingTokenChanges ??= FirebaseMessaging.instance.onTokenRefresh.listen((
    token,
  ) {
    unawaited(
      SchoolSession.instance
          .registerNotificationDevice(token)
          .catchError((_) {}),
    );
  });
  final token = await FirebaseMessaging.instance.getToken();
  if (token != null)
    await SchoolSession.instance.registerNotificationDevice(token);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SchoolSession.instance.discardHistoricalIdPdf = true;
  runApp(
    MobileStartupGate(
      restore: () async {
        await Future.wait([
          SchoolSession.instance.restore(),
          ManagementPassSession.instance.restore(),
        ]);
      },
      readyBuilder: (_) => const SaarthiMobileApp(),
      onReady: () {
        unawaited(initializeAttendanceBackground());
        unawaited(_initializeMobileNotifications().catchError((_) {}));
      },
    ),
  );
}

Future<void> _initializeMobileNotifications() async {
  await SchoolNotifications.initialize();
  try {
    await SchoolMessaging.configure(
      SchoolSession.instance.messaging,
      centralSchool: SchoolSession.instance.link?.managed == true,
    );
    await _registerManagedNotifications();
  } catch (_) {}
  FirebaseMessaging.onBackgroundMessage(_backgroundNotice);
  try {
    if (SchoolMessaging.ready)
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
  } catch (_) {}
  FirebaseMessaging.onMessage.listen((m) {
    final school = SchoolSession.instance.link?.projectId;
    if (SchoolNotifications.belongsToSession(m.data, school)) {
      unawaited(SchoolNotifications.show(m).catchError((_) {}));
    }
  });
}

class SaarthiMobileApp extends StatelessWidget {
  const SaarthiMobileApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Vidya Saarthi',
    scaffoldMessengerKey: _messenger,
    debugShowCheckedModeBanner: false,
    theme: mobileLiquidGlassTheme(),
    builder: (context, child) => LiquidGlassBackdrop(
      saarthiMobile: true,
      child: child ?? const SizedBox.shrink(),
    ),
    home: ManagementPassSession.instance.loggedIn
        ? const _ManagementMonitorScreen()
        : SchoolSession.instance.loggedIn
            ? const _SchoolDashboard()
            : const _SchoolLogin(),
  );
}

class _QrScanner extends StatefulWidget {
  const _QrScanner();
  @override
  State<_QrScanner> createState() => _QrScannerState();
}

class _QrScannerState extends State<_QrScanner> {
  final _capture = QrAuthenticationEngine();
  final _scanner = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    autoZoom: false, // Respect manual 1x/2x selection; avoid automatic jumps.
  );
  bool _torchOn = false, _choosingImage = false;
  double _zoom = 1;
  void _accept(List<Barcode> barcodes) {
    if (_capture.paused) return;
    for (final code in barcodes) {
      final raw = code.rawValue;
      if (raw == null) continue;
      try {
        final mgmtPass = ManagementPass.tryParse(raw);
        if (mgmtPass != null) {
          if (mounted) Navigator.pop(context, mgmtPass);
          return;
        }
        final link = _capture.capture(raw);
        if (link == null) return;
        // Scanner disposal on route exit: no artificial 2-second stop wait.
        if (mounted) Navigator.pop(context, link);
        return;
      } catch (e) {
        if (mounted) {
          setState(() => _error = e is FormatException
              ? e.message
              : 'Invalid or older ID QR. Ask your school to regenerate this card.');
        }
        return;
      }
    }
  }
  Future<void> _gallery() async {
    if (_choosingImage) return;
    _choosingImage = true;
    try {
      final photo = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (photo == null || !mounted) return;
      final found = await _scanner.analyzeImage(photo.path);
      if (found == null) {
        if (mounted) setState(() => _error = 'No school ID QR found in that photo.');
      } else {
        _accept(found.barcodes);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not read that image. Choose a clear school ID QR.');
    } finally { _choosingImage = false; }
  }
  Future<void> _pasteQr() async {
    final c = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Paste School ID QR'),
        content: TextField(
          controller: c,
          maxLines: 4,
          decoration: const InputDecoration(hintText: 'Paste QR text or link here'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Continue')),
        ],
      ),
    );
    if (raw != null && raw.isNotEmpty && mounted) {
      _accept([Barcode(rawValue: raw)]);
    }
  }
  Future<void> _torch() async {
    try {
      await _scanner.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } catch (_) {}
  }
  Future<void> _changeZoom() async {
    final value = _zoom == 1 ? 2.0 : 1.0;
    try {
      await _scanner.setZoomScale(value);
      if (mounted) setState(() => _zoom = value);
    } catch (_) {}
  }
  String? _error;
  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LiquidGlassBackdrop(
    saarthiMobile: true,
    child: Scaffold(
    appBar: AppBar(title: const Text('Scan school ID card')),
    body: Column(
      children: [
        const Padding(
          padding: EdgeInsets.all(20),
          child: Text(
            'Use the QR printed on your own student, teacher, or staff ID card.',
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(fit: StackFit.expand, children: [
              MobileScanner(
                controller: _scanner,
                onDetect: (capture) => _accept(capture.barcodes),
                errorBuilder: (context, error) => Center(
                  child: Text('Camera unavailable. Allow camera permission.\n${error.errorCode.name}',
                    textAlign: TextAlign.center),
                ),
              ),
              IgnorePointer(child: Center(child: FractionallySizedBox(
                widthFactor: .75,
                child: AspectRatio(
                  aspectRatio: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: const Color(0xFF00D9A5),width: 3),
                    ),
                    child: const Center(
                      child: Icon(Icons.qr_code_scanner_rounded,
                        size: 44, color: Colors.white54)),
                  ),
                ),
              ))),
              Positioned(
                left: 12, right: 12, bottom: 14,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xDD0B141A),
                    borderRadius: BorderRadius.circular(22)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                      TextButton.icon(onPressed: _gallery,
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('Gallery')),
                      if (kIsWeb)
                        TextButton.icon(onPressed: _pasteQr,
                          icon: const Icon(Icons.content_paste),
                          label: const Text('Paste QR')),
                      TextButton.icon(onPressed: _torch,
                        icon: Icon(_torchOn ? Icons.flash_on : Icons.flash_off),
                        label: const Text('Torch')),
                      TextButton.icon(onPressed: _changeZoom,
                        icon: const Icon(Icons.zoom_in),
                        label: Text('${_zoom.toStringAsFixed(0)}×')),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
                TextButton(
                  onPressed: () async {
                    try {
                      await _scanner.start().timeout(
                        const Duration(seconds: 5),
                      );
                      if (mounted)
                        setState(() {
                          _capture.retry();
                          _error = null;
                        });
                    } catch (_) {
                      if (mounted)
                        setState(
                          () => _error =
                              'Camera could not restart. Reopen the scanner and check camera permission.',
                        );
                    }
                  },
                  child: const Text('Scan again'),
                ),
              ],
            ),
          ),
      ],
    ),
  ),
  );
}

const int _mobileAppBuild = int.fromEnvironment('APP_BUILD', defaultValue: 0);

Future<void> _installMobileAndroidUpdate(
  BuildContext context, {
  Map<String, dynamic>? update,
  void Function(bool busy)? onBusy,
}) async {
  onBusy?.call(true);
  try {
    final r = update == null
        ? await SchoolSession.instance.platformCall('updates/latest', {
            'platform': 'android',
          })
        : <String, dynamic>{'update': update};
    final u = r['update'];
    if (u is! Map) throw StateError('No update is published yet.');
    final available = (u['versionCode'] as num?)?.toInt() ?? 0;
    if (available <= _mobileAppBuild) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              "You’re up to date. Current: ${SchoolSession.version}; latest: ${u['versionName']}",
            ),
          ),
        );
      }
      return;
    }
    final uri = Uri.parse(u['apkUrl'].toString());
    if (uri.scheme != 'https' ||
        uri.host != 'github.com' ||
        !uri.path.startsWith('/cscticket01-hash/Saarthi_Ai/releases/download/')) {
      throw StateError('Invalid update download address.');
    }
    final dir = await getTemporaryDirectory();
    final cachedFile = File('${dir.path}/vidya-saarthi-update-$available.apk');
    final expectedHash = (u['sha256'] ?? '').toString().trim().toLowerCase();
    bool alreadyDownloaded = false;
    if (await cachedFile.exists()) {
      if (expectedHash.isNotEmpty) {
        final digest = sha256.convert(await cachedFile.readAsBytes()).toString().toLowerCase();
        alreadyDownloaded = digest == expectedHash;
      } else {
        alreadyDownloaded = await cachedFile.length() > 0;
      }
    }
    if (!context.mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Update ${u['versionName']}'),
        content: SingleChildScrollView(
          child: Text(
            'Current: ${SchoolSession.version}\nLatest: ${u['versionName']}\n\nWhat’s New\n${u['whatsNew'] is List ? (u['whatsNew'] as List).join('\n') : u['releaseNotes'] ?? 'See the published release notes.'}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(alreadyDownloaded ? 'Install Now' : 'Download'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    androidUpdateTransfer.value = null;
    final File file;
    if (alreadyDownloaded) {
      final size = await cachedFile.length();
      androidUpdateTransfer.value = AndroidUpdateTransfer(size, size, verified: true);
      file = cachedFile;
    } else {
      file = await downloadAndroidUpdate(
        Map<String, dynamic>.from(u),
        cachedFile,
        onProgress: (bytes, total) {
          androidUpdateTransfer.value = AndroidUpdateTransfer(bytes, total);
        },
      );
      final completed = androidUpdateTransfer.value;
      if (completed != null) {
        androidUpdateTransfer.value = AndroidUpdateTransfer(
          completed.received,
          completed.total,
          verified: true,
        );
      }
    }
    await OpenFilex.open(
      file.path,
      type: 'application/vnd.android.package-archive',
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(androidUpdateErrorMessage(e))));
    }
  } finally {
    onBusy?.call(false);
  }
}

class _SchoolLogin extends StatefulWidget {
  const _SchoolLogin();
  @override
  State<_SchoolLogin> createState() => _SchoolLoginState();
}

class _SchoolLoginState extends State<_SchoolLogin> {
  SchoolLink? _link;
  String? _studentClass;
  final _roll = TextEditingController();
  final _dob = TextEditingController();
  final _otp = TextEditingController();
  String? _maskedEmail, _otpRequestId;
  bool _schoolCode = false;
  bool _busy = false;
  String? _error;
  String? _schoolName;
  Map<String, dynamic>? _availableUpdate;

  @override
  void initState() {
    super.initState();
    unawaited(_checkPreLoginUpdate());
  }

  Future<void> _checkPreLoginUpdate() async {
    if (kIsWeb) return;
    try {
      final res = await SchoolSession.instance.platformCall('updates/latest', {
        'platform': 'android',
      });
      final u = res['update'];
      if (u is! Map) return;
      final update = Map<String, dynamic>.from(u);
      validateAndroidUpdate(update);
      final available = (update['versionCode'] as num?)?.toInt() ?? 0;
      if (mounted && available > _mobileAppBuild) {
        setState(() => _availableUpdate = update);
      }
    } catch (_) {}
  }

  void _openPreLoginUpdateScreen() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MobileAppUpdateScreen(
          version: SchoolSession.version,
          buildNumber: _mobileAppBuild,
          checkUpdate: () => SchoolSession.instance.platformCall(
            'updates/latest',
            {'platform': 'android'},
          ),
          installUpdate: (update) => _installMobileAndroidUpdate(
            context,
            update: update,
          ),
        ),
      ),
    );
  }
  @override
  void dispose() {
    _roll.dispose();
    _dob.dispose();
    _otp.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final scanned = await Navigator.push<Object?>(
      context,
      MaterialPageRoute(builder: (_) => const _QrScanner()),
    );
    if (scanned == null || !mounted) return;
    if (scanned is ManagementPass) {
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        await ManagementPassSession.instance.activate(scanned);
        if (!mounted) return;
        await Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const _ManagementMonitorScreen()),
        );
      } catch (e) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = e.toString().replaceFirst('Bad state: ', '');
          });
        }
      }
      return;
    }
    if (scanned is! SchoolLink) return;
    final link = scanned;
    String? prefillClass;
    String prefillRoll = '';
    if (link.role == 'student') {
      final m = RegExp(r'^Class\s+(1[0-2]|[1-9])_Roll_([A-Za-z0-9-]+)$', caseSensitive: false)
          .firstMatch(link.personId.trim());
      if (m != null) {
        prefillClass = 'Class ${m.group(1)}';
        prefillRoll = m.group(2)!;
      }
    }
    setState(() {
      _link = link;
      _error = null;
      _studentClass = prefillClass;
      _roll.text = prefillRoll;
      _dob.clear();
      _otp.clear();
      _maskedEmail = _otpRequestId = null;
      _schoolCode = false;
      _schoolName = null;
    });
    if (link.managed) {
      unawaited(_loadScannedSchoolName(link));
    }
    if (!link.managed && link.role != 'student') await _login();
  }

  Future<void> _loadScannedSchoolName(SchoolLink link) async {
    final name = await SchoolSession.instance.fetchSchoolNameForLink(link);
    if (!mounted || !identical(_link, link) || name == null || name.isEmpty) return;
    setState(() => _schoolName = name);
  }

  Future<void> _login({bool resend = false, bool schoolCode = false}) async {
    if (_link == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = SchoolSession.instance;
      final dob = _dob.text.trim();
      final studentClass = _studentClass ?? '';
      final roll = _roll.text.trim();
      if (_link!.role == 'student' && (studentClass.isEmpty || roll.isEmpty)) {
        throw StateError('Select your class and enter your roll number.');
      }
      if (_link!.managed && (_otpRequestId == null || resend || schoolCode)) {
        if (schoolCode || resend || _maskedEmail != null) {
          final challenge = await session.emailLoginChallenge(
            _link!,
            dob: dob,
            send: !schoolCode,
            schoolCode: schoolCode,
            studentClass: studentClass,
            roll: roll,
          );
          if (!mounted) return;
          if (challenge['requestId'] is String &&
              (challenge['requestId'] as String).isNotEmpty) {
            setState(() {
              _otp.clear();
              _otpRequestId = challenge['requestId'] as String;
              _schoolCode = schoolCode;
            });
            return;
          }
          if (challenge['required'] == true) {
            setState(
              () => _maskedEmail = challenge['maskedEmail'] as String? ?? '',
            );
            return;
          }
        } else {
          final options = await session.emailLoginChallenge(
            _link!,
            dob: dob,
            send: false,
            studentClass: studentClass,
            roll: roll,
          );
          if (!mounted) return;
          if (options['required'] == true) {
            final masked = (options['maskedEmail'] as String? ?? '').trim();
            if (masked.isEmpty) {
              setState(() => _maskedEmail = '');
              return;
            }
            final sent = await session.emailLoginChallenge(
              _link!,
              dob: dob,
              send: true,
              studentClass: studentClass,
              roll: roll,
            );
            if (!mounted) return;
            setState(() {
              _maskedEmail = masked;
              _otp.clear();
              _otpRequestId = sent['requestId'] as String;
              _schoolCode = false;
            });
            return;
          }
        }
      }
      await session.login(
        _link!, dob: dob, studentClass: studentClass, roll: roll,
        otpRequestId: _otpRequestId, otpCode: _otp.text.trim(),
      );
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const _SchoolDashboard()),
      );
      // Optional notification setup must not hold an authenticated account on
      // the login screen. The native restart restores the same saved session.
      final account = SchoolSession.instance.link;
      final token = SchoolSession.instance.schoolToken;
      bool same() =>
          identical(SchoolSession.instance.link, account) &&
          SchoolSession.instance.schoolToken == token;
      final messaging = SchoolSession.instance.messaging;
      unawaited(() async {
        try {
          if (!same()) return;
          await SchoolMessaging.stop().timeout(const Duration(seconds: 5));
          if (!same()) return;
          await SchoolNotifications.clear().timeout(const Duration(seconds: 5));
          if (!same()) return;
          await SchoolMessaging.configure(
            messaging,
            centralSchool: account?.managed == true,
          ).timeout(const Duration(seconds: 10));
          if (same()) await _registerManagedNotifications();
        } catch (_) {
          _messenger.currentState?.showSnackBar(
            const SnackBar(
              content: Text(
                'Logged in. School notifications are unavailable; notices remain in your school dashboard.',
              ),
            ),
          );
        }
      }());
    } catch (e) {
      if (mounted)
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => LiquidGlassBackdrop(
    saarthiMobile: true,
    child: Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_availableUpdate != null)
                  FilledButton.tonalIcon(
                    key: const ValueKey('mobile-prelogin-update-banner'),
                    onPressed: _busy ? null : _openPreLoginUpdateScreen,
                    icon: const Icon(Icons.system_update_alt, size: 17),
                    label: Text(
                      'Update ${_availableUpdate!['versionName']}',
                    ),
                  )
                else
                  TextButton.icon(
                    key: const ValueKey('mobile-prelogin-update'),
                    onPressed: _busy ? null : _openPreLoginUpdateScreen,
                    icon: const Icon(Icons.system_update, size: 17),
                    label: const Text('App Update'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(25),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 430),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                const Icon(
                  Icons.school_rounded,
                  color: Color(0xFF00D9A5),
                  size: 62,
                ),
                const SizedBox(height: 20),
                const Text(
                  'Vidya Saarthi',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Your school, connected.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54),
                ),
                const SizedBox(height: 32),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _scan,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(
                    _link == null ? 'Scan your school ID' : 'Scan another ID',
                  ),
                ),
                if (_link != null) ...[
                  const SizedBox(height: 20),
                  Text(
                    switch (_link!.role) {
                      'student' => 'Student login',
                      'teacher' => 'Teacher login',
                      'office_staff' => 'Office Staff login',
                      'other_staff' => 'Other Staff login',
                      _ => 'School member login',
                    },
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    _schoolName ?? _link!.projectId,
                    style: TextStyle(
                      color: _schoolName != null ? const Color(0xFF65E7C8) : Colors.white38,
                      fontSize: _schoolName != null ? 14 : 12,
                      fontWeight: _schoolName != null ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (_link!.role == 'student') ...[
                    DropdownButtonFormField<String>(
                      key: ObjectKey(_link),
                      initialValue: _studentClass,
                      decoration: const InputDecoration(labelText: 'Class'),
                      items: [
                        for (int grade = 1; grade <= 12; grade++)
                          DropdownMenuItem(value: 'Class $grade', child: Text('Class $grade')),
                      ],
                      onChanged: _busy || _maskedEmail != null
                          ? null
                          : (value) => setState(() => _studentClass = value),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _roll,
                      enabled: !_busy && _maskedEmail == null,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Roll No'),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (_link!.managed || _link!.role == 'student') ...[
                    TextField(
                      controller: _dob,
                      enabled: !_busy && _maskedEmail == null && _otpRequestId == null,
                      keyboardType: TextInputType.number,
                      inputFormatters: [DateOfBirthInputFormatter()],
                      decoration: const InputDecoration(
                        labelText: 'Date of birth',
                        hintText: 'DD/MM/YYYY',
                      ),
                    ),
                    const SizedBox(height: 14),
                  ] else
                    const Text(
                      'Your school ID QR securely identifies your school account.',
                      style: TextStyle(color: Colors.white54),
                    ),
                  if (_maskedEmail?.isNotEmpty == true) ...[
                    Text('Email code to $_maskedEmail'),
                    const SizedBox(height: 10),
                  ],
                  if (_maskedEmail == '') ...[
                    const Text(
                      'Tap Get Code from School and call or ask your school to share the 6-digit login code using your reference.',
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_schoolCode && _otpRequestId != null) ...[
                    Text(
                      'School request reference: ${_otpRequestId!.substring(0, 8)} — Call or ask your school to read the 6-digit code for this reference.',
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_otpRequestId != null) ...[
                    TextField(
                      controller: _otp,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: InputDecoration(labelText: _schoolCode ? 'School code' : 'Email code'),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  if (_link!.managed && _otpRequestId == null) ...[
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _login(schoolCode: true),
                      icon: const Icon(Icons.qr_code_2),
                      label: const Text('Get Code from School'),
                    ),
                    if (_maskedEmail != '') ...[
                      const SizedBox(height: 10),
                      FilledButton(
                        onPressed: _busy ? null : () => _login(),
                        child: Padding(
                          padding: const EdgeInsets.all(9),
                          child: Text(_busy ? 'Sending OTP…' : 'Send Email OTP'),
                        ),
                      ),
                    ],
                  ] else ...[
                    if (_link!.managed) ...[
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _login(schoolCode: true),
                        icon: const Icon(Icons.qr_code_2),
                        label: const Text('Get Code from School'),
                      ),
                      const SizedBox(height: 8),
                    ],
                    if (_otpRequestId != null && !_schoolCode)
                      TextButton(
                        onPressed: _busy ? null : () => _login(resend: true),
                        child: const Text('Resend email code'),
                      ),
                    FilledButton(
                      onPressed: _busy ? null : () => _login(),
                      child: Padding(
                        padding: const EdgeInsets.all(9),
                        child: Text(
                          _busy
                              ? 'Verifying school…'
                              : _otpRequestId != null
                                  ? 'Verify code'
                                  : 'Continue',
                        ),
                      ),
                    ),
                  ],
                ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  ),
  );
}

class _SchoolDashboard extends StatefulWidget {
  const _SchoolDashboard();
  @override
  State<_SchoolDashboard> createState() => _SchoolDashboardState();
}

class _SchoolDashboardState extends State<_SchoolDashboard>
    with WidgetsBindingObserver {
  StreamSubscription<void>? _noticeOpened;
  StreamSubscription<RemoteMessage>? _noticeReceived;
  final _s = SchoolSession.instance;
  int _page = 0;
  int _studentAttendanceTab = 0;
  late final TextEditingController _profileMobileController;
  bool _profileSaving = false;
  String? _profileMessage;
  Map<String, dynamic>? _attendanceSummary;
  String? _attendanceSummaryError;
  bool _attendanceSummaryLoading = false;
  bool _loading = true, _busy = false, _blocked = false;
  // Actual pending dashboard HTTP requests; never a fake progress timer.
  int _dashboardRefreshInFlight = 0;
  String? _error;
  Map<String, dynamic> _data = {};
  late final _history = AttendanceHistoryController(
    load: _s.attendanceHistory,
    cached: _s.cachedAttendanceHistory,
    confirmations: _s.attendanceChanges,
    confirmationKey: () =>
        _s.lastAttendanceAck?.millisecondsSinceEpoch.toString() ?? '',
  );
  List<Map<String, dynamic>> get _attendance => _history.rows;
  DateTime _month = DateTime(attendanceIndiaTime(DateTime.now()).year, attendanceIndiaTime(DateTime.now()).month),
      _selectedDay = attendanceIndiaTime(DateTime.now());
  Timer? _timer;
  Timer? _attendanceClock;
  bool get _teacher => _s.link?.role == 'teacher';
  bool get _staff => _s.link?.role == 'office_staff' || _s.link?.role == 'other_staff';
  bool get _canSelfAttend => _teacher || _staff;
  List<Map<String, dynamic>> _list(dynamic value) => value is List
      ? value.whereType<Map>().map((v) => Map<String, dynamic>.from(v)).toList()
      : [];
  String _day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  String get _monthKey =>
      '${_month.year}-${_month.month.toString().padLeft(2, '0')}';
  @override
  void initState() {
    super.initState();
    final storedMobile = (_s.person['parentContact'] ?? '').toString().replaceAll(RegExp('[^0-9]'), '');
    _profileMobileController = TextEditingController(text: storedMobile.length > 10 ? storedMobile.substring(storedMobile.length - 10) : storedMobile);
    WidgetsBinding.instance.addObserver(this);
    _s.attendanceChanges.addListener(_attendanceChanged);
    _history.addListener(_attendanceChanged);
    unawaited(_loadAttendance(refreshSummary: true));
    unawaited(_s.refreshAttendanceStatus().catchError((_) {}));
    var previousLock = _s.attendanceLockReason;
    var previousAttendanceDay = attendanceDay(DateTime.now());
    var lastQueueCheck = DateTime.now();
    _attendanceClock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
        return;
      final now = DateTime.now();
      if (_s.attendancePending > 0 &&
          now.difference(lastQueueCheck) >= const Duration(seconds: 1)) {
        lastQueueCheck = now;
        unawaited(_s.flushAttendance().catchError((_) {}));
      }
      final day = attendanceDay(now);
      if (day != previousAttendanceDay) {
        previousAttendanceDay = day;
        if (mounted) setState(() {});
        if (_teacher) unawaited(_load(afterSignal: true));
        unawaited(_s.refreshAttendanceStatus().catchError((_) {}));
      }
      final lock = _s.attendanceLockReason;
      if (mounted && lock != previousLock) {
        previousLock = lock;
        setState(() {});
      }
    });
    _s.connectionChanges.addListener(_connectionChanged);
    _data = Map<String, dynamic>.from(_s.dashboard);
    _loading = _data.isEmpty;
    _load();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _presence());
    _noticeOpened = SchoolNotifications.opened.listen(
      (_) => _load(afterSignal: true),
    );
    _noticeReceived = FirebaseMessaging.onMessage.listen((m) {
      if (SchoolNotifications.belongsToSession(m.data, _s.link?.projectId))
        _load(afterSignal: true);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _attendanceClock?.cancel();
    _noticeOpened?.cancel();
    _noticeReceived?.cancel();
    _s.attendanceChanges.removeListener(_attendanceChanged);
    _history.removeListener(_attendanceChanged);
    _history.dispose();
    _profileMobileController.dispose();
    _s.connectionChanges.removeListener(_connectionChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load(afterSignal: true));
  }

  void _connectionChanged() {
    if (!mounted) return;
    setState(() {
      _data = Map<String, dynamic>.from(_s.dashboard);
      _error = _s.connectionState == SchoolConnectionState.connectionError
          ? _s.connectionMessage
          : null;
      _loading =
          _s.connectionState == SchoolConnectionState.syncing && _data.isEmpty;
    });
    if (_s.connectionState == SchoolConnectionState.connected && _page == 1)
      unawaited(_loadAttendance(refreshSummary: true));
  }

  void _attendanceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _presence() async {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    try {
      await _s.refreshAttendanceStatus();
      await _s.refreshIfIdleDue();
    } catch (_) {
      /* Session publishes its retained-cache error state. */
    }
  }

  Future<void> _load({bool afterSignal = false}) async {
    if (!mounted || _s.syncPaused) return;
    setState(() {
      _dashboardRefreshInFlight++;
      _loading = _data.isEmpty;
    });
    try {
      final d = await _s.refreshDashboard(afterSignal: afterSignal);
      if (mounted)
        setState(() {
          _data = Map<String, dynamic>.from(d);
          _blocked = false;
          _error = null;
        });
      if (_page == 1) unawaited(_loadAttendance(refreshSummary: afterSignal));
      // Dashboard refresh never prefetches a school PDF for ID preview.
      unawaited(_registerManagedNotifications().catchError((_) {}));
    } on SchoolAccessDenied catch (e) {
      if (mounted)
        setState(() {
          _blocked = true;
          _error = e.message;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _blocked = !_s.cachedAccessAllowed;
          _error = _blocked
              ? 'School access needs online verification.'
              : _s.connectionState == SchoolConnectionState.connectionError
              ? _s.connectionMessage
              : null;
        });
    } finally {
      _dashboardRefreshInFlight--;
      if (mounted)
        setState(() => _loading =
            _data.isEmpty &&
            _s.connectionState == SchoolConnectionState.syncing);
    }
  }

  Future<void> _loadAttendance({bool refreshSummary = false}) async {
    await _history.selectMonth(_monthKey);
    if (_s.link?.role == 'student' &&
        (refreshSummary || _attendanceSummary == null)) {
      await _loadStudentAttendanceSummary();
    }
  }

  Future<void> _loadStudentAttendanceSummary() async {
    if (_s.link?.role != 'student' || _attendanceSummaryLoading) return;
    setState(() {
      _attendanceSummaryLoading = true;
      _attendanceSummaryError = null;
    });
    try {
      final summary = await _s.attendanceSummary();
      if (mounted) setState(() => _attendanceSummary = summary);
    } catch (error) {
      if (mounted) setState(() => _attendanceSummaryError = error.toString());
    } finally {
      if (mounted) setState(() => _attendanceSummaryLoading = false);
    }
  }

  Future<void> _logout() async {
    if (mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const _SchoolLogin()),
        (_) => false,
      );
    }
    await _s.logout();
    // External messaging shutdown must not block navigation.
    unawaited(SchoolMessaging.stop().timeout(const Duration(seconds: 4))
      .catchError((Object _) {}));
    unawaited(SchoolNotifications.clear().timeout(const Duration(seconds: 4))
      .catchError((Object _) {}));
  }

  Widget _card(Widget child) => LiquidGlassPanel(
    margin: const EdgeInsets.only(bottom: 14),
    child: child,
  );
  Widget _heading(String title, String subtitle) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 6),
      Text(
        subtitle,
        style: const TextStyle(color: Colors.white54, fontSize: 12),
      ),
      const SizedBox(height: 20),
    ],
  );
  bool _open(DateTime day) {
    final override = _list(
      _data['calendar'],
    ).where((d) => (d['date'] ?? d['id']) == _day(day));
    if (override.isNotEmpty && override.first['isOpen'] is bool)
      return override.first['isOpen'];
    final settings = _data['calendarSettings'] is Map
        ? _data['calendarSettings'] as Map
        : {};
    final closed = settings['closedWeekdays'] is List
        ? settings['closedWeekdays'] as List
        : [0];
    return !closed.contains(day.weekday % 7);
  }

  Future<void> _markAttendance(String mode) async {
    if (!_canSelfAttend || _busy || _s.attendanceLockFor(mode).isNotEmpty) return;
    setState(() => _busy = true);
    final activeLink = _s.link;
    try {
      if (activeLink == null) throw StateError('Sign in to your school first.');
      final position = await captureSchoolAttendanceLocation();
      if (!identical(activeLink, _s.link))
        throw StateError('School session changed.');
      final capturedAt = DateTime.now().millisecondsSinceEpoch;
      await _s.saveAttendance(
        {
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracy': position.accuracy,
        },
        capturedAt,
        mode,
      );
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${mode == 'exit' ? 'Check-out' : 'Check-in'} saved on this device. School confirmation pending.',
            ),
          ),
        );
      await _loadAttendance();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _complaint() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MobileComplaintScreen(session: _s),
      ),
    );
  }



  Future<void> _openSchoolDocument(Map<String, dynamic> document) async {
    final active = _s.link;
    try {
      // Only an explicitly published atomic receipt/marksheet uses this
      // authenticated Cloudflare-first reader. Legacy school documents keep
      // their original verified Drive route without a new TEST request.
      final bundle=document['bundleId'],proofs=document['bundleMedia'];
      final type=document['documentKind']=='feeReceipt'?'receipt':
        document['documentKind']=='marksheet'?'marksheet':null;
      final documentId=document['documentId'];
      if(bundle is String&&proofs is List&&type!=null&&documentId is String){
        final bytes=await _s.publishedAtomicFinancialDocument(type,documentId);
        if(!mounted||!identical(active,_s.link))return;
        if(bytes==null || (document['contentHash'] is String&&
           sha256.convert(bytes).toString()!=document['contentHash']))
          throw StateError('Published school PDF changed. Refresh before opening.');
        await _previewPdf(bytes,document['documentName']?.toString()??'School document');
        return;
      }
      final result = await _s.schoolCall('mobile_document', {
        'documentId': document['documentId'],
      });
      if (!mounted || !identical(active, _s.link)) return;
      final bytes = base64Decode(result['base64'].toString());
      if (result['documentRevision'] != document['documentRevision'] ||
          result['contentHash'] != document['contentHash'] ||
          result['mime'] != document['mimeType'] ||
          sha256.convert(bytes).toString() != document['contentHash']) {
        throw StateError(
          'Document changed. Refresh school documents and retry.',
        );
      }
      final title = document['documentName']?.toString() ?? 'School document';
      if (result['mime'] == 'application/pdf') {
        await _previewPdf(bytes, title);
      } else if ([
        'image/png',
        'image/jpeg',
        'image/webp',
      ].contains(result['mime'])) {
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => Scaffold(
              appBar: AppBar(title: Text(title)),
              body: Center(
                child: InteractiveViewer(child: Image.memory(bytes)),
              ),
            ),
          ),
        );
      } else {
        throw StateError(
          'This document format cannot be previewed in the app.',
        );
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Unable to open this school document. Refresh and try again.',
            ),
          ),
        );
    }
  }

  Future<void> _openIdPdfExternally(Uint8List bytes) async {
    final owner = _s.link;
    try {
      final directory = await getTemporaryDirectory();
      final file = File(
        '${directory.path}/school-id-${sha256.convert(bytes)}.pdf',
      );
      await file.writeAsBytes(bytes, flush: true);
      if (!mounted || !identical(owner, _s.link)) return;
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to open a PDF viewer. Try Open my ID card.'),
          ),
        );
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to open your ID card. Please try again.'),
          ),
        );
    }
  }

  Future<void> _previewPdf(Uint8List pdf, String title) async {
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: PdfPreview(
            build: (_) => pdf,
            allowPrinting: true,
            allowSharing: true,
            canChangePageFormat: false,
            canChangeOrientation: false,
          ),
        ),
      ),
    );
  }

  Future<void> _showPdf(String kind, Map<String, dynamic> d) async {
    Uint8List? previousReport;
    try {
      final selections = _data['templates'] is Map
          ? _data['templates'] as Map
          : {};
      final index = (selections[kind] as num?)?.toInt() ?? -1;
      final school = _data['school'] is Map ? _data['school'] as Map : {};
      final data = {
        'schoolName': school['schoolName'] ?? school['name'] ?? _s.schoolName,
        ...d,
      };
      final reportKey =
          'report:${d['id'] ?? d['reportCardId'] ?? d['examName'] ?? 'current'}';
      final reportVersion = sha256
          .convert(utf8.encode(jsonEncode([index, school, d])))
          .toString();
      if (kind == 'reportCard') {
        previousReport = await _s.cachedPdf(reportKey);
        if (previousReport != null &&
            _s.cachedPdfVersion(reportKey) == reportVersion) {
          await _previewPdf(previousReport, 'Report card');
          return;
        }
      }
      Future<Uint8List?> asset(String kind) async {
        final r = await _s.schoolCall('mobile_asset', {'kind': kind});
        return r['available'] == true
            ? base64Decode(r['base64'].toString())
            : null;
      }

      final logo = await asset('logo');
      final pdf = await renderSchoolDocument(
        kind: kind,
        template: index,
        data: data,
        qr: _s.link!.rawQr,
        logo: logo,
      );
      if (kind == 'reportCard') {
        await _s.cachePdf(
          reportKey,
          reportVersion,
          pdf,
          expectedHash: sha256.convert(pdf).toString(),
        );
      }
      if (mounted)
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => Scaffold(
              appBar: AppBar(
                title: Text(
                  kind == 'reportCard' ? 'Report card' : 'School ID card',
                ),
              ),
              body: PdfPreview(
                build: (_) => pdf,
                allowPrinting: true,
                allowSharing: true,
                canChangePageFormat: false,
                canChangeOrientation: false,
              ),
            ),
          ),
        );
    } catch (e) {
      if (previousReport != null &&
          e is! SchoolAccessDenied &&
          _s.cachedAccessAllowed) {
        await _previewPdf(previousReport, 'Report card • Saved copy');
        return;
      }
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _update({Map<String, dynamic>? update}) async {
    if (_busy) return;
    await _installMobileAndroidUpdate(
      context,
      update: update,
      onBusy: (busy) {
        if (mounted) {
          setState(() {
            _busy = busy;
            if (busy) _error = null;
          });
        }
      },
    );
  }

  Widget _home() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading('Hello, ${_s.person['name'] ?? 'Student'}', _s.schoolName),
      _card(
        Row(
          children: [
            const Icon(
              Icons.verified_user_outlined,
              color: Colors.tealAccent,
              size: 35,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _s.person['class']?.toString() ??
                        _s.person['designation']?.toString() ??
                        'School member',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    _teacher
                        ? 'Teacher ID: ${_s.person['teacherId'] ?? _s.person['personId'] ?? _s.person['id'] ?? '—'}'
                        : _staff
                            ? 'Employee ID: ${_s.person['employeeId'] ?? _s.person['staffId'] ?? _s.person['personId'] ?? _s.person['id'] ?? '—'}'
                            : 'Roll: ${_s.person['rollNo'] ?? '—'}',
                    style: const TextStyle(color: Colors.white54),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      _card(ListTile(
        leading: const Icon(Icons.badge_outlined),
        title: const Text('My ID Card'),
        onTap: () => _openMobileSection('My ID Card', MobileCurrentIdCard(session: _s)),
      )),
      _card(ListTile(
        leading: const Icon(Icons.calendar_month),
        title: Text(_s.link?.role == 'student' ? 'School Calendar & Leave' : 'School Calendar'),
        onTap: () => _openMobileSection('School Calendar', _calendar()),
      )),
      const SizedBox(height: 8),
      const Text(
        'School notices',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 14),
      if (_schoolNotices.isEmpty)
        _card(const Text('No notices from your school yet.')),
      ..._schoolNotices.map(
        (n) => _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                n['title']?.toString() ?? 'School notice',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                n['description']?.toString() ?? n['message']?.toString() ?? '',
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(noticeDateLabel(n), style: Theme.of(context).textTheme.bodySmall),
              ),
              if (noticeEditLabel(n) case final String edited)
                Text(edited, style: Theme.of(context).textTheme.bodySmall),
              if (n['category'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    n['category'].toString(),
                    style: const TextStyle(
                      color: Colors.tealAccent,
                      fontSize: 11,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );
  Widget _studentLeavePanel() {
    final leaveRequests=_list(_s.dashboard['leaveRequests']);
    return _card(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[
        const Expanded(child:Text('Student leave requests',style:TextStyle(fontWeight:FontWeight.bold))),
        TextButton.icon(onPressed:_busy?null:_requestStudentLeave,icon:const Icon(Icons.event_available),label:const Text('Apply')),
      ]),
      if(leaveRequests.isEmpty) const Text('No leave requests submitted.')
      else for(final leave in leaveRequests.take(5)) ListTile(contentPadding:EdgeInsets.zero,
        title:Text('${leave['startDate']} – ${leave['endDate']}'),
        subtitle:Text(leave['reason']?.toString()??''),
        trailing:Text(leave['status']?.toString().toUpperCase()??'PENDING')),
    ]));
  }
  Future<void> _requestStudentLeave() async {
    if (_s.link?.role != 'student' || _busy) return;
    final today = attendanceIndiaTime(DateTime.now());
    final first = DateTime(today.year,today.month,today.day);
    final range = await showDateRangePicker(
      context:context, firstDate:first, lastDate:first.add(const Duration(days:90)),
      helpText:'Select student leave dates',
    );
    if (range == null || !mounted) return;
    final controller = TextEditingController();
    final reason = await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Student leave request'),
      content:TextField(controller:controller,minLines:3,maxLines:5,maxLength:500,
        decoration:const InputDecoration(labelText:'Reason (minimum 5 characters)')),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),
          child:const Text('Submit request')),
      ],
    ));
    controller.dispose();
    if (reason == null || !mounted) return;
    if (reason.length < 5 || reason.length > 500) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Enter a reason between 5 and 500 characters.')));
      return;
    }
    setState(()=>_busy=true);
    try {
      final requestId=base64UrlEncode(List.generate(24,(_)=>Random.secure().nextInt(256))).replaceAll('=','');
      await _s.schoolCall('mobile_leave_request',{
        'startDate':_day(range.start),'endDate':_day(range.end),
        'reason':reason,'requestId':requestId,
      });
      if (!mounted) return;
      await _load(afterSignal:true);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Leave request submitted. Waiting for school approval.')));
    } catch(e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text(e.toString().replaceFirst('Bad state: ',''))));
    } finally {
      if (mounted) setState(()=>_busy=false);
    }
  }

  Widget _attendancePage() {
    final today = attendanceIndiaTime(DateTime.now());
    final lockReason = _s.attendanceLockFor('entry');
    final exitLock = _s.attendanceLockFor('exit');
    final monthCalendar = _s.attendanceCalendarForMonth(_monthKey);
    final closed = monthCalendar?['closedWeekdays'];
    final overrides = monthCalendar?['overrides'];
    final calendarKnown = closed is List && overrides is Map;
    final todayKey = _day(today);
    final workingDays = <String>{};
    if (closed is List && overrides is Map) {
      for (var d = DateTime.utc(_month.year, _month.month);
          d.month == _month.month && _day(d).compareTo(todayKey) <= 0;
          d = d.add(const Duration(days: 1))) {
        final key = _day(d);
        final override = overrides[key];
        if (override is bool ? override : !closed.contains(d.weekday % 7)) {
          workingDays.add(key);
        }
      }
    }
    final leaveRequests = _list(_s.dashboard['leaveRequests']);
    final approvedLeaveDays = <String>{};
    for (final leave in leaveRequests.where((r)=>r['status']=='approved')) {
      final from=DateTime.tryParse(leave['startDate']?.toString() ?? '');
      final to=DateTime.tryParse(leave['endDate']?.toString() ?? '');
      if(from==null||to==null||to.isBefore(from))continue;
      for(var day=DateTime(from.year,from.month,from.day);!day.isAfter(to);day=day.add(const Duration(days:1))){
        final key=_day(day);
        if(key.startsWith('$_monthKey-')&&key.compareTo(todayKey)<=0)approvedLeaveDays.add(key);
      }
    }
    final recordedDays = _attendance
        .where((r) => ((r['checkIn'] is num && (r['checkIn'] as num) > 0) ||
            (r['entryCapturedAt'] is num && (r['entryCapturedAt'] as num) > 0)) &&
          r['date'] is String && (r['date'] as String).startsWith('$_monthKey-') &&
          (r['date'] as String).compareTo(todayKey) <= 0)
        .map((r) => r['date'] as String).toSet();
    workingDays.removeAll(approvedLeaveDays.difference(recordedDays));
    final working = workingDays.length, present = recordedDays.length;
    final onWorkingDays = recordedDays.intersection(workingDays).length;
    final halfDayDays = _attendance.where((r)=>r['halfDayVerified']==true&&r['halfDayDecision']=='approved'&&r['date'] is String&&(r['date'] as String).startsWith('$_monthKey-')&&(r['date'] as String).compareTo(todayKey)<=0).map((r)=>r['date'] as String).toSet();
    final halfDayCredit = halfDayDays.intersection(workingDays).length * 0.5;
    final attendanceCredit = onWorkingDays - halfDayCredit;
    final verifiedAbsentDays = _attendance.where((r)=>r['verifiedAbsent']==true&&r['date'] is String&&(r['date'] as String).startsWith('$_monthKey-')&&(r['date'] as String).compareTo(todayKey)<=0).map((r)=>r['date'] as String).toSet().length;
    final policy = _s.dashboard['attendanceStatus'];
    final schoolOpen = policy is Map && policy['day'] == todayKey && policy['open'] is bool
        ? policy['open'] as bool : _open(today);
    String time(dynamic n) {
      if (n is! num) return '—';
      final d = attendanceIndiaTime(DateTime.fromMillisecondsSinceEpoch(n.toInt()));
      return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} IST';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('Attendance', 'Your school day at a glance'),
        if (_s.attendancePending > 0)
          _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_s.attendancePending} saved capture(s) awaiting school confirmation. Do not submit again.'),
            if (_s.attendanceAccepted > 0)
              Text('${_s.attendanceAccepted} accepted by server; final confirmation pending.'),
          ])),
        if (_s.attendanceFailure.isNotEmpty)
          _card(Text(_s.attendanceFailure)),
        _card(Container(
          decoration:BoxDecoration(
            borderRadius:BorderRadius.circular(16),
            gradient:LinearGradient(colors:[
              Colors.teal.withValues(alpha:0.22),
              Theme.of(context).colorScheme.surface.withValues(alpha:0.9),
            ]),
          ),
          padding:const EdgeInsets.all(14),
          child:Row(children:[
            Icon(
              policy is Map && policy['verifiedAbsent']==true ? Icons.event_busy :
              policy is Map && policy['recorded']==true ? Icons.verified :
              _s.attendancePending>0 ? Icons.cloud_upload_outlined : Icons.fingerprint,
              size:32,color:Colors.tealAccent),
            const SizedBox(width:12),
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const Text("Today's attendance",style:TextStyle(fontWeight:FontWeight.bold)),
              Text(
                policy is Map && policy['verifiedAbsent']==true ? 'Verified absent by school' :
                policy is Map && policy['recorded']==true ? 'Attendance captured for today' :
                _s.attendancePending>0 ? 'Saved locally • confirmation pending' :
                schoolOpen ? 'Ready for secure check-in' : 'School closed',
              ),
            ])),
          ]),
        )),
        if (_history.error != null)
          _card(const Text('Attendance history could not refresh. Previously confirmed records are retained.')),
        if (!_history.ready && _history.error == null)
          const LinearProgressIndicator(),
        Row(
          children: [
            IconButton(
              onPressed: () {
                setState(
                  () => _month = DateTime(_month.year, _month.month - 1),
                );
                _loadAttendance();
              },
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                _monthKey,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            IconButton(
              onPressed:
                  _month.year == today.year && _month.month == today.month
                  ? null
                  : () {
                      setState(
                        () => _month = DateTime(_month.year, _month.month + 1),
                      );
                      _loadAttendance();
                    },
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _card(
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Column(
                children: [
                  Text(
                    _history.ready ? '$present' : '—',
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Text('Recorded days'),
                ],
              ),
              Column(
                children: [
                  Text(
                    calendarKnown ? '$working' : '—',
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Text('School days'),
                ],
              ),
              Column(
                children: [
                  Text(
                    !_history.ready || !calendarKnown || working == 0
                        ? '—'
                        : '${(attendanceCredit / working * 100).toStringAsFixed(0)}%',
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                      color: Colors.tealAccent,
                    ),
                  ),
                  const Text('Recorded %'),
                ],
              ),
            ],
          ),
        ),
        if (!calendarKnown)
          _card(const Text('School calendar for this month is not confirmed. Percentage is unavailable.')),
        if (verifiedAbsentDays > 0)
          _card(Text('Verified absent: $verifiedAbsentDays day(s). Contact the school administrator if this needs correction.')),
        if (halfDayDays.isNotEmpty)
          _card(Text('Admin-approved half days: ${halfDayDays.length}. Each contributes 50% attendance credit.')),
        const Text('Missing records do not confirm absence.', style: TextStyle(fontSize: 12)),
        const SizedBox(height: 12),
        if (_s.attendanceScheduleLabel.isNotEmpty)
          _card(Row(children: [
            const Icon(Icons.schedule, color: Colors.tealAccent),
            const SizedBox(width: 12),
            Expanded(child: Text(_s.attendanceScheduleLabel)),
          ])),
        if (!schoolOpen)
          _card(const Text('School is closed today. Attendance is disabled.'))
        else ...[
          if (lockReason.isNotEmpty) _card(Text(lockReason)),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _busy || lockReason.isNotEmpty
                      ? null
                      : () => _markAttendance('entry'),
                  icon: const Icon(Icons.login),
                  label: const Text('Check in'),
                ),
              ),
              const SizedBox(width: 12),
              if (_s.studentCheckoutEnabled) Expanded(
                child: FilledButton.icon(
                  onPressed: _busy || exitLock.isNotEmpty
                      ? null
                      : () => _markAttendance('exit'),
                  icon: const Icon(Icons.logout),
                  label: const Text('Check out'),
                ),
              ),
            ],
          ),
          if (_s.studentCheckoutEnabled && exitLock.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(exitLock, style: const TextStyle(fontSize: 12)),
            ),
          const SizedBox(height: 18),
        ],
        ..._attendance.map(
          (r) => _card(
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r['date'].toString()),
                      if(r['verifiedAbsent']==true) const Text('Verified absent by school',style:TextStyle(color:Colors.orangeAccent,fontSize:12))
                      else if(r['halfDayVerified']==true&&r['halfDayDecision']=='approved') const Text('Admin-approved half day • 50% credit',style:TextStyle(color:Colors.tealAccent,fontSize:12))
                      else if(r['lateArrival']==true) const Text('Late arrival',style:TextStyle(color:Colors.orangeAccent,fontSize:12)),
                      if (r['captureTimeSource'] == 'DEVICE_REPORTED')
                        const Text(
                          'Attendance time',
                          style: TextStyle(fontSize: 12),
                        ),
                    ],
                  ),
                ),
                Text(
                  '${time(r['entryCapturedAt'] ?? r['checkIn'])} → ${time(r['exitCapturedAt'] ?? r['checkOut'])}',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _studentAttendanceStatus(Map<String, dynamic>? row) {
    if (row == null) return 'Not published';
    final status = (row['attendanceStatus'] ?? row['status'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (status == 'present') return 'Present';
    if (status == 'absent' || row['verifiedAbsent'] == true) return 'Absent';
    if (status == 'leave') return 'Leave';
    if (row['checkIn'] is num && (row['checkIn'] as num) > 0) return 'Present';
    return 'Not published';
  }

  Widget _studentAttendancePage() {
    final today = attendanceIndiaTime(DateTime.now());
    final todayKey = _day(today);
    Map<String, dynamic>? todayRow;
    for (final row in _attendance) {
      if (row['date'] == todayKey) {
        todayRow = row;
        break;
      }
    }
    final todayStatus = _studentAttendanceStatus(todayRow);
    final monthCounts = MobileAttendanceCounts.fromRows(_attendance, throughDay: todayKey);
    final summaryMap = _attendanceSummary?['summary'];
    final overallCounts = summaryMap is Map
        ? MobileAttendanceCounts.fromMap(summaryMap)
        : const MobileAttendanceCounts(present: 0, absent: 0, leave: 0);
    final workingDays = overallCounts.workingDays;
    final percentage = workingDays == 0 ? 0.0 : overallCounts.present * 100 / workingDays;
    final rows = List<Map<String, dynamic>>.from(_attendance)
      ..sort((a, b) => (b['date']?.toString() ?? '').compareTo(a['date']?.toString() ?? ''));
    const monthNames = ['January','February','March','April','May','June','July','August','September','October','November','December'];

    Widget metric(String label, int value, Color color) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .13),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: color.withValues(alpha: .55)),
        ),
        child: Column(children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
          const SizedBox(height: 5),
          Text('$value', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800, color: color)),
        ]),
      ),
    );

    Widget monthPicker() => _card(Row(children: [
      IconButton(
        tooltip: 'Previous month',
        onPressed: () {
          setState(() => _month = DateTime(_month.year, _month.month - 1));
          unawaited(_loadAttendance());
        },
        icon: const Icon(Icons.chevron_left),
      ),
      Expanded(child: Text('${monthNames[_month.month - 1]} ${_month.year}',
        textAlign: TextAlign.center,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
      IconButton(
        tooltip: 'Next month',
        onPressed: _month.year == today.year && _month.month == today.month
            ? null
            : () {
                setState(() => _month = DateTime(_month.year, _month.month + 1));
                unawaited(_loadAttendance());
              },
        icon: const Icon(Icons.chevron_right),
      ),
    ]));

    final statusColor = todayStatus == 'Present'
        ? const Color(0xFF00E676)
        : todayStatus == 'Absent'
            ? const Color(0xFFFF637C)
            : todayStatus == 'Leave'
                ? const Color(0xFFFFC857)
                : const Color(0xFF50D9D0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('Attendance', 'Your daily, monthly and overall record'),
        _card(Row(children: [
          const Icon(Icons.calendar_month_rounded, color: Color(0xFF55E7D4), size: 30),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text("Today's Attendance", style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(todayStatus, style: TextStyle(color: statusColor, fontSize: 22, fontWeight: FontWeight.w800)),
          ])),
          Text('${today.day.toString().padLeft(2, '0')}/${today.month.toString().padLeft(2, '0')}/${today.year}',
            style: const TextStyle(color: Colors.white60, fontSize: 12)),
        ])),
        _card(Wrap(spacing: 8, children: [
          ChoiceChip(label: const Text('Overview'), selected: _studentAttendanceTab == 0,
            onSelected: (_) => setState(() => _studentAttendanceTab = 0)),
          ChoiceChip(label: const Text('Monthly'), selected: _studentAttendanceTab == 1,
            onSelected: (_) => setState(() => _studentAttendanceTab = 1)),
          ChoiceChip(label: const Text('Daily Record'), selected: _studentAttendanceTab == 2,
            onSelected: (_) => setState(() => _studentAttendanceTab = 2)),
        ])),
        if (_studentAttendanceTab == 0) ...[
          _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text("This Month's Attendance", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            const SizedBox(height: 13),
            Row(children: [
              metric('Present', monthCounts.present, const Color(0xFF00E676)),
              const SizedBox(width: 8),
              metric('Absent', monthCounts.absent, const Color(0xFFFF637C)),
              const SizedBox(width: 8),
              metric('Leave', monthCounts.leave, const Color(0xFFFFC857)),
            ]),
            const SizedBox(height: 9),
            Text('Recorded days: ${monthCounts.total}', style: const TextStyle(color: Colors.white60, fontSize: 12)),
          ])),
          _card(Row(children: [
            SizedBox(width: 82, height: 82, child: CircularProgressIndicator(
              value: workingDays == 0 ? 0 : percentage / 100,
              strokeWidth: 8,
              backgroundColor: const Color(0x553B7775),
              color: const Color(0xFF00E6B8),
            )),
            const SizedBox(width: 17),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Overall Attendance', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(
                _attendanceSummaryLoading && _attendanceSummary == null
                    ? 'Calculating…'
                    : workingDays == 0 ? 'Not available yet' : '${percentage.toStringAsFixed(1)}%',
                style: const TextStyle(color: Color(0xFF00E676), fontSize: 24, fontWeight: FontWeight.w800),
              ),
              Text('Present ${overallCounts.present} / $workingDays working days',
                style: const TextStyle(color: Colors.white60, fontSize: 12)),
              Text('Total recorded: ${overallCounts.total}',
                style: const TextStyle(color: Colors.white60, fontSize: 12)),
            ])),
          ])),
          if (_attendanceSummaryError != null)
            _card(const Text('Overall summary could not refresh. Monthly records remain available.')),
          monthPicker(),
          if (rows.isEmpty)
            _card(const Text('No attendance records have been published for this month yet.'))
          else
            for (final row in rows.take(5))
              _card(ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _studentAttendanceStatus(row) == 'Present' ? Icons.check_circle :
                  _studentAttendanceStatus(row) == 'Absent' ? Icons.cancel :
                  _studentAttendanceStatus(row) == 'Leave' ? Icons.event_busy : Icons.hourglass_empty,
                  color: _studentAttendanceStatus(row) == 'Present' ? const Color(0xFF00E676) :
                    _studentAttendanceStatus(row) == 'Absent' ? const Color(0xFFFF637C) : const Color(0xFFFFC857),
                ),
                title: Text(row['date']?.toString() ?? '—'),
                trailing: Text(_studentAttendanceStatus(row), style: const TextStyle(fontWeight: FontWeight.bold)),
              )),
        ] else if (_studentAttendanceTab == 1) ...[
          monthPicker(),
          _card(Row(children: [
            metric('Present', monthCounts.present, const Color(0xFF00E676)),
            const SizedBox(width: 8),
            metric('Absent', monthCounts.absent, const Color(0xFFFF637C)),
            const SizedBox(width: 8),
            metric('Leave', monthCounts.leave, const Color(0xFFFFC857)),
          ])),
          if (_history.error != null)
            _card(const Text('Could not refresh this month. Last verified records are retained.')),
          if (!_history.ready && _history.error == null)
            const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
          if (rows.isEmpty)
            _card(const Text('No attendance records are available for this month.'))
          else
            for (final row in rows)
              _card(ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_note, color: Color(0xFF55E7D4)),
                title: Text(row['date']?.toString() ?? '—'),
                subtitle: const Text('Verified class attendance record'),
                trailing: Text(_studentAttendanceStatus(row)),
              )),
        ] else ...[
          monthPicker(),
          if (rows.isEmpty)
            _card(const Text('Daily records will appear after the class teacher submits attendance.'))
          else
            for (final row in rows)
              _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(row['date']?.toString() ?? '—', style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 7),
                Row(children: [
                  const Icon(Icons.verified_outlined, color: Color(0xFF55E7D4)),
                  const SizedBox(width: 8),
                  Text(_studentAttendanceStatus(row), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  if (row['markedByName'] != null)
                    Text('By ${row['markedByName']}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                ]),
              ])),
        ],
        const SizedBox(height: 14),
      ],
    );
  }

  Widget _documents() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading('My school documents', 'Your digital student wallet'),
      const SizedBox(height: 12),
      const Row(children: [
        Icon(Icons.verified_user_outlined, color: Colors.tealAccent),
        SizedBox(width: 10),
        Text('School-verified ID card',
          style: TextStyle(fontWeight: FontWeight.bold)),
      ]),
      _card(MobileCurrentIdCard(session: _s)),
      const SizedBox(height: 10),
      const Row(children: [
        Icon(Icons.auto_stories_outlined, color: Colors.tealAccent),
        SizedBox(width: 10),
        Text('Marksheets & results',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ]),
      const SizedBox(height: 12),
      if (_list(_data['examinations']).isNotEmpty)
        const Text('Published examinations', style: TextStyle(color: Colors.white70)),
      for (final exam in _list(_data['examinations']))
        _card(Row(children: [
          const CircleAvatar(
            backgroundColor: Color(0x2239DBB2),
            child: Icon(Icons.assignment_turned_in_outlined, color: Colors.tealAccent)),
          const SizedBox(width: 14),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${exam['examName'] ?? exam['name'] ?? exam['id']}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              Text('Session ${exam['academicSession'] ?? '—'}',
                style: const TextStyle(color: Colors.white60,fontSize: 12)),
            ],
          )),
        ])),
      if (_list(_data['reportCards']).isEmpty)
        _card(const Text('Your school has not published a report card yet.')),
      ..._list(_data['reportCards']).map(
        (r) => _card(
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.workspace_premium_outlined, color: Colors.tealAccent),
            title: Text(r['examName']?.toString() ?? 'Exam'),
            subtitle: Text(
              '${r['result'] ?? 'Pending'} • ${r['percentage'] ?? 0}%',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showPdf('reportCard', r),
          ),
        ),
      ),
      const SizedBox(height: 14),
      const Text(
        'Certificates & other documents',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 12),
      if (_list(_data['documents']).isEmpty)
        _card(
          const Text('Documents published by your school will appear here.'),
        ),
      for (final document in _list(_data['documents']))
        _card(
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text(
              document['documentName']?.toString() ?? 'School document',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openSchoolDocument(document),
          ),
        ),
    ],
  );
  Future<void> _openFeeReceipt(Map<String, dynamic> payment) async {
    final documentId = payment['receiptDocumentId']?.toString() ?? '';
    if (documentId.isEmpty) return;
    final active = _s.link;
    try {
      final bytes = await _s.publishedAtomicFinancialDocument('receipt', documentId);
      if (!mounted || !identical(active, _s.link)) return;
      if (bytes == null) throw StateError('This fee receipt is not available for this school yet.');
      await _previewPdf(bytes, 'Fee receipt ${payment['receiptNo'] ?? ''}');
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Fee receipt is not available yet. Refresh and try again.')),
      );
    }
  }

  Widget _fees() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading('Fees', 'Your school fee ledger and payment history'),
      if (_list(_data['fees']).isEmpty)
        _card(const Text('Your school has not published a fee ledger yet.')),
      ..._list(_data['fees']).map((f) {
        final due =
            double.tryParse(
              (f['remainingAmount'] ??
                      f['balance'] ??
                      f['dueAmount'] ??
                      ((double.tryParse(
                                '${f['expectedAmount'] ?? f['totalAmount']}',
                              ) ??
                              0) -
                          (double.tryParse(
                                '${f['totalPaid'] ?? f['paidAmount']}',
                              ) ??
                              0)))
                  .toString(),
            ) ??
            0;
        return _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    due <= 0
                        ? Icons.check_circle_outline
                        : Icons.pending_outlined,
                    color: due <= 0 ? Colors.tealAccent : Colors.orangeAccent,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    due <= 0 ? 'Fees cleared' : 'Fees pending',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (f['month'] != null) Text('Month: ${f['month']}'),
              Text('Balance: INR ${due.toStringAsFixed(2)}'),
              Text(
                'Paid: INR ${f['totalPaid'] ?? f['paidAmount'] ?? 0}',
                style: const TextStyle(color: Colors.white54),
              ),
            ],
          ),
        );
      }),
      for (final structure in _list(_data['feeStructures']))
        if (structure['fees'] is Map)
          _card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Fee Structure • ${structure['academicSession'] ?? 'Legacy'}',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                for (final head in (structure['fees'] as Map).entries)
                  Text('${head.key}: INR ${head.value}'),
              ],
            ),
          ),
      const SizedBox(height: 8),
      const Text(
        'Payments',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      ..._list(_data['payments']).map((p) {
        final receiptId = p['receiptDocumentId']?.toString() ?? '';
        return _card(ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('INR ${p['installmentAmount'] ?? p['paidAmount'] ?? p['amount'] ?? p['totalAmount'] ?? p['totalPaid'] ?? 0}'),
          subtitle: Text('${p['dateText'] ?? p['date'] ?? ''} • ${p['receiptNo'] ?? ''}'),
          trailing: receiptId.isEmpty ? null : const Icon(Icons.picture_as_pdf_outlined, color: Color(0xFF55E7D4)),
          onTap: receiptId.isEmpty ? null : () => _openFeeReceipt(p),
        ));
      }),
    ],
  );
  Future<void> _createMobileNotice() async {
    if (!_teacher || _s.classAttendanceAssignments.isEmpty) return;
    final assignments = _s.classAttendanceAssignments;
    final titleController = TextEditingController();
    final messageController = TextEditingController();
    var selectedClass = assignments.first['classId']?.toString() ?? '';
    var audience = 'class';
    bool canPublishWholeSchool() {
      final selected = assignments.where((a) => a['classId']?.toString() == selectedClass);
      return selected.isNotEmpty && selected.first['kind'] == 'permanent';
    }
    final submitted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Publish Notice'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: titleController, maxLength: 100, decoration: const InputDecoration(labelText: 'Notice title')),
            const SizedBox(height: 10),
            TextField(controller: messageController, minLines: 3, maxLines: 6, maxLength: 1200,
              decoration: const InputDecoration(labelText: 'Notice message')),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: selectedClass,
              decoration: const InputDecoration(labelText: 'Assigned class'),
              items: assignments.map((a) {
                final id = a['classId']?.toString() ?? '';
                return DropdownMenuItem(value: id, child: Text('Class $id'));
              }).toList(),
              onChanged: (value) => setDialogState(() {
                selectedClass = value ?? selectedClass;
                if (!canPublishWholeSchool()) audience = 'class';
              }),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey(canPublishWholeSchool()),
              value: audience,
              decoration: const InputDecoration(labelText: 'Notice audience'),
              items: [
                const DropdownMenuItem(value: 'class', child: Text('My assigned class only')),
                if (canPublishWholeSchool()) const DropdownMenuItem(value: 'school', child: Text('Whole school')),
              ],
              onChanged: (value) => setDialogState(() => audience = value ?? 'class'),
            ),
            const SizedBox(height: 8),
            const Text('Proxy assignment can publish only to its assigned class.', style: TextStyle(color: Colors.white60, fontSize: 11)),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () {
              if (titleController.text.trim().length < 3 || messageController.text.trim().length < 5 || selectedClass.isEmpty) return;
              Navigator.pop(dialogContext, true);
            }, child: const Text('Publish')),
          ],
        ),
      ),
    );
    final title = titleController.text.trim(), message = messageController.text.trim();
    titleController.dispose();
    messageController.dispose();
    if (submitted != true || !mounted) return;
    try {
      await _s.publishMobileNotice(title: title, description: message, audience: audience, classId: selectedClass);
      await _load(afterSignal: true);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Notice published successfully.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Notice could not be published: $error')));
    }
  }

  List<Map<String, dynamic>> get _schoolNotices => sortedNoticeRows([
    ..._list(_data['notices']),
    ..._list(_data['mobileNotices']),
  ]);

  Widget _noticesPage() {
    final notices = _schoolNotices;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('School Notices', 'Announcements from your school'),
        if (_teacher && _s.classAttendanceAssignments.isNotEmpty)
          _card(SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: _createMobileNotice, icon: const Icon(Icons.edit_notifications_outlined), label: const Text('Publish Notice')))),
        if (notices.isEmpty) _card(const Text('No notices have been published yet.')),
        for (final notice in notices)
          _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(notice['title']?.toString() ?? 'School notice',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(notice['description']?.toString() ?? notice['message']?.toString() ?? notice['body']?.toString() ?? ''),
            const SizedBox(height: 8),
            Text(noticeDateLabel(notice), style: const TextStyle(color: Colors.white54, fontSize: 11)),
          ])),
      ],
    );
  }

  Widget _teacherStudentsPage() {
    final assignments = _s.classAttendanceAssignments;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('My Students', 'Only your currently assigned class is available'),
        if (assignments.isEmpty)
          _card(const Text('No permanent or proxy class has been assigned to you today.')),
        if (assignments.isNotEmpty)
          _card(TeacherClassAttendanceSection(session: _s)),
      ],
    );
  }

  Future<void> _openMobileSection(String title, Widget content) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LiquidGlassBackdrop(
        saarthiMobile: true,
        child: Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(child: ListView(
            padding: const EdgeInsets.all(20),
            children: [content],
          )),
        ),
      ),
    ));
  }

  Widget _examRoutine() {
    String classKey(Object? value) {
      final label = (value ?? '').toString().trim().toUpperCase()
          .replaceFirst(RegExp(r'^CLASS\s*'), '');
      const roman = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X', 'XI', 'XII'];
      final index = roman.indexOf(label);
      if (index >= 0) return '${index + 1}';
      return RegExp(r'^(?:[1-9]|1[0-2])$').hasMatch(label) ? label : '';
    }
    final studentClass = classKey(_s.person['class']);
    final exams = _list(_data['examinations']).where((exam) =>
      studentClass.isNotEmpty && classKey(exam['studentClass'] ?? exam['class']) == studentClass
    ).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _heading('Exam Routine', 'Only examinations for your class'),
      if (exams.isEmpty) _card(const Text('Your class has no published examination details yet.')),
      for (final exam in exams)
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(exam['examName']?.toString() ?? exam['name']?.toString() ?? 'Examination',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          Text('Session ${exam['academicSession'] ?? '—'}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 8),
          if ((exam['routine'] ?? exam['schedule'] ?? exam['timetable']) is List)
            for (final item in ((exam['routine'] ?? exam['schedule'] ?? exam['timetable']) as List).whereType<Map>())
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_note, color: Color(0xFF55E7D4)),
                title: Text(item['subject']?.toString() ?? item['subjectName']?.toString() ?? 'Subject'),
                subtitle: Text('${item['date'] ?? item['examDate'] ?? 'Date not published'} • ${item['time'] ?? item['startTime'] ?? 'Time not published'}'),
              )
          else if (exam['subjects'] is List && (exam['subjects'] as List).isNotEmpty)
            for (final subject in exam['subjects'] as List)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.menu_book_outlined, color: Color(0xFF55E7D4)),
                title: Text(subject is Map ? (subject['subject'] ?? subject['name'] ?? 'Subject').toString() : subject.toString()),
                subtitle: const Text('Exam date and time have not been published yet.'),
              )
          else
            const Text('Subject-wise details have not been published yet.', style: TextStyle(color: Colors.white60, fontSize: 12)),
        ])),
    ]);
  }

  Future<void> _saveStudentMobileNumber() async {
    if (_profileSaving) return;
    final number = _profileMobileController.text.trim();
    if (!RegExp(r'^[6-9][0-9]{9}$').hasMatch(number)) {
      setState(() => _profileMessage = 'Enter a valid 10-digit Indian mobile number.');
      return;
    }
    final active = _s.link;
    final now = DateTime.now();
    final monthKey =
        'vs_num_edits_${active?.schoolId ?? 'local'}_${active?.personId ?? 'user'}_${now.year}-${now.month.toString().padLeft(2, '0')}';
    const secure = FlutterSecureStorage();
    final usedCount = int.tryParse((await secure.read(key: monthKey)) ?? '0') ?? 0;
    if (usedCount >= 3) {
      if (mounted) {
        setState(() => _profileMessage =
            'Monthly limit reached (3/3 mobile number changes used this month).');
      }
      return;
    }
    setState(() {
      _profileSaving = true;
      _profileMessage = null;
    });
    try {
      if (_teacher || _staff) {
        await _s.schoolCall('mobile_profile_update', {
          'mobile': number,
          'phone': number,
          'contact': number,
        });
      } else {
        await _s.updateStudentMobileNumber(number);
      }
      await secure.write(key: monthKey, value: '${usedCount + 1}');
      if (mounted && identical(active, _s.link)) {
        final left = 3 - (usedCount + 1);
        setState(() => _profileMessage =
            'Mobile number updated ($left/3 changes left this month).');
      }
    } catch (_) {
      if (mounted && identical(active, _s.link)) {
        setState(() => _profileMessage = 'Could not confirm the update. Refresh and try again.');
      }
    } finally {
      if (mounted) setState(() => _profileSaving = false);
    }
  }

  Widget _fbProfileRow(IconData icon, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Icon(icon, size: 18, color: const Color(0xFF55E7D4)),
            const SizedBox(width: 10),
            Text('$label: ', style: const TextStyle(color: Colors.white60, fontSize: 13)),
            Expanded(
              child: Text(
                value.isEmpty ? '—' : value,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );

  Widget _studentProfilePage() {
    final person = _s.person;
    final isStudent = !_teacher && !_staff;
    final name = person['name']?.toString() ??
        (isStudent ? 'Student' : _teacher ? 'Teacher' : 'Staff');
    final roleLabel = isStudent
        ? 'STUDENT'
        : _teacher
            ? 'TEACHER'
            : (person['designation']?.toString().toUpperCase() ?? 'STAFF');
    final subtitle = isStudent
        ? 'Class ${person['class'] ?? '—'} • Roll ${person['rollNo'] ?? '—'}'
        : (person['designation']?.toString() ??
            person['subject']?.toString() ??
            'School Member');
    final photoUrl = person['photoUrl']?.toString().trim() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // FB-style Cover + Avatar Header
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 92,
                width: double.infinity,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF0A4D45), Color(0xFF0E7C6B), Color(0xFF145277)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                padding: const EdgeInsets.all(14),
                alignment: Alignment.topRight,
                child: Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(roleLabel,
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Transform.translate(
                      offset: const Offset(0, -32),
                      child: CircleAvatar(
                        radius: 36,
                        backgroundColor: const Color(0xFF0B141A),
                        child: CircleAvatar(
                          radius: 33,
                          backgroundColor: const Color(0xFF00D9A5).withValues(alpha: 0.2),
                          backgroundImage: photoUrl.startsWith('http')
                              ? NetworkImage(photoUrl)
                              : null,
                          child: photoUrl.startsWith('http')
                              ? null
                              : Text(
                                  name.isNotEmpty ? name[0].toUpperCase() : 'V',
                                  style: const TextStyle(
                                      fontSize: 26,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF00D9A5)),
                                ),
                        ),
                      ),
                    ),
                    Text(name,
                        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: const TextStyle(color: Color(0xFF65E7C8), fontSize: 13)),
                    const SizedBox(height: 4),
                    Text(_s.schoolName,
                        style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
        ),
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Profile Details',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (isStudent) ...[
            _fbProfileRow(Icons.school_outlined, 'Class & Roll',
                '${person['class'] ?? '—'} • Roll ${person['rollNo'] ?? '—'}'),
            _fbProfileRow(Icons.badge_outlined, 'Student ID',
                '${person['studentUid'] ?? person['id'] ?? '—'}'),
            _fbProfileRow(Icons.family_restroom_outlined, 'Parent / Guardian',
                '${person['parentName'] ?? person['fatherName'] ?? '—'}'),
          ] else ...[
            _fbProfileRow(Icons.work_outline, 'Designation',
                '${person['designation'] ?? (_teacher ? 'Teacher' : 'Staff')}'),
            if ((person['subject']?.toString().trim() ?? '').isNotEmpty)
              _fbProfileRow(Icons.menu_book_outlined, 'Subject',
                  person['subject'].toString()),
            if ((person['qualification']?.toString().trim() ?? '').isNotEmpty)
              _fbProfileRow(Icons.workspace_premium_outlined, 'Qualification',
                  person['qualification'].toString()),
          ],
          _fbProfileRow(Icons.cake_outlined, 'Date of Birth',
              '${person['dob'] ?? person['dateOfBirth'] ?? '—'}'),
          _fbProfileRow(Icons.location_on_outlined, 'Address',
              '${person['address'] ?? person['streetAddress'] ?? '—'}'),
          const Divider(height: 22),
          const Text('Registered Mobile Number (Max 3 edits / month)',
              style: TextStyle(fontSize: 12.5, color: Colors.white70)),
          const SizedBox(height: 8),
          TextField(
            controller: _profileMobileController,
            enabled: !_profileSaving,
            keyboardType: TextInputType.phone,
            maxLength: 10,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Mobile number',
              hintText: '10-digit mobile number',
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _profileSaving ? null : _saveStudentMobileNumber,
              icon: _profileSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_outlined),
              label: Text(_profileSaving ? 'Saving…' : 'Update mobile number'),
            ),
          ),
          if (_profileMessage != null) ...[
            const SizedBox(height: 8),
            Text(_profileMessage!,
                style: const TextStyle(color: Color(0xFF65E7C8), fontSize: 12)),
          ],
        ])),
        if (isStudent) ...[
          _card(ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event_note, color: Color(0xFF55E7D4)),
            title: const Text('Exam Routine'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openMobileSection('Exam Routine', _examRoutine()),
          )),
          _card(ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.receipt_long, color: Color(0xFF55E7D4)),
            title: const Text('Fees & Receipts'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openMobileSection('Fees & Receipts', _fees()),
          )),
        ],
        _card(ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.badge_outlined, color: Color(0xFF55E7D4)),
          title: const Text('Digital ID Card & Documents'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openMobileSection('My Documents', _documents()),
        )),
      ],
    );
  }

  Widget _teacherMorePage() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading('More', 'Your salary and school calendar'),
      _card(ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.account_balance_wallet_outlined, color: Color(0xFF55E7D4)),
        title: const Text('My Salary'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openMobileSection('My Salary', _salary()),
      )),
      _card(ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.calendar_month, color: Color(0xFF55E7D4)),
        title: const Text('School Calendar'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openMobileSection('School Calendar', _calendar()),
      )),
    ],
  );

  Widget _staffMorePage() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading('More', 'School information'),
      _card(ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.calendar_month, color: Color(0xFF55E7D4)),
        title: const Text('School Calendar'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openMobileSection('School Calendar', _calendar()),
      )),
    ],
  );

  Widget _salary() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading('My salary', 'Only your own salary records are shown.'),
      if (_list(_data['salary']).isEmpty)
        _card(
          const Text('Salary details have not been added by your school yet.'),
        ),
      ..._list(_data['salary']).map(
        (r) {
          final netVal = r['amount'] ?? r['netSalary'] ?? r['paidAmount'] ??
              (r['netPaise'] is num ? ((r['netPaise'] as num) / 100).round() : 0);
          final paidPaise = r['paidPaise'] is num ? (r['paidPaise'] as num).toInt() : null;
          final netPaise = r['netPaise'] is num ? (r['netPaise'] as num).toInt() : null;
          final paidText = paidPaise != null && netPaise != null && paidPaise < netPaise
              ? ' • Paid: INR ${(paidPaise / 100).round()} • Balance: INR ${((netPaise - paidPaise) / 100).round()}'
              : '';
          return _card(
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('INR $netVal'),
              subtitle: Text('${r['month'] ?? ''} • ${r['status'] ?? 'Pending'}$paidText'),
            ),
          );
        },
      ),
    ],
  );
  Widget _calendar() => StatefulBuilder(
    builder: (context, setLocalState) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('School calendar', 'Open days, holidays and school closures'),
        if (_s.link?.role == 'student') _studentLeavePanel(),
        _card(
          CalendarDatePicker(
            initialDate: _selectedDay,
            firstDate: DateTime(2020),
            lastDate: DateTime(2100),
            onDateChanged: (d) {
              setState(() => _selectedDay = d);
              setLocalState(() {});
            },
          ),
        ),
        _card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _day(_selectedDay),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                _open(_selectedDay) ? 'School open' : 'School closed',
                style: TextStyle(
                  color: _open(_selectedDay)
                      ? Colors.tealAccent
                      : Colors.orangeAccent,
                ),
              ),
              ..._list(_data['calendar'])
                  .where((d) => (d['date'] ?? d['id']) == _day(_selectedDay))
                  .map((d) => Text(d['reason']?.toString() ?? d['title']?.toString() ?? '')),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final isStudent = !_teacher && !_staff;
    final hasTeacherClass = _teacher && _s.classAttendanceAssignments.isNotEmpty;
    final pages = isStudent
        ? [_home, _studentAttendancePage, _noticesPage, _studentProfilePage]
        : _teacher
            ? hasTeacherClass
                ? [_home, _attendancePage, _teacherStudentsPage, _salary, _noticesPage, _studentProfilePage]
                : [_home, _attendancePage, _salary, _noticesPage, _studentProfilePage]
            : [_home, _attendancePage, _salary, _noticesPage, _studentProfilePage];
    final destinations = isStudent
        ? const [
            NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
            NavigationDestination(icon: Icon(Icons.calendar_month_outlined), label: 'Attendance'),
            NavigationDestination(icon: Icon(Icons.notifications_none), label: 'Notices'),
            NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profile'),
          ]
        : _teacher
            ? hasTeacherClass
                ? const [
                    NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
                    NavigationDestination(icon: Icon(Icons.calendar_month_outlined), label: 'Attendance'),
                    NavigationDestination(icon: Icon(Icons.groups_outlined), label: 'Students'),
                    NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: 'Salary'),
                    NavigationDestination(icon: Icon(Icons.notifications_none), label: 'Notice'),
                    NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profile'),
                  ]
                : const [
                    NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
                    NavigationDestination(icon: Icon(Icons.calendar_month_outlined), label: 'Attendance'),
                    NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: 'Salary'),
                    NavigationDestination(icon: Icon(Icons.notifications_none), label: 'Notice'),
                    NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profile'),
                  ]
            : const [
                NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
                NavigationDestination(icon: Icon(Icons.calendar_month_outlined), label: 'Attendance'),
                NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), label: 'Salary'),
                NavigationDestination(icon: Icon(Icons.notifications_none), label: 'Notice'),
                NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profile'),
              ];
    final noticeIndex = isStudent ? 2 : (_teacher && hasTeacherClass ? 4 : 3);
    if (!_s.loggedIn) {
      return const LiquidGlassBackdrop(saarthiMobile: true, child: SizedBox.expand());
    }
    return LiquidGlassBackdrop(
      saarthiMobile: true,
      child: Scaffold(
      appBar: AppBar(
        title: const VidyaSaarthiBrand(),
        actions: [
          IconButton(
            tooltip: _dashboardRefreshInFlight > 0 ? 'Refreshing school data' : 'Refresh school data',
            onPressed: _dashboardRefreshInFlight > 0 || _blocked ? null : () => unawaited(_load(afterSignal: true)),
            icon: _dashboardRefreshInFlight > 0
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'complaint') _complaint();
              if (v == 'settings') Navigator.push(context, MaterialPageRoute(builder: (_) => MobileSettingsScreen(
                version: SchoolSession.version,
                buildNumber: int.tryParse(const String.fromEnvironment('APP_BUILD', defaultValue: '0')) ?? 0,
                checkUpdate: () => _s.platformCall('updates/latest', {'platform': 'android'}),
                installUpdate: (update) => _update(update: update),
              )));
              if (v == 'logout') {
                showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Sign out?'),
                    content: const Text('You will need to scan your school ID QR again to log back in.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
                    ],
                  ),
                ).then((confirmed) {
                  if (confirmed == true) unawaited(_logout());
                });
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'complaint', child: Text('Report app problem')),
              PopupMenuItem(value: 'settings', child: Text('Settings')),
              PopupMenuItem(value: 'logout', child: Text('Sign out / change school')),
            ],
          ),
        ],
      ),
      body: _blocked
          ? const Center(child: Padding(padding: EdgeInsets.all(28), child: Text(
              'Unable to connect. Please check with your school; its Windows app, connection or licence is unavailable.',
              textAlign: TextAlign.center,
            )))
          : RefreshIndicator(
              onRefresh: () => _load(afterSignal: true),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 16),
                    child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent))),
                  if (_loading && _data.isEmpty) const Padding(padding: EdgeInsets.only(bottom: 12), child: Text('Loading school information…')),
                  pages[_page](),
                ],
              ),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _page,
        onDestinationSelected: (i) {
          setState(() => _page = i);
          if (i == 1) unawaited(_loadAttendance(refreshSummary: true));
          if (i == noticeIndex) unawaited(_load(afterSignal: true));
        },
        destinations: destinations,
      ),
    ),
    );
  }

}

class _ManagementMonitorScreen extends StatefulWidget {
  const _ManagementMonitorScreen();

  @override
  State<_ManagementMonitorScreen> createState() =>
      _ManagementMonitorScreenState();
}

class _ManagementMonitorScreenState extends State<_ManagementMonitorScreen> {
  final _session = ManagementPassSession.instance;
  bool _loading = true;
  bool _attendanceBusy = false;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _data = Map<String, dynamic>.from(_session.monitorData);
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (mounted) setState(() => _loading = true);
    try {
      final fresh = await _session.fetchMonitorData();
      if (!mounted) return;
      setState(() {
        _data = fresh;
        _loading = false;
      });
    } on ManagementPassRevokedException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
      await Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const _SchoolLogin()),
        (_) => false,
      );
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markPrincipalAttendance(String mode) async {
    if (_attendanceBusy) return;
    setState(() => _attendanceBusy = true);
    try {
      final pos = await captureSchoolAttendanceLocation();
      final entry = await _session.submitPrincipalAttendance(
        mode: mode,
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracy: pos.accuracy,
      );
      if (!mounted) return;
      final label = mode == 'exit' ? 'Check-Out' : 'Check-In';
      final dist = entry['distanceMeters'];
      final distNote = dist != null ? ' • ${dist}m from school' : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Principal $label recorded (GPS ±${pos.accuracy.round()}m$distNote).',
          ),
        ),
      );
      setState(() {});
    } on ManagementPassRevokedException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
      await Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const _SchoolLogin()),
        (_) => false,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _attendanceBusy = false);
    }
  }

  Future<void> _logout() async {
    await _session.logout();
    if (!mounted) return;
    await Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const _SchoolLogin()),
      (_) => false,
    );
  }

  Widget _metricTile(String title, String value, IconData icon, Color accent) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: accent.withValues(alpha: 0.18),
            child: Icon(icon, color: accent, size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openManagementProfile(ManagementPass pass) async {
    final mobileCtrl = TextEditingController(
      text: _data['mobile']?.toString() ?? '',
    );
    String? msg;
    bool saving = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0E1B24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            18,
            18,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 76,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF0A4D45), Color(0xFF0E7C6B), Color(0xFF145277)],
                  ),
                ),
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: Colors.black26,
                      child: Text(
                        pass.name.isNotEmpty ? pass.name[0].toUpperCase() : 'M',
                        style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF00D9A5)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(pass.name,
                              style: const TextStyle(
                                  fontSize: 17, fontWeight: FontWeight.w800)),
                          Text(
                              '${pass.designation} • ${_session.schoolName.isNotEmpty ? _session.schoolName : pass.schoolId}',
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.white70)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Text('Registered Mobile Number (Max 3 edits / month)',
                  style: TextStyle(fontSize: 12.5, color: Colors.white70)),
              const SizedBox(height: 8),
              TextField(
                controller: mobileCtrl,
                enabled: !saving,
                keyboardType: TextInputType.phone,
                maxLength: 10,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Mobile number',
                  hintText: '10-digit mobile number',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        final number = mobileCtrl.text.trim();
                        if (!RegExp(r'^[6-9][0-9]{9}$').hasMatch(number)) {
                          setModal(() => msg = 'Enter a valid 10-digit mobile number.');
                          return;
                        }
                        final now = DateTime.now();
                        final monthKey =
                            'vs_num_edits_${pass.schoolId}_${pass.memberId}_${now.year}-${now.month.toString().padLeft(2, '0')}';
                        const secure = FlutterSecureStorage();
                        final used = int.tryParse((await secure.read(key: monthKey)) ?? '0') ?? 0;
                        if (used >= 3) {
                          setModal(() => msg = 'Monthly limit reached (3/3 changes used this month).');
                          return;
                        }
                        setModal(() {
                          saving = true;
                          msg = null;
                        });
                        await secure.write(key: monthKey, value: '${used + 1}');
                        if (mounted) {
                          setState(() => _data['mobile'] = number);
                        }
                        setModal(() {
                          saving = false;
                          msg = 'Mobile number updated (${3 - (used + 1)}/3 left this month).';
                        });
                      },
                icon: const Icon(Icons.save_outlined),
                label: Text(saving ? 'Saving…' : 'Update mobile number'),
              ),
              if (msg != null) ...[
                const SizedBox(height: 8),
                Text(msg!,
                    style: const TextStyle(color: Color(0xFF65E7C8), fontSize: 12)),
              ],
            ],
          ),
        ),
      ),
    );
    mobileCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pass = _session.pass;
    if (pass == null) {
      return const _SchoolLogin();
    }
    final isPrincipal = pass.geofenceAttendance;
    final cloudSynced = _data['cloudSynced'] == true;
    final notices = (_data['notices'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return LiquidGlassBackdrop(
      saarthiMobile: true,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _session.schoolName.isNotEmpty
                ? _session.schoolName
                : 'School Monitor',
          ),
          actions: [
            IconButton(
              tooltip: 'My Profile',
              onPressed: () => _openManagementProfile(pass),
              icon: const Icon(Icons.person_outline_rounded),
            ),
            IconButton(
              tooltip: 'Refresh Live Monitor',
              onPressed: _loading ? null : _refresh,
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
            ),
            IconButton(
              tooltip: 'Logout',
              onPressed: _logout,
              icon: const Icon(Icons.logout_rounded),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: (isPrincipal
                            ? const Color(0xFF00D9A5)
                            : const Color(0xFF64B5F6))
                        .withValues(alpha: 0.45),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: (isPrincipal
                                  ? const Color(0xFF00D9A5)
                                  : const Color(0xFF64B5F6))
                              .withValues(alpha: 0.2),
                          child: Icon(
                            isPrincipal
                                ? Icons.verified_user_rounded
                                : Icons.groups_rounded,
                            color: isPrincipal
                                ? const Color(0xFF00D9A5)
                                : const Color(0xFF64B5F6),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pass.name,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${pass.designation} • Read-Only Live Monitor',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: const Text('Instant QR • No OTP'),
                          avatar: const Icon(Icons.qr_code_2, size: 16),
                        ),
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            pass.deviceBind
                                ? 'Device Bound'
                                : 'Pass Active',
                          ),
                          avatar: const Icon(Icons.phonelink_lock, size: 16),
                        ),
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            cloudSynced
                                ? 'Live Cloud Synced'
                                : 'Pass Verified (Cloud Sync Ready)',
                          ),
                          avatar: Icon(
                            cloudSynced
                                ? Icons.cloud_done_rounded
                                : Icons.cloud_queue_rounded,
                            size: 16,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (isPrincipal) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00D9A5).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: const Color(0xFF00D9A5).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.my_location_rounded,
                            color: Color(0xFF00D9A5),
                            size: 20,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Principal Radius Attendance',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Available only inside the school GPS radius. Committee members do not have attendance marking.',
                        style: TextStyle(fontSize: 12, color: Colors.white70),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _attendanceBusy
                                  ? null
                                  : () => _markPrincipalAttendance('entry'),
                              icon: const Icon(Icons.login_rounded),
                              label: const Text('Check In'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _attendanceBusy
                                  ? null
                                  : () => _markPrincipalAttendance('exit'),
                              icon: const Icon(Icons.logout_rounded),
                              label: const Text('Check Out'),
                            ),
                          ),
                        ],
                      ),
                      if (_session.attendanceLog.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          'Last punch: ${_session.attendanceLog.first['mode'] == 'exit' ? 'Check-Out' : 'Check-In'} • '
                          '${DateTime.fromMillisecondsSinceEpoch((_session.attendanceLog.first['capturedAt'] as num).toInt()).toLocal().toString().substring(0, 16)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF00D9A5),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'Live School Overview (Read-Only)',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              _metricTile(
                'Student Attendance Today',
                cloudSynced
                    ? '${_data['studentPresent'] ?? 0} / ${_data['studentTotal'] ?? 0} Present'
                    : 'Waiting for school cloud sync',
                Icons.school_rounded,
                const Color(0xFF00D9A5),
              ),
              const SizedBox(height: 10),
              _metricTile(
                'Teachers & Staff Today',
                cloudSynced
                    ? '${_data['teacherPresent'] ?? 0} / ${_data['teacherTotal'] ?? 0} Present'
                    : 'Waiting for school cloud sync',
                Icons.badge_rounded,
                const Color(0xFF64B5F6),
              ),
              const SizedBox(height: 10),
              _metricTile(
                'Fees & Store Collection',
                cloudSynced
                    ? '₹${_data['feesMonth'] ?? 0} (Store: ₹${_data['storeMonth'] ?? 0})'
                    : 'Waiting for school cloud sync',
                Icons.account_balance_wallet_rounded,
                const Color(0xFFFFC857),
              ),
              const SizedBox(height: 10),
              _metricTile(
                'School Expenses (Month)',
                cloudSynced
                    ? '₹${_data['expensesMonth'] ?? 0}'
                    : 'Waiting for school cloud sync',
                Icons.receipt_long_rounded,
                const Color(0xFFFF7A90),
              ),
              if (notices.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text(
                  'Recent School Notices',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                for (final n in notices.take(5))
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          n['title']?.toString() ?? 'Notice',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if ((n['body']?.toString() ?? '').isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              n['body'].toString(),
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
