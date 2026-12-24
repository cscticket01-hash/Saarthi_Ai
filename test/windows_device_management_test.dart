import 'dart:io';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/windows/windows_device_management.dart';
import '../lib/windows/windows_device_directory_cache.dart';
import '../lib/windows_connect/windows_network_connection.dart';

void main() {
  setUp(()=>SharedPreferences.setMockInitialValues({}));
  test('connection classifier never invents WiFi/LAN or leaks adapter data',(){
    expect(WindowsNetworkConnection.classifyRoute('WiFi\r\n'),'WiFi');
    expect(WindowsNetworkConnection.classifyRoute('LAN'),'LAN');
    expect(WindowsNetworkConnection.classifyRoute('VPN'),isNull);
    expect(WindowsNetworkConnection.classifyRoute('My-WiFi-SSID'),isNull);
    expect(WindowsNetworkConnection.classifyRoute(''),isNull);
  });
  test('Windows route probe classifies physical Wi-Fi/LAN without guessing virtual adapters', () {
    final script=WindowsNetworkConnection.windowsRouteProbe;
    expect(script,contains("Get-NetRoute -DestinationPrefix '0.0.0.0/0'"));
    expect(script,contains("Get-NetRoute -DestinationPrefix '::/0'"));
    expect(script,contains("Get-NetAdapter -InterfaceIndex"));
    expect(script,contains("NdisPhysicalMedium"));
    expect(script,contains("Win32_NetworkAdapter"));
    expect(script,contains("PhysicalAdapter"));
    expect(script,contains("NetworkInterface]::GetAllNetworkInterfaces()"));
    expect(script,contains("GetIPProperties().GatewayAddresses"));
    expect(script,contains(r'if ($usable.Count -eq 1)'));
    expect(script,contains("Wireless80211"));
    expect(script,contains("VPN|WireGuard|OpenVPN"));
    expect(WindowsNetworkConnection.classifyRoute('WiFi\r\n'), 'WiFi');
    expect(WindowsNetworkConnection.classifyRoute('LAN\r\n'), 'LAN');
    expect(WindowsNetworkConnection.classifyRoute('WiFi LAN'), isNull);
    expect(WindowsNetworkConnection.classifyRoute('LAN\nWiFi'), isNull);
    expect(script,contains("WireGuard|OpenVPN"));
    expect(script,contains("'WiFi'; exit 0"));
    expect(script,contains("'LAN'; exit 0"));
    expect(WindowsNetworkConnection.classifyRoute('WiFi\\nLAN'),isNull);
  });
  final own = 'a' * 64, other = 'b' * 64;
  Map<String,dynamic> response({bool revoked = false}) => {'success':true,'serverTime':1792363200000,'devices':[
    {'deviceIdentity':own,'name':'School Office PC','status':'active','current':true,'activity':'recently_seen','lastSeenAt':1792363200000,'connectionType':'WiFi','connectionSeenAt':1792363200000},
    {'deviceIdentity':other,'name':'Accounts PC','status':revoked ? 'revoked':'active','current':false,'activity':revoked ? 'revoked':'unknown','lastSeenAt':1792359600000,'connectionType':'LAN','connectionSeenAt':1792359600000},
  ]};
  Future<void> close(WidgetTester tester) async => tester.pumpWidget(const SizedBox());
  test('active current PC comes first among five without moving other PCs', () {
    final rows=List<Map<String,dynamic>>.generate(5,(i)=>{'deviceIdentity':'$i',
      'status':'active','current':i==3,'name':'PC-$i'});
    final sorted=deviceDirectoryCurrentFirst(rows);
    expect(sorted.map((r)=>r['deviceIdentity']).toList(),['3','0','1','2','4']);
    expect(rows.map((r)=>r['deviceIdentity']).toList(),['0','1','2','3','4'],
      reason:'Sorting must not mutate server or cache source');
    expect(identical(sorted.first,rows[3]),isTrue);
    expect(deviceDirectoryCurrentFirst(sorted).map((r)=>r['deviceIdentity']).toList(),
      ['3','0','1','2','4']);
    expect(deviceDirectoryCurrentFirst([]),isEmpty);
  });
  testWidgets('live and refreshed two-PC list always shows this PC in first row', (tester) async {
    var refreshes=0;
    Map<String,dynamic> reversedList() {
      final d=response();
      d['devices']=(d['devices'] as List).reversed.toList();
      return d;
    }
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', 
      request:(action,body) async {
        expect(action,'managed/device/list');
        refreshes++;
        return refreshes==1?reversedList():response();
      },
    )));
    await tester.pumpAndSettle();
    final currentRow=find.byKey(ValueKey('device-$own'));
    final otherRow=find.byKey(ValueKey('device-$other'));
    expect(tester.getTopLeft(currentRow).dy,lessThan(tester.getTopLeft(otherRow).dy));
    expect(find.text('This PC'),findsOneWidget);
    await tester.tap(find.byTooltip('Refresh devices'));
    await tester.pumpAndSettle();
    expect(refreshes,2);
    expect(tester.getTopLeft(currentRow).dy,lessThan(tester.getTopLeft(otherRow).dy));
    expect(find.text('Remove'),findsOneWidget,
      reason:'Presentation ordering must not change revoke authorization');
    await close(tester);
  });
  testWidgets('restored cache keeps own PC first before server becomes available', (tester) async {
    const scope='five-pc-sort-test';
    final original=response();
    final cached=WindowsDeviceDirectoryCache.validate(
      (original['devices'] as List).reversed.toList());
    await WindowsDeviceDirectoryCache.write(scope,cached);
    final pending=Completer<Map<String,dynamic>>();
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', 
      cacheScope:()async=>scope, request:(action,body)=>pending.future,
    )));
    await tester.pumpAndSettle();
    final currentRow=find.byKey(ValueKey('device-$own'));
    final otherRow=find.byKey(ValueKey('device-$other'));
    expect(tester.getTopLeft(currentRow).dy,lessThan(tester.getTopLeft(otherRow).dy));
    expect(find.textContaining('Saved device list'),findsOneWidget);
    pending.complete(original);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(currentRow).dy,lessThan(tester.getTopLeft(otherRow).dy));
    await close(tester);
  });
  testWidgets('verified counts, current-PC protection and real revoke readback', (tester) async {
    var revoked = false, reads = 0, writes = 0;
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', request:(action,body) async {
      if(action=='managed/device/revoke') {
        expect(body['targetDeviceIdentity'],other);
        writes++; revoked=true;
        return {'success':true,'device':{'deviceIdentity':other,'status':'revoked'}};
      }
      reads++; return response(revoked:revoked);
    })));
    await tester.pumpAndSettle();
    expect(find.text('Authorized PCs: 2 / 5   |   Recently active: 1'),findsOneWidget);
    expect(find.text('This PC'),findsOneWidget);
    expect(find.text('Remove'),findsOneWidget);
    expect(find.text('Connectivity'),findsOneWidget);
    expect(find.text('Network Radar'),findsNothing);
    expect(tester.widget<Text>(find.text('Accounts PC')).style!.color,const Color(0xff9caac0));
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'Remove')).onPressed,isNotNull);
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('Wi-Fi')),findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('LAN')),findsNothing,
      reason:'An offline PC must not show its stale LAN adapter');
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('Offline')),findsOneWidget);
    await tester.tap(find.text('Remove')); await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton,'Revoke')); await tester.pumpAndSettle();
    expect(writes,1); expect(reads,2);
    expect(find.text('Authorized PCs: 1 / 5   |   Recently active: 1'),findsOneWidget);
    await close(tester);
  });
  testWidgets('local Windows adapter hint is shown only for verified current PC', (tester) async {
    final list=response();
    for(final row in (list['devices'] as List)) {
      row['connectionType']='Unknown';
    }
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', 
      request:(action,body) async => list,
      localConnectionDetector:() async => 'LAN',
    )));
    await tester.pumpAndSettle();
    expect(find.text('This PC'),findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('LAN')),findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('Offline')),findsOneWidget,
      reason:'A stale remote PC must show offline, not the former adapter');
    expect(find.byType(Tooltip),findsWidgets);
    await close(tester);
  });
  testWidgets('disabled server shows unknown counts, not fake devices', (tester) async {
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', request:(a,b) async => throw StateError('DEVICE_ROLLOUT_DISABLED'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Authorized PCs: — / 5'),findsOneWidget);
    expect(find.textContaining('Device management is not enabled on this server'),findsOneWidget);
    expect(find.text('Remove'),findsNothing);
    await close(tester);
  });
  testWidgets('duplicate identities cannot authorize actions', (tester) async {
    final invalid=response();
    (invalid['devices'] as List)[1]['deviceIdentity']=own;
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', request:(a,b) async => invalid)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Invalid device response'),findsOneWidget);
    expect(find.text('Remove'),findsNothing);
    await close(tester);
  });
  test('directory cache is account/server scoped and never stores proof secrets',() async {
    final profile=<String,dynamic>{'managed':true,'endpoint':'https://school.example/school-cloud','schoolId':'vs-'+'a'*32,'uid':'A'};
    final scope=WindowsDeviceDirectoryCache.scope(profile)!;
    expect(scope,isNot(WindowsDeviceDirectoryCache.scope({...profile,'uid':'B'})));
    expect(scope,isNot(WindowsDeviceDirectoryCache.scope({...profile,'endpoint':'https://other.example/school-cloud'})));
    expect(scope,isNot(WindowsDeviceDirectoryCache.scope({...profile,'schoolId':'vs-'+'b'*32})));
    final rows=WindowsDeviceDirectoryCache.validate(response()['devices']);
    rows.first['credential']='must-not-save';
    await WindowsDeviceDirectoryCache.write(scope,rows);
    final saved=await WindowsDeviceDirectoryCache.read(scope);
    expect(saved.length,2);
    expect(saved.first['connectionType'],'WiFi');
    expect(saved.last['connectionType'],'LAN');
    final prefs=await SharedPreferences.getInstance();
    expect(prefs.getString(prefs.getKeys().single),isNot(contains('must-not-save')));
    expect(await WindowsDeviceDirectoryCache.read('different-scope'),isEmpty);
  });
  testWidgets('background read preserves keyed rows, ordering and loading-free layout', (tester) async {
    var reads=0;
    final pending=Completer<Map<String,dynamic>>();
    final actions=<String>[];
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', request:(action,body) async {
      actions.add(action); reads++;
      return reads==1 ? response() : pending.future;
    })));
    await tester.pumpAndSettle();
    final row=find.byKey(ValueKey('device-$own'));
    final element=tester.element(row);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(reads,2);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'Remove')).onPressed,isNotNull);
    expect(find.byType(LinearProgressIndicator),findsNothing);
    expect(identical(element,tester.element(row)),isTrue);
    final changed=response();
    final list=changed['devices'] as List;
    list.first['activity']='unknown';
    changed['devices']=list.reversed.toList();
    pending.complete(changed);
    await tester.pumpAndSettle();
    expect(identical(element,tester.element(row)),isTrue);
    expect(tester.getTopLeft(row).dy,lessThan(tester.getTopLeft(find.byKey(ValueKey('device-$other'))).dy));
    expect(find.text('Recently active'),findsNothing);
    expect(actions,everyElement('managed/device/list'));
    await close(tester);
  });
  testWidgets('old background response cannot undo a successful revoke', (tester) async {
    var reads=0,revoked=false;
    final delayed=Completer<Map<String,dynamic>>();
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', request:(action,body) async {
      if(action=='managed/device/revoke') {
        revoked=true;
        return {'success':true,'device':{'deviceIdentity':other,'status':'revoked'}};
      }
      reads++;
      return reads==2 ? delayed.future : response(revoked:revoked);
    })));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.tap(find.text('Remove')); await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton,'Revoke')); await tester.pumpAndSettle();
    expect(find.text('Authorized PCs: 1 / 5   |   Recently active: 1'),findsOneWidget);
    delayed.complete(response()); await tester.pumpAndSettle();
    expect(find.text('Authorized PCs: 1 / 5   |   Recently active: 1'),findsOneWidget);
    expect(find.text('Revoked'),findsOneWidget);
    await close(tester);
  });
  testWidgets('saved devices allow one offline removal intent but never authorize cached revoke', (tester) async {
    const scope='school-A';
    await WindowsDeviceDirectoryCache.write(scope,WindowsDeviceDirectoryCache.validate(response()['devices']));
    final pending=Completer<Map<String,dynamic>>();
    final actions=<String>[];
    var approvals=0;
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async { approvals++; return 'test-approval'; }, cacheScope:()async=>scope,request:(a,b){actions.add(a);return pending.future;})));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('School Office PC')),findsOneWidget);
    expect(find.text('Recently active'),findsNothing);
    expect(find.textContaining('Saved device list'),findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('Wi-Fi')),findsNothing,
      reason:'A cached Wi-Fi label is not live connectivity');
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('Not verified')),findsNWidgets(2));
    expect(find.byType(LinearProgressIndicator),findsNothing);
    expect(find.widgetWithText(TextButton,'Remove'),findsNothing);
    final queue=find.widgetWithText(TextButton,'Queue removal');
    expect(tester.widget<TextButton>(queue).onPressed,isNotNull);
    await tester.tap(queue); await tester.pumpAndSettle();
    expect(find.text('Queue device removal?'),findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton,'Revoke')); await tester.pumpAndSettle();
    expect(await WindowsDeviceDirectoryCache.pendingRevoke(scope),other);
    expect(actions,['managed/device/list']);
    expect(approvals,0);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'Removal queued')).onPressed,isNull);
    pending.completeError(StateError('DEVICE_ROLLOUT_DISABLED'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('School Office PC')),findsOneWidget);
    expect(find.textContaining('Authorized PCs: 2 / 5'),findsOneWidget);
    expect(find.textContaining('Device management is not enabled'),findsOneWidget);
    final light=tester.widget<Icon>(find.byKey(ValueKey('activity-$own')));
    expect(light.color,const Color(0xff9caac0));
    await close(tester);
  });
  testWidgets('enrollment-only list shows real devices but cannot send an unenforced revoke', (tester) async {
    final actions=<String>[];
    await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!), home:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', request:(a,b)async {
      actions.add(a);return {...response(),'canRevoke':false};
    })));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('device-directory-panel')), matching: find.text('School Office PC')),findsOneWidget);
    expect(find.text('Recently active'),findsOneWidget);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton,'Remove')).onPressed,isNull);
    expect(find.textContaining('Device enrollment is active'),findsNothing);
    expect(find.byTooltip('Removal unavailable until verified device-access setup is completed.'),findsOneWidget);
    expect(actions,['managed/device/list']);
    await close(tester);
  });
  testWidgets('native page renders desktop and narrow high-DPI layout', (tester) async {
    await tester.runAsync(() async {
      final font=File('C:/Windows/Fonts/segoeui.ttf');
      if(await font.exists()) {
        final loader=FontLoader('Segoe UI')..addFont(Future.value(ByteData.sublistView(await font.readAsBytes())));
        await loader.load();
      }
      final icons=FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    });
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key=GlobalKey();
    for(final size in [const Size(1100,650),const Size(430,850)]) {
      tester.view.physicalSize=size;
      await tester.pumpWidget(MaterialApp(debugShowCheckedModeBanner:false,theme:ThemeData.dark().copyWith(textTheme:ThemeData.dark().textTheme.apply(fontFamily:'Segoe UI')),home:MediaQuery(data:MediaQueryData(disableAnimations:true,size:size,textScaler:TextScaler.linear(size.width<700?1.5:1)),child:RepaintBoundary(key:key,child:WindowsDeviceManagement(requestRemovalApproval: (_) async => 'test-approval', request:(a,b)async=>response())))));
      await tester.pumpAndSettle();
      expect(tester.takeException(),isNull);
      final boundary=key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image=await boundary.toImage();
        final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
        final file=File('build/device-preview/devices-${size.width.toInt()}.png');
        await file.parent.create(recursive:true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await close(tester);
    }
  });
}
