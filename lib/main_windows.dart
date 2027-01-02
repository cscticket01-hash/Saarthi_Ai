import 'windows/windows_appearance.dart';
import 'windows/windows_sync_system_health.dart';
import 'shared/liquid_glass_theme.dart';
import 'shared/vidya_saarthi_logo.dart';
import 'windows/windows_device_management.dart';
import 'windows/windows_student_import.dart';
import 'windows/windows_clean_install_entry.dart';
import 'windows_connect/managed_school_session.dart';
import 'windows/windows_managed_school_gate.dart';
import 'shared/school_cloud_engine.dart';
import 'windows_connect/central_school_cloud.dart';
import 'windows/windows_ui_localization.dart';

import 'dart:async';
import 'dart:ui' show PointerDeviceKind, PlatformDispatcher;
import 'windows/windows_runtime_diagnostics.dart';
import 'windows/windows_inactivity_timer.dart';

import 'windows/windows_platform_client.dart';
import 'windows/windows_license_gate.dart';

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/material.dart' hide Text, InputDecoration;
import 'package:flutter/services.dart';

import 'main_dashboard_screen_windows.dart';
import 'windows/windows_html_shim.dart' as windows_html;
import 'windows/windows_local_auth.dart';
import 'windows/windows_local_session.dart';
import 'windows/windows_local_settings.dart';
import 'windows/windows_local_storage.dart';
import 'windows_local_firestore.dart';
import 'windows/windows_connection_center.dart';
import 'windows/windows_admin_setup.dart';
import 'windows/windows_update_manager.dart';
import 'windows/windows_admin_security.dart';
import 'windows/windows_update_manager.dart';

final _schoolNavigatorKey = GlobalKey<NavigatorState>();

/// Native typing, mouse movement and scrolling all count as user activity.
class WindowsActivityMonitor extends StatefulWidget {
  const WindowsActivityMonitor({super.key, required this.child, this.onActivity});
  final Widget child;
  final VoidCallback? onActivity;
  @override
  State<WindowsActivityMonitor> createState() => _WindowsActivityMonitorState();
}

class _WindowsActivityMonitorState extends State<WindowsActivityMonitor> {
  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    // Only an actual mouse-button click inside this application renews App Lock.
    // Keyboard, hover, mouse movement, scrolling, touch and other apps do not.
    onPointerDown: (event) {
      if (event.kind == PointerDeviceKind.mouse) {
        (widget.onActivity ?? windows_html.document.dispatchClick)();
        // A normal user click can promptly renew a stale online session.
        // Internal throttling avoids a server request for every click.
        unawaited(WindowsRuntimeDiagnostics.background('activity.connection_refresh',
          ()async{await SchoolCloudEngine.current.refreshAfterNetworkUse();}));
      }
    },
    child: widget.child,
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final previousFlutterError=FlutterError.onError;
  FlutterError.onError=(details){
    WindowsRuntimeDiagnostics.record('framework.error',error:details.exception,stack:details.stack);
    if(previousFlutterError!=null)previousFlutterError(details);
    else FlutterError.presentError(details);
  };
  final previousPlatformError=PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError=(error,stack){
    WindowsRuntimeDiagnostics.record('isolate.unhandled',error:error,stack:stack);
    // Preserve the existing fatal-error policy.
    return previousPlatformError?.call(error,stack)??false;
  };
  WindowsRuntimeDiagnostics.record('startup.begin');
  var stage='startup.appearance';
  try{
  await WindowsAppearance.restore();
  stage='startup.activation_recovery';
  await recoverLocalActivationBeforeStorage();
  try {
    await WindowsLocalSecurity.initialize();
  } catch (_) {
    debugPrint('App Lock storage will be retried by the startup lock.');
  }
  stage='startup.local_storage';
  await WindowsLocalStorage.initialize();
  try {
    await WindowsUpdateManager.cleanupOldInstallers();
  } catch (_) {}
  stage='startup.local_session';
  await WindowsLocalSession.initialize();
  ManagedSchoolSession.startAppearanceControl();
  try {
    await FirebaseAuth.instance.bootstrapLocalUser();
  } catch (_) {
    debugPrint('Saved identity will be retried by the school startup gate.');
  }

  if (WindowsLocalSession.loggedOut) {
    await FirebaseAuth.instance.signOut();
  }

  windows_html.setSchoolStorageNamespace('local');
  unawaited(
    WindowsPlatformClient.instance.initialize().catchError((Object e) {
      debugPrint('Platform startup verification deferred.');
    }),
  );
  stage='startup.run_app';
  runApp(const VidyaSaarthiWindowsApp());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(applyWindowsNativeTitleBar());
    final overlayContext = _schoolNavigatorKey.currentState?.overlay?.context;
    if (overlayContext != null && overlayContext.mounted) {
      unawaited(WindowsUpdateManager.promptIfAvailable(overlayContext));
    }
  });
  WindowsRuntimeDiagnostics.record('startup.app_started');
  }catch(error,stack){
    WindowsRuntimeDiagnostics.record(stage,error:error,stack:stack);
    rethrow;
  }
}

class VidyaSaarthiWindowsApp extends StatelessWidget {
  const VidyaSaarthiWindowsApp({
    super.key,
    this.initializeConnections = WindowsConnectionCenter.initialize,
  });

  final Future<void> Function() initializeConnections;

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return WindowsSyncHealthSessionScope(child: ListenableBuilder(
      listenable: Listenable.merge([WindowsAppearance.mode, WindowsAppearance.brand, WindowsAppearance.changes]),
      builder: (context, _) => ValueListenableBuilder<String>(
        valueListenable: WindowsUiLanguage.changed,
        builder: (context, language, _) => MaterialApp(
          navigatorKey: _schoolNavigatorKey,
          locale: Locale(language),
          supportedLocales: const [
            Locale('en'),
            Locale('hi'),
            Locale('bn'),
            Locale('as'),
          ],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          title: 'Vidya Saarthi',
          debugShowCheckedModeBanner: false,

          themeMode: WindowsAppearance.mode.value,
          theme: WindowsAppearance.theme(Brightness.light),
          darkTheme: WindowsAppearance.theme(Brightness.dark),
          builder: (context, child) {
            final content = WindowsActivityMonitor(
              child: child ?? const SizedBox.shrink(),
            );
            final gated = WindowsManagedSchoolGate(
              child: content,
              legacy: WindowsLicenseGate(child: content),
              onAuthenticated: () => _schoolNavigatorKey.currentState
                  ?.pushNamedAndRemoveUntil('/', (route) => false),
            );
            // Only the published glass preset uses the atmospheric backdrop.
            // Authentication, App Lock and school routing stay unchanged.
            return (WindowsAppearance.presetId == 'midnight-glass' || WindowsAppearance.presetId == 'aurora-liquid-glass')
                ? LiquidGlassBackdrop(child: gated, aurora: WindowsAppearance.presetId == 'aurora-liquid-glass')
                : gated;
          },
          routes: {
            '/admin/device-management': (_) =>
                const WindowsDeviceManagementRoute(child:WindowsDeviceManagement()),
            '/admin/student-import': (_) =>
                const WindowsStartupGate(child: WindowsAdminSecurityGate(child: WindowsStudentImport())),
            '/first-run': (_) => const WindowsFirstRunSecuritySetup(),
            '/admin-setup': (_) => const WindowsAdminSetupScreen(),
            '/school-login': (_) => WindowsStartupFlow(
                  initializeConnections: initializeConnections,
                  offerRestore: false,
                ),
            '/local-login': (_) =>
                const WindowsStartupGate(child: WindowsLocalDashboardGate()),
            '/dashboard': (_) => const WindowsLocalDashboardGate(),
          },
          home: WindowsStartupFlow(
            initializeConnections: initializeConnections,
            offerRestore: false,
          ),
        ),
      ),
    ));
  }
}

/// After central account/licence verification, select the exact tenant cache
/// and resolve saved registration before allowing first setup or the dashboard.
class WindowsStartupFlow extends StatefulWidget {
  const WindowsStartupFlow({
    super.key,
    this.initializeConnections = WindowsConnectionCenter.initialize,
    this.checkSetup = WindowsAdminSetup.completed,
    this.offerRestore = false,
    this.freshInstallationProbe,
  });

  final Future<void> Function() initializeConnections;
  final Future<bool> Function() checkSetup;
  final bool offerRestore;
  final Future<bool> Function()? freshInstallationProbe;

  @override
  State<WindowsStartupFlow> createState() => _WindowsStartupFlowState();
}

class _WindowsStartupFlowState extends State<WindowsStartupFlow> {
  bool _loading = true;
  bool _setupDone = false;
  bool _managed = false;
  bool _openAfterSetup = false;
  bool _chooseFresh = false;
  String? _restoreError;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _activateIssuedLicence() async {
    final saved = await CentralSchoolCloud.saved();
    if (!mounted || saved['managed'] != true) return;
    final key = TextEditingController();
    bool submitting = false;
    String? problem;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => StatefulBuilder(
          builder: (dialog, update) => AlertDialog(
            title: const Text('Activate this school licence'),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Use only the key already issued for this same school. Students, Drive files and local data are not changed.'),
                  TextField(
                    controller: key,
                    enabled: !submitting,
                    decoration: const InputDecoration(labelText: 'Existing school licence key'),
                  ),
                  if (problem != null) Text(problem!),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: submitting ? null : () => Navigator.pop(dialog),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: submitting ? null : () async {
                  if (key.text.trim().isEmpty) {
                    update(() => problem = 'Enter the key issued for this school.');
                    return;
                  }
                  update(() { submitting = true; problem = null; });
                  try {
                    final response = await ManagedSchoolSession.call(
                      'managed/licence/activate', {'key': key.text.trim()});
                    if (response['success'] != true ||
                        response['schoolId'] != saved['schoolId'] ||
                        response['activated'] != true || response['allowed'] != true) {
                      throw StateError('Licence activation was not verified.');
                    }
                    if (dialog.mounted) Navigator.pop(dialog);
                    if (mounted) await _prepare();
                  } catch (_) {
                    if (dialog.mounted) {
                      update(() {
                        submitting = false;
                        problem = 'Activation could not be verified for this school. Check the issued key and retry. No data was changed.';
                      });
                    }
                  }
                },
                child: Text(submitting ? 'Verifying…' : 'Activate licence'),
              ),
            ],
          ),
        ),
      );
    } finally {
      key.clear();
      key.dispose();
    }
  }

  Future<void> _prepare({bool skipRestoreChoice = false}) async {
    if (mounted)
      setState(() {
        _loading = true;
        _restoreError = null;
      });
    try {
      // Offer recovery before cloud cache hydration can populate a fresh install.
      final saved = await CentralSchoolCloud.saved();
      if (mounted) _managed = saved['managed'] == true;
      if (widget.offerRestore &&
          !skipRestoreChoice &&
          saved['managed'] == true &&
          await (widget.freshInstallationProbe != null
              ? widget.freshInstallationProbe!()
              : (await localRecoveryService()).isFreshInstallation())) {
        if (mounted)
          setState(() {
            _chooseFresh = true;
            _loading = false;
          });
        return;
      }
      _chooseFresh = false;
      // Select the authenticated tenant cache before inspecting registration.
      await widget.initializeConnections();
      await WindowsLocalSecurity.initialize();
      final done = await widget.checkSetup();
      final currentIdentity = await CentralSchoolCloud.saved();
      final managed = currentIdentity['managed'] == true;
      final openAfterSetup = managed && WindowsAdminSetup.consumeCompletedSetup(
        currentIdentity['schoolId'].toString(), currentIdentity['uid'].toString());
      if (!mounted) return;
      setState(() {
        _setupDone = done;
        _managed = managed;
        _openAfterSetup = openAfterSetup;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _restoreError = 'School profile could not be restored. $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    if (_loading) {
      return const VidyaSaarthiStartupSplash();
    }
    if (_chooseFresh)
      return Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Set up this Windows installation', textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () {
                      try {
                        openCleanInstallRestore(context);
                      } catch (_) {}
                    },
                    child: const Text('Restore Existing School'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => _prepare(skipRestoreChoice: true),
                    child: const Text('Continue school setup'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    if (_restoreError != null)
      return Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_restoreError!.replaceFirst('Bad state: ', '').replaceFirst('FormatException: ', ''), textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _prepare,
                    child: const Text('Retry school profile restore'),
                  ),
                  if (_managed) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _activateIssuedLicence,
                      child: const Text('Activate already-issued school licence'),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () async {
                      await ManagedSchoolSession.logout();
                    },
                    child: const Text('Sign out and choose school account'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    if (_managed) {
      if (!_setupDone) return const WindowsAdminSetupScreen();
      if (!WindowsLocalSecurity.configured) return const WindowsFirstRunSecuritySetup();
      if (_openAfterSetup) return const WindowsLocalDashboardGate();
      return Column(
        children: [
          if (WindowsAdminSetup.restoreNotice.isNotEmpty)
            Material(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(WindowsAdminSetup.restoreNotice),
              ),
            ),
          const Expanded(
            child: Stack(
              children: [
                WindowsStartupGate(child: WindowsLocalDashboardGate()),
                Positioned(
                  top: 14,
                  right: 16,
                  child: WindowsUpdateCornerNotification(),
                ),
              ],
            ),
          ),
        ],
      );
    }
    // Fresh install: local-first Admin Setup before the dashboard.
    if (!_setupDone && !WindowsLocalSecurity.configured) {
      return const WindowsAdminSetupScreen();
    }
    // School/cloud initialization is already running in the background.
    // Never add a second online-startup screen or a duplicate connection check.
    return WindowsLocalSession.loggedOut
        ? const WindowsLocalLoginScreen()
        : const WindowsStartupGate(child: WindowsLocalDashboardGate());
  }
}

/// Requires the existing local password before showing a saved dashboard.
/// Central authentication and licensing are enforced by the outer startup gate.
class WindowsStartupGate extends StatefulWidget {
  const WindowsStartupGate({
    super.key,
    required this.child,
    this.prepareLock,
    this.completeUnlock,
  });

  final Widget child;
  final Future<bool> Function()? prepareLock;
  final Future<void> Function()? completeUnlock;

  @override
  State<WindowsStartupGate> createState() => _WindowsStartupGateState();
}

class _WindowsStartupGateState extends State<WindowsStartupGate> {
  final _password = TextEditingController();
  bool _loading = true;
  bool _locked = false;
  String? _error;
  String _schoolName = '';
  bool _success = false, _unlocking = false, _obscure = true;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    try {
      if (widget.prepareLock != null) {
        final locked = await widget.prepareLock!();
        if (mounted)
          setState(() {
            _locked = locked;
            _loading = false;
          });
        return;
      }
      await WindowsLocalSecurity.initialize();
      final shouldLock = WindowsLocalSecurity.configured;
      _schoolName = WindowsAdminSetup.schoolName;
      if (shouldLock) {
        final origin = FirebaseFirestore.instance.activeProfileId;
        final profile =
            (await FirebaseFirestore.instance
                    .collection('school_config')
                    .doc('school_profile_cache')
                    .get())
                .data();
        if (FirebaseFirestore.instance.activeProfileId != origin)
          throw StateError('School changed. Reopen the app.');
        _schoolName = profile?['schoolName']?.toString().trim() ?? _schoolName;
      }
      if (!mounted) return;
      if (shouldLock) unawaited(ManagedSchoolSession.reportAppearanceLock(true));
      setState(() {
        _locked = shouldLock;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _locked = true;
        _error = 'Could not load App Lock password. Please restart the app.';
      });
    }
  }

  Future<void> _forgotPassword() async {
    if (_unlocking) return;
    setState(() => _unlocking = true);
    try {
      final saved = await CentralSchoolCloud.saved();
      final schoolId = saved['schoolId']?.toString();
      if (saved['managed'] != true || schoolId == null || schoolId.isEmpty) {
        throw StateError('Recovery requires the registered school account.');
      }
      if (!mounted) return;
      final reset = await showDialog<bool>(
        context: context, barrierDismissible: false,
        builder: (_) => const _AppLockRecoveryDialog(),
      );
      if (mounted && reset == true) {
        _password.clear();
        setState(() => _error = null);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password changed. Unlock with your new password.')));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _unlocking = false);
    }
  }

  Future<void> _unlock() async {
    if (_unlocking) return;
    final password = _password.text;
    if (WindowsLocalSecurity.verifyPassword(password)) {
      setState((){_unlocking=true;_success=true;_error=null;});
      _password.clear();
      final successAnimation=Future<void>.delayed(const Duration(milliseconds:220));
      final origin = FirebaseFirestore.instance.activeProfileId;
      void own() {
        if (FirebaseFirestore.instance.activeProfileId != origin)
          throw StateError('School changed. Reopen the app.');
      }

      try {
        own();
        if (widget.completeUnlock != null)
          await widget.completeUnlock!();
        else {
          await WindowsLocalSession.markLoggedIn();
          own();
          await FirebaseAuth.instance.bootstrapLocalUser();
        }
        own();
        unawaited(ManagedSchoolSession.refreshAppearanceAtUnlock());
        await successAnimation;
        own();
        if (!mounted) return;
        if (mounted)
          setState(() {
            _locked = false;
            _success = false;
            _unlocking = false;
          });
      } catch (e) {
        if (mounted)
          setState(() {
            _success = false;
            _unlocking = false;
            _error = '$e';
          });
      }
      return;
    }
    setState(() => _error = 'Galat App Password.');
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    if (_loading) {
      return const VidyaSaarthiStartupSplash();
    }

    if (!_locked) return widget.child;
    if (_success)
      return Scaffold(
        body: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 500),
            builder: (context, value, child) => Opacity(
              opacity: value,
              child: Transform.scale(scale: 0.85 + value * 0.15, child: child),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle, color: WindowsAppearance.foreground(Color(0xFF00D9A5)), size: 76),
                SizedBox(height: 18),
                Text(
                  'Login Successful',
                  style: TextStyle(fontFamily: 'Segoe UI', fontSize: 26, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        ),
      );

    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xFF0B141A)),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Card(
              color: WindowsAppearance.background(const Color(0xFF172229)),
              child: Padding(
                padding: const EdgeInsets.all(26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.lock_rounded,
                      color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                      size: 42,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _schoolName.isEmpty ? 'Vidya Saarthi' : _schoolName,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Colors.white),
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _password,
                      enabled: !_unlocking,
                      autofocus: true,
                      obscureText: _obscure,
                      onSubmitted: (_) => _unlock(),
                      style: TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Colors.white),
                      ),
                      decoration: InputDecoration(
                        labelText: 'App Lock Password',
                        errorText: _error,
                        prefixIcon: const Icon(Icons.password_rounded),
                        suffixIcon: IconButton(
                          tooltip: _obscure ? 'Show password' : 'Hide password',
                          onPressed: () => setState(() => _obscure = !_obscure),
                          icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility),
                        ),
                        filled: true,
                        fillColor: WindowsAppearance.background(
                          const Color(0xFF0F191F),
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _unlocking?null:_unlock,
                      icon: _unlocking?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.login_rounded),
                      label: const Text('Unlock App'),
                      style: FilledButton.styleFrom(
                        backgroundColor: WindowsAppearance.primary,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextButton(onPressed: _unlocking ? null : _forgotPassword, child: const Text('Forgot Password?')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WindowsLocalDashboardGate extends StatelessWidget {
  const WindowsLocalDashboardGate({super.key});

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    // The startup App Lock already protects entry. No intermediate button.
    return const WindowsAdminSessionDashboard();
  }
}

/// Start the administration session timer after entering the dashboard.
class WindowsAdminSessionDashboard extends StatefulWidget {
  const WindowsAdminSessionDashboard({super.key});
  @override
  State<WindowsAdminSessionDashboard> createState() =>
      _WindowsAdminSessionDashboardState();
}

class _WindowsAdminSessionDashboardState
    extends State<WindowsAdminSessionDashboard> {
  @override
  void initState() {
    super.initState();
    final storage = windows_html.window.localStorage;
    unawaited(ManagedSchoolSession.reportAppearanceLock(false));
    storage['saarthi_portal_role_v1'] = 'admin';
    storage['saarthi_portal_expiry_v1'] = DateTime.now()
        .add(windowsIdleTimeout)
        .millisecondsSinceEpoch
        .toString();
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return const AdminDashboardScreen();
  }
}

class WindowsLocalLoginScreen extends StatefulWidget {
  const WindowsLocalLoginScreen({super.key});

  @override
  State<WindowsLocalLoginScreen> createState() =>
      _WindowsLocalLoginScreenState();
}

class _WindowsLocalLoginScreenState extends State<WindowsLocalLoginScreen> {
  final _adminId = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(ManagedSchoolSession.reportAppearanceLock(true));
    _adminId.text = WindowsLocalSecurity.adminId;
  }

  Future<void> _login() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _adminId.text,
        password: _password.text,
      );
      await WindowsLocalSession.markLoggedIn();
      await ManagedSchoolSession.refreshAppearanceAtUnlock();
      if (!mounted) return;
      final navigator = Navigator.of(context);
      navigator.pushNamedAndRemoveUntil('/dashboard', (route) => false);
      // Open the dashboard first. An optional network/update check must not
      // leave a successfully authenticated user waiting on the login screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final overlayContext = navigator.overlay?.context;
        if (overlayContext != null && overlayContext.mounted) {
          unawaited(WindowsUpdateManager.promptIfAvailable(overlayContext));
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e
            .toString()
            .replaceFirst('FirebaseAuthException: ', '')
            .replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _adminId.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return _LocalAuthShell(
      title: 'Vidya Saarthi',
      subtitle: 'LOCAL ADMIN LOGIN',
      description: 'Sign in with your local Admin ID and Password to unlock the Windows app.',
      children: [
        TextField(
          key: const ValueKey('local-admin-id'),
          controller: _adminId,
          enabled: !_busy,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          decoration: const InputDecoration(
            labelText: 'Local Admin ID',
            prefixIcon: Icon(Icons.person_outline_rounded),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('local-admin-password'),
          controller: _password,
          enabled: !_busy,
          obscureText: _obscure,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          onSubmitted: (_) => _login(),
          decoration: InputDecoration(
            labelText: 'Local Password',
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent))),
        ],
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: FilledButton.icon(
            onPressed: _busy ? null : _login,
            icon: _busy
                ? SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: WindowsAppearance.foreground(Colors.white),
                    ),
                  )
                : const Icon(Icons.login_rounded),
            label: Text(_busy ? 'Opening...' : 'Open Vidya Saarthi'),
          ),
        ),
      ],
    );
  }
}

class WindowsFirstRunSecuritySetup extends StatefulWidget {
  const WindowsFirstRunSecuritySetup({super.key});

  @override
  State<WindowsFirstRunSecuritySetup> createState() =>
      _WindowsFirstRunSecuritySetupState();
}

class _WindowsFirstRunSecuritySetupState
    extends State<WindowsFirstRunSecuritySetup> {
  final _adminId = TextEditingController(text: 'School app');
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  Future<void> _save() async {
    if (_busy) return;
    if (_password.text != _confirm.text) {
      setState(() => _error = 'Password match nahi kar raha.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await WindowsLocalSecurity.create(
        adminId: _adminId.text,
        password: _password.text,
      );
      await FirebaseAuth.instance.refreshLocalUser();
      await WindowsLocalSession.markLoggedIn();
      if (!mounted) return;
      Navigator.of(context)
          .pushNamedAndRemoveUntil('/dashboard', (route) => false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e
            .toString()
            .replaceFirst('FormatException: ', '')
            .replaceFirst('Bad state: ', '');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _adminId.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return _LocalAuthShell(
      title: 'Vidya Saarthi',
      subtitle: 'CREATE APP LOCK',
      description: 'Create an App Lock password. After 1 hour of inactivity, this password will be required to unlock the app.',
      children: [
        TextField(
          controller: _password,
          enabled: !_busy,
          obscureText: _obscure,
          decoration: InputDecoration(
              labelText: 'App Lock Password',
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _confirm,
          enabled: !_busy,
          obscureText: _obscure,
          onSubmitted: (_) => _save(),
          decoration: const InputDecoration(
            labelText: 'Confirm Password',
            prefixIcon: Icon(Icons.verified_user_outlined),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent))),
        ],
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: FilledButton.icon(
            onPressed: _busy ? null : _save,
            icon: _busy
                ? SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: WindowsAppearance.foreground(Colors.white),
                    ),
                  )
                : const Icon(Icons.arrow_forward_rounded),
            label: Text(_busy ? 'Saving...' : 'Create Lock & Open App'),
          ),
        ),
      ],
    );
  }
}

class _LocalAuthShell extends StatelessWidget {
  const _LocalAuthShell({
    required this.title,
    required this.subtitle,
    required this.description,
    required this.children,
  });

  final String title;
  final String subtitle;
  final String description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xFF06171D)),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(30),
            decoration: BoxDecoration(
              color: WindowsAppearance.background(const Color(0xFF0A1E26)),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(
                color: WindowsAppearance.outline(const Color(0xFF00E8D0).withOpacity(0.35)),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: WindowsAppearance.gradientColors([Color(0xFF33E9D0), Color(0xFF00A8FF)]),
                    ),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Icon(
                    Icons.admin_panel_settings_rounded,
                    color: WindowsAppearance.foreground(Colors.white),
                    size: 38,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white),
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  subtitle,
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  description,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white54),
                    fontSize: 11,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 22),
                ...children,
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }
}

// PR #419 recovery release: compatible production broker verified live.
class _AppLockRecoveryDialog extends StatefulWidget {
  const _AppLockRecoveryDialog();
  @override
  State<_AppLockRecoveryDialog> createState() => _AppLockRecoveryDialogState();
}

class _AppLockRecoveryDialogState extends State<_AppLockRecoveryDialog> {
  final _school = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false, _verified = false;
  String? _message;

  @override
  void dispose() {
    WindowsLocalSecurity.cancelAppLockRecovery();
    _school.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    setState(() { _busy = true; _verified = false; _message = null; });
    try {
      await WindowsLocalSecurity.verifySchoolForAppLockRecovery(
        schoolId: _school.text);
      if (!mounted) return;
      setState(() {
        _verified = true;
        _message = 'School verified. Set your new App Lock password within 2 minutes.';
      });
    } catch (e) {
      if (mounted) setState(() => _message = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _verifyAgain() {
    WindowsLocalSecurity.cancelAppLockRecovery();
    _new.clear();
    _confirm.clear();
    setState(() { _verified = false; _message = null; });
  }

  Future<void> _reset() async {
    if (_new.text != _confirm.text || _new.text.length < 6 ||
        _new.text.length > 128) {
      setState(() => _message = 'Enter matching App Lock passwords (6–128 characters).');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      await WindowsLocalSecurity.recoverWithSchoolApproval(
        newPassword: _new.text, confirmPassword: _confirm.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        _verifyAgain();
        setState(() => _message = e.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reset App Lock Password'),
    content: SizedBox(width: 400, child: SingleChildScrollView(child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Enter the registered School ID. Internet is required for verification; Google Drive is not required.'),
        const SizedBox(height: 16),
        TextField(controller: _school, enabled: !_busy && !_verified,
          autocorrect: false, decoration: const InputDecoration(labelText: 'School ID')),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: _busy ? null : _verified ? _verifyAgain : _verify,
          child: Text(_verified ? 'Verify again' : 'Verify School')),
        if (_verified) ...[
          const Divider(),
          const Text('School verified'),
          TextField(controller: _new, enabled: !_busy, obscureText: true,
            decoration: const InputDecoration(labelText: 'New App Lock Password')),
          const SizedBox(height: 8),
          TextField(controller: _confirm, enabled: !_busy, obscureText: true,
            decoration: const InputDecoration(labelText: 'Confirm App Lock Password')),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
      ]))),
    actions: [
      TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        child: const Text('Cancel')),
      if (_verified) FilledButton(onPressed: _busy ? null : _reset,
        child: const Text('Reset Password')),
    ],
  );
}
