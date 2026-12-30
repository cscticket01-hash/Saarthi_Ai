import 'windows_appearance.dart';
import 'package:flutter/material.dart' as material show Text;
import 'windows_settings_design.dart';
import 'windows_sync_control_center.dart';
import 'windows_school_backup_action.dart';
import 'windows_backend_bridge.dart';
import '../windows_sync_engine.dart';
import 'windows_sync_projection.dart';
import '../sync/sync_recovery_policy.dart' show SyncFailureKind;
import '../shared/school_cloud_state.dart';
import 'dart:async';
import '../windows_local_firestore.dart' show FirebaseFirestore;
import '../shared/school_password_panel.dart';
import '../windows_connect/managed_school_session.dart';
import '../windows_connect/central_school_cloud.dart';
import 'windows_ui_localization.dart';

import 'package:flutter/material.dart' hide Text, InputDecoration;

import 'windows_firebase_sync.dart';
import 'windows_local_auth.dart';
import 'windows_local_settings.dart';
import 'windows_local_storage.dart';
import 'windows_local_folder_picker.dart';
import 'windows_service_status.dart';
import 'windows_update_service.dart';
import 'windows_app_restart.dart';
import '../windows_runtime_flags.dart';
import 'windows_connection_center.dart';

class WindowsSettingsPanel extends StatefulWidget {
  const WindowsSettingsPanel({
    super.key,
    this.showLocalLock = true,
    this.showFirebase = false,
    this.lockRowOnly = false,
  });

  /// Keeps the Local Settings Lock on Password Management.
  final bool showLocalLock;

  /// Shows the school Firebase connection only from Advanced Settings.
  final bool showFirebase;
  final bool lockRowOnly;

  @override
  State<WindowsSettingsPanel> createState() => _WindowsSettingsPanelState();
}

class _WindowsSettingsPanelState extends State<WindowsSettingsPanel> {
  final _firebase = TextEditingController();
  final _firebaseEmail = TextEditingController();
  final _firebasePassword = TextEditingController();

  bool _managed=false;
  bool _loading = true;
  bool _firebaseBusy = false;
  bool _disconnectBusy = false;
  bool _obscure = true;
  String _projectId = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _firebase.dispose();
    _firebaseEmail.dispose();
    _firebasePassword.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _managed=(await CentralSchoolCloud.saved())['managed']==true;
    if (!widget.showFirebase || _managed) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    final local = await WindowsExternalConnections.load();
    final remote = await WindowsFirebaseRemote.status();
    _firebase.text = local['firebaseLink']?.toString() ?? '';
    _firebaseEmail.text = remote.email;
    _projectId = remote.projectId;

    if (remote.authenticated) {
      WindowsServiceStatus.instance.checking(
        WindowsServiceType.firebase,
        'Saved Firebase connection actual test chal raha hai...',
      );
      try {
        final result = await WindowsFirebaseRemote.testSavedConnection();
        _projectId = result.projectId;
        _firebaseEmail.text = result.email;
        WindowsServiceStatus.instance.healthy(
          WindowsServiceType.firebase,
          'Firebase Auth + Firestore actual request successful.',
        );
      } catch (e) {
        WindowsServiceStatus.instance.unhealthy(
          WindowsServiceType.firebase,
          'Firebase actual test fail: $e',
        );
      }
    } else {
      WindowsServiceStatus.instance.unhealthy(
        WindowsServiceType.firebase,
        'Firebase connected nahi hai.',
      );
    }

    if (mounted) setState(() => _loading = false);
  }

  Future<bool> _unlock() async {
    final controller = TextEditingController();
    String? error;
    bool obscure = true;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) { WindowsAppearance.watch(dialogContext); return  StatefulBuilder(
        builder: (context, setDialogState) { WindowsAppearance.watch(context); return  AlertDialog(
          backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
          title:  Text(
            'App Lock',
            style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
          ),
          content: SizedBox(
            width: 420,
            child: TextField(
              controller: controller,
              obscureText: obscure,
              autofocus: true,
              onSubmitted: (_) {
                final ok = WindowsLocalSecurity.verifyPassword(controller.text);
                if (ok) {
                  Navigator.pop(dialogContext, true);
                } else {
                  setDialogState(() => error = 'Galat Local Password.');
                }
              },
              decoration: InputDecoration(
                labelText: 'Local Password',
                errorText: error,
                prefixIcon: const Icon(Icons.lock_outline_rounded),
                suffixIcon: IconButton(
                  onPressed: () => setDialogState(() => obscure = !obscure),
                  icon: Icon(obscure ? Icons.visibility_off : Icons.visibility),
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final ok = WindowsLocalSecurity.verifyPassword(controller.text);
                if (ok) {
                  Navigator.pop(dialogContext, true);
                } else {
                  setDialogState(() => error = 'Galat Local Password.');
                }
              },
              child: const Text('Unlock'),
            ),
          ],
        ); },
      ); },
    );

    controller.dispose();
    return result == true;
  }

  Future<void> _changeLock() async {
    final current = TextEditingController();
    final id = TextEditingController(text: WindowsLocalSecurity.adminId);
    final password = TextEditingController();
    final confirm = TextEditingController();
    String? error;
    bool obscure = true;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) { WindowsAppearance.watch(dialogContext); return  StatefulBuilder(
        builder: (context, setDialogState) { WindowsAppearance.watch(context); return  AlertDialog(
          backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
          title:  Text(
            'Set / Change App Lock',
            style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
          ),
          content: SizedBox(
            width: 470,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (WindowsLocalSecurity.configured) ...[
                  TextField(
                    controller: current,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Current Local Password',
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: id,
                  decoration: const InputDecoration(labelText: 'Local Admin ID'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: password,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: 'New Password',
                    suffixIcon: IconButton(
                      onPressed: () => setDialogState(() => obscure = !obscure),
                      icon: Icon(obscure ? Icons.visibility_off : Icons.visibility),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: confirm,
                  obscureText: obscure,
                  decoration: const InputDecoration(labelText: 'Confirm Password'),
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(error!, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent))),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (password.text != confirm.text) {
                  setDialogState(() => error = 'Password match nahi kar raha.');
                  return;
                }
                try {
                  await WindowsLocalSecurity.change(
                    currentPassword: current.text,
                    newAdminId: id.text,
                    newPassword: password.text,
                  );
                  await FirebaseAuth.instance.refreshLocalUser();
                  if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                } catch (e) {
                  setDialogState(() {
                    error = e.toString().replaceFirst('Bad state: ', '');
                  });
                }
              },
              child: const Text('Save'),
            ),
          ],
        ); },
      ); },
    );

    current.dispose();
    id.dispose();
    password.dispose();
    confirm.dispose();

    if (saved == true && mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Color(0xFF00A884)),
          content: Text('Local ID / Password update ho gaya.'),
        ),
      );
    }
  }

  Future<void> _connectFirebase() async {
    if (_firebaseBusy) return;
    if (!await _unlock()) return;

    final link = _firebase.text.trim();
    final email = _firebaseEmail.text.trim();
    final password = _firebasePassword.text;

    if (link.isEmpty || email.isEmpty || password.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.orangeAccent),
          content: Text('Firebase URL, Admin Email aur Password tino bharein.'),
        ),
      );
      return;
    }

    setState(() => _firebaseBusy = true);
    WindowsServiceStatus.instance.checking(
      WindowsServiceType.firebase,
      'Firebase Auth + Firestore verify ho raha hai...',
    );

    try {
      final result = await WindowsFirebaseRemote.connectAndVerify(
        firebaseLink: link,
        email: email,
        password: password,
      );
      _firebasePassword.clear();
      _projectId = result.projectId;
      _firebaseEmail.text = result.email;
      WindowsServiceStatus.instance.healthy(
        WindowsServiceType.firebase,
        'Firebase Auth + Firestore actual request successful.',
      );
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(const Color(0xFF00A884)),
          content: Text('Firebase connected: ${result.projectId}'),
        ),
      );
      await WindowsAppRestart.restart(reason: 'Firebase connection changed');
    } catch (e) {
      WindowsServiceStatus.instance.unhealthy(
        WindowsServiceType.firebase,
        'Firebase connection fail: $e',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text(
            e.toString()
                .replaceFirst('Bad state: ', '')
                .replaceFirst('FormatException: ', ''),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _firebaseBusy = false);
    }
  }

  Future<void> _testFirebase() async {
    if (_firebaseBusy) return;
    setState(() => _firebaseBusy = true);
    WindowsServiceStatus.instance.checking(
      WindowsServiceType.firebase,
      'Firebase actual connection test chal raha hai...',
    );
    try {
      final result = await WindowsFirebaseRemote.testSavedConnection();
      _projectId = result.projectId;
      _firebaseEmail.text = result.email;
      WindowsServiceStatus.instance.healthy(
        WindowsServiceType.firebase,
        'Firebase Auth + Firestore actual request successful.',
      );
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: WindowsAppearance.background(Color(0xFF00A884)),
            content: Text('Firebase actual connection OK.'),
          ),
        );
      }
    } catch (e) {
      WindowsServiceStatus.instance.unhealthy(
        WindowsServiceType.firebase,
        'Firebase actual test fail: $e',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: WindowsAppearance.background(Colors.redAccent),
            content: Text(e.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _firebaseBusy = false);
    }
  }

  Future<void> _disconnectFirebase() async {
    if (_disconnectBusy) return;
    if (!await _unlock()) return;
    if (!mounted) return;

    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) { WindowsAppearance.watch(ctx); return  AlertDialog(
        backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
        title:  Text('Disconnect Firebase?', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white))),
        content:  Text(
          'Sirf Firebase connection remove hoga. Local school data delete nahi hoga.',
          style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Disconnect')),
        ],
      ); },
    );
    if (yes != true || !mounted) return;

    setState(() => _disconnectBusy = true);
    try {
      await WindowsFirebaseRemote.disconnect();
      _firebase.clear();
      _firebaseEmail.clear();
      _firebasePassword.clear();
      _projectId = '';
      WindowsServiceStatus.instance.unhealthy(
        WindowsServiceType.firebase,
        'Firebase disconnected.',
      );
      if (mounted) setState(() {});
      await WindowsAppRestart.restart(reason: 'Firebase disconnected');
    } finally {
      if (mounted) setState(() => _disconnectBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(),
        ),
      );
    }

    return Column(
      children: [
        if (widget.showLocalLock) ...[
          if(_managed && !widget.lockRowOnly)SchoolPasswordPanel(change:ManagedSchoolSession.changePassword),
          if(_managed && !widget.lockRowOnly)const SizedBox(height:14),
          _localLockCard(),
        ],
        if (widget.showLocalLock && widget.showFirebase)
          const SizedBox(height: 14),
        if (widget.showFirebase && !_managed) _firebaseCard(),
      ],
    );
  }

  Widget _localLockCard() {
    if(widget.lockRowOnly) return Material(type: MaterialType.transparency, child: ListTile(leading:const Icon(Icons.lock),title:const Text('App Lock'),subtitle:Text(WindowsLocalSecurity.configured?'ON • local app-open password':'OFF • password not set'),trailing:Row(mainAxisSize:MainAxisSize.min,children:[TextButton(onPressed:_changeLock,child:const Text('Set / Change Password')),if(WindowsLocalSecurity.configured)TextButton(onPressed:()async{if(!await _unlock())return;await WindowsLocalSecurity.clearAppLock();await FirebaseAuth.instance.refreshLocalUser();if(mounted)setState((){});},child:const Text('Disable'))])));
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
           Row(
            children: [
              Icon(Icons.lock_rounded, color: WindowsAppearance.foreground(Color(0xFF00D9A5))),
              SizedBox(width: 9),
              Text(
                'App Lock',
                style: TextStyle(fontFamily: 'Segoe UI', 
                  color: WindowsAppearance.foreground(Colors.white),
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Admin ID: ${WindowsLocalSecurity.adminId}',
            style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70), fontSize: 12),
          ),
          const SizedBox(height: 4),
           Text(
            'Local password to open the app. Separate from School Login.',
            style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 10.5, height: 1.4),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _changeLock,
            icon: const Icon(Icons.manage_accounts_rounded, size: 18),
            label: const Text('Set / Change App Lock'),
          ),
          if(WindowsLocalSecurity.configured) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed:()async{if(!await _unlock())return;await WindowsLocalSecurity.clearAppLock();await FirebaseAuth.instance.refreshLocalUser();if(mounted)setState((){});},
              child:const Text('Disable App Lock'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _firebaseCard() {
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
           Row(
            children: [
              Icon(Icons.local_fire_department_rounded, color: WindowsAppearance.foreground(Colors.orangeAccent)),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Firebase Connection',
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white),
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              WindowsStatusLed(service: WindowsServiceType.firebase),
            ],
          ),
          if (_projectId.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Project: $_projectId',
              style: TextStyle(fontFamily: 'Segoe UI', 
                color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 13),
          TextField(
            controller: _firebase,
            maxLines: 2,
            enabled: !_firebaseBusy,
            decoration: const InputDecoration(
              labelText: 'Firebase URL',
              hintText: 'vidyasaarthi://firebase?config=...',
              prefixIcon: Icon(Icons.link_rounded),
            ),
          ),
          const SizedBox(height: 11),
          LayoutBuilder(
            builder: (context, constraints) {WindowsAppearance.watch(context);
              final compact = constraints.maxWidth < 650;
              final email = TextField(
                controller: _firebaseEmail,
                enabled: !_firebaseBusy,
                decoration: const InputDecoration(
                  labelText: 'Admin Email',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
              );
              final password = TextField(
                controller: _firebasePassword,
                obscureText: _obscure,
                enabled: !_firebaseBusy,
                onSubmitted: (_) => _connectFirebase(),
                decoration: InputDecoration(
                  labelText: 'Password',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility),
                  ),
                ),
              );

              if (compact) {
                return Column(
                  children: [email, const SizedBox(height: 10), password],
                );
              }
              return Row(
                children: [
                  Expanded(child: email),
                  const SizedBox(width: 10),
                  Expanded(child: password),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _firebaseBusy ? null : _connectFirebase,
              icon: _firebaseBusy
                  ?  SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2, color: WindowsAppearance.foreground(Colors.white)),
                    )
                  : const Icon(Icons.link_rounded),
              label: Text(_firebaseBusy ? 'Verifying...' : 'Connect & Verify'),
            ),
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _firebaseBusy ? null : _testFirebase,
                  icon: const Icon(Icons.verified_rounded, size: 18),
                  label: const Text('Test Actual Connection'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _disconnectBusy ? null : _disconnectFirebase,
                  icon: const Icon(Icons.link_off_rounded, size: 18),
                  label: const Text('Disconnect'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
           Text(
            'LED GREEN tabhi hoga jab Firebase Auth + Firestore actual request successful ho. Password save nahi hota.',
            style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 10, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _panel({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF111B21)),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: WindowsAppearance.outline(Colors.white).withOpacity(.06)),
      ),
      child: child,
    );
  }
}

class WindowsLocalStorageCard extends StatefulWidget {
  const WindowsLocalStorageCard({super.key});

  @override
  State<WindowsLocalStorageCard> createState() => _WindowsLocalStorageCardState();
}

class _WindowsLocalStorageCardState extends State<WindowsLocalStorageCard> {
  String _path = '';
  bool _busy = true;
  bool _localStorageEnabled = true;
  bool _managedLocalFirst = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final path = await WindowsLocalStorage.currentPath();
    final localEnabled = await FirebaseFirestore.instance.localPersistenceEnabled();
    final managed = (await CentralSchoolCloud.saved())['managed'] == true;
    if (localEnabled) {
      await WindowsLocalStorage.healthCheck();
    }
    if (mounted) {
      setState(() {
        _path = path;
        _localStorageEnabled = localEnabled;
        _managedLocalFirst = managed;
        _busy = false;
      });
    }
  }

  Future<void> _backup() async {
    setState(() => _busy = true);
    try {
      await exportWindowsSchoolBackup(context);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: WindowsAppearance.background(Colors.redAccent), content: Text('Backup error: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeLocation() async {
    setState(() => _busy = true);
    try {
      final changed = await selectLocalStorageFolder(
        initialDirectory: _path,
        migrate: WindowsBackendBridge.changeLocalStorageLocation,
      );
      if (!changed) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Color(0xFF00A884)),
          content: Text('Local storage location safely change ho gaya.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: WindowsAppearance.background(Colors.redAccent), content: Text('Storage change error: $e')),
      );
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    return _settingsStyleCard(
      icon: Icons.storage_rounded,
      iconColor: WindowsAppearance.foreground(const Color(0xFF00D9A5)),
      title: 'Local Data',
      subtitle: 'Device data ON/OFF + optional HDD location',
      trailing: const WindowsStatusLed(service: WindowsServiceType.localStorage),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _localStorageEnabled,
            title:  Text('Local Data', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontWeight: FontWeight.w800)),
            subtitle: Text(
              _managedLocalFirst
                  ? 'School Local-First storage is required. Saves remain available offline.'
                  : _localStorageEnabled
                  ? 'ON: device local data show/save hoga; active school profile se isolated rahega.'
                  : 'OFF: local school data disk par read/save nahi hoga; remote Firebase + Google mode chalega.',
              style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 10),
            ),
            onChanged: _busy || _managedLocalFirst
                ? null
                : (value) async {
                    setState(() => _busy = true);
                    try {
                      await WindowsRuntimeFlags.setLocalStorageEnabled(value);
                      await WindowsConnectionCenter.localStorageModeChanged();
                      if (!mounted) return;
                      setState(() {
                        _localStorageEnabled = value;
                        _busy = false;
                      });
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          backgroundColor: WindowsAppearance.background(const Color(0xFF00A884)),
                          content: Text(
                            value
                                ? 'Local Data ON: device local data enabled.'
                                : 'Local Data OFF: disk cache/save disabled. Remote data only.',
                          ),
                        ),
                      );
                    } catch (e) {
                      if (!mounted) return;
                      setState(() => _busy = false);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          backgroundColor: WindowsAppearance.background(Colors.redAccent),
                          content: Text('Local Data switch error: $e'),
                        ),
                      );
                    }
                  },
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: WindowsAppearance.background(const Color(0xFF0F191F)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SelectableText(
              _busy && _path.isEmpty ? 'Loading...' : (_path.isEmpty ? 'Not configured' : _path),
              style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70), fontSize: 11.5),
            ),
          ),
          const SizedBox(height: 11),
          Wrap(
            spacing: 9,
            runSpacing: 9,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : _backup,
                icon: const Icon(Icons.backup_rounded, size: 18),
                label: const Text('Backup Data'),
              ),
              FilledButton.icon(
                onPressed: _busy ? null : _changeLocation,
                icon: const Icon(Icons.drive_file_move_rounded, size: 18),
                label: const Text('Select / Change Folder'),
              ),

            ],
          ),
          const SizedBox(height: 8),
           Text(
            'LED RED hua to folder/disk/permission/database me problem hai. HDD change karne par existing local data new location me copy karke hi switch hoga.',
            style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 10, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class WindowsAppUpdateCard extends StatelessWidget {
  const WindowsAppUpdateCard({super.key});

  Future<void> _check() async {
    try {
      await WindowsUpdateService.checkAndRemember();
    } catch (_) {
      // Global state already contains the user-visible error.
    }
  }

  Future<void> _install() async {
    try {
      await WindowsUpdateService.startDownloadAndInstall();
    } catch (_) {
      // Global state already contains the user-visible error.
    }
  }

  static String _formatWhatsNewNotes(String? raw) {
    final lines = (raw ?? '')
        .split(RegExp(r'\r?\n'))
        .map((line) {
          var s = line.trim();
          // Strip markdown links [text](url) -> text and bare URLs.
          s = s.replaceAllMapped(RegExp(r'\[([^\]]+)\]\(https?://[^)]+\)'), (m) => m.group(1) ?? '');
          s = s.replaceAll(RegExp(r'https?://\S+'), '');
          s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
          return s;
        })
        .where((line) {
          if (line.isEmpty) return false;
          final lower = line.toLowerCase();
          if (lower.startsWith('**full changelog**') || lower.startsWith('full changelog')) {
            return false;
          }
          if (lower == "## what's changed" || lower == "what's changed") {
            return false;
          }
          return true;
        })
        .toList();
    if (lines.isNotEmpty) return lines.join('\n');
    return const [
      '• Student, Teacher & Staff PC 3-column Add & Edit forms',
      '• Student Hostel Remarks & India State/District dropdowns',
      '• Mobile Login Codes redesigned with direct OTP view',
      '• Staff Salary & Profile layout improvements',
      '• Unified App Drawer position & active page highlight',
    ].join('\n');
  }

  Future<void> _showWhatsNewPopover(BuildContext btnContext, WindowsUpdateInfo? update) async {
    final box = btnContext.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(btnContext).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final pos = box.localToGlobal(Offset.zero, ancestor: overlay);
    final rect = RelativeRect.fromRect(
      Rect.fromLTWH(pos.dx - 280, pos.dy + box.size.height + 6, 320, 220),
      Offset.zero & overlay.size,
    );
    final notes = _formatWhatsNewNotes(update?.releaseNotes);
    await showMenu<void>(
      context: btnContext,
      position: rect,
      color: WindowsAppearance.background(const Color(0xFF1B2331)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: WindowsAppearance.outline(Colors.white24)),
      ),
      items: [
        PopupMenuItem<void>(
          enabled: false,
          padding: const EdgeInsets.all(14),
          child: SizedBox(
            width: 300,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.auto_awesome, size: 15, color: Color(0xFFE87A5D)),
                    const SizedBox(width: 6),
                    Text(
                      "What's New",
                      style: TextStyle(
                        fontFamily: 'Segoe UI',
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: WindowsAppearance.foreground(Colors.white),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      notes,
                      style: TextStyle(
                        fontFamily: 'Segoe UI',
                        fontSize: 12,
                        height: 1.45,
                        color: WindowsAppearance.foreground(Colors.white70),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    return ValueListenableBuilder<WindowsUpdateRuntimeState>(
      valueListenable: WindowsUpdateService.state,
      builder: (context, state, _) {WindowsAppearance.watch(context);
        final update = state.update;
        final pctInt = state.launching
            ? 100
            : ((state.progress ?? 0) * 100).clamp(0, 100).round();
        final showBar = state.checking || state.downloading || state.paused || state.launching;
        final sizeBytes = update == null ? 0 : (update.hasPatch ? update.patchSizeBytes : update.sizeBytes);

        return WindowsSettingsCard(
          icon: Icons.file_download_outlined,
          sync: false,
          success: state.phase == WindowsUpdatePhase.upToDate,
          title: 'App Update',
          subtitle: 'Current installed build • v$windowsAppVersion',
          trailing: Builder(
            builder: (btnCtx) => IconButton(
              tooltip: "What's New",
              onPressed: () => _showWhatsNewPopover(btnCtx, update),
              icon: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: WindowsAppearance.foreground(Colors.white).withValues(alpha: 0.08),
                  border: Border.all(
                    color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22),
                  ),
                ),
                child: Center(
                  child: Text(
                    'i',
                    style: TextStyle(
                      fontFamily: 'Georgia',
                      fontStyle: FontStyle.italic,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                      color: WindowsAppearance.foreground(Colors.white70),
                    ),
                  ),
                ),
              ),
            ),
          ),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    state.phase == WindowsUpdatePhase.upToDate
                        ? Icons.check_circle_rounded
                        : state.phase == WindowsUpdatePhase.error
                            ? Icons.error_outline
                            : state.updateAvailable
                                ? Icons.new_releases_rounded
                                : Icons.info_outline,
                    color: state.phase == WindowsUpdatePhase.upToDate
                        ? const Color(0xFF43DBAA)
                        : state.phase == WindowsUpdatePhase.error
                            ? Colors.redAccent
                            : state.updateAvailable
                                ? Colors.orangeAccent
                                : WindowsAppearance.resolve(const Color(0xFF9DB9E8)),
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.checking
                          ? 'Checking server for latest version...'
                          : state.message.isNotEmpty
                              ? state.message
                              : 'App is up to date.',
                      style: TextStyle(
                        fontFamily: 'Segoe UI',
                        color: state.phase == WindowsUpdatePhase.error
                            ? Colors.redAccent
                            : WindowsAppearance.foreground(Colors.white70),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (update?.updateAvailable == true && sizeBytes > 0) ...[
                const SizedBox(height: 6),
                Text(
                  'Update size: ~${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
                  style: const TextStyle(
                    fontFamily: 'Segoe UI',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF43DBAA),
                  ),
                ),
              ],
            ],
          ),
          fullWidthBar: !showBar
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (state.downloading || state.paused || state.launching) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              state.paused
                                  ? 'Paused (temp file saved)'
                                  : state.launching
                                      ? 'Installing update & restarting...'
                                      : 'Downloading update...',
                              style: TextStyle(
                                fontFamily: 'Segoe UI',
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: WindowsAppearance.foreground(Colors.white70),
                              ),
                            ),
                          ),
                          Text(
                            '$pctInt%',
                            key: const ValueKey('app-update-progress-percent'),
                            style: const TextStyle(
                              fontFamily: 'Segoe UI',
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF10B981),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                    ],
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: state.checking
                            ? null
                            : state.launching
                                ? 1.0
                                : (state.progress ?? 0.0),
                        minHeight: 4,
                        color: const Color(0xFF10B981),
                        backgroundColor: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                  ],
                ),
          actions: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state.downloading || state.paused)
                WindowsSettingsButton(
                  onPressed: WindowsUpdateService.cancelDownload,
                  icon: const Icon(Icons.close_rounded, size: 19),
                  label: 'Cancel',
                )
              else if (update?.updateAvailable == true && !state.launching)
                WindowsSettingsButton(
                  onPressed: state.busy ? null : _install,
                  icon: const Icon(Icons.download_rounded, size: 20),
                  label: 'Download & Install Update',
                )
              else
                WindowsSettingsButton(
                  onPressed: state.busy ? null : _check,
                  icon: state.checking
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.refresh_rounded, size: 20),
                  label: state.checking ? 'Checking...' : 'Check for Update',
                ),
            ],
          ),
        );
      },
    );
  }
}

Widget _settingsStyleCard({
  required IconData icon,
  required Color iconColor,
  required String title,
  required String subtitle,
  required Widget child,
  Widget? trailing,
}) {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: WindowsAppearance.background(const Color(0xFF172229)),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: WindowsAppearance.outline(Colors.white).withOpacity(.06)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: iconColor, size: 25),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style:  TextStyle(fontFamily: 'Segoe UI', 
                      color: WindowsAppearance.foreground(Colors.white),
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 10),
                  ),
                ],
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
        const SizedBox(height: 14),
        child,
      ],
    ),
  );
}

class WindowsSyncStatusCard extends StatelessWidget {
  const WindowsSyncStatusCard({super.key});
  @override Widget build(BuildContext context) {WindowsAppearance.watch(context);
    final engine=WindowsSyncEngine.instance;
    return ValueListenableBuilder<SchoolCloudState>(valueListenable:engine.state,builder:(context,state,_){ WindowsAppearance.watch(context); return
      ValueListenableBuilder<Map<String,dynamic>>(valueListenable:engine.details,builder:(context,details,_) {WindowsAppearance.watch(context);
        final pending=(details['pending'] as num? ?? 0).toInt(),attention=(details['needsAttention'] as num? ?? 0).toInt();
        // The backend may still be reconciling incoming changes after the
        // exact last outgoing Cloudflare ACK. A drained durable upload queue
        // is Idle even if the read-only engine cycle hasn't returned.
        final deviceIdle=details['displayState']=='idle'&&pending==0&&attention==0;
        final idleScriptTimeout=windowsIdleServerTimeoutWarning(
          retryableTimeout:engine.recoveryDecision?.kind==SyncFailureKind.timeout,
          displayState:details['displayState']?.toString(),
          pending:pending,needsAttention:attention);
        final label=engine.isPaused?'Paused':state==SchoolCloudState.offline?'Offline':
          state==SchoolCloudState.authRequired?'Sign-in required':state==SchoolCloudState.driveDisconnected?(engine.lastError=='Google Drive not linked'?'Google Drive not linked':'Drive disconnected'):
          state==SchoolCloudState.syncError&&idleScriptTimeout?'Idle · server retry':state==SchoolCloudState.syncError?'Sync error':state==SchoolCloudState.syncing&&deviceIdle?'Idle':
          state==SchoolCloudState.syncing?'Syncing $pending items...':attention>0?'$attention items need attention':
          pending>0?'$pending items pending':engine.lastSuccessfulSync==null?'Awaiting first successful sync':'Synced';
        final success = state == SchoolCloudState.synced && pending == 0 && attention == 0 &&
          !engine.isPaused && engine.lastError == null && engine.lastSuccessfulSync != null;
        return WindowsSettingsCard(icon:Icons.sync_rounded, sync:true, success:success,
          title:'Sync',subtitle:'Sync Status • $label',
          content:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Last successful sync: ${engine.lastSuccessfulSync == null ? 'Not yet completed' : '${engine.lastSuccessfulSync!.toLocal().year}-${engine.lastSuccessfulSync!.toLocal().month.toString().padLeft(2, '0')}-${engine.lastSuccessfulSync!.toLocal().day.toString().padLeft(2, '0')} ${engine.lastSuccessfulSync!.toLocal().hour.toString().padLeft(2, '0')}:${engine.lastSuccessfulSync!.toLocal().minute.toString().padLeft(2, '0')}'}',
              style: TextStyle(fontFamily: 'Segoe UI', color:WindowsAppearance.foreground(Color(0xFFB7C3DA)),fontSize:14,height:1.5)),
            const SizedBox(height:8),
            ValueListenableBuilder<String>(valueListenable:WindowsUiLanguage.changed,
              builder:(context,language,_){ WindowsAppearance.watch(context); return material.Text.rich(TextSpan(
                text:WindowsUiLanguage.translate('Pending: '),
                style: TextStyle(fontFamily: 'Segoe UI', color:WindowsAppearance.foreground(Color(0xFFB7C3DA)),fontSize:15),
                children:[TextSpan(text:'$pending',style:TextStyle(fontFamily: 'Segoe UI', 
                  color:WindowsAppearance.foreground(pending==0?const Color(0xFF43DBAA):Colors.orangeAccent),fontWeight:FontWeight.w600))],
              )); }),
            if(engine.lastError!=null)Padding(padding:const EdgeInsets.only(top:10),
              child:Text(idleScriptTimeout
                ? '$windowsIdleServerTimeoutMessage\nDiagnostic: ${engine.lastError}'
                : engine.lastError!,
                style:TextStyle(fontFamily: 'Segoe UI',
                  color:WindowsAppearance.foreground(Colors.orangeAccent),fontSize:14))),
          ]),
          actions:WindowsSettingsButton(purple:true,
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  WindowsSyncControlCenter(backupRequest: () => exportWindowsSchoolBackup(context)); })),
            icon: const Icon(Icons.grid_view_rounded,size:19), label: 'Open Sync & Backup Control Center'),
        );
      }); });
  }
}
