import 'windows_appearance.dart';
import 'windows_daily_access_guard.dart';
import 'dart:async';

import '../shared/school_cloud_engine.dart';
import 'windows_service_status.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../windows_connect/managed_school_session.dart';
import '../main_dashboard_screen_windows.dart' show WindowsLicenseSettingsPanel, WindowsLicenseStore;
import '../windows_sync_engine.dart';
import 'windows_admin_setup.dart';
import 'windows_update_manager.dart';

class WindowsManagedSchoolGate extends StatefulWidget {
  const WindowsManagedSchoolGate({
    super.key,
    required this.child,
    required this.legacy,
    this.onAuthenticated,
    this.engine,
  });
  final SchoolCloudEngine? engine;
  final Widget child, legacy;
  final VoidCallback? onAuthenticated;
  @override
  State<WindowsManagedSchoolGate> createState() =>
      _WindowsManagedSchoolGateState();
}

class _WindowsManagedSchoolGateState extends State<WindowsManagedSchoolGate> {
  late final SchoolCloudEngine engine;
  late final bool Function(String) _dailyAdmissionBlocked;
  bool routed = false;
  bool _activatingLicence = false;
  bool _continuingTrial = false;
  String? error;
  final licence = TextEditingController();
  Timer? expiryTimer;
  Timer? _dailyDisclaimerTimer;
  bool _showDailyDisclaimer = false;
  @override
  void initState() {
    super.initState();
    engine = widget.engine ?? SchoolCloudEngine();
    SchoolCloudEngine.mount(engine);
    _dailyAdmissionBlocked = (school) =>
      engine.identity?['schoolId'] == school && engine.dailyOnlineReadOnly;
    WindowsDailyAccessGuard.install(_dailyAdmissionBlocked);
    engine.addListener(updated);
    WindowsSyncEngine.instance.state.addListener(updated);
    WindowsServiceStatus.instance.addListener(updated);
    ManagedSchoolSession.changed.addListener(sessionChanged);
    unawaited(
      engine.restore().then((_) async {
        if (!ManagedSchoolSession.loggedInThisRun &&
            engine.identity?['managed'] == true &&
            engine.access?['registrationState'] == 'new') {
          await ManagedSchoolSession.logout();
        }
      }),
    );
    expiryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (engine.access != null && !engine.canOpen && mounted) setState(() {});
    });
  }

  void updated() {
    if (!engine.dailyOnlineReadOnly) {
      _dailyDisclaimerTimer?.cancel();
      _dailyDisclaimerTimer = null;
      _showDailyDisclaimer = false;
    }
    if (mounted) setState(() {});
  }

  void _queueDailyDisclaimer() {
    if (_dailyDisclaimerTimer != null || _showDailyDisclaimer) return;
    _dailyDisclaimerTimer = Timer(const Duration(seconds: 3), () {
      _dailyDisclaimerTimer = null;
      if (mounted && engine.dailyOnlineReadOnly) {
        setState(() => _showDailyDisclaimer = true);
      }
    });
  }

  void sessionChanged() {
    final previousSchool = engine.identity?['schoolId'];
    final previousUid = engine.identity?['uid'];
    routed = false;
    unawaited(
      engine.restore().then((_) {
        if (mounted && engine.canOpen && !routed) {
          routed = true;
          final nextSchool = engine.identity?['schoolId'];
          final nextUid = engine.identity?['uid'];
          if (previousSchool != nextSchool || previousUid != nextUid) {
            widget.onAuthenticated?.call();
          }
        }
      }),
    );
  }

  @override
  void dispose() {
    expiryTimer?.cancel();
    _dailyDisclaimerTimer?.cancel();
    SchoolCloudEngine.unmount(engine);
    WindowsDailyAccessGuard.uninstall(_dailyAdmissionBlocked);
    engine.removeListener(updated);
    engine.dispose();
    WindowsSyncEngine.instance.state.removeListener(updated);
    WindowsServiceStatus.instance.removeListener(updated);
    ManagedSchoolSession.changed.removeListener(sessionChanged);
    licence.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) { WindowsAppearance.watch(context);
    if (engine.restoring && (!engine.hasIdentity || !engine.localReady))
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (!engine.hasIdentity) {
      if (engine.error != null)
        return Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(engine.error!),
                FilledButton(
                  onPressed: engine.restore,
                  child: const Text('Retry saved school access'),
                ),
              ],
            ),
          ),
        );
      return const WindowsManagedSchoolLogin();
    }
    if (!engine.localReady)
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'School local data could not be opened. Existing data is retained.',
              ),
              FilledButton(
                onPressed: engine.restore,
                child: const Text('Retry saved school access'),
              ),
            ],
          ),
        ),
      );
    // Mount the actual dashboard even after 24 hours. The guard blocks input
    // immediately, but the informational banner arrives 3 seconds later.
    if (engine.dailyOnlineReadOnly) _queueDailyDisclaimer();
    if (!engine.canOpen && engine.access?['allowed'] == true &&
        engine.access?['registrationState'] == 'new' &&
        engine.access?['status'] == 'licensed' &&
        engine.access?['activated'] != true) {
      return WindowsAdminSetupScreen(onFinished: () {
        // This restricted setup is above the Navigator; verified access mounts
        // the normal startup flow after registration/activation completes.
        unawaited(engine.verify());
      });
    }
    if (!engine.canOpen && !engine.dailyOnlineReadOnly) {
      final s = engine.access;
      if (s == null)
        return Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Verify this saved school once to enable local access. Existing data is retained.',
                ),
                FilledButton(
                  onPressed: engine.verify,
                  child: const Text('Retry school verification'),
                ),
                TextButton(
                  onPressed: ManagedSchoolSession.logout,
                  child: const Text('Sign in again'),
                ),
              ],
            ),
          ),
        );
      final trialExpired = s['status'] == 'trial' && engine.accessExpired;
      final renewalRequired = s['status'] == 'expired' ||
          (s['status'] == 'licensed' && engine.accessExpired);
      final trialAvailable = engine.trialAvailable;
      return Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('School ${s['schoolId']} • ${s['status']}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  Text(
                    trialExpired
                        ? 'Please enter your licence key.'
                        : renewalRequired
                            ? 'Licence expired. Ask the developer to renew the existing key, then check renewed access. Your saved school data remains intact.'
                            : trialAvailable
                                ? 'Use your school licence key, or continue the 15-day free trial.'
                                : 'School access needs verification or a valid licence. Enter a new key only if the developer replaced it.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  if (renewalRequired) ...[
                    FilledButton.icon(
                      key: const ValueKey('check-renewed-school-licence'),
                      onPressed: () { unawaited(engine.verify()); },
                      icon: const Icon(Icons.refresh),
                      label: const Text('Check renewed licence'),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (s['status'] != 'blocked' &&
                      s['status'] != 'auth_required') ...[
                    TextField(
                      controller: licence,
                      enabled: !_activatingLicence,
                      autocorrect: false,
                      enableSuggestions: false,
                      inputFormatters: [
                        FilteringTextInputFormatter.deny(RegExp(r'[\x00-\x1f\x7f]')),
                      ],
                      decoration: InputDecoration(
                        labelText: renewalRequired ? 'Replacement key (only if newly issued)' : 'School licence key',
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _activatingLicence ? null : () async {
                        if (_activatingLicence) return;
                        setState(() { _activatingLicence = true; error = null; });
                        try {
                          await WindowsLicenseStore.save(licence.text);
                          if (!mounted) return;
                          licence.clear();
                          await engine.verify();
                        } catch (e) {
                          if (mounted) setState(() => error = '$e'.replaceFirst('Bad state: ', '').replaceFirst('FormatException: ', ''));
                        } finally {
                          if (mounted) setState(() => _activatingLicence = false);
                        }
                      },
                      child: Text(_activatingLicence ? 'Verifying licence...' : 'Verify licence'),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (trialAvailable) ...[
                    FilledButton(
                      onPressed: _continuingTrial ? null : () async {
                        setState(() { _continuingTrial = true; error = null; });
                        final accepted = await engine.continueTrial();
                        if (!mounted) return;
                        setState(() {
                          _continuingTrial = false;
                          if (accepted) {
                            error = null;
                          } else {
                            error = engine.accessProblem;
                          }
                        });
                      },
                      child: Text(_continuingTrial ? 'Verifying trial...' : 'Continue 15-day trial'),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (error != null) ...[
                    Text(error!, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    const SizedBox(height: 8),
                  ],
                  TextButton(
                    onPressed: ManagedSchoolSession.logout,
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final s = engine.access!;
    final readOnly = engine.dailyOnlineReadOnly;
    return Column(
      children: [
        if (readOnly && _showDailyDisclaimer)
          Material(
            key: const ValueKey('daily-online-verification-disclaimer'),
            color: WindowsAppearance.background(const Color(0xFF5A2630)),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                child: Row(children: [
                  const Icon(Icons.wifi_off, color: Colors.white),
                  const SizedBox(width: 12),
                  const Expanded(child: Text(
                    'Internet unavailable, please connect internet. '
                    '24-hour verification expired. Data remains visible, '
                    'but entry, edit, delete, search, print and sync are disabled.',
                    style: TextStyle(color: Colors.white))),
                  OutlinedButton(
                    onPressed: engine.verifyNow,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                    ),
                    child: const Text('Verify online'),
                  ),
                ]),
              ),
            ),
          ),
        if (s['status'] == 'trial')
          Builder(builder: (context) {
            final end = DateTime.fromMillisecondsSinceEpoch((s['expiresAt'] as num).toInt()).toLocal();
            final date = '${end.day.toString().padLeft(2, '0')}/${end.month.toString().padLeft(2, '0')}/${end.year}';
            return Material(
              color: WindowsAppearance.background(Colors.red.shade900),
              child: ListTile(
                title: Text(
                  '15-day trial • Ends $date',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                ),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (ctx) => Dialog(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 650),
                      child: SingleChildScrollView(
                        child: WindowsLicenseSettingsPanel(),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        Expanded(
          child: FocusScope(
            canRequestFocus: !readOnly,
            descendantsAreFocusable: !readOnly,
            child: AbsorbPointer(
              absorbing: readOnly,
              child: KeyedSubtree(
                key: ValueKey(s['schoolId']),
                child: widget.child,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class WindowsManagedSchoolLogin extends StatefulWidget {
  const WindowsManagedSchoolLogin({super.key, this.error});
  final String? error;
  @override
  State<WindowsManagedSchoolLogin> createState() =>
      _WindowsManagedSchoolLoginState();
}

class _WindowsManagedSchoolLoginState extends State<WindowsManagedSchoolLogin> {
  final email = TextEditingController(), password = TextEditingController();
  bool busy = false, showPassword = false;
  String? error;
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loginScaffold = Scaffold(
    appBar: AppBar(title: const Text('Vidya Saarthi • School Login')),
    body: Stack(
      children: [
        Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('Use the school account created by your developer.', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('school-login-email'),
                  controller: email,
                  enabled: !busy,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  inputFormatters: [
                    FilteringTextInputFormatter.deny(RegExp(r'[\x00-\x1f\x7f]')),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'School login email',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('school-login-password'),
                  controller: password,
                  enabled: !busy,
                  obscureText: !showPassword,
                  keyboardType: TextInputType.visiblePassword,
                  textInputAction: TextInputAction.done,
                  enableSuggestions: false,
                  autocorrect: false,
                  enableIMEPersonalizedLearning: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  inputFormatters: [
                    FilteringTextInputFormatter.deny(RegExp(r'[\x00-\x1f\x7f]')),
                  ],
                  onSubmitted: (_) async {
                    if (busy) return;
                    setState(() { busy = true; error = null; });
                    try {
                      await ManagedSchoolSession.login(email.text, password.text);
                      password.clear();
                      await WindowsSyncEngine.instance.activateCurrentConnections(allowPairing: false);
                    } catch (e) {
                      if (mounted) setState(() => error = '$e'.replaceFirst('Bad state: ', '').replaceFirst('FormatException: ', ''));
                    } finally {
                      if (mounted) setState(() => busy = false);
                    }
                  },
                  // WIN-001: keep the active Windows text-input composition
                  // and caret stable; visibility is the only UI state here.
                  // The controller already owns password editing changes.
                  decoration: InputDecoration(
                    labelText: 'Password',
                    suffixIcon: Semantics(
                      label: showPassword ? 'Hide password' : 'Show password',
                      button: true,
                      child: IconButton(
                        key: ValueKey(
                          showPassword ? 'hide-password' : 'show-password',
                        ),
                        onPressed: () =>
                            setState(() => showPassword = !showPassword),
                        icon: Icon(
                          showPassword
                              ? Icons.visibility_off
                              : Icons.visibility,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                if ((error ?? widget.error) != null) ...[
                  Text(error ?? widget.error ?? '', textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  const SizedBox(height: 10),
                ],
                FilledButton(
                  onPressed: busy
                      ? null
                      : () async {
                          setState(() { busy = true; error = null; });
                          try {
                            await ManagedSchoolSession.login(
                              email.text,
                              password.text,
                            );
                            password.clear();
                            await WindowsSyncEngine.instance
                                .activateCurrentConnections(
                                  allowPairing: false,
                                );
                          } catch (e) {
                            final msg = '$e'.replaceFirst('Bad state: ', '').replaceFirst('FormatException: ', '');
                            final limitHit = msg.contains('DEVICE_LIMIT_REACHED') || msg.contains('Five PCs are already authorized');
                            if (mounted) {
                              setState(() => error = limitHit
                                  ? 'अधिकतम 5 कंप्यूटर पहले से सक्रिय हैं। नया PC जोड़ने के लिए पहले उन 5 में से किसी 1 को Device Management से लॉगआउट/रिवोक करें।'
                                  : msg);
                            }
                          } finally {
                            if (mounted) setState(() => busy = false);
                          }
                        },
                  child: Text(busy ? 'Signing in…' : 'School Login'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
        const Positioned(
          top: 14,
          right: 16,
          child: WindowsUpdateCornerNotification(
            showCheckButtonWhenUpToDate: true,
          ),
        ),
      ],
    ),
  );
    if (Overlay.maybeOf(context) != null) return loginScaffold;
    return Overlay(
      initialEntries: [OverlayEntry(builder: (_) => loginScaffold)],
    );
  }
}
