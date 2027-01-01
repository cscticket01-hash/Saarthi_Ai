import 'dart:async';
import 'package:fake_async/fake_async.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import '../lib/sync/school_qr_link.dart';
import '../lib/id_card/qr_authentication_engine.dart';
import '../lib/mobile/school_session.dart';
import 'mobile_session_cache_store_test.dart' as sharedCacheRegression;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Also run SQLite cross-worker cache/CAS tests in the Android QR login gate.
  // Nested group scopes its secure-storage mocks and temporary databases.
  group('Android encrypted shared-session login regression', sharedCacheRegression.main);
  final fixtures = (jsonDecode(File('test/fixtures/windows_person_qr.json').readAsStringSync()) as List).map((v)=>Map<String,dynamic>.from(v as Map)).toList();
  setUp(()=>FlutterSecureStorage.setMockInitialValues({}));
  test('QR engine preserves expired identity but rejects invalid identity and new expired login',(){
    final link=QrAuthenticationEngine.decode(SchoolLink.encode(fixtures.first));
    expect(()=>QrAuthenticationEngine.decode(link.rawQr,expectedSchool:'foreign'),throwsStateError);
    final trusted={'expiresAt':2000,'schoolToken':'verified','person':{'personId':link.personId}};
    QrAuthenticationEngine.validateSession(link,trusted,now:1000,restored:true);
    QrAuthenticationEngine.validateSession(link,trusted,now:2000,restored:true);
    expect(()=>QrAuthenticationEngine.validateSession(link,{...trusted,'sessionToken':'verified'},now:2000),throwsStateError);
    expect(()=>QrAuthenticationEngine.validateSession(link,{...trusted,'person':{'personId':'foreign'}},now:1000,restored:true),throwsStateError);
  });
  Map<String,dynamic> reply(String school) => {'success':true,'schoolId':school,'projectId':school,'sessionToken':'verified-session',
    'expiresAt':DateTime.now().add(const Duration(hours:1)).millisecondsSinceEpoch,'person':{'name':'Own person'},'schoolName':'Own school'};
  test('managed login survives a school lock wait beyond 25 seconds without replay', () {
    fakeAsync((clock) {
      var requests = 0, complete = false;
      Object? error;
      final session = SchoolSession(client: MockClient((_) async {
        requests++;
        await Future<void>.delayed(const Duration(seconds: 35));
        return http.Response(jsonEncode(reply(fixtures.first['schoolId'])), 200);
      }));
      session.login(SchoolLink.parse(SchoolLink.encodeCompact(fixtures.first)))
        .then<void>((_) { complete = true; }, onError: (Object e) { error = e; });
      clock.flushMicrotasks();
      expect(requests, 1);
      clock.elapse(const Duration(seconds: 26));
      expect(error, isNull); expect(complete, false);
      clock.elapse(const Duration(seconds: 10));
      clock.flushMicrotasks();
      expect(error, isNull); expect(complete, true); expect(session.loggedIn, true);
      expect(requests, 1);
    });
  });
  test('login deadline is bounded and a late response never persists authorization', () {
    fakeAsync((clock) {
      var requests = 0, persisted = 0;
      Object? error;
      final response = Completer<http.Response>();
      final session = SchoolSession(persistSession: (_) async { persisted++; },
        client: MockClient((_) { requests++; return response.future; }));
      session.login(SchoolLink.parse(SchoolLink.encodeCompact(fixtures.first)))
        .then<void>((_) => fail('Late login accepted'), onError: (Object e) { error = e; });
      clock.flushMicrotasks();
      clock.elapse(const Duration(seconds: 106)); clock.flushMicrotasks();
      expect(error, isA<SchoolLoginTimeout>());
      expect(session.loggedIn, false); expect(session.link, isNull);
      response.complete(http.Response(jsonEncode(reply(fixtures.first['schoolId'])), 200));
      clock.flushMicrotasks();
      expect(session.loggedIn, false); expect(persisted, 0); expect(requests, 1);
    });
  });
  for(final fixture in fixtures) {
    test('Windows ${fixture['type']} VS3 QR uses actual Android session login and secure restore',() async {
      final raw=SchoolLink.encodeCompact(fixture);
      expect(raw,startsWith('VS3|'));
      expect(SchoolLink.detectVersion(raw),3);
      final link=SchoolLink.parse(raw);
      final session=SchoolSession(client:MockClient((request) async {
        expect(request.url.toString(),fixture['centralEndpoint']);
        final body=jsonDecode(request.body) as Map;
        expect(body['action'],'managed/mobile');expect(body['schoolId'],fixture['schoolId']);
        final login=body['request'] as Map;
        expect(login['action'],'mobile_login');expect(login['role'],fixture['type']);expect(login['personId'],fixture['personId']);expect(login['linkToken'],fixture['linkToken']);
        expect(login['dob'],'2015-01-01');
        return http.Response(jsonEncode(reply(fixture['schoolId'] as String)),200);
      }));
      await session.login(link,studentClass:'Class 1',roll:'1',dob:'2015-01-01');
      expect(session.loggedIn,true);
      final restored=SchoolSession();await restored.restore();
      expect(restored.link!.schoolId,fixture['schoolId']);expect(restored.link!.role,fixture['type']);expect(restored.loggedIn,true);
    });
  }
  for(final fixture in fixtures) {
    test('compact managed QR retains verified identity without private metadata',() async {
      final raw=SchoolLink.encodeCompact({...fixture,'googleScriptUrl':'https://script.google.com/private','name':'Sensitive name'});
      expect(raw.length,lessThan(150));expect(raw,startsWith('VS3|'));expect(raw, isNot(contains('Sensitive name')));
      final link=SchoolLink.parse(raw);
      expect(link.personId,fixture['personId']);expect(link.linkToken,fixture['linkToken']);
      final session=await QrAuthenticationEngine.authenticate(link,(body)async {
        expect(body['linkToken'],fixture['linkToken']);
        return {...reply(fixture['schoolId'] as String),'person':{'personId':fixture['personId']}};
      });expect(session['schoolId'],fixture['schoolId']);
      expect(()=>SchoolLink.parse(raw.replaceFirst('|s|','|x|').replaceFirst('|t|','|x|')),throwsFormatException);
    });
  }
  test('scanner accepts one shared QR, pauses duplicates and requires retry after invalid QR', () {
    final capture=SchoolQrCapture();
    expect(() => capture.capture('not-a-school-qr'), throwsFormatException);
    expect(capture.paused,isTrue);
    expect(capture.capture(SchoolLink.encode(fixtures.first)),isNull);
    capture.retry();
    expect(capture.capture(SchoolLink.encode(fixtures.first))!.schoolId,fixtures.first['schoolId']);
    expect(capture.capture(SchoolLink.encode(fixtures.last)),isNull);
  });
  test('foreign-school response and wrong credentials never persist a mobile login',() async {
    for(final response in [http.Response(jsonEncode(reply('vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb')),200),http.Response(jsonEncode({'success':false,'message':'Wrong credentials'}),403)]) {
      final session=SchoolSession(client:MockClient((_) async=>response));
      await expectLater(session.login(SchoolLink.parse(SchoolLink.encode(fixtures.first))),throwsStateError);
      expect(session.loggedIn,false);expect(session.link,isNull);
      expect(await const FlutterSecureStorage().read(key:'vs_mobile_session'),isNull);
    }
  });
  test('logout during an in-flight login rejects the old response',() async {
    final response=Completer<http.Response>();final started=Completer<void>();
    final session=SchoolSession(client:MockClient((_) {started.complete();return response.future;}));
    final pending=session.login(SchoolLink.parse(SchoolLink.encode(fixtures.first)));
    final failure=expectLater(pending,throwsStateError);
    await started.future;await session.clear();response.complete(http.Response(jsonEncode(reply(fixtures.first['schoolId'] as String)),200));
    await failure;expect(session.loggedIn,false);
    expect(await const FlutterSecureStorage().read(key:'vs_mobile_session'),isNull);
  });
  test('one schema rejects unsupported version, generic school login, unsafe person ID and endpoint',(){
    for(final edit in [{'v':3},{'type':'school'},{'personId':'../foreign'},{'centralEndpoint':'https://evil.example'}]) {
      expect(()=>SchoolLink.parse(jsonEncode({...fixtures.first,...edit})),throwsFormatException);
    }
  });
  test('version detection and parsing never expose JSON parser internals', () {
    for (final raw in ['', 'random text', 'VS4|x', 'VS3|', 'VS3|a|s|%%%|token', '{', '{"v":2,"app":"VIDYA_SAARTHI","firebaseLink":"{bad"}']) {
      try { SchoolLink.parse(raw); fail('Invalid QR accepted: $raw'); }
      on FormatException catch (e) {
        expect(e.message, isNot(contains('Unexpected character')));
        expect(e.message, isNot(contains('RangeError')));
      }
    }
  });
  test('VS3 login rejects malformed school response and retains no session', () async {
    for (final body in ['VS3|unexpected', '<html>Unavailable</html>', '{truncated', '[]']) {
      final session = SchoolSession(client:MockClient((_) async => http.Response(body,200)));
      await expectLater(session.login(SchoolLink.parse(SchoolLink.encodeCompact(fixtures.first))), throwsStateError);
      expect(session.loggedIn,false);
      expect(await const FlutterSecureStorage().read(key:'vs_mobile_session'),isNull);
    }
  });

  test('already printed JSON v2 still uses authenticated mobile login', () async {
    final link=SchoolLink.parse(SchoolLink.encode(fixtures.first));
    expect(SchoolLink.detectVersion(link.rawQr),2);
    final session=SchoolSession(client:MockClient((request) async {
      final body=jsonDecode(request.body) as Map;
      expect((body['request'] as Map)['linkToken'],link.linkToken);
      return http.Response(jsonEncode(reply(link.schoolId)),200);
    }));
    await session.login(link);
    expect(session.loggedIn,true);
  });
  test('tampered VS3 is rejected by server verification, never grants a session', () async {
    final raw=SchoolLink.encodeCompact(fixtures.first);
    final tampered=raw.substring(0,raw.length-1)+'y';
    final session=SchoolSession(client:MockClient((request) async {
      expect(((jsonDecode(request.body) as Map)['request'] as Map)['linkToken'],isNot(fixtures.first['linkToken']));
      return http.Response(jsonEncode({'success':false,'message':'Invalid or revoked ID credential'}),403);
    }));
    await expectLater(session.login(SchoolLink.parse(tampered)),throwsStateError);
    expect(session.loggedIn,false);
    expect(await const FlutterSecureStorage().read(key:'vs_mobile_session'),isNull);
  });

  test(
      'valid issued QR from another environment is distinguished without trusting its endpoint',
      () {
    final raw = jsonEncode({
      ...fixtures.first,
      'centralEndpoint':
          'https://saarthi-sync-v2-test.onrender.com/school-cloud'
    });
    expect(
        () => SchoolLink.parse(raw),
        throwsA(isA<SchoolQrException>()
            .having((e) => e.code, 'code', 'SERVER_ENVIRONMENT_MISMATCH')));
  });
  test('school setup QR is distinct from an issued person card', () {
    expect(
        () =>
            SchoolLink.parse(jsonEncode({...fixtures.first, 'type': 'school'})),
        throwsA(isA<SchoolQrException>()
            .having((e) => e.code, 'code', 'WRONG_QR_KIND')));
  });
  for(final token in ['abcdefghijklmnopqrst','abcdefghijklmnopqrstuvwxyz12345','abcdefghijklmnopqrstuvwx+legacy/token=']) {
    test('valid issued v2 token remains usable when VS3 cannot represent it: ${token.length}',(){
      final raw=SchoolLink.encodeCompact({...fixtures.first,'linkToken':token,'name':'Private fixture'});
      expect(SchoolLink.detectVersion(raw),2);
      expect(SchoolLink.parse(raw).linkToken,token);
      expect(SchoolLink.parse(raw).personId,fixtures.first['personId']);
      expect(raw,isNot(contains('Private fixture')));
    });
  }
  test('v2 fallback cannot accept an invalid issued token',(){
    expect(()=>SchoolLink.encodeCompact({...fixtures.first,'linkToken':'short'}),throwsFormatException);
  });

  test('compact QR role codes round-trip Office Staff and Other Staff without exposing private data',(){
    const codes={'student':'s','teacher':'t','office_staff':'o','other_staff':'u'};
    for(final entry in codes.entries){
      final stable='p-${List.filled(64,'a').join()}';
      final fields=<String,dynamic>{'managed':true,'schoolId':'vs-${List.filled(32,'a').join()}',
        'centralEndpoint':'https://vidya-saarthi-school-cloud.vidya-saarthi-cscticket01.workers.dev/school-cloud',
        'type':entry.key,'personId':stable,'linkToken':List.filled(43,entry.value).join()};
      final raw=SchoolLink.encodeCompact(fields),link=SchoolLink.parse(raw);
      expect(raw,startsWith('VS3|'));expect(raw.split('|')[2],entry.value);
      expect(link.role,entry.key);expect(link.personId,stable);
      final response=<String,dynamic>{'success':true,'schoolId':link.schoolId,'projectId':link.schoolId,
        'personId':stable,'sessionToken':List.filled(64,'t').join(),'expiresAt':200000,'person':{'mobileStableId':stable}};
      expect(()=>QrAuthenticationEngine.validateSession(link,response,now:100000),returnsNormally);
    }
  });
}

