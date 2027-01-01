// Windows release of PR #466; server-side revoke rollout remains deferred.
// Windows release of PR #467: verified section-password and navigation fixes.
// Device Management: Block/Unblock and offline queue actions enabled.
import 'windows_appearance.dart';
import 'windows_admin_security.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../windows_connect/managed_school_session.dart';
import '../windows_connect/central_school_cloud.dart';
import 'windows_device_directory_cache.dart';
import '../windows_connect/windows_network_connection.dart';

String deviceActivityLabel(Object? value) => value == 'recently_seen'
    ? 'Recently active (online status not confirmed)'
    : value == 'blocked'
        ? 'Blocked'
        : value == 'revoked'
            ? 'Revoked'
            : 'Activity unknown';
String deviceTimeLabel(Object? value) {
  if (value is! num || value <= 0) return 'Unknown';
  final dt = DateTime.fromMillisecondsSinceEpoch(value.toInt()).toLocal();
  final d = '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  final t = '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  return '$d $t';
}

/// Presentation order only: this installation's active device always appears
/// first. Preserve the remaining server/cache order and the original row maps;
/// never change authorization, device identity, heartbeats or persisted data.
List<Map<String,dynamic>> deviceDirectoryCurrentFirst(List<Map<String,dynamic>> rows) {
  final ownIndex=rows.indexWhere((row)=>row['current']==true && row['status']=='active');
  if(ownIndex<=0) return List<Map<String,dynamic>>.of(rows);
  return [
    rows[ownIndex],
    ...rows.take(ownIndex),
    ...rows.skip(ownIndex+1),
  ];
}

class WindowsDeviceManagement extends StatefulWidget {
  const WindowsDeviceManagement({super.key, this.request, this.cacheScope, this.localConnectionDetector, this.requestRemovalApproval});
  final Future<Map<String,dynamic>> Function(String action, Map<String,dynamic> body)? request;
  final Future<String?> Function()? cacheScope;
  final Future<String?> Function()? localConnectionDetector;
  final Future<String?> Function(String target)? requestRemovalApproval;
  @override
  State<WindowsDeviceManagement> createState() => _WindowsDeviceManagementState();
}
class _WindowsDeviceManagementState extends State<WindowsDeviceManagement>
    with WidgetsBindingObserver {
  List<Map<String,dynamic>> devices = [];
  String? current, error, localConnectionType;
  bool busy = false, verified = false, revoking=false;
  int readGeneration=0;
  Timer? refreshTimer, activityTimer;
  String? cacheScope, pendingRevoke, pendingActionKind;
  int? lastVerifiedAt;
  int deviceLimit = 5;
  bool hasSnapshot=false, canRevoke=false;
  String activityFrame='';
  int? serverTime;
  final freshness = Stopwatch();
  int get estimatedNow => serverTime == null ? DateTime.now().millisecondsSinceEpoch : serverTime! + freshness.elapsedMilliseconds;
  bool recentlyActive(Map<String,dynamic> row) {
    final seen=row['lastSeenAt'];
    final age=seen is int ? estimatedNow-seen : -1;
    return verified && row['status']=='active' && row['activity']=='recently_seen' && age>=0 && age<=120000;
  }
  String lastSeen(Map<String,dynamic> row) {
    final seen=row['lastSeenAt'];
    if(seen is! int) return 'Unknown';
    final age=estimatedNow-seen;
    if(age<0) return deviceTimeLabel(seen);
    if(age<60000) return 'Just now';
    if(age<3600000) return '${age~/60000} min ago';
    if(age<86400000) return '${age~/3600000} ${age<7200000 ? 'hour' : 'hours'} ago';
    if(age<172800000) return 'Yesterday';
    return deviceTimeLabel(seen);
  }
  static final identityPattern = RegExp(r'^[a-f0-9]{64}$');
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ManagedSchoolSession.changed.addListener(sessionChanged);
    initialize();
    refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed && ModalRoute.of(context)?.isCurrent == true) load(silent:true);
    });
  }
  // Local display hint only. Authorization still comes exclusively from the
  // verified server list; never persist this hint as a registered device.
  Future<void> refreshLocalConnection(int session) async {
    // Widget tests inject a fake device-server request. Avoid starting native
    // PowerShell subprocesses inside their fake-async binding unless a local
    // detector is explicitly injected. Production always probes on Windows.
    if (widget.request != null && widget.localConnectionDetector == null) return;
    final detected = await (widget.localConnectionDetector?.call() ?? WindowsNetworkConnection.detect());
    if (!mounted || session != ManagedSchoolSession.changed.value) return;
    if (localConnectionType != detected) setState(() => localConnectionType = detected);
  }
  Future<void> initialize() async {
    final session=ManagedSchoolSession.changed.value;
    try {
      final scope=widget.cacheScope!=null ? await widget.cacheScope!() : widget.request!=null ? null :
          WindowsDeviceDirectoryCache.scope(await CentralSchoolCloud.saved());
      if(!mounted || session!=ManagedSchoolSession.changed.value) return;
      cacheScope=scope;
      final results = scope == null
          ? null
          : await Future.wait<dynamic>([
              WindowsDeviceDirectoryCache.read(scope),
              WindowsDeviceDirectoryCache.lastVerified(scope),
              WindowsDeviceDirectoryCache.pendingRevoke(scope),
            ]);
      if (!mounted || session != ManagedSchoolSession.changed.value) return;
      final cached = results == null
          ? <Map<String, dynamic>>[]
          : results[0] as List<Map<String, dynamic>>;
      final cachedVerified = results == null ? null : results[1] as int?;
      final pending = results == null ? null : results[2] as String?;
      final pendingKind = scope == null || pending == null
          ? null
          : await WindowsDeviceDirectoryCache.pendingActionType(scope);
      if (!mounted || session != ManagedSchoolSession.changed.value) return;
      if(cached.isNotEmpty) setState(() {
        lastVerifiedAt = cachedVerified;
        pendingRevoke = pending;
        pendingActionKind = pendingKind;
        devices=deviceDirectoryCurrentFirst(cached); hasSnapshot=true;
        current=cached.singleWhere((r)=>r['current']==true && r['status']=='active')['deviceIdentity'] as String;
      });
    } catch (_) { /* Display cache failure must never prevent a server read. */ }
    if(mounted && session==ManagedSchoolSession.changed.value) load(silent:hasSnapshot);
    unawaited(refreshLocalConnection(session));
    if(!mounted || session!=ManagedSchoolSession.changed.value) return;
    activityTimer=Timer.periodic(const Duration(seconds:5), (_) {
      if(mounted && WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed && ModalRoute.of(context)?.isCurrent==true && hasSnapshot) {
        final frame=devices.map((row)=>'${recentlyActive(row)}:${lastSeen(row)}').join('|');
        if(frame!=activityFrame) { activityFrame=frame; setState(() {}); }
      }
    });
  }
  void sessionChanged() {
    if (!mounted) return;
    readGeneration++;
    setState(() { busy=false; revoking=false; devices = []; current = null; localConnectionType = null; verified = false; hasSnapshot=false; cacheScope=null; pendingRevoke=null; pendingActionKind=null; lastVerifiedAt=null; });
    // A response from the previous session must never populate this page.
    Navigator.of(context).maybePop();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) load(silent:hasSnapshot);
  }
  @override
  void dispose() {
    refreshTimer?.cancel();
    activityTimer?.cancel();
    ManagedSchoolSession.changed.removeListener(sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
  Future<Map<String,dynamic>> request(String action, Map<String,dynamic> body) =>
      widget.request?.call(action, body) ?? ManagedSchoolSession.call(action, body);
  Future<void> load({bool silent=false}) async {
    if (busy) return;
    final session = ManagedSchoolSession.changed.value;
    final generation=++readGeneration;
    setState(() { busy = true; if(!silent) error = null; });
    try {
      final response = await request('managed/device/list', {});
      if (response['success'] != true || response['devices'] is! List) {
        throw StateError('Device list could not be verified.');
      }
      final rows=WindowsDeviceDirectoryCache.validate(response['devices']);
      final marked=rows.singleWhere((r)=>r['current']==true && r['status']=='active');
      final incoming={for(final row in rows) row['deviceIdentity'] as String:row};
      final ordered=deviceDirectoryCurrentFirst(<Map<String,dynamic>>[
        for(final row in devices) if(incoming.containsKey(row['deviceIdentity'])) incoming.remove(row['deviceIdentity'])!,
        ...incoming.values,
      ]);
      if (pendingRevoke != null && cacheScope != null) {
        final target = incoming[pendingRevoke];
        final done = target == null ||
            (pendingActionKind == 'block' && target['status'] == 'blocked') ||
            (pendingActionKind == 'unblock' && target['status'] != 'blocked') ||
            ((pendingActionKind ?? 'revoke') == 'revoke' && target['status'] != 'active');
        if (done) {
          try { await WindowsDeviceDirectoryCache.setPendingRevoke(cacheScope!, null); } catch (_) {}
          if (mounted && session == ManagedSchoolSession.changed.value && generation == readGeneration) {
            setState(() { pendingRevoke = null; pendingActionKind = null; });
          }
        }
      }
      if (!mounted || session != ManagedSchoolSession.changed.value || generation!=readGeneration) return;
      setState(() {
        serverTime = response['serverTime'] is int ? response['serverTime'] as int : null;
        freshness..reset()..start();
        devices = ordered; hasSnapshot=true; error=null;
        current = marked['deviceIdentity'] as String;
        verified = true;
        canRevoke = response['canRevoke'] != false;
        if (response['deviceLimit'] is int && response['deviceLimit'] > 0) deviceLimit = response['deviceLimit'] as int;
        lastVerifiedAt = serverTime ?? DateTime.now().millisecondsSinceEpoch;
      });
      unawaited(refreshLocalConnection(session));
      final scope=cacheScope;
      if(scope!=null) {
        try { await WindowsDeviceDirectoryCache.write(scope,ordered,verifiedAt:lastVerifiedAt); } catch (_) { /* Cache is optional; server result remains authoritative. */ }
      }
    } catch (e) {
      if (mounted && session == ManagedSchoolSession.changed.value && generation==readGeneration) {
        setState(() { error = e.toString().contains('DEVICE_ROLLOUT_DISABLED')
            ? 'Device management is not enabled on this server. Saved devices remain visible; activity cannot be verified.'
            : e.toString(); verified = false; });
      }
    } finally { if (mounted && generation==readGeneration) setState(() => busy = false); }
  }
  Future<void> revoke(Map<String,dynamic> row, {String mode = 'revoke'}) async {
    final identity = row['deviceIdentity'];
    final session = ManagedSchoolSession.changed.value;
    if (revoking || identity == current || identity is! String || !identityPattern.hasMatch(identity)) return;
    if (mode == 'revoke' && row['status'] != 'active') return;
    if (mode == 'block' && !['active', 'revoked'].contains(row['status'])) return;
    if (mode == 'unblock' && row['status'] != 'blocked') return;
    final queueOnly = !verified;
    if (queueOnly ? cacheScope == null || pendingRevoke != null : !canRevoke) return;
    final actionTitle = mode == 'block'
        ? (queueOnly ? 'Queue device block?' : 'Block this PC?')
        : mode == 'unblock'
            ? (queueOnly ? 'Queue device unblock?' : 'Unblock this PC?')
            : (queueOnly ? 'Queue device removal?' : 'Revoke this PC?');
    final actionBody = mode == 'block'
        ? (queueOnly
            ? 'Queue permanent block for ${row['name'] ?? 'PC'}. Confirm with Admin Password when this PC reconnects.'
            : '${row['name'] ?? 'PC'} will be blocked from online access and cannot sign back in until unblocked. Local records remain preserved.')
        : mode == 'unblock'
            ? (queueOnly
                ? 'Queue unblock for ${row['name'] ?? 'PC'}. Confirm with Admin Password when this PC reconnects.'
                : '${row['name'] ?? 'PC'} will be allowed to sign in again with fresh school credentials.')
            : (queueOnly
                ? 'Queue removal for ${row['name'] ?? 'PC'}. Confirm with Admin Password when this PC reconnects.'
                : '${row['name'] ?? 'PC'} will lose online school access. An offline PC receives this change when it reconnects; its existing offline authorization policy still applies. Local records will remain preserved.');
    final confirmLabel = mode == 'block' ? 'Block' : mode == 'unblock' ? 'Unblock' : 'Revoke';
    final approved = await showDialog<bool>(context: context, builder: (context) { WindowsAppearance.watch(context); return AlertDialog(
      title: Text(actionTitle),
      content: Text(actionBody),
      actions: [TextButton(onPressed: () => Navigator.pop(context,false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context,true), child: Text(confirmLabel))],
    ); });
    if (approved != true || !mounted || session != ManagedSchoolSession.changed.value || revoking || identity==current) return;
    if (queueOnly) {
      final scope = cacheScope;
      if (scope == null || pendingRevoke != null) return;
      try {
        await WindowsDeviceDirectoryCache.setPendingRevoke(scope, identity, action: mode);
        if (mounted && session == ManagedSchoolSession.changed.value) setState(() { pendingRevoke = identity; pendingActionKind = mode; });
      } catch (failure) {
        if (mounted && session == ManagedSchoolSession.changed.value) setState(() => error = failure.toString());
      }
      return;
    }
    if (!verified || !canRevoke) return;
    final target = 'device/$identity';
    final token = await (widget.requestRemovalApproval?.call(target) ??
        requestWindowsAdminApproval(context, scope: 'protected-settings', target: target));
    if (token == null || !mounted || session != ManagedSchoolSession.changed.value || !verified || !canRevoke || revoking) return;
    readGeneration++; // A prior list response cannot undo this mutation.
    setState(() { busy = true; revoking=true; error = null; });
    try {
      final endpoint = mode == 'block' ? 'managed/device/block' : mode == 'unblock' ? 'managed/device/unblock' : 'managed/device/revoke';
      final expectedStatus = mode == 'block' ? 'blocked' : 'revoked';
      final result = await request(endpoint, {'targetDeviceIdentity':identity,'adminApprovalToken':token});
      if (result['success'] != true || result['device'] is! Map ||
          result['device']['deviceIdentity'] != identity || result['device']['status'] != expectedStatus) {
        throw StateError('Device update not verified. Refresh before retrying.');
      }
      if (!mounted || session != ManagedSchoolSession.changed.value) return;
      if (pendingRevoke == identity && cacheScope != null) {
        await WindowsDeviceDirectoryCache.setPendingRevoke(cacheScope!, null);
      }
      if (!mounted || session != ManagedSchoolSession.changed.value) return;
      final updatedDevice = Map<String, dynamic>.from(result['device'] as Map);
      setState(() {
        busy = false;
        revoking = false;
        verified = false;
        devices = [
          for (final d in devices)
            if (d['deviceIdentity'] == identity) {...d, ...updatedDevice} else d,
        ];
        if (pendingRevoke == identity) { pendingRevoke = null; pendingActionKind = null; }
      });
      await load(silent:true);
    } catch(e) {
      if(mounted && session==ManagedSchoolSession.changed.value) setState(() { error=e.toString().replaceFirst('Bad state: ', ''); busy=false; revoking=false; verified=false; });
    }
  }
  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    final muted = WindowsAppearance.mode.value == ThemeMode.light ? const Color(0xff465561) : const Color(0xff9caac0);
    final active = devices.where((r) => r['status'] == 'active').length;
    final recent = devices.where(recentlyActive).length;
    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xff0b1425)),
      appBar: AppBar(backgroundColor: WindowsAppearance.background(const Color(0xff0b1425)), title: const Text('Device Management'), actions:[
        IconButton(tooltip:'Refresh devices', onPressed:busy?null:load,icon:const Icon(Icons.refresh)),
      ]),
      body: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth:1100),
        child: ListView(padding:const EdgeInsets.all(24), children:[
          Text('Authorized PCs: ${hasSnapshot ? active : '—'} / $deviceLimit   |   Recently active: ${verified ? recent : '—'}',
            style:  TextStyle(fontFamily: 'Segoe UI', color:WindowsAppearance.foreground(Colors.white),fontSize:15)),
          const SizedBox(height:20),
          if(busy && !hasSnapshot) const LinearProgressIndicator(minHeight:2),
          if(hasSnapshot && !verified)  Padding(padding:EdgeInsets.only(bottom:10),child:Text('Saved device list • Activity not verified',style:TextStyle(fontFamily: 'Segoe UI', color:muted,fontSize:12))),
          if (lastVerifiedAt != null) Text('Last verified: ${deviceTimeLabel(lastVerifiedAt)}', style: TextStyle(fontFamily: 'Segoe UI', color: muted, fontSize: 12)),
          if(error!=null) Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text(error!,style:TextStyle(fontFamily: 'Segoe UI', color:WindowsAppearance.foreground(Color(0xffffb4ab))))),
          Container(key:const ValueKey('device-directory-panel'),decoration:BoxDecoration(color:WindowsAppearance.background(const Color(0xff121f34)),borderRadius:BorderRadius.circular(16),border:Border.all(color:WindowsAppearance.outline(const Color(0xff26364f)))),
            child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
               Padding(padding:EdgeInsets.all(20),child:Text('Devices',style:TextStyle(fontFamily: 'Segoe UI', color:WindowsAppearance.foreground(Colors.white),fontSize:18,fontWeight:FontWeight.w600))),
              LayoutBuilder(builder:(context,constraints) {WindowsAppearance.watch(context);
                final compact = constraints.maxWidth < 700 || MediaQuery.textScalerOf(context).scale(14) > 21;
                Widget name(Map<String,dynamic> row) => Row(children:[
                  Icon(Icons.computer_outlined,color:recentlyActive(row)?WindowsAppearance.foreground(const Color(0xff8aade8)):muted,size:22),const SizedBox(width:12),
                  Expanded(child:Text(row['name'] is String && (row['name'] as String).isNotEmpty ? row['name'] as String : 'Unnamed PC',style: TextStyle(fontFamily: 'Segoe UI', color:recentlyActive(row)?WindowsAppearance.foreground(Colors.white):muted))),
                  if(row['deviceIdentity']==current) Container(margin:const EdgeInsets.only(left:8),padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),decoration:BoxDecoration(color:WindowsAppearance.background(const Color(0xff233d64)),borderRadius:BorderRadius.circular(6)),child:Text('This PC',style:TextStyle(fontFamily: 'Segoe UI', color:WindowsAppearance.foreground(Color(0xffa6caff)),fontSize:11))),
                ]);
                Widget activity(Map<String,dynamic> row) => Row(children:[
                  Icon(Icons.circle,key:ValueKey('activity-${row['deviceIdentity']}'),size:8,color:recentlyActive(row)?WindowsAppearance.foreground(const Color(0xff6ed6aa)):row['status']=='blocked'?WindowsAppearance.foreground(const Color(0xffffb4ab)):muted),
                  const SizedBox(width:8),Expanded(child:Text(recentlyActive(row)?'Recently active':row['status']=='blocked'?'Blocked':row['status']=='revoked'?'Revoked':'Activity unknown',style:TextStyle(fontFamily: 'Segoe UI', color:recentlyActive(row)?WindowsAppearance.foreground(const Color(0xff6ed6aa)):row['status']=='blocked'?WindowsAppearance.foreground(const Color(0xffffb4ab)):muted))),
                ]);
                Widget connectivity(Map<String,dynamic> row) {
                  // A Wi-Fi/LAN adapter label is not a live connection.
                  // An offline or stale-heartbeat PC must not display LAN.
                  final online = recentlyActive(row);
                  if (!online) {
                    return Tooltip(
                      message: !verified
                          ? 'Cannot verify live device connectivity from a cached list'
                          : 'No recent verified heartbeat; last network adapter is not current connectivity',
                      child: Row(children: [
                        Icon(Icons.wifi_off_rounded, size: 17, color: muted),
                        const SizedBox(width: 6),
                        Flexible(child: Text(
                          verified ? 'Offline' : 'Not verified',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontFamily: 'Segoe UI', color: muted),
                        )),
                      ]),
                    );
                  }
                  final reported = row['connectionType'];
                  final localOnly = verified && row['deviceIdentity']==current &&
                      reported!='WiFi' && reported!='LAN' &&
                      (localConnectionType=='WiFi'||localConnectionType=='LAN');
                  final type = localOnly ? localConnectionType : reported;
                  final known = type=='WiFi'||type=='LAN';
                  final label = type=='WiFi' ? 'Wi-Fi' : type=='LAN' ? 'LAN' : 'Unknown';
                  final icon = type=='WiFi' ? Icons.wifi_rounded
                      : type=='LAN' ? Icons.lan_outlined : Icons.help_outline_rounded;
                  return Tooltip(
                    message: localOnly ? 'Detected on this PC only; awaiting server report. Not proof of internet access'
                        : known ? 'Last reported adapter type, not proof of internet access'
                        : 'This PC has not reported a verified adapter type',
                    child: Row(children:[
                      Icon(icon,size:17,color:known?WindowsAppearance.foreground(const Color(0xff8aade8)):muted),
                      const SizedBox(width:6),
                      Flexible(child:Text(label,overflow:TextOverflow.ellipsis,
                        style:TextStyle(fontFamily:'Segoe UI',color:known?WindowsAppearance.foreground(Colors.white70):muted))),
                    ]),
                  );
                }
                Widget action(Map<String,dynamic> row) {
                  if (row['deviceIdentity'] == current) {
                    return Text('—', style: TextStyle(fontFamily: 'Segoe UI', color: muted));
                  }
                  final disabled = revoking || (verified ? !canRevoke : cacheScope == null || pendingRevoke != null);
                  final isPending = pendingRevoke == row['deviceIdentity'];
                  final pKind = isPending ? (pendingActionKind ?? 'revoke') : null;
                  if (row['status'] == 'blocked') {
                    return Tooltip(
                      message: verified && !canRevoke ? 'Unblock unavailable until verified device-access setup is completed.' : 'Unblock this PC so it can sign in again.',
                      child: TextButton(
                        onPressed: disabled ? null : () => revoke(row, mode: 'unblock'),
                        child: Text(isPending && pKind == 'unblock' ? (verified ? 'Confirm unblock' : 'Unblock queued') : verified ? 'Unblock' : 'Queue unblock'),
                      ),
                    );
                  }
                  if (row['status'] == 'revoked') {
                    return Tooltip(
                      message: verified && !canRevoke ? 'Block unavailable until verified device-access setup is completed.' : 'Block this PC permanently until unblocked.',
                      child: TextButton(
                        onPressed: disabled ? null : () => revoke(row, mode: 'block'),
                        child: Text(isPending && pKind == 'block' ? (verified ? 'Confirm block' : 'Block queued') : verified ? 'Block' : 'Queue block'),
                      ),
                    );
                  }
                  if (row['status'] == 'active') {
                    return Wrap(
                      spacing: 4,
                      children: [
                        Tooltip(
                          message: verified && !canRevoke ? 'Removal unavailable until verified device-access setup is completed.' : 'Remove this authorized PC (target may be offline).',
                          child: TextButton(
                            onPressed: disabled ? null : () => revoke(row, mode: 'revoke'),
                            child: Text(isPending && pKind == 'revoke' ? (verified ? 'Confirm removal' : 'Removal queued') : verified ? 'Remove' : 'Queue removal'),
                          ),
                        ),
                        Tooltip(
                          message: verified && !canRevoke ? 'Block unavailable until verified device-access setup is completed.' : 'Block this PC so it cannot sign back in.',
                          child: TextButton(
                            onPressed: disabled ? null : () => revoke(row, mode: 'block'),
                            child: Text(isPending && pKind == 'block' ? (verified ? 'Confirm block' : 'Block queued') : 'Block'),
                          ),
                        ),
                      ],
                    );
                  }
                  return Text('—', style: TextStyle(fontFamily: 'Segoe UI', color: muted));
                }
                return Column(children:[
                  if(!compact)  Padding(padding:EdgeInsets.symmetric(horizontal:20,vertical:12),child:Row(children:[
                    Expanded(flex:4,child:Text('Device name',style:TextStyle(fontFamily: 'Segoe UI', color:muted))),Expanded(flex:3,child:Text('Activity',style:TextStyle(fontFamily: 'Segoe UI', color:muted))),Expanded(flex:2,child:Text('Last seen',style:TextStyle(fontFamily: 'Segoe UI', color:muted))),Expanded(flex:2,child:Text('Connectivity',style:TextStyle(fontFamily: 'Segoe UI', color:muted))),SizedBox(width:195,child:Text('Action',style:TextStyle(fontFamily: 'Segoe UI', color:muted))),
                  ])),
                  for(final row in devices) Container(key:ValueKey('device-${row['deviceIdentity']}'),padding:const EdgeInsets.symmetric(horizontal:20,vertical:14),decoration: BoxDecoration(border:Border(top:BorderSide(color:WindowsAppearance.outline(Color(0xff26364f))))),child:compact
                    ? Column(crossAxisAlignment:CrossAxisAlignment.start,children:[name(row),const SizedBox(height:12),activity(row),const SizedBox(height:6),Text('Last seen: ${lastSeen(row)}',style: TextStyle(fontFamily: 'Segoe UI', color:muted)),const SizedBox(height:8),Row(children:[Text('Connectivity: ',style:TextStyle(fontFamily:'Segoe UI',color:muted)),Expanded(child:connectivity(row))]),Align(alignment:Alignment.centerRight,child:action(row))])
                    : Row(children:[Expanded(flex:4,child:Padding(padding:const EdgeInsets.only(right:16),child:name(row))),Expanded(flex:3,child:activity(row)),Expanded(flex:2,child:Text(lastSeen(row),style: TextStyle(fontFamily: 'Segoe UI', color:muted))),Expanded(flex:2,child:connectivity(row)),SizedBox(width:195,child:action(row))])),
                  if(devices.isEmpty) Padding(padding:const EdgeInsets.all(24),child:Text(busy ? 'Loading devices…' : 'No verified device list available.',style: TextStyle(fontFamily: 'Segoe UI', color:muted))),
                ]);
              }),
            ])),
        ]),
      )),
    );
  }
}

