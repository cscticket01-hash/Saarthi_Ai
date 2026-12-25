import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';

import '../windows_connect/central_school_cloud.dart';
import '../windows_connect/managed_school_session.dart';
import 'windows_local_settings.dart';
import 'windows_local_admin_security.dart';
import '../windows_local_firestore.dart';

/// Independent school-wide administrator credential. App Lock remains local.
class WindowsAdminSecurity {
  WindowsAdminSecurity._();
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static String? _panelSchool;
  static DateTime? _panelUntil;
  static String? _panelLocalFingerprint;
  static int _panelSessionGeneration=0;
  static int get panelSessionGeneration=>_panelSessionGeneration;
  static bool panelSessionIsCurrent(int generation)=>
      generation==_panelSessionGeneration&&_panelSchool!=null&&
      _panelUntil!=null&&DateTime.now().isBefore(_panelUntil!);
  static final Map<String,Map<String,String>> _localApprovalTickets={};
  static final Map<String,DateTime> _consumedActions={};

  static Future<String> _actionKey(String scope,String target) async {
    final school=await _scopeKey();
    return '$scope|$target|$school';
  }

  static Future<void> _rememberConsumedAction(String scope,String target) async {
    final current=DateTime.now();
    _consumedActions.removeWhere((_,at)=>
      current.difference(at)>const Duration(minutes:2));
    if(_consumedActions.length>=64) {
      _consumedActions.clear();
    }
    _consumedActions[await _actionKey(scope,target)]=current;
  }

  static Future<void> requireConsumedAction({
    required String scope,
    required String target,
  }) async {
    final key=await _actionKey(scope,target);
    final approvedAt=_consumedActions.remove(key);
    if(approvedAt==null || DateTime.now().difference(approvedAt) >
        const Duration(minutes:2)) {
      throw StateError('A fresh independent Admin Password confirmation is required.');
    }
  }

  static void clearPanelSession() {
    _panelSessionGeneration++;
    _panelSchool=null;
    _panelUntil=null;
    _panelLocalFingerprint=null;
    _localApprovalTickets.clear();
    _consumedActions.clear();
  }

  static String _standaloneScope() =>
    'local:${FirebaseFirestore.instance.activeProfileId}';

  static Future<String> _scopeKey() async {
    final saved=await CentralSchoolCloud.saved();
    final scope=saved['managed']==true?saved['schoolId']?.toString():_standaloneScope();
    if(scope==null||scope.isEmpty)throw StateError('School context missing.');
    return scope;
  }

  static Future<bool> hasPanelSession() async {
    final scope=await _scopeKey().catchError((_)=>'');
    if(scope.isEmpty||scope!=_panelSchool||
        _panelUntil==null||!DateTime.now().isBefore(_panelUntil!)){
      clearPanelSession();
      return false;
    }
    final fingerprint=await WindowsLocalAdminSecurity.fingerprint();
    if(fingerprint==null||fingerprint!=_panelLocalFingerprint) {
      clearPanelSession();
      return false;
    }
    return true;
  }

  static Future<void> grantPanelSession() async {
    final scope=await _scopeKey();
    final fingerprint=await WindowsLocalAdminSecurity.fingerprint();
    if(fingerprint==null)throw StateError('Set Admin Password first.');
    _panelSchool=scope;
    _panelLocalFingerprint=fingerprint;
    _panelUntil=DateTime.now().add(const Duration(minutes:15));
    _panelSessionGeneration++;
  }

  static Future<bool> get isManaged async =>
      (await CentralSchoolCloud.saved())['managed'] == true;

  static Future<Map<String, dynamic>> _call(Map<String, dynamic> body) async {
    final result = await ManagedSchoolSession.call('managed/admin/security', body);
    if (result['success'] != true) {
      throw StateError('School administrator authorization was not verified.');
    }
    return result;
  }

  static Future<bool> configured() async {
    final localConfigured = await WindowsLocalAdminSecurity.configured();
    if (localConfigured) {
      if (await isManaged) {
        unawaited(_refreshServerStatusSilently());
      }
      return true;
    }
    if (await isManaged) {
      try {
        final result = await _call({'operation': 'status'})
            .timeout(const Duration(seconds: 4));
        return result['configured'] == true;
      } catch (_) {
        // Offline fallback to cached local credential status.
      }
    }
    return false;
  }

  static Future<void> _refreshServerStatusSilently() async {
    try {
      await _call({'operation': 'status'}).timeout(const Duration(seconds: 6));
    } catch (_) {}
  }

  static int _failedUnlockAttempts = 0;
  static DateTime? _unlockCooldownUntil;

  static String cleanError(Object error) {
    final text = error.toString().trim();
    for (final prefix in const ['Bad state: ', 'Exception: ']) {
      if (text.startsWith(prefix)) {
        return text.substring(prefix.length).trim();
      }
    }
    return text;
  }

  static void lockNow() {
    clearPanelSession();
    revision.value++;
  }

  static Future<void> enroll({
    required String schoolPassword,
    required String newPassword,
  }) async {
    if (await isManaged) {
      final fresh = await ManagedSchoolSession.freshSchoolPasswordProof(schoolPassword);
      await _call({
        'operation': 'enroll',
        'freshIdToken': fresh,
        'newPassword': newPassword,
      });
      await WindowsLocalAdminSecurity.setRecoveredPassword(newPassword);
    } else {
      await WindowsLocalAdminSecurity.enroll(newPassword);
    }
    _failedUnlockAttempts = 0;
    _unlockCooldownUntil = null;
    clearPanelSession();
    revision.value++;
  }

  static Future<void> unlock(String password) async {
    final until = _unlockCooldownUntil;
    if (until != null && DateTime.now().isBefore(until)) {
      final secs = until.difference(DateTime.now()).inSeconds.clamp(1, 30);
      throw StateError('Too many wrong attempts. Wait $secs second(s) and try again.');
    }
    try {
      await _unlockInternal(password);
      _failedUnlockAttempts = 0;
      _unlockCooldownUntil = null;
    } catch (e) {
      _failedUnlockAttempts++;
      if (_failedUnlockAttempts >= 5) {
        _failedUnlockAttempts = 0;
        _unlockCooldownUntil = DateTime.now().add(const Duration(seconds: 30));
      }
      rethrow;
    }
  }

  static Future<void> _unlockInternal(String password) async {
    if (await WindowsLocalAdminSecurity.configured()) {
      try {
        await WindowsLocalAdminSecurity.verify(password);
        // Verified instantly offline; refresh server session in background.
        unawaited(() async {
          try {
            if (await isManaged) {
              await _call({'operation': 'unlock', 'password': password});
            }
          } catch (_) {}
        }());
        return;
      } catch (_) {
        // Local password mismatch: check server in case it was rotated on another PC.
      }
    }
    if (await isManaged) {
      try {
        final result = await _call({
          'operation': 'unlock',
          'password': password,
        });
        if (result['verified'] != true) {
          throw StateError('Admin password is incorrect');
        }
        await WindowsLocalAdminSecurity.setRecoveredPassword(password);
        return;
      } on CentralCloudException catch (e) {
        if (e.status != null && e.status! < 500) rethrow;
        // Transient 5xx/gateway error: fall back to offline cached verifier.
      } catch (_) {
        // Offline/network fallback to cached local verifier.
      }
    }
    await WindowsLocalAdminSecurity.verify(password);
  }

  static Future<String> approve({
    required String password,
    required String scope,
    required String target,
  }) async {
    if(!{'drive-connection','person-delete','force-promotion','protected-settings'}.contains(scope)||
        target.isEmpty||target.length>1000) {
      throw StateError('Invalid protected school action.');
    }
    String? token;
    var verifiedOffline = false;
    if (await WindowsLocalAdminSecurity.configured()) {
      try {
        await WindowsLocalAdminSecurity.verify(password);
        verifiedOffline = true;
      } catch (_) {}
    }
    if (!verifiedOffline && await isManaged) {
      try {
        final result = await _call({
          'operation': 'authorize',
          'password': password,
          'scope': scope,
          'target': target,
        });
        if (result['authorized'] == true && result['approvalToken'] is String) {
          token = result['approvalToken'] as String;
          await WindowsLocalAdminSecurity.setRecoveredPassword(password);
        }
      } on CentralCloudException catch (e) {
        if (e.status != null && e.status! < 500) rethrow;
      } catch (_) {
        // Offline/network fallback to local verifier.
      }
    }
    if (!verifiedOffline && token == null) {
      await WindowsLocalAdminSecurity.verify(password);
    }
    final schoolScope=await _scopeKey();
    final now=DateTime.now().millisecondsSinceEpoch;
    _localApprovalTickets.removeWhere((_,value)=>
      (int.tryParse(value['issuedAt']??'')??0)<now-120000);
    if(_localApprovalTickets.length>=32) {
      throw StateError('Too many pending administrator confirmations.');
    }
    final rng=Random.secure();
    token ??= List<String>.generate(32,
      (_)=>rng.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
    _localApprovalTickets[token]={
      'scope':scope,'target':target,'school':schoolScope,
      'issuedAt':now.toString(),
    };
    if (scope == 'drive-connection') {
      await grantPanelSession();
    }
    return token;
  }

  static Future<String> issueSessionApproval({
    required String scope,
    required String target,
  }) async {
    final schoolScope = await _scopeKey();
    final now = DateTime.now().millisecondsSinceEpoch;
    _localApprovalTickets.removeWhere((_, value) =>
        (int.tryParse(value['issuedAt'] ?? '') ?? 0) < now - 120000);
    final rng = Random.secure();
    final token = List<String>.generate(
        32, (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    _localApprovalTickets[token] = {
      'scope': scope,
      'target': target,
      'school': schoolScope,
      'issuedAt': now.toString(),
    };
    return token;
  }

  /// One-time device authorization is consumed before a protected local action.
  static Future<void> consumeApproval({
    required String token,
    required String scope,
    required String target,
  }) async {
    final schoolScope=await _scopeKey();
    final ticket=_localApprovalTickets.remove(token);
    final issuedAt=int.tryParse(ticket?['issuedAt']??'')??0;
    if(ticket==null||ticket['scope']!=scope||
       ticket['target']!=target||ticket['school']!=schoolScope||
       DateTime.now().millisecondsSinceEpoch-issuedAt>120000) {
      throw StateError('Admin Password approval is missing or expired.');
    }
    await _rememberConsumedAction(scope,target);
  }

  static Future<void> change({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (await isManaged) {
      await _call({
        'operation': 'change',
        'currentPassword': currentPassword,
        'newPassword': newPassword,
      });
      await WindowsLocalAdminSecurity.setRecoveredPassword(newPassword);
    } else {
      await WindowsLocalAdminSecurity.change(currentPassword, newPassword);
    }
    clearPanelSession();
    revision.value++;
  }

  static Future<void> recover({
    required String schoolPassword,
    required String newPassword,
  }) async {
    if(!await isManaged)
      throw StateError('Standalone Admin Password recovery requires school owner verification; no App Lock reset bypass is available.');
    final fresh = await ManagedSchoolSession.freshSchoolPasswordProof(schoolPassword);
    await _call({
      'operation':'recover','freshIdToken':fresh,'newPassword':newPassword,
    });
    await WindowsLocalAdminSecurity.setRecoveredPassword(newPassword);
    clearPanelSession();
    revision.value++;
  }
}

/// Device-local Admin gate AFTER the Windows App Lock; Forget uses school login verification.
class WindowsAdminSecurityGate extends StatefulWidget {
  const WindowsAdminSecurityGate({super.key, required this.child,this.requireConfigured=false});
  final Widget child;
  final bool requireConfigured;
  @override
  State<WindowsAdminSecurityGate> createState() => _WindowsAdminSecurityGateState();
}

class _WindowsAdminSecurityGateState extends State<WindowsAdminSecurityGate> {
  final _schoolPassword = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _passwordFocus=FocusNode();
  bool _loading = true, _busy = false, _configured = false;
  bool _opened = false, _legacy = false, _recover = false;
  bool _obscureSchool = true, _obscurePass = true, _obscureConfirm = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WindowsAdminSecurity.revision.addListener(_credentialChanged);
    _load();
  }

  void _credentialChanged() {
    if(!mounted) return;
    WindowsAdminSecurity.clearPanelSession();
    setState(() { _opened = false; _password.clear(); _confirm.clear(); });
  }

  Future<void> _load() async {
    _error = null;
    try {
      final managed = await WindowsAdminSecurity.isManaged;
      if (!managed) {
        if (await WindowsAdminSecurity.hasPanelSession()) {
          if (mounted) setState(() { _legacy = true; _configured = true; _opened = true; _loading = false; });
          return;
        }
        final configured = await WindowsLocalAdminSecurity.configured();
        if (mounted) setState(() { _legacy = true; _configured = configured; _opened = !configured && !widget.requireConfigured; _loading = false; });
        return;
      }
      if (await WindowsAdminSecurity.hasPanelSession()) {
        if (mounted) setState(() { _configured = true; _opened = true; _loading = false; });
        return;
      }
      final localConfigured = await WindowsLocalAdminSecurity.configured();
      if (localConfigured) {
        if (mounted) setState(() { _legacy = false; _configured = true; _loading = false; });
        unawaited(WindowsAdminSecurity.configured());
        return;
      }
      setState(() => _loading = true);
      final configured = await WindowsAdminSecurity.configured();
      if (mounted) setState(() { _legacy = !managed; _configured = configured; _loading = false; });
    } catch (e) {
      if (mounted) setState(() {
        _loading = false;
        _error = WindowsAdminSecurity.cleanError(e);
      });
    }
  }

  Future<void> _submit() async {
    if (_busy || _loading) return;
    final pass = _password.text;
    if ((!_configured || _recover) && (pass.length < 4 || pass.length > 10 || pass != pass.trim() || pass != _confirm.text)) {
      setState(() => _error='Use a matching Admin Password of 4–10 characters without spaces.');
      return;
    }
    setState(() { _busy=true; _error=null; });
    try {
      if (_configured && !_recover) {
        await WindowsAdminSecurity.unlock(pass);
      } else {
        if((_recover || !_configured) && !_legacy && _schoolPassword.text.isEmpty)
          throw StateError('Enter your school login password.');
        if((_recover || !_configured) && !_legacy && _schoolPassword.text == pass)
          throw StateError('Admin Password must be different from School Login Password.');
        if(_recover) {
          await WindowsAdminSecurity.recover(
            schoolPassword:_schoolPassword.text, newPassword:pass);
        } else {
          await WindowsAdminSecurity.enroll(
            schoolPassword:_schoolPassword.text, newPassword:pass);
        }
      }
      await WindowsAdminSecurity.grantPanelSession();
      _password.clear();
      _confirm.clear();
      _schoolPassword.clear();
      if(mounted) setState(() { _configured=true; _recover=false; _opened=true; _busy=false; });
    } catch (e) {
      if(mounted){
        setState(() { _busy=false; _error=WindowsAdminSecurity.cleanError(e); });
        WidgetsBinding.instance.addPostFrameCallback((_){
          if(mounted&&!_opened&&!_busy)_passwordFocus.requestFocus();
        });
      }
    }
  }

  @override
  void dispose() {
    WindowsAdminSecurity.revision.removeListener(_credentialChanged);
    _schoolPassword.dispose();
    _password.dispose();
    _confirm.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if(_opened) return widget.child;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar:AppBar(title:const Text('Admin Panel Security')),
      body:Center(
        child:ConstrainedBox(
          constraints:const BoxConstraints(maxWidth:470),
          child:SingleChildScrollView(
            padding:const EdgeInsets.all(24),
            child:Card(child:Padding(
              padding:const EdgeInsets.all(24),
              child:Column(mainAxisSize:MainAxisSize.min,children:[
                Icon(Icons.admin_panel_settings_rounded,size:48,color:colors.primary),
                const SizedBox(height:12),
                Text(_recover ? 'Recover Admin Password' :
                  _configured ? 'Unlock Admin Panel' : 'Create Admin Password',
                  style:Theme.of(context).textTheme.titleLarge),
                const SizedBox(height:8),
                Text(_recover
                  ? 'Verify the school login password to reset the school-wide Admin Password.'
                  : _configured
                  ? 'Enter the school-wide Admin Panel Password.'
                  : _legacy
                  ? 'Create an independent Admin Password for this Windows school profile.'
                  : 'Create one school-wide Admin Password used across all authorized PCs.',
                  textAlign:TextAlign.center),
                const SizedBox(height:22),
                if(_loading) const CircularProgressIndicator()
                else ...[
                  if(!_legacy && (_recover || !_configured)) ...[
                    TextField(controller:_schoolPassword,obscureText:_obscureSchool,
                      enabled:!_busy,
                      decoration:InputDecoration(
                        labelText:'Current School Login Password',
                        prefixIcon:const Icon(Icons.verified_user_outlined),
                        suffixIcon:IconButton(
                          onPressed:() => setState(() => _obscureSchool = !_obscureSchool),
                          icon:Icon(_obscureSchool ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        ),
                      )),
                    const SizedBox(height:12),
                  ],
                  TextField(controller:_password,focusNode:_passwordFocus,
                    autofocus:!_recover,obscureText:_obscurePass,enabled:!_busy,
                    onSubmitted:(_) => _submit(),
                    decoration:InputDecoration(
                      labelText:_configured && !_recover ? 'Admin Password' : 'New Admin Password',
                      prefixIcon:const Icon(Icons.lock_outline),
                      suffixIcon:IconButton(
                        onPressed:() => setState(() => _obscurePass = !_obscurePass),
                        icon:Icon(_obscurePass ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      ),
                    )),
                  if(!_configured || _recover) ...[
                    const SizedBox(height:12),
                    TextField(controller:_confirm,obscureText:_obscureConfirm,enabled:!_busy,
                      onSubmitted:(_) => _submit(),
                      decoration:InputDecoration(
                        labelText:'Confirm Admin Password',
                        prefixIcon:const Icon(Icons.lock_outline),
                        suffixIcon:IconButton(
                          onPressed:() => setState(() => _obscureConfirm = !_obscureConfirm),
                          icon:Icon(_obscureConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        ),
                      )),
                  ],
                  if(_error != null) ...[
                    const SizedBox(height:12),
                    Text(_error!,style:TextStyle(color:colors.error)),
                  ],
                  const SizedBox(height:18),
                  FilledButton.icon(
                    onPressed:_busy ? null : _submit,
                    icon:_busy ? const SizedBox(width:16,height:16,
                      child:CircularProgressIndicator(strokeWidth:2))
                      : const Icon(Icons.lock_open_rounded),
                    label:Text(_busy ? 'Verifying...' :
                      _recover ? 'Reset Admin Password' :
                      _configured ? 'Unlock Admin Panel' : 'Create Admin Password'),
                  ),
                ],
                if(!_loading && _configured && !_legacy) ...[
                  const SizedBox(height:8),
                  TextButton(onPressed:_busy ? null : () => setState(() {
                    _recover=!_recover;
                    _password.clear();_confirm.clear();_schoolPassword.clear();_error=null;
                  }),child:Text(_recover ? 'Back to Admin Password' : 'Forgot Admin Password?')),
                ],
              ]),
            )),
          ),
        ),
      ),
    );
  }
}

/// Call immediately before sensitive UI actions. The verified result and any
/// short-lived server grant must never be written into school sync records.
Future<String?> requestWindowsAdminApproval(
  BuildContext context, {
  required String scope,
  required String target,
}) async {
  if (scope == 'drive-connection') {
    return WindowsAdminSecurity.issueSessionApproval(
      scope: scope,
      target: target,
    );
  }
  if (!context.mounted) return null;
  final controller = TextEditingController();
  bool working = false;
  String? error;
  final token = await showDialog<String>(
    context:context, barrierDismissible:false,
    builder:(dialog) => StatefulBuilder(builder:(ctx, update) => AlertDialog(
      title:const Text('Administrator Approval'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Enter the separate Admin Password to authorize this action.'),
        const SizedBox(height:12),
        TextField(controller:controller,obscureText:true,enabled:!working,
          onSubmitted:(_) async {
            if (working) return;
            update(() {working=true;error=null;});
            try {
              final grant=await WindowsAdminSecurity.approve(
                password:controller.text,scope:scope,target:target);
              if(dialog.mounted) Navigator.pop(dialog,grant);
            } catch (e) {
              if(dialog.mounted) update(() {
                working=false;
                error=e.toString().replaceFirst('Bad state: ', '');
              });
            }
          },
          decoration:InputDecoration(labelText:'Admin Password',errorText:error)),
      ]),
      actions:[
        TextButton(onPressed:working ? null : () => Navigator.pop(dialog),
          child:const Text('Cancel')),
        FilledButton(
          onPressed:working ? null : () async {
            update(() {working=true;error=null;});
            try {
              final grant=await WindowsAdminSecurity.approve(
                password:controller.text,scope:scope,target:target);
              if(dialog.mounted) Navigator.pop(dialog,grant);
            } catch (e) {
              if(dialog.mounted) update(() {
                working=false;
                error=e.toString().replaceFirst('Bad state: ', '');
              });
            }
          },
          child:Text(working ? 'Verifying...' : 'Authorize')),
      ],
    )),
  );
  controller.dispose();
  return token;
}

/// Password Management page: rotate or recover the school-wide credential.
class WindowsAdminPasswordCard extends StatefulWidget {
  const WindowsAdminPasswordCard({super.key});
  @override
  State<WindowsAdminPasswordCard> createState() => _WindowsAdminPasswordCardState();
}

class _WindowsAdminPasswordCardState extends State<WindowsAdminPasswordCard> {
  final _current=TextEditingController(), _next=TextEditingController(),
    _confirm=TextEditingController();
  bool _busy=false, _recover=false, _managed=true;
  bool? _configured;
  String? _message;
  @override
  void initState(){
    super.initState();
    _loadStatus();
  }
  Future<void> _loadStatus() async {
    try {
      final managed = await WindowsAdminSecurity.isManaged;
      final configured = await WindowsAdminSecurity.configured();
      if (mounted) setState(() { _managed=managed; _configured=configured; _message=null; });
    } catch (_) {
      if (mounted) setState(() => _message='Unable to check Admin Password status.');
    }
  }
  @override
  void dispose(){
    _current.dispose();_next.dispose();_confirm.dispose();
    super.dispose();
  }
  Future<void> _save() async {
    if(_busy || _configured == null)return;
    if(_next.text.length<4 || _next.text.length>10 || _next.text != _confirm.text) {
      setState(() => _message='Use 4–10 characters and matching passwords.');
      return;
    }
    setState(() { _busy=true;_message=null; });
    try {
      if(_configured == false) {
        await WindowsAdminSecurity.enroll(schoolPassword:_current.text, newPassword:_next.text);
      } else if(_recover) {
        if(!_managed)throw StateError('Standalone Admin Password recovery requires school owner verification.');
        await WindowsAdminSecurity.recover(
          schoolPassword:_current.text, newPassword:_next.text);
      } else {
        await WindowsAdminSecurity.change(
          currentPassword:_current.text, newPassword:_next.text);
      }
      _current.clear();_next.clear();_confirm.clear();
      if(mounted)setState(() { _busy=false;_configured=true;_recover=false;_message='Admin Password updated. Reopen Admin Panel to unlock again.'; });
    } catch (e) {
      final msg = e.toString().replaceFirst('Bad state: ', '').trim();
      if(mounted)setState(() { _busy=false;_message=msg.isEmpty ? 'Password update failed. Check your credentials and connection.' : msg; });
    }
  }
  @override
  Widget build(BuildContext context)=>Card(child:Padding(
    padding:const EdgeInsets.all(18),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('Admin Panel Password',style:TextStyle(fontSize:17,fontWeight:FontWeight.bold)),
      const SizedBox(height:6),
      Text(_managed
        ? 'School-wide Admin Panel password (same across all PCs). App Lock can be different per PC or the same.'
        : 'Separate from App Lock. Stored on this device for this school profile.'),
      const SizedBox(height:14),
      if (_configured == null)
        TextButton(onPressed: _loadStatus, child: Text(_message ?? 'Checking status…')),
      if (_configured == true || (_configured == false && _managed))
      TextField(controller:_current,obscureText:true,enabled:!_busy,
        decoration:InputDecoration(labelText:_recover || _configured == false
          ? 'School Login Password (recovery)' : 'Current Admin Password')),
      if (_configured != null) const SizedBox(height:9),
      if (_configured != null) TextField(controller:_next,obscureText:true,enabled:!_busy,
        decoration:const InputDecoration(labelText:'New Admin Password')),
      const SizedBox(height:9),
      if (_configured != null) TextField(controller:_confirm,obscureText:true,enabled:!_busy,
        decoration:const InputDecoration(labelText:'Confirm New Password')),
      if(_message != null) Padding(
        padding:const EdgeInsets.symmetric(vertical:8),
        child:Text(_message!)),
      const SizedBox(height:10),
      if (_configured != null) Wrap(spacing:12,children:[
        FilledButton(onPressed:_busy ? null : _save,
          child:Text(_busy ? 'Saving...' : _recover ? 'Recover Admin Password' : _configured == true ? 'Change Admin Password' : 'Set Admin Password')),
        if(_managed && _configured == true)TextButton(onPressed:_busy ? null : () => setState(() {
          _recover=!_recover; _current.clear();_message=null;
        }),child:Text(_recover ? 'Use current Admin Password' : 'Forgot Admin Password?')),
      ]),
    ]),
  ));
}
