import 'package:geolocator/geolocator.dart';
import 'mobile/complaint_screen.dart';
import 'sync/notice_time.dart';
import 'shared/liquid_glass_theme.dart';
import 'shared/shared_ui_localization.dart';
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
import 'package:url_launcher/url_launcher.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'mobile/school_session.dart';
import 'mobile/mobile_media_cache.dart';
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
  WidgetsFlutterBinding.ensureInitialized();
  await SchoolSession.instance.restore();
  if (!SchoolSession.instance.loggedIn) return;
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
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
        unawaited(SharedUiLanguage.initialize());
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
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
    valueListenable: SharedUiLanguage.changed,
    builder: (_, __, ___) => MaterialApp(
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
    ),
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
    cameraResolution: const Size(1920, 1080),
    autoZoom: true,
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
    final nextZoom = _zoom == 1 ? 2.0 : 1.0;
    final targetScale = nextZoom == 2.0 ? 0.35 : 0.0;
    try {
      await _scanner.setZoomScale(targetScale);
      if (mounted) setState(() => _zoom = nextZoom);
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
                        icon: Icon(_zoom > 1 ? Icons.zoom_out : Icons.zoom_in),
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
        controller: u['_controller'] as AndroidDownloadController?,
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
    try {
      final name = await SchoolSession.instance.fetchSchoolNameForLink(link);
      if (!mounted || !identical(_link, link) || name == null || name.isEmpty) return;
      setState(() => _schoolName = name);
    } catch (_) {}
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
              setState(() {
                _maskedEmail = '';
                _error =
                    'This student does not have a linked email ID. Link an email ID first to generate an OTP, or use Get Code from School.';
              });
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
      try {
        await session.login(
          _link!, dob: dob, studentClass: studentClass, roll: roll,
          otpRequestId: _otpRequestId, otpCode: _otp.text.trim(),
        );
      } on MobileDeviceConflictException catch (conflict) {
        if (!mounted) return;
        final otpCtrl = TextEditingController();
        String? conflictOtpRequestId;
        String? conflictError;
        var sendingOtp = false;
        final result = await showDialog<Map<String, String>?>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, setDlg) => AlertDialog(
              title: const Row(
                children: [
                  Icon(Icons.devices_other_rounded, color: Colors.amberAccent),
                  SizedBox(width: 10),
                  Expanded(child: Text('Already Logged In')),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'This account is active on "${conflict.activeDeviceName}". Enter a School OTP to log out that device and continue here.',
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: sendingOtp
                          ? null
                          : () async {
                              setDlg(() {
                                sendingOtp = true;
                                conflictError = null;
                              });
                              try {
                                final otpRes = await session.emailLoginChallenge(
                                  _link!,
                                  dob: dob,
                                  send: true,
                                  schoolCode: true,
                                  studentClass: studentClass,
                                  roll: roll,
                                );
                                conflictOtpRequestId = otpRes['requestId']?.toString();
                                if (ctx.mounted) {
                                  setDlg(() => sendingOtp = false);
                                }
                              } catch (err) {
                                if (ctx.mounted) {
                                  setDlg(() {
                                    sendingOtp = false;
                                    conflictError = err.toString().replaceFirst('Bad state: ', '');
                                  });
                                }
                              }
                            },
                      icon: sendingOtp
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.password_rounded, size: 17),
                      label: Text(
                        conflictOtpRequestId != null
                            ? 'School OTP Sent (Check Windows)'
                            : 'Get School OTP',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: otpCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Enter School OTP',
                        hintText: '6-digit School OTP',
                      ),
                    ),
                    if (conflictError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        conflictError!,
                        style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, null),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                  onPressed: () {
                    final code = otpCtrl.text.trim();
                    if (code.isEmpty) {
                      setDlg(() => conflictError = 'Please enter the School OTP.');
                      return;
                    }
                    Navigator.pop(ctx, {
                      'otpCode': code,
                      if (conflictOtpRequestId != null) 'otpRequestId': conflictOtpRequestId!,
                    });
                  },
                  child: const Text('Logout Old Device & Login Here'),
                ),
              ],
            ),
          ),
        );
        otpCtrl.dispose();
        if (result == null) return;
        await session.login(
          _link!, dob: dob, studentClass: studentClass, roll: roll,
          otpRequestId: result['otpRequestId'] ?? _otpRequestId,
          otpCode: result['otpCode'] ?? _otp.text.trim(),
          forceLogoutPrevious: true,
        );
      }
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
      child: Stack(
        children: [
          Center(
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
                      'School request reference: ${_otpRequestId!.length >= 8 ? _otpRequestId!.substring(0, 8) : _otpRequestId!} — Call or ask your school to read the 6-digit code for this reference.',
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
                    if (_otpRequestId != null)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => _login(
                                  resend: true,
                                  schoolCode: _schoolCode,
                                ),
                        child: Text(
                          _schoolCode
                              ? 'Resend school code'
                              : 'Resend email code',
                        ),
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
          Positioned(
            top: 12,
            right: 16,
            child: PopupMenuButton<String>(
              key: const ValueKey('mobile-prelogin-update'),
              enabled: !_busy,
              tooltip: 'App Info & Update',
              onSelected: (value) {
                if (value == 'update') _openPreLoginUpdateScreen();
              },
              itemBuilder: (_) => [
                PopupMenuItem<String>(
                  value: 'update',
                  child: Row(
                    children: [
                      const Icon(Icons.system_update, size: 18, color: Color(0xFF00D9A5)),
                      const SizedBox(width: 10),
                      Text(
                        _availableUpdate != null
                            ? 'Update ${_availableUpdate!['versionName']}'
                            : 'App Update',
                      ),
                    ],
                  ),
                ),
              ],
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF00D9A5).withValues(alpha: 0.12),
                      border: Border.all(
                        color: const Color(0xFF00D9A5).withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Center(
                      child: Text(
                        'i',
                        style: TextStyle(
                          fontFamily: 'Georgia',
                          fontStyle: FontStyle.italic,
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                          color: Color(0xFF00E5A8),
                        ),
                      ),
                    ),
                  ),
                  if (_availableUpdate != null)
                    Positioned(
                      right: -1,
                      top: -1,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Color(0xFF00E5A8),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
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
  Uint8List? _personPhotoBytes;
  Uint8List? _schoolLogoBytes;
  Uint8List? _schoolCoverBytes;
  bool _mediaLoading = false;
  final TextEditingController _studentComplaintCtrl = TextEditingController();
  bool _complaintBusy = false;
  String? _complaintError;
  String? _complaintSuccess;
  List<Map<String, dynamic>> _localSubmittedComplaints = [];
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
    unawaited(_loadDashboardMedia());
    _load();
    _timer = Timer.periodic(const Duration(minutes: 5), (_) => _presence());
    _noticeOpened = SchoolNotifications.opened.listen(
      (_) => _load(afterSignal: true),
    );
    _noticeReceived = FirebaseMessaging.onMessage.listen((m) {
      if (SchoolNotifications.belongsToSession(m.data, _s.link?.projectId))
        _load(afterSignal: true);
    });
  }

  Uint8List? _decodeBase64Image(Object? raw) {
    final text = (raw ?? '').toString().trim();
    if (text.isEmpty || text.startsWith('http://') || text.startsWith('https://')) {
      return null;
    }
    final cleaned = text.contains(',') ? text.split(',').last.trim() : text;
    try {
      final bytes = base64Decode(cleaned);
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  Widget _personAvatarCircle({
    required double radius,
    required Uint8List? bytes,
    required String url,
    required String name,
    double fontSize = 18,
  }) {
    final fallback = Center(
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : 'S',
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: fontSize,
          color: const Color(0xFF00D9A5),
        ),
      ),
    );
    Widget inner;
    if (bytes != null) {
      inner = Image.memory(
        bytes,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallback,
      );
    } else if (url.startsWith('http')) {
      inner = Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback);
    } else {
      inner = fallback;
    }
    return Container(
      width: radius * 2,
      height: radius * 2,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF00D9A5).withValues(alpha: 0.2),
      ),
      clipBehavior: Clip.antiAlias,
      child: inner,
    );
  }

  String _formattedPersonAddress(Map person) {
    final parts = <String>[
      (person['address'] ?? person['streetAddress'] ?? '').toString().trim(),
      (person['district'] ?? '').toString().trim(),
      (person['state'] ?? '').toString().trim(),
      (person['pinCode'] ?? person['pin'] ?? person['pincode'] ?? '').toString().trim(),
    ].where((p) => p.isNotEmpty && p != '—').toList();
    return parts.isEmpty ? '—' : parts.join(', ');
  }

  /// Loads student/staff portrait, school logo, and school cover photo from
  /// local memory/disk cache first, then `mobile_asset` if missing or changed.
  Future<void> _loadDashboardMedia() async {
    final schoolMap = _data['school'] is Map
        ? _data['school'] as Map
        : (_s.dashboard['school'] is Map
            ? _s.dashboard['school'] as Map
            : const {});
    final schoolId = (_s.link?.schoolId ?? _s.link?.projectId ?? '').trim();
    final personId = (_s.link?.personId ?? '').trim();
    final photoKey = MobileMediaCache.scopedKey(
      schoolId: schoolId,
      kind: 'photo',
      personId: personId,
    );
    final logoKey = MobileMediaCache.scopedKey(schoolId: schoolId, kind: 'logo');
    final coverKey = MobileMediaCache.scopedKey(schoolId: schoolId, kind: 'cover');

    final photoRev = (_s.person['photoUrl'] ?? '').toString().trim();
    final logoRev = (schoolMap['logoUrl'] ?? _data['schoolLogoUrl'] ?? '').toString().trim();
    final coverRev = (schoolMap['coverUrl'] ??
            schoolMap['schoolCoverUrl'] ??
            _data['schoolCoverUrl'] ??
            '')
        .toString()
        .trim();

    final cache = MobileMediaCache.instance;
    Uint8List? photo = _personPhotoBytes ??
        cache.peekMemory(photoKey) ??
        await cache.read(photoKey, expectedRevision: photoRev);
    Uint8List? logo = _schoolLogoBytes ??
        cache.peekMemory(logoKey) ??
        await cache.read(logoKey, expectedRevision: logoRev);
    Uint8List? cover = _schoolCoverBytes ??
        cache.peekMemory(coverKey) ??
        await cache.read(coverKey, expectedRevision: coverRev);

    photo ??= _decodeBase64Image(_s.person['photoBase64']) ??
        _decodeBase64Image(_s.person['photoUrl']);
    if (photo == null && _s.dashboard['atomicPortraitBundle'] is Map) {
      try {
        photo = await _s.publishedAtomicPortrait();
      } catch (_) {}
    }
    logo ??= _decodeBase64Image(
      schoolMap['logoBase64'] ??
          _data['schoolLogoBase64'] ??
          _s.dashboard['schoolLogoBase64'] ??
          schoolMap['logoUrl'] ??
          _data['schoolLogoUrl'],
    );
    cover ??= _decodeBase64Image(
      schoolMap['coverBase64'] ??
          _data['schoolCoverBase64'] ??
          _s.dashboard['schoolCoverBase64'] ??
          schoolMap['coverUrl'] ??
          schoolMap['schoolCoverUrl'] ??
          _data['schoolCoverUrl'],
    );

    if (photo != null) unawaited(cache.write(photoKey, photo, revision: photoRev));
    if (logo != null) unawaited(cache.write(logoKey, logo, revision: logoRev));
    if (cover != null) unawaited(cache.write(coverKey, cover, revision: coverRev));

    if (mounted &&
        (photo != _personPhotoBytes ||
            logo != _schoolLogoBytes ||
            cover != _schoolCoverBytes)) {
      setState(() {
        _personPhotoBytes = photo;
        _schoolLogoBytes = logo;
        _schoolCoverBytes = cover;
      });
    }
    if (_mediaLoading || (photo != null && logo != null && cover != null)) {
      return;
    }
    _mediaLoading = true;
    try {
      if (photo == null) {
        try {
          final reply = await _s.schoolCall('mobile_asset', {'kind': 'photo'});
          photo = _decodeBase64Image(reply['base64']);
          if (photo != null) {
            unawaited(cache.write(photoKey, photo, revision: photoRev));
          }
        } catch (_) {}
      }
      if (logo == null) {
        try {
          final reply = await _s.schoolCall('mobile_asset', {'kind': 'logo'});
          logo = _decodeBase64Image(reply['base64']);
          if (logo != null) {
            unawaited(cache.write(logoKey, logo, revision: logoRev));
          }
        } catch (_) {}
      }
      if (cover == null) {
        try {
          final reply = await _s.schoolCall('mobile_asset', {'kind': 'cover'});
          cover = _decodeBase64Image(reply['base64'] ?? reply['dataUrl']);
          if (cover != null) {
            unawaited(cache.write(coverKey, cover, revision: coverRev));
          }
        } catch (_) {}
      }
      if (mounted && (photo != null || logo != null || cover != null)) {
        setState(() {
          if (photo != null) _personPhotoBytes = photo;
          if (logo != null) _schoolLogoBytes = logo;
          if (cover != null) _schoolCoverBytes = cover;
        });
      }
    } finally {
      _mediaLoading = false;
    }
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
    _studentComplaintCtrl.dispose();
    _s.connectionChanges.removeListener(_connectionChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load(afterSignal: true));
  }

  void _connectionChanged() {
    if (!mounted) return;
    final nextErr = _s.connectionState == SchoolConnectionState.connectionError
        ? _s.connectionMessage
        : null;
    final nextLoading =
        _s.connectionState == SchoolConnectionState.syncing && _data.isEmpty;
    if (_data['revision'] == _s.dashboard['revision'] &&
        _error == nextErr &&
        _loading == nextLoading) {
      return;
    }
    setState(() {
      _data = Map<String, dynamic>.from(_s.dashboard);
      _error = nextErr;
      _loading = nextLoading;
    });
    if (_s.connectionState == SchoolConnectionState.connected && _page == 1) {
      unawaited(_load());
    }
    if (_personPhotoBytes == null || _schoolLogoBytes == null || _schoolCoverBytes == null) {
      unawaited(_loadDashboardMedia());
    }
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
      unawaited(_loadDashboardMedia());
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
      if (mounted) {
        final offlineOnly = (_s.attendancePending - _s.attendanceAccepted) > 0;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              offlineOnly
                  ? '${mode == 'exit' ? 'Check-out' : 'Check-in'} saved offline. Will sync automatically.'
                  : '${mode == 'exit' ? 'Checked out' : 'Checked in'} successfully.',
            ),
          ),
        );
      }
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

  String _cleanClassLabel(Object? raw) {
    final v = (raw ?? '').toString().trim();
    return v.replaceFirst(RegExp(r'^Class\s+', caseSensitive: false), '');
  }

  Future<void> _openClassHomeworkModal() async {
    final assignments = _s.classAttendanceAssignments;
    if (assignments.isEmpty) return;
    var selectedClass = assignments.first['classId']?.toString() ?? '1';
    final titleCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    bool sending = false;
    String? err;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF062521),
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
              const Text(
                'Send Homework / Class Notice',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: selectedClass,
                decoration: const InputDecoration(labelText: 'Assigned Class'),
                items: [
                  for (final a in assignments)
                    DropdownMenuItem(
                      value: a['classId']?.toString() ?? '1',
                      child: Text(
                        a['className']?.toString() ??
                            'Class ${a['classId'] ?? ''}',
                      ),
                    ),
                ],
                onChanged: sending
                    ? null
                    : (v) {
                        if (v != null) setModal(() => selectedClass = v);
                      },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: titleCtrl,
                enabled: !sending,
                decoration: const InputDecoration(
                  labelText: 'Subject / Title (e.g. Math Homework)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: msgCtrl,
                enabled: !sending,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Homework or Class Update',
                ),
              ),
              if (err != null) ...[
                const SizedBox(height: 8),
                Text(err!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: sending
                    ? null
                    : () async {
                        final t = titleCtrl.text.trim();
                        final d = msgCtrl.text.trim();
                        if (t.isEmpty || d.isEmpty) {
                          setModal(() => err = 'Enter both title and homework details.');
                          return;
                        }
                        setModal(() {
                          sending = true;
                          err = null;
                        });
                        try {
                          await _s.publishMobileNotice(
                            title: t,
                            description: d,
                            audience: 'class',
                            classId: selectedClass,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Sent to Class $selectedClass students.')),
                            );
                            unawaited(_load(afterSignal: true));
                          }
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setModal(() {
                            sending = false;
                            err = e.toString().replaceFirst('Bad state: ', '');
                          });
                        }
                      },
                icon: const Icon(Icons.send_rounded),
                label: Text(sending ? 'Sending…' : 'Send to Class Students'),
              ),
            ],
          ),
        ),
      ),
    );
    titleCtrl.dispose();
    msgCtrl.dispose();
  }

  Widget _quickActionTile(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) =>
      Material(
        color: Colors.white.withValues(alpha: 0.065),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: const Color(0xFF55E7D4).withValues(alpha: 0.28),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: const Color(0xFF55E7D4), size: 22),
                const SizedBox(height: 8),
                Text(title,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13.5)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style:
                        const TextStyle(fontSize: 11, color: Colors.white60)),
              ],
            ),
          ),
        ),
      );

  Widget _home() {
    final isStudent = !_teacher && !_staff;
    final photoUrl = _s.person['photoUrl']?.toString().trim() ?? '';
    final name = _s.person['name']?.toString() ?? 'Student';
    final todayKey = _day(attendanceIndiaTime(DateTime.now()));
    Map<String, dynamic>? todayRow;
    for (final row in _attendance) {
      if (row['date'] == todayKey) {
        todayRow = row;
        break;
      }
    }
    final todayStatus = todayRow == null
        ? 'Not Marked'
        : _studentAttendanceStatus(todayRow);
    final checkIn = todayRow?['entryTime']?.toString() ??
        todayRow?['checkInAt']?.toString() ??
        '';
    final checkOut = todayRow?['exitTime']?.toString() ??
        todayRow?['checkOutAt']?.toString() ??
        '';

    var totalDue = 0.0;
    for (final f in _list(_data['fees'])) {
      totalDue += double.tryParse(
            (f['remainingAmount'] ?? f['balance'] ?? f['due'] ?? '0')
                .toString(),
          ) ??
          0.0;
    }

    final classHomework = _schoolNotices
        .where((n) =>
            n['audience']?.toString() == 'class' ||
            (n['classId']?.toString().trim().isNotEmpty ?? false))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(
          'Hello, $name',
          isStudent
              ? 'Student'
              : (_s.person['designation']?.toString() ??
                  (_teacher ? 'Teacher' : 'Staff')),
        ),
        const SizedBox(height: 12),
        _card(
          Row(
            children: [
              _personAvatarCircle(
                radius: 25,
                bytes: _personPhotoBytes,
                url: photoUrl,
                name: name,
                fontSize: 18,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isStudent
                          ? 'Class ${_cleanClassLabel(_s.person['class'])}'
                          : (_s.person['designation']?.toString() ??
                              'School member'),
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
        if (isStudent) ...[
          Row(
            children: [
              Expanded(
                child: _card(
                  InkWell(
                    onTap: () => setState(() => _page = 1),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Today Attendance',
                            style: TextStyle(fontSize: 12, color: Colors.white60)),
                        const SizedBox(height: 4),
                        Text(
                          todayStatus,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: todayStatus == 'Present'
                                ? const Color(0xFF00E6A8)
                                : todayStatus == 'Absent'
                                    ? const Color(0xFFFF637C)
                                    : const Color(0xFFFFC857),
                          ),
                        ),
                        if (checkIn.isNotEmpty)
                          Text(
                            checkOut.isNotEmpty
                                ? 'In: $checkIn • Out: $checkOut'
                                : 'In: $checkIn',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.white60),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _card(
                  InkWell(
                    onTap: () => _openMobileSection('Fees & Store', _fees()),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Fees Status',
                            style: TextStyle(fontSize: 12, color: Colors.white60)),
                        const SizedBox(height: 4),
                        Text(
                          totalDue <= 0
                              ? 'All Clear'
                              : '₹${totalDue.toStringAsFixed(0)} Due',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: totalDue <= 0
                                ? const Color(0xFF00E6A8)
                                : const Color(0xFFFFC857),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.42,
            children: [
              _quickActionTile(
                Icons.receipt_long_rounded,
                'Fees & Store',
                'Tuition, Books, Uniform',
                () => _openMobileSection('Fees & Store', _fees()),
              ),
              _quickActionTile(
                Icons.assignment_turned_in_rounded,
                'Exams & Results',
                'Routine & Marksheet',
                () => _openMobileSection('Exams & Results', _examRoutine()),
              ),
              _quickActionTile(
                Icons.badge_rounded,
                'My ID Card',
                'Digital School QR',
                () => _openMobileSection(
                    'My ID Card', MobileCurrentIdCard(session: _s)),
              ),
              _quickActionTile(
                Icons.calendar_month_rounded,
                'Calendar & Leave',
                'Coming soon',
                () => _openMobileSection(
                  'School Calendar & Leave',
                  _card(const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Coming Soon',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      SizedBox(height: 6),
                      Text(
                          'School Calendar & Leave request will be activated in the next update.'),
                    ],
                  )),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Class Teacher Homework & Updates',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          if (classHomework.isEmpty)
            _card(const Text('No homework or class updates from your class teacher yet.'))
          else
            ...classHomework.map(
              (n) => _card(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n['title']?.toString() ?? 'Class Update',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      n['description']?.toString() ??
                          n['message']?.toString() ??
                          '',
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(noticeDateLabel(n),
                          style: Theme.of(context).textTheme.bodySmall),
                    ),
                  ],
                ),
              ),
            ),
        ] else ...[
          if (_teacher && _s.classAttendanceAssignments.isNotEmpty)
            _card(ListTile(
              leading: const Icon(Icons.assignment_add, color: Color(0xFF00E6A8)),
              title: const Text('Send Homework / Class Notice'),
              subtitle: const Text('Post homework to your assigned class students'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openClassHomeworkModal,
            )),
          _card(ListTile(
            leading: const Icon(Icons.badge_outlined),
            title: const Text('My ID Card'),
            onTap: () => _openMobileSection(
                'My ID Card', MobileCurrentIdCard(session: _s)),
          )),
          _card(ListTile(
            leading: const Icon(Icons.calendar_month),
            title: const Text('School Calendar'),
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
                    n['description']?.toString() ??
                        n['message']?.toString() ??
                        '',
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(noticeDateLabel(n),
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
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
        if (_s.attendancePending - _s.attendanceAccepted > 0)
          _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_s.attendancePending - _s.attendanceAccepted} offline capture(s) waiting to sync. Do not submit again.'),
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
              (policy is Map && policy['recorded']==true) || _s.attendanceAccepted > 0 ? Icons.verified :
              _s.attendancePending>0 ? Icons.cloud_upload_outlined : Icons.fingerprint,
              size:32,color:Colors.tealAccent),
            const SizedBox(width:12),
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              const Text("Today's attendance",style:TextStyle(fontWeight:FontWeight.bold)),
              Text(
                policy is Map && policy['verifiedAbsent']==true ? 'Verified absent by school' :
                (policy is Map && policy['recorded']==true) || _s.attendanceAccepted > 0
                    ? (_s.attendanceLockFor('exit').isNotEmpty ? 'Checked out for today' : 'Checked in for today') :
                _s.attendancePending>0 ? 'Saved offline • waiting to sync' :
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
        else if (lockReason.isNotEmpty &&
            (!_s.studentCheckoutEnabled || exitLock.isNotEmpty))
          _card(const Row(
            children: [
              Icon(Icons.check_circle_outline, color: Color(0xFF00E6A8)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  "Today's attendance is completed. Next marking opens tomorrow.",
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ))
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
                Flexible(
                  child: Text(
                    '${time(r['entryCapturedAt'] ?? r['checkIn'])} → ${time(r['exitCapturedAt'] ?? r['checkOut'])}',
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                  ),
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
        _card(Row(
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: ChoiceChip(
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(['Overview', 'Monthly', 'Daily Record'][i]),
                  ),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  selected: _studentAttendanceTab == i,
                  onSelected: (_) => setState(() => _studentAttendanceTab = i),
                ),
              ),
            ],
          ],
        )),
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
                Row(children: [
                  Text(row['date']?.toString() ?? '—', style: const TextStyle(fontWeight: FontWeight.bold)),
                  const Spacer(),
                  if (row['markedByName'] != null)
                    Text('By ${row['markedByName']}', style: const TextStyle(color: Colors.white54, fontSize: 11)),
                ]),
                const SizedBox(height: 7),
                Row(children: [
                  const Icon(Icons.verified_outlined, color: Color(0xFF55E7D4)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_studentAttendanceStatus(row), style: const TextStyle(fontWeight: FontWeight.w700)),
                        Builder(builder: (_) {
                          final checkIn = (row['entryTime'] ?? row['checkInAt'] ?? row['time'] ?? '').toString().trim();
                          final checkOut = (row['exitTime'] ?? row['checkOutAt'] ?? '').toString().trim();
                          if (checkIn.isEmpty && checkOut.isEmpty) return const SizedBox.shrink();
                          final parts = <String>[
                            if (checkIn.isNotEmpty) 'Check-In: $checkIn',
                            if (checkOut.isNotEmpty) 'Check-Out: $checkOut',
                          ];
                          return Text(parts.join(' • '), style: const TextStyle(color: Colors.white60, fontSize: 11.5));
                        }),
                      ],
                    ),
                  ),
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

  bool _mobEditing = false;
  bool _mobAnimating = false;
  String _mobInputValue = '';

  Future<void> _handleMobileSlideTap() async {
    if (_mobAnimating || _profileSaving) return;
    final active = _s.link;
    final now = DateTime.now();
    final monthKey =
        'vs_num_edits_${active?.schoolId ?? 'local'}_${active?.personId ?? 'user'}_${now.year}-${now.month.toString().padLeft(2, '0')}';
    const secure = FlutterSecureStorage();
    final usedCount = int.tryParse((await secure.read(key: monthKey)) ?? '0') ?? 0;

    if (!_mobEditing) {
      if (usedCount >= 3) {
        if (mounted) {
          setState(() => _profileMessage = 'Monthly limit reached (3/3 changes used this month).');
        }
        return;
      }
      _profileMobileController.clear();
      setState(() {
        _mobAnimating = true;
        _mobEditing = true;
        _mobInputValue = '';
        _profileMessage = null;
      });
      Future.delayed(const Duration(milliseconds: 320), () {
        if (mounted) setState(() => _mobAnimating = false);
      });
      return;
    }

    final val = _profileMobileController.text.trim();
    if (!RegExp(r'^[0-9]{10}$').hasMatch(val)) {
      setState(() {
        _mobAnimating = true;
        _mobEditing = false;
        _mobInputValue = '';
      });
      Future.delayed(const Duration(milliseconds: 320), () {
        if (mounted) setState(() => _mobAnimating = false);
      });
      return;
    }

    await _saveStudentMobileNumber();
    if (mounted) {
      setState(() {
        _mobAnimating = true;
        _mobEditing = false;
        _mobInputValue = '';
      });
      Future.delayed(const Duration(milliseconds: 320), () {
        if (mounted) setState(() => _mobAnimating = false);
      });
    }
  }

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
    final photoUrl = person['photoUrl']?.toString().trim() ?? '';
    final schoolMap = _data['school'] is Map
        ? _data['school'] as Map
        : (_s.dashboard['school'] is Map ? _s.dashboard['school'] as Map : const {});
    final schoolCoverUrl = (schoolMap['coverUrl'] ??
            schoolMap['schoolCoverUrl'] ??
            schoolMap['schoolPhotoUrl'] ??
            _data['schoolCoverUrl'] ??
            _s.dashboard['schoolCoverUrl'] ??
            '')
        .toString()
        .trim();
    final studentUid = (person['studentUid'] ?? '').toString().trim();
    final hostel = person['hostelFacility'] == true ||
            person['hostel'] == true ||
            person['hostel']?.toString().toLowerCase() == 'yes'
        ? 'Yes'
        : 'No';
    final currentMobile = (person['contact'] ??
            person['mobile'] ??
            person['mobileNumber'] ??
            person['parentContact'] ??
            _profileMobileController.text)
        .toString()
        .trim();
    final readyToSave = RegExp(r'^[0-9]{10}$').hasMatch(_mobInputValue);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // FB-style School Campus Cover + Half-Overlapping Circular Photo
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
              SizedBox(
                height: 112,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xFF0A4D45), Color(0xFF0E7C6B), Color(0xFF145277)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: _schoolCoverBytes != null
                          ? Image.memory(
                              _schoolCoverBytes!,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (_, __, ___) =>
                                  const SizedBox.shrink(),
                            )
                          : schoolCoverUrl.startsWith('http')
                              ? Image.network(
                                  schoolCoverUrl,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) =>
                                      const SizedBox.shrink(),
                                )
                              : null,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Transform.translate(
                      offset: const Offset(0, -34),
                      child: CircleAvatar(
                        radius: 37,
                        backgroundColor: const Color(0xFF041E1C),
                        child: _personAvatarCircle(
                          radius: 34,
                          bytes: _personPhotoBytes,
                          url: photoUrl,
                          name: name,
                          fontSize: 26,
                        ),
                      ),
                    ),
                    Transform.translate(
                      offset: const Offset(0, -22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name,
                              style: const TextStyle(
                                  fontSize: 21, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 6),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(roleLabel,
                                style: const TextStyle(
                                    fontSize: 11, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                    ),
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
            _fbProfileRow(Icons.school_outlined, 'Class',
                _cleanClassLabel(person['class'])),
            _fbProfileRow(Icons.format_list_numbered_rounded, 'Roll',
                '${person['rollNo'] ?? '—'}'),
            if (studentUid.isNotEmpty)
              _fbProfileRow(Icons.badge_outlined, 'Student ID (UID)', studentUid),
            _fbProfileRow(Icons.family_restroom_outlined, 'Parent / Guardian',
                '${person['parentName'] ?? person['fatherName'] ?? '—'}'),
            _fbProfileRow(Icons.home_work_outlined, 'Hostel Facility', hostel),
          ] else ...[
            _fbProfileRow(Icons.work_outline, 'Designation',
                '${person['designation'] ?? (_teacher ? 'Teacher' : 'Staff')}'),
            if ((person['fatherName']?.toString().trim() ?? '').isNotEmpty)
              _fbProfileRow(Icons.family_restroom_outlined, "Father's Name",
                  person['fatherName'].toString().trim()),
            if ((person['subject']?.toString().trim() ?? '').isNotEmpty)
              _fbProfileRow(Icons.menu_book_outlined, 'Subject',
                  person['subject'].toString()),
            if ((person['qualification']?.toString().trim() ?? '').isNotEmpty)
              _fbProfileRow(Icons.workspace_premium_outlined, 'Qualification',
                  person['qualification'].toString()),
            if ((person['joiningDate']?.toString().trim() ?? '').isNotEmpty)
              _fbProfileRow(Icons.event_available_outlined, 'Joining Date',
                  person['joiningDate'].toString().trim()),
            if ((person['basicSalary'] ?? person['salary'])?.toString().trim().isNotEmpty ?? false)
              _fbProfileRow(Icons.currency_rupee_rounded, 'Fixed Monthly Salary',
                  '₹${(person['basicSalary'] ?? person['salary']).toString().trim()} / month'),
            if ((person['religion']?.toString().trim() ?? '').isNotEmpty)
              _fbProfileRow(Icons.auto_awesome_outlined, 'Religion',
                  person['religion'].toString().trim()),
            if ((person['caste']?.toString().trim() ?? '').isNotEmpty)
              _fbProfileRow(Icons.badge_outlined, 'Caste',
                  person['caste'].toString().trim()),
            if ((person['aadhaarNumber'] ?? person['aadharNumber'])?.toString().trim().isNotEmpty ?? false)
              _fbProfileRow(Icons.credit_card_outlined, 'Aadhaar Number',
                  (person['aadhaarNumber'] ?? person['aadharNumber']).toString().trim()),
            if ((person['panNumber']?.toString().trim() ?? '').isNotEmpty)
              _fbProfileRow(Icons.assignment_ind_outlined, 'PAN Number',
                  person['panNumber'].toString().trim()),
          ],
          _fbProfileRow(Icons.cake_outlined, 'Date of Birth',
              '${person['dob'] ?? person['dateOfBirth'] ?? '—'}'),
          _fbProfileRow(Icons.location_on_outlined, 'Address',
              _formattedPersonAddress(person)),
          const Divider(height: 22),
          const Text('Registered Mobile (Max 3 edits / month)',
              style: TextStyle(fontSize: 12, color: Colors.white60)),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (ctx, constraints) => SizedBox(
              height: 44,
              child: Stack(
                alignment: Alignment.centerRight,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 200),
                      opacity: _mobEditing ? 0 : 1,
                      child: Text(
                        currentMobile.isEmpty ? 'Not set' : '+91 $currentMobile',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutCubic,
                    width: _mobEditing ? constraints.maxWidth : 82,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _mobEditing
                          ? const Color(0xFF041E1C)
                          : Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(_mobEditing ? 14 : 999),
                      border: Border.all(color: const Color(0xFF00E6A8)),
                    ),
                    child: Row(
                      children: [
                        if (_mobEditing)
                          Expanded(
                            child: TextField(
                              controller: _profileMobileController,
                              enabled: !_profileSaving,
                              keyboardType: TextInputType.phone,
                              maxLength: 10,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly
                              ],
                              onChanged: (v) =>
                                  setState(() => _mobInputValue = v.trim()),
                              decoration: const InputDecoration(
                                hintText: 'Enter 10-digit number',
                                border: InputBorder.none,
                                contentPadding:
                                    EdgeInsets.symmetric(horizontal: 12),
                                counterText: '',
                              ),
                            ),
                          ),
                        SizedBox(
                          width: 78,
                          height: 40,
                          child: TextButton(
                            onPressed: (_mobAnimating || _profileSaving)
                                ? null
                                : _handleMobileSlideTap,
                            style: TextButton.styleFrom(
                              backgroundColor: !_mobEditing
                                  ? Colors.transparent
                                  : readyToSave
                                      ? const Color(0xFF00E6A8)
                                      : Colors.white.withValues(alpha: 0.12),
                              foregroundColor: !_mobEditing
                                  ? const Color(0xFF00E6A8)
                                  : readyToSave
                                      ? const Color(0xFF02241B)
                                      : Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                    _mobEditing ? 12 : 999),
                              ),
                            ),
                            child: Text(
                              !_mobEditing
                                  ? 'Edit'
                                  : readyToSave
                                      ? 'Save'
                                      : 'Cancel',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 12.5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_profileMessage != null) ...[
            const SizedBox(height: 8),
            Text(_profileMessage!,
                style: const TextStyle(color: Color(0xFF65E7C8), fontSize: 12)),
          ],
        ])),
        if (isStudent)
          _card(ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined, color: Color(0xFF55E7D4)),
            title: const Text('Marksheets & Certificates'),
            subtitle: const Text('School-published PDFs'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openMobileSection('Marksheets & Certificates', _documents()),
          ))
        else
          _card(ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.badge_outlined, color: Color(0xFF55E7D4)),
            title: const Text('Digital ID Card & Documents'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openMobileSection('My Documents', _documents()),
          )),
        _card(ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.support_agent_rounded, color: Color(0xFF55E7D4)),
          title: const Text('School Help / Complaint'),
          subtitle: const Text('Report fee, attendance or profile issue'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _complaint,
        )),
        if (isStudent) _buildStudentComplaintBox(person) else if (_teacher) _buildTeacherComplaintsReadOnlyBox(),
      ],
    );
  }

  Widget _buildStudentComplaintBox(Map person) {
    final today = _day(DateTime.now());
    final serverList = _list(_data['studentComplaints']);
    final all = <Map<String, dynamic>>[
      ..._localSubmittedComplaints,
      ...serverList.where((s) => !_localSubmittedComplaints.any((l) => l['id'] == s['id'])),
    ];
    final todayCount = all.where((c) => (c['date'] ?? c['createdAt'] ?? '').toString().startsWith(today)).length;
    final remaining = (5 - todayCount).clamp(0, 5);
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.feedback_outlined, color: Color(0xFF55E7D4), size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Student Complaint Box',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                '$todayCount / 5 today',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: remaining == 0 ? Colors.orangeAccent : const Color(0xFF55E7D4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _studentComplaintCtrl,
            enabled: !_complaintBusy && remaining > 0,
            maxLines: 3,
            maxLength: 500,
            decoration: InputDecoration(
              hintText: remaining > 0
                  ? 'Write your complaint for the school...'
                  : 'Daily limit of 5 complaints reached. Try tomorrow.',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: (_complaintBusy || remaining <= 0)
                  ? null
                  : () async {
                      final text = _studentComplaintCtrl.text.trim();
                      if (text.length < 3) {
                        setState(() {
                          _complaintError = 'Please write at least 3 characters.';
                          _complaintSuccess = null;
                        });
                        return;
                      }
                      setState(() {
                        _complaintBusy = true;
                        _complaintError = null;
                        _complaintSuccess = null;
                      });
                      try {
                        final id = 'cmp_${DateTime.now().millisecondsSinceEpoch}';
                        await _s.platformCall('complaint/create', {
                          'complaintId': id,
                          'message': '[${person['name'] ?? 'Student'} | Class ${person['class'] ?? ''} | Roll ${person['rollNo'] ?? ''}] $text',
                          'studentName': person['name']?.toString() ?? '',
                          'studentClass': person['class']?.toString() ?? '',
                          'studentRoll': person['rollNo']?.toString() ?? '',
                          'version': SchoolSession.version,
                          'deviceId': _s.deviceId,
                        });
                        if (!mounted) return;
                        _studentComplaintCtrl.clear();
                        setState(() {
                          _localSubmittedComplaints.insert(0, {
                            'id': id,
                            'message': text,
                            'date': today,
                            'status': 'Sent',
                          });
                          _complaintSuccess = 'Complaint sent to school (${todayCount + 1}/5 today).';
                        });
                      } catch (e) {
                        if (mounted) setState(() => _complaintError = '$e');
                      } finally {
                        if (mounted) setState(() => _complaintBusy = false);
                      }
                    },
              icon: const Icon(Icons.send_rounded, size: 17),
              label: Text(_complaintBusy ? 'Sending...' : 'Send Complaint'),
            ),
          ),
          if (_complaintError != null) ...[
            const SizedBox(height: 6),
            Text(_complaintError!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
          ],
          if (_complaintSuccess != null) ...[
            const SizedBox(height: 6),
            Text(_complaintSuccess!, style: const TextStyle(color: Color(0xFF55E7D4), fontSize: 12)),
          ],
          if (all.isNotEmpty) ...[
            const Divider(height: 20),
            const Text('Your Complaints (Read Only)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white70)),
            const SizedBox(height: 6),
            for (final c in all.take(10))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c['message']?.toString() ?? '', style: const TextStyle(fontSize: 13)),
                    if ((c['reply']?.toString().trim() ?? '').isNotEmpty)
                      Text('School Reply: ${c['reply']}', style: const TextStyle(fontSize: 12, color: Color(0xFF55E7D4))),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildTeacherComplaintsReadOnlyBox() {
    final complaints = _list(_data['studentComplaints']);
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.inbox_outlined, color: Color(0xFF55E7D4), size: 20),
              SizedBox(width: 8),
              Text(
                'Student Complaints (Read Only)',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (complaints.isEmpty)
            const Text('No student complaints received yet.', style: TextStyle(color: Colors.white60, fontSize: 12.5))
          else
            for (final c in complaints.take(20)) ...[
              Text(
                '${c['studentName'] ?? 'Student'} (Class ${c['studentClass'] ?? '-'} • Roll ${c['studentRoll'] ?? '-'})',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
              const SizedBox(height: 2),
              Text(c['message']?.toString() ?? '', style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
              if ((c['reply']?.toString().trim() ?? '').isNotEmpty)
                Text('School Reply: ${c['reply']}', style: const TextStyle(color: Color(0xFF55E7D4), fontSize: 12)),
              const Divider(color: Colors.white12),
            ],
        ],
      ),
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
          final basicPaise = ((r['approvedBasePaise'] ?? r['basicPaise']) as num?)?.toInt();
          final bonusPaise = (((r['allowancePaise'] as num?)?.toInt() ?? 0) +
              ((r['additionalAllowancePaise'] as num?)?.toInt() ?? 0) +
              ((r['bonusPaise'] as num?)?.toInt() ?? 0) +
              ((r['overtimePaise'] as num?)?.toInt() ?? 0));
          final dedPaise = (r['deductionPaise'] as num?)?.toInt() ?? 0;
          final paidPaise = r['paidPaise'] is num ? (r['paidPaise'] as num).toInt() : null;
          final netPaise = r['netPaise'] is num ? (r['netPaise'] as num).toInt() : null;
          final isCorrected = (r['paymentCorrections'] as List?)?.isNotEmpty == true;
          final lastPayment = (r['payments'] as List?)?.whereType<Map>().lastOrNull;
          final note = (lastPayment?['reference'] ?? r['note'] ?? '').toString().trim();
          final paidText = paidPaise != null && netPaise != null && paidPaise < netPaise
              ? ' • Paid: ₹${(paidPaise / 100).round()} • Balance: ₹${((netPaise - paidPaise) / 100).round()}'
              : '';
          return _card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '₹$netVal',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                    ),
                    if (isCorrected)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.lightBlueAccent.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Salary Corrected',
                          style: TextStyle(fontSize: 10.5, color: Colors.lightBlueAccent, fontWeight: FontWeight.w700),
                        ),
                      ),
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text('${r['status'] ?? 'Pending'}'),
                    ),
                  ],
                ),
                Text(
                  '${r['month'] ?? ''}$paidText',
                  style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                ),
                if (basicPaise != null && basicPaise > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Base: ₹${(basicPaise / 100).round()}'
                    '${bonusPaise > 0 ? ' • Bonus/Allow: +₹${(bonusPaise / 100).round()}' : ''}'
                    '${dedPaise > 0 ? ' • Deductions: -₹${(dedPaise / 100).round()}' : ''}',
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ],
                if (note.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Note: $note',
                    style: const TextStyle(color: Color(0xFF2DD4BF), fontSize: 12),
                  ),
                ],
              ],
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
        title: Row(
          children: [
            Builder(builder: (_) {
              final schoolMap = _data['school'] is Map
                  ? _data['school'] as Map
                  : (_s.dashboard['school'] is Map
                      ? _s.dashboard['school'] as Map
                      : const {});
              final logoUrl = schoolMap['logoUrl']?.toString().trim() ?? '';
              return ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _schoolLogoBytes != null
                    ? Image.memory(
                        _schoolLogoBytes!,
                        width: 28,
                        height: 28,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      )
                    : logoUrl.startsWith('http')
                        ? Image.network(
                            logoUrl,
                            width: 28,
                            height: 28,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.school_rounded,
                              color: Color(0xFF00E6A8),
                              size: 24,
                            ),
                          )
                        : const Icon(
                            Icons.school_rounded,
                            color: Color(0xFF00E6A8),
                            size: 24,
                          ),
              );
            }),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _s.schoolName.isNotEmpty ? _s.schoolName : 'School',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onSelected: (v) {
              if (v == 'update') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => MobileAppUpdateScreen(
                      version: SchoolSession.version,
                      buildNumber: _mobileAppBuild,
                      checkUpdate: () => _s.platformCall('updates/latest', {'platform': 'android'}),
                      installUpdate: (update) => _update(update: update),
                    ),
                  ),
                );
              }
              if (v == 'logout') {
                showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Are you sure?'),
                    content: const Text('Do you really want to logout from this device?'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes, Logout')),
                    ],
                  ),
                ).then((confirmed) {
                  if (confirmed == true) unawaited(_logout());
                });
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'update', child: Text('App Update')),
              PopupMenuItem(
                value: 'logout',
                child: Text('Logout', style: TextStyle(color: Colors.redAccent)),
              ),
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
              child: Column(
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                      child: Text(_error!, style: const TextStyle(color: Colors.orangeAccent)),
                    ),
                  if (_loading && _data.isEmpty)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 12, 20, 4),
                      child: Text('Loading school information…'),
                    ),
                  Expanded(
                    child: IndexedStack(
                      index: _page.clamp(0, pages.length - 1),
                      children: [
                        for (final buildPage in pages)
                          SingleChildScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(20),
                            child: buildPage(),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _page.clamp(0, pages.length - 1),
        onDestinationSelected: (i) {
          setState(() => _page = i);
          if (i == 1 && _attendanceSummary == null) {
            unawaited(_loadAttendance(refreshSummary: true));
          }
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
  Uint8List? _mgmtCoverBytes;
  Uint8List? _mgmtPhotoBytes;

  void _syncMgmtMediaCache() {
    final schoolCoverUrl = (_data['schoolCoverUrl'] ?? '').toString().trim();
    final nextCover = _decodeManagementImage(_data['schoolCoverBase64'] ?? schoolCoverUrl);
    if (nextCover != null) _mgmtCoverBytes = nextCover;
    final photoRaw = (_data['personPhotoBase64'] ??
            _data['personPhotoUrl'] ??
            _data['photoUrl'] ??
            '')
        .toString()
        .trim();
    final nextPhoto = _decodeManagementImage(photoRaw);
    if (nextPhoto != null) _mgmtPhotoBytes = nextPhoto;
  }

  @override
  void initState() {
    super.initState();
    _data = Map<String, dynamic>.from(_session.monitorData);
    _syncMgmtMediaCache();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (mounted) setState(() => _loading = true);
    try {
      final fresh = await _session.fetchMonitorData();
      if (!mounted) return;
      setState(() {
        _data = fresh;
        _syncMgmtMediaCache();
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

  int _mgmtTab = 0;

  Future<void> _dialPhone(String rawPhone) async {
    final clean = rawPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (clean.isEmpty) return;
    final uri = Uri(scheme: 'tel', path: clean);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openStaffAttendanceModal() async {
    final list = (_data['staffAttendanceToday'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF062521),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Teachers & Staff Today',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'No teacher or staff attendance records synced yet today.',
                  style: TextStyle(color: Colors.white70),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: list.length,
                  separatorBuilder: (_, __) =>
                      const Divider(color: Colors.white12, height: 1),
                  itemBuilder: (_, i) {
                    final m = list[i];
                    final phone = (m['phone'] ?? m['mobile'] ?? '').toString().trim();
                    final status = (m['status'] ?? 'Present').toString();
                    final time = (m['time'] ?? m['entryTime'] ?? '').toString();
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m['name']?.toString() ?? 'Staff',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700, fontSize: 14.5),
                                ),
                                Text(
                                  [
                                    if ((m['role']?.toString() ?? '').isNotEmpty)
                                      m['role'].toString(),
                                    if (time.isNotEmpty) time,
                                  ].join(' • '),
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.white60),
                                ),
                                if (phone.isNotEmpty)
                                  Text(
                                    phone,
                                    style: const TextStyle(
                                        fontSize: 12, color: Color(0xFF65E7C8)),
                                  ),
                              ],
                            ),
                          ),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(status,
                                style: const TextStyle(fontSize: 11)),
                          ),
                          if (phone.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            IconButton.filled(
                              tooltip: 'Call',
                              onPressed: () => _dialPhone(phone),
                              icon: const Icon(Icons.call, size: 18),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _metricTile(
    String title,
    String value,
    IconData icon,
    Color accent, {
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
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
              if (onTap != null)
                const Icon(Icons.chevron_right_rounded, color: Colors.white54),
            ],
          ),
        ),
      ),
    );
  }

  Uint8List? _decodeManagementImage(dynamic raw) {
    final text = (raw ?? '').toString().trim();
    if (text.isEmpty || text.startsWith('http://') || text.startsWith('https://')) {
      return null;
    }
    try {
      final clean = text.startsWith('data:image/')
          ? text.substring(text.indexOf(',') + 1)
          : text;
      if (clean.isEmpty) return null;
      return base64Decode(clean);
    } catch (_) {
      return null;
    }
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
    final logoUrl = (_data['schoolLogoUrl'] ?? '').toString().trim();
    final schoolCoverUrl = (_data['schoolCoverUrl'] ?? '').toString().trim();
    final committeeList = (_data['committeeMembers'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final principalInfo = _data['principal'] is Map
        ? Map<String, dynamic>.from(_data['principal'] as Map)
        : const <String, dynamic>{};

    final todayLogs = _session.attendanceLog.where((e) {
      final ts = (e['capturedAt'] as num?)?.toInt() ?? 0;
      return attendanceDay(DateTime.fromMillisecondsSinceEpoch(ts)) ==
          attendanceDay(DateTime.now());
    }).toList();
    final checkedInToday = todayLogs.any((e) => e['mode'] != 'exit');
    final checkedOutToday = todayLogs.any((e) => e['mode'] == 'exit');

    return LiquidGlassBackdrop(
      saarthiMobile: true,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: () {
                  final logoBytes = _decodeManagementImage(
                      _data['schoolLogoBase64'] ?? logoUrl);
                  if (logoBytes != null) {
                    return Image.memory(logoBytes,
                        width: 28, height: 28, fit: BoxFit.cover);
                  }
                  if (logoUrl.startsWith('http')) {
                    return Image.network(
                      logoUrl,
                      width: 28,
                      height: 28,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.school_rounded,
                        color: Color(0xFF00E6A8),
                        size: 24,
                      ),
                    );
                  }
                  return const Icon(
                    Icons.school_rounded,
                    color: Color(0xFF00E6A8),
                    size: 24,
                  );
                }(),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _session.schoolName.isNotEmpty
                      ? _session.schoolName
                      : 'School Monitor',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            PopupMenuButton<String>(
              icon: const Icon(Icons.settings_outlined),
              tooltip: 'Settings',
              onSelected: (v) {
                if (v == 'update') {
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
                if (v == 'logout') {
                  showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Are you sure?'),
                      content: const Text(
                          'Do you really want to logout from this device?'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Yes, Logout'),
                        ),
                      ],
                    ),
                  ).then((confirmed) {
                    if (confirmed == true) unawaited(_logout());
                  });
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'update', child: Text('App Update')),
                PopupMenuItem(
                  value: 'logout',
                  child: Text('Logout', style: TextStyle(color: Colors.redAccent)),
                ),
              ],
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: _mgmtTab == 0
                ? [
                    Text(
                      'Hello, ${pass.name}',
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${pass.designation} • Live School Monitor',
                      style: const TextStyle(fontSize: 12.5, color: Colors.white60),
                    ),
                    if (isPrincipal) ...[
                      const SizedBox(height: 14),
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
                                Icon(Icons.my_location_rounded,
                                    color: Color(0xFF00D9A5), size: 20),
                                SizedBox(width: 8),
                                Text(
                                  'Principal Radius Attendance',
                                  style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Available only inside the school GPS radius.',
                              style:
                                  TextStyle(fontSize: 12, color: Colors.white70),
                            ),
                            const SizedBox(height: 12),
                            if (checkedInToday && checkedOutToday)
                              const Text(
                                "✓ Today's Check-In & Check-Out completed. Next marking opens tomorrow.",
                                style: TextStyle(
                                    fontSize: 12.5,
                                    color: Color(0xFF00E6A8),
                                    fontWeight: FontWeight.w600),
                              )
                            else
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.icon(
                                      onPressed: _attendanceBusy || checkedInToday
                                          ? null
                                          : () => _markPrincipalAttendance('entry'),
                                      icon: const Icon(Icons.login_rounded),
                                      label: const Text('Check In'),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: _attendanceBusy || !checkedInToday || checkedOutToday
                                          ? null
                                          : () => _markPrincipalAttendance('exit'),
                                      icon: const Icon(Icons.logout_rounded),
                                      label: const Text('Check Out'),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Text(
                      'Live School Overview',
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
                      onTap: isPrincipal ? _openStaffAttendanceModal : null,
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
                  ]
                : _mgmtTab == 1
                    ? [
                        const Text(
                          'School Notices',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 12),
                        if (notices.isEmpty)
                          const Text('No recent notices published.')
                        else
                          for (final n in notices.take(10))
                            Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    n['title']?.toString() ?? 'Notice',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700),
                                  ),
                                  if ((n['body']?.toString() ?? '').isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        n['body'].toString(),
                                        style: const TextStyle(
                                            fontSize: 12.5,
                                            color: Colors.white70),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                      ]
                    : [
                        // FB-Style Cover + Photo Profile
                        Container(
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.12)),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                height: 112,
                                width: double.infinity,
                                child: DecoratedBox(
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Color(0xFF0A4D45),
                                        Color(0xFF0E7C6B),
                                        Color(0xFF145277)
                                      ],
                                    ),
                                  ),
                                  child: () {
                                    if (_mgmtCoverBytes != null) {
                                      return Image.memory(
                                        _mgmtCoverBytes!,
                                        fit: BoxFit.cover,
                                        gaplessPlayback: true,
                                      );
                                    }
                                    if (schoolCoverUrl.startsWith('http')) {
                                      return Image.network(schoolCoverUrl,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const SizedBox.shrink());
                                    }
                                    return const SizedBox.shrink();
                                  }(),
                                ),
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 0, 16, 16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Transform.translate(
                                      offset: const Offset(0, -34),
                                      child: CircleAvatar(
                                        radius: 37,
                                        backgroundColor: const Color(0xFF041E1C),
                                        child: () {
                                          final photoRaw = (_data['personPhotoBase64'] ??
                                                  _data['personPhotoUrl'] ??
                                                  _data['photoUrl'] ??
                                                  '')
                                              .toString()
                                              .trim();
                                          if (_mgmtPhotoBytes != null) {
                                            return ClipOval(
                                              child: Image.memory(
                                                _mgmtPhotoBytes!,
                                                width: 68,
                                                height: 68,
                                                fit: BoxFit.cover,
                                                gaplessPlayback: true,
                                              ),
                                            );
                                          }
                                          if (photoRaw.startsWith('http')) {
                                            return CircleAvatar(
                                              radius: 34,
                                              backgroundImage:
                                                  NetworkImage(photoRaw),
                                              onBackgroundImageError: (_, __) {},
                                            );
                                          }
                                          return CircleAvatar(
                                            radius: 34,
                                            backgroundColor:
                                                const Color(0xFF00D9A5)
                                                    .withValues(alpha: 0.2),
                                            child: Text(
                                              pass.name.isNotEmpty
                                                  ? pass.name[0].toUpperCase()
                                                  : 'M',
                                              style: const TextStyle(
                                                  fontSize: 26,
                                                  fontWeight: FontWeight.w800,
                                                  color: Color(0xFF00D9A5)),
                                            ),
                                          );
                                        }(),
                                      ),
                                    ),
                                    Transform.translate(
                                      offset: const Offset(0, -22),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(pass.name,
                                              style: const TextStyle(
                                                  fontSize: 21,
                                                  fontWeight: FontWeight.w800)),
                                          const SizedBox(height: 6),
                                          Chip(
                                            visualDensity: VisualDensity.compact,
                                            label: Text(
                                              isPrincipal
                                                  ? 'PRINCIPAL'
                                                  : 'COMMITTEE',
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.12)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Profile Details',
                                  style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 8),
                              Text('Designation: ${pass.designation}',
                                  style: const TextStyle(color: Colors.white70)),
                              Text(
                                  'School: ${_session.schoolName.isNotEmpty ? _session.schoolName : pass.schoolId}',
                                  style: const TextStyle(color: Colors.white70)),
                              if ((_data['fatherName']?.toString().trim() ?? '').isNotEmpty)
                                Text("Father's Name: ${_data['fatherName']}",
                                    style: const TextStyle(color: Colors.white70)),
                              if ((_data['subject']?.toString().trim() ?? '').isNotEmpty)
                                Text('Subject: ${_data['subject']}',
                                    style: const TextStyle(color: Colors.white70)),
                              if ((_data['qualification']?.toString().trim() ?? '').isNotEmpty)
                                Text('Qualification: ${_data['qualification']}',
                                    style: const TextStyle(color: Colors.white70)),
                              if ((_data['joiningDate']?.toString().trim() ?? '').isNotEmpty)
                                Text('Joining Date: ${_data['joiningDate']}',
                                    style: const TextStyle(color: Colors.white70)),
                              if ((_data['mobile'] ?? _data['phone'])?.toString().trim().isNotEmpty ?? false)
                                Text('Mobile: +91 ${_data['mobile'] ?? _data['phone']}',
                                    style: const TextStyle(color: Colors.white70)),
                              if ((_data['address']?.toString().trim() ?? '').isNotEmpty)
                                Text('Address: ${_data['address']}',
                                    style: const TextStyle(color: Colors.white70)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        if (isPrincipal) ...[
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.12)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Student Complaints (Read Only)',
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700)),
                                const SizedBox(height: 8),
                                if ((_data['studentComplaints'] as List? ?? const []).isEmpty)
                                  const Text(
                                      'No student complaints received yet.',
                                      style: TextStyle(color: Colors.white60))
                                else
                                  for (final c in (_data['studentComplaints'] as List).whereType<Map>().take(20)) ...[
                                    Text(
                                      '${c['studentName'] ?? 'Student'} (Class ${c['studentClass'] ?? '-'} • Roll ${c['studentRoll'] ?? '-'})',
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(c['message']?.toString() ?? '',
                                        style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
                                    if ((c['reply']?.toString().trim() ?? '').isNotEmpty)
                                      Text('School Reply: ${c['reply']}',
                                          style: const TextStyle(color: Color(0xFF55E7D4), fontSize: 12)),
                                    const Divider(color: Colors.white12),
                                  ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        if (isPrincipal)
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.12)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('School Committee Members',
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700)),
                                const SizedBox(height: 8),
                                if (committeeList.isEmpty)
                                  const Text(
                                      'Committee member contacts will appear after school sync.',
                                      style: TextStyle(color: Colors.white60))
                                else
                                  for (final c in committeeList) ...[
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(c['name']?.toString() ?? '',
                                                  style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700)),
                                              Text(
                                                '${c['designation'] ?? 'Committee'} • ${c['mobile'] ?? c['phone'] ?? ''}',
                                                style: const TextStyle(
                                                    fontSize: 12,
                                                    color: Colors.white60),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if ((c['mobile'] ?? c['phone'] ?? '')
                                            .toString()
                                            .trim()
                                            .isNotEmpty)
                                          IconButton.filled(
                                            tooltip: 'Call',
                                            onPressed: () => _dialPhone(
                                                (c['mobile'] ?? c['phone'])
                                                    .toString()),
                                            icon: const Icon(Icons.call,
                                                size: 18),
                                          ),
                                      ],
                                    ),
                                    const Divider(color: Colors.white12),
                                  ],
                              ],
                            ),
                          )
                        else
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.12)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Principal Contact',
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700)),
                                const SizedBox(height: 10),
                                if ((principalInfo['mobile'] ??
                                        principalInfo['phone'] ??
                                        '')
                                    .toString()
                                    .trim()
                                    .isEmpty)
                                  const Text(
                                      'Principal contact will appear after school sync.',
                                      style: TextStyle(color: Colors.white60))
                                else
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                                principalInfo['name']
                                                        ?.toString() ??
                                                    'Principal',
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w700)),
                                            Text(
                                              'Principal • ${principalInfo['mobile'] ?? principalInfo['phone']}',
                                              style: const TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.white60),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton.filled(
                                        tooltip: 'Call Principal',
                                        onPressed: () => _dialPhone(
                                            (principalInfo['mobile'] ??
                                                    principalInfo['phone'])
                                                .toString()),
                                        icon: const Icon(Icons.call, size: 18),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                      ],
          ),
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _mgmtTab,
          onDestinationSelected: (i) => setState(() => _mgmtTab = i),
          destinations: const [
            NavigationDestination(
                icon: Icon(Icons.analytics_outlined), label: 'Monitor'),
            NavigationDestination(
                icon: Icon(Icons.notifications_none), label: 'Notices'),
            NavigationDestination(
                icon: Icon(Icons.person_outline), label: 'Profile'),
          ],
        ),
      ),
    );
  }
}
