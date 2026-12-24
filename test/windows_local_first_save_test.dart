import 'package:flutter/material.dart';
import '../lib/main_dashboard_screen_windows.dart' show SchoolSettingsScreen;
import '../lib/windows/windows_profile_image_policy.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:image/image.dart' as img;
import 'package:crypto/crypto.dart';
import '../lib/windows/windows_backend_bridge.dart';
import '../lib/windows/windows_school_operations.dart';
import '../lib/windows/windows_admin_security.dart';
import '../lib/windows/windows_school_image_cache.dart';
import '../lib/windows_connect/school_drive_images.dart';
import 'dart:typed_data';
import '../lib/windows/windows_print_layout.dart';
import '../lib/windows/windows_pending_school_sync.dart';
import '../lib/windows/windows_school_profile_restore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../lib/platform/platform_config.dart';
import '../lib/windows_connect/central_school_cloud.dart';
import '../lib/windows_connect/managed_record_media.dart';
import '../lib/windows_local_firestore.dart';
import '../lib/windows/windows_local_settings.dart';
import '../lib/windows/windows_local_auth.dart' as auth;
import '../lib/windows_runtime_flags.dart';
import '../lib/windows/windows_school_profile_store.dart';
import '../lib/windows/windows_ui_localization.dart' as ui;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const school = 'vs-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  final db = FirebaseFirestore.instance;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({CentralSchoolCloud.key:jsonEncode({
      'managed':true,'schoolId':school,'uid':'A','projectId':platformProjectId,
      'endpoint':'https://school.example/school-cloud','folderId':'managed',
      'firebaseRefreshToken':'saved-refresh','email':'a@example.com','storageReady':false,
    })});
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    await db.switchProfile('local-first-${DateTime.now().microsecondsSinceEpoch}',
      identity:{'schoolId':school,'schoolSyncId':school});
  });
  test(
    'profile media rebuilds File-ID-only references and keeps inline edits',
    () {
      expect(
        schoolProfileImageSource({'logoFileId': 'own-logo'}, 'logo'),
        'https://drive.google.com/file/d/own-logo/view',
      );
      expect(
        schoolProfileImageSource({
          'logoUrl': 'data:image/png;base64,YWJj',
          'logoFileId': 'old',
        }, 'logo'),
        'data:image/png;base64,YWJj',
      );
      expect(
        schoolProfileImageSource({'logoFileId': '../foreign'}, 'logo'),
        '',
      );
      expect(
        schoolProfileImageSource({
          'principalSignatureFileId': 'signature',
        }, 'principalSignature'),
        contains('/signature/view'),
      );
      final old = {
        'uid': 'A',
        'schoolId': school,
        'photoUrl': 'https://lh3.googleusercontent.com/own.gif',
      };
      expect(
        retainedAdminGoogleProfile(
          previous: old,
          verified: {},
          uid: 'A',
          schoolId: school,
        )['photoUrl'],
        old['photoUrl'],
      );
      expect(
        retainedAdminGoogleProfile(
          previous: old,
          verified: {},
          uid: 'B',
          schoolId: school,
        ),
        isEmpty,
      );
      expect(
        retainedAdminGoogleProfile(
          previous: old,
          verified: {},
          uid: 'A',
          schoolId: 'other',
        ),
        isEmpty,
      );
      // Password-managed school UIDs differ from the old OAuth connection.
      // Only a previously verified Google subject plus the exact account
      // email permits carrying the existing profile photo into that login.
      final legacyOAuth = {
        ...old,
        'accountSub': 'verified-google-subject',
        'email': 'School@gmail.com',
        'managed': false,
      };
      expect(
        retainedAdminGoogleProfile(
          previous: legacyOAuth,
          verified: {},
          uid: 'managed-firebase-uid',
          schoolId: 'new-managed-school',
          verifiedEmail: 'school@gmail.com',
        )['photoUrl'],
        old['photoUrl'],
      );
      for (final invalid in [
        {...legacyOAuth, 'accountSub': ''},
        {...legacyOAuth, 'managed': true},
        {...legacyOAuth, 'email': 'another@gmail.com'},
        {...legacyOAuth, 'photoUrl': 'https://attacker.example/file.gif'},
      ]) {
        expect(
          retainedAdminGoogleProfile(
            previous: invalid,
            verified: {},
            uid: 'managed-firebase-uid',
            schoolId: 'new-managed-school',
            verifiedEmail: 'school@gmail.com',
          ),
          isEmpty,
        );
      }
      expect(
        retainedAdminGoogleProfile(
          previous: legacyOAuth,
          verified: {'photoUrl': 'https://lh3.googleusercontent.com/new.gif'},
          uid: 'managed-firebase-uid',
          schoolId: 'new-managed-school',
          verifiedEmail: 'school@gmail.com',
        )['photoUrl'],
        'https://lh3.googleusercontent.com/new.gif',
      );
      expect(
        verifiedGoogleProfileImageUrl(
          'https://googleusercontent.com.attacker.example/image',
        ),
        isFalse,
      );
      final digest = 'a' * 64;
      expect(adminAvatarCacheBelongsTo('admin-profile-A-$digest', 'A'), isTrue);
      expect(adminAvatarCacheBelongsTo('admin-profile-A-other-$digest', 'A'), isFalse);
      expect(adminAvatarCacheBelongsTo('admin-profile-A-$digest', ''), isFalse);
      final gif = Uint8List.fromList([...ascii.encode('GIF89a'), 1, 0, 1, 0]);
      expect(
        WindowsSchoolImageCache.dataUrl(gif),
        startsWith('data:image/gif;'),
      );
      expect(
        UriData.parse(WindowsSchoolImageCache.dataUrl(gif)).contentAsBytes(),
        gif,
      );
    },
  );

  test('offline school profile and images persist with location and pending outbox', () async {
    final profile = await WindowsSchoolProfileStore.saveLocal({
      'schoolName':'Saved school','principalName':'Principal','latitude':26.1,
      'longitude':93.1,'attendanceRadiusMeters':200,
      'logoBase64':'data:image/png;base64,YWJj',
    });
    expect(profile['logoUrl'],'data:image/png;base64,YWJj');
    final origin=db.activeProfileId;
    await db.switchProfile('other',identity:{'schoolSyncId':'other'});
    expect((await db.collection('school_config').doc('school_profile_cache').get()).exists,false);
    await db.switchProfile(origin,identity:{'schoolId':school,'schoolSyncId':school});
    expect((await db.readSchoolRegistrationCache(school))?['schoolName'],'Saved school');
    expect((await db.collection('school_settings').doc('school_location').get()).data()?['radiusMeters'],200);
    expect((await db.collection('_windows_firebase_outbox').get()).docs.length,2);
  });
  test('unchanged profile Save preserves timestamps, original pending operations and queue counts', () async {
    final input = <String,dynamic>{'schoolName':'School','principalName':'Principal',
      'schoolContactNo':'123','latitude':26.1,'longitude':93.1,'attendanceRadiusMeters':100};
    final first = await WindowsSchoolProfileStore.saveLocal(input);
    final before = (await db.collection('_windows_firebase_outbox').get()).docs
      .map((d)=>[d.id,d.data()['operationId']]).toList();
    final second = await WindowsSchoolProfileStore.saveLocal({...input,'attendanceRadiusMeters':100.0});
    expect(second['updatedAt'], first['updatedAt']);
    expect((await db.collection('_windows_firebase_outbox').get()).docs
      .map((d)=>[d.id,d.data()['operationId']]).toList(), before);
    await WindowsSchoolProfileStore.saveLocal({...input,'schoolName':'Changed school'});
    expect((await db.collection('school_config').doc('school_profile_cache').get()).data()?['schoolName'], 'Changed school');
  });
  testWidgets('language plus Save is device-only even with no school identity or location entered', (tester) async {
    ui.WindowsUiLanguage.change('en');
    addTearDown(() => ui.WindowsUiLanguage.change('en'));
    await tester.binding.setSurfaceSize(const Size(1300,1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: SchoolSettingsScreen()));
    for (var i=0; i<20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds:20)));
      await tester.pump(const Duration(milliseconds:100));
    }
    final pendingBefore = (await tester.runAsync(() => db.collection('_windows_firebase_outbox').get()))!.docs.length;
    final language = find.byKey(const ValueKey('windows-ui-language'));
    await tester.ensureVisible(language);
    await tester.tap(language);
    await tester.pumpAndSettle();
    await tester.tap(find.text('বাংলা').last);
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('save-school-settings'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump();
    await tester.pump(const Duration(milliseconds:300));
    ui.WindowsUiLanguage.restore();
    expect(ui.WindowsUiLanguage.current, 'bn');
    final pendingAfter = (await tester.runAsync(() => db.collection('_windows_firebase_outbox').get()))!.docs.length;
    expect(pendingAfter,pendingBefore);
    expect((await tester.runAsync(() => db.collection('school_config').doc('school_profile_cache').get()))!.exists,false);
    expect((await tester.runAsync(() => db.collection('school_settings').doc('school_location').get()))!.exists,false);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test('a cloud acknowledgement cannot delete a newer local save', () async {
    final ref=db.collection('school_config').doc('school_profile_cache');
    await ref.set({'schoolName':'First'});
    final sent=(await db.collection('_windows_firebase_outbox').get()).docs.single;
    await ref.set({'schoolName':'Second'});
    await db.acknowledgeOutbox(sent.reference,sent.data());
    final pending=(await db.collection('_windows_firebase_outbox').get()).docs.single;
    expect((pending.data()['data'] as Map)['schoolName'],'Second');
    await db.acknowledgeOutbox(pending.reference,pending.data());
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
  });
  test('managed images go to own Drive before text records; foreign uploads fail', () async {
    final png=img.encodePng(img.Image(width:16,height:16));
    final data={'schoolId':school,'schoolName':'Saved','logoUrl':'data:image/png;base64,${base64Encode(png)}'};
    final safe=await prepareManagedRecord(data,school,(action,body) async {
      expect(action,'managed/file/upload');
      final uploaded=base64Decode(body['base64'] as String);
      expect(img.decodeImage(uploaded),isNotNull);
      expect(uploaded.length,lessThanOrEqualTo(30*1024));
      return {'success':true,'schoolId':school,'fileId':'own-logo','fileUrl':'https://drive.google.com/file/d/own-logo/view'};
    });
    expect(safe['logoFileId'],'own-logo');expect(jsonEncode(safe),isNot(contains('base64')));
    await expectLater(prepareManagedRecord(data,school,(a,b) async => {'success':true,'schoolId':'other','fileId':'foreign','fileUrl':'foreign'}),throwsStateError);
    await expectLater(prepareManagedRecord({...data,'schoolId':'other'},school,(a,b) async => throw StateError('must not upload')),throwsStateError);
  });
  test('independent school images upload two at a time with verified receipts', () async {
    final png = img.encodePng(img.Image(width: 64, height: 96));
    final uri = 'data:image/png;base64,${base64Encode(png)}';
    final source = <String, dynamic>{
      'schoolId': school,
      'photoUrl': uri, 'logoUrl': uri,
      'sealUrl': uri, 'principalSignatureUrl': uri,
    };
    final original = Map<String, dynamic>.from(source);
    final firstPair = Completer<void>();
    var started = 0, inFlight = 0, peak = 0;
    final prepared = await prepareManagedRecord(source, school, (action, body) async {
      expect(action, 'managed/file/upload');
      final name = body['name'] as String;
      started++;
      inFlight++;
      if (inFlight > peak) peak = inFlight;
      // Both first requests must enter before either is allowed to finish;
      // the next pair must not overtake them.
      if (started == 2) firstPair.complete();
      await firstPair.future.timeout(const Duration(seconds: 15));
      expect(inFlight, lessThanOrEqualTo(2));
      inFlight--;
      final id = 'verified-${(body['uploadKey'] as String).substring(0, 20)}';
      return {
        'success': true, 'schoolId': school, 'fileId': id,
        'fileUrl': 'https://drive.google.com/file/d/$id/view',
      };
    });
    expect(peak, 2);
    expect(started, 4);
    expect(inFlight, 0);
    expect(source, original, reason: 'Source record is never mutated');
    for (final prefix in ['photo', 'logo', 'seal', 'principalSignature']) {
      expect(prepared['${prefix}FileId'], isNotNull);
      expect(prepared['${prefix}SourceHash'], isNotNull);
      expect(prepared['${prefix}Url'], startsWith('https://drive.google.com/'));
    }
  });

  test('invalid parallel image ACK rejects the whole record without rewriting source', () async {
    final png = img.encodePng(img.Image(width: 64, height: 96));
    final uri = 'data:image/png;base64,${base64Encode(png)}';
    final input = <String, dynamic>{
      'schoolId': school, 'photoUrl': uri, 'logoUrl': uri,
    };
    final before = Map<String, dynamic>.from(input);
    await expectLater(prepareManagedRecord(input, school, (action, body) async {
      if ((body['name'] as String).startsWith('logo_')) {
        return {'success': true, 'schoolId': 'another-school',
          'fileId': 'invalid', 'fileUrl': 'invalid'};
      }
      return {'success': true, 'schoolId': school,
        'fileId': 'own-photo', 'fileUrl': 'https://drive.google.com/file/d/own-photo/view'};
    }), throwsStateError);
    expect(input, before);
  });

  test('settings confirmation uses only App Lock without Firebase authentication', () async {
    await WindowsLocalSecurity.initialize();
    await WindowsLocalSecurity.create(adminId:'School app',password:'local-app-lock');
    final user=auth.User(email:'a@example.com',displayName:'School');
    await user.reauthenticateWithCredential(auth.AuthCredential(email:'a@example.com',password:'local-app-lock'));
    await expectLater(user.reauthenticateWithCredential(auth.AuthCredential(email:'a@example.com',password:'school-password')),throwsA(isA<auth.FirebaseAuthException>()));
    expect((await CentralSchoolCloud.saved())['firebaseRefreshToken'],'saved-refresh');
  });
  test('network failure retains durable data; later retry publishes only the original school',() async {
    final photo='data:image/png;base64,${base64Encode(img.encodePng(img.Image(width:64,height:96)))}';
    await db.collection('teachers_directory').doc('same').set({'name':'School A teacher','schoolId':school,'photoUrl':photo});
    final profile=db.activeProfileId;
    await expectLater(WindowsPendingSchoolSync.flush(profileId:profile,send:(c,id,op,data) async=>throw const SocketException('Synthetic network unavailable')),throwsA(isA<SocketException>()));
    expect((await db.collection('_windows_firebase_outbox').get()).docs,hasLength(1));
    await db.switchProfile('sync-school-B',identity:{'schoolSyncId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'});
    await expectLater(WindowsPendingSchoolSync.flush(profileId:profile,send:(c,id,op,data) async=>fail('Must not publish A as B')),throwsStateError);
    expect((await db.collection('teachers_directory').get()).docs,isEmpty);
    await db.switchProfile(profile,identity:{'schoolId':school,'schoolSyncId':school});
    await WindowsPendingSchoolSync.flush(profileId:profile,send:(c,id,op,data) async {
      expect(c,'teachers_directory');expect(data!['schoolId'],school);
      final safe=await prepareManagedRecord(data,school,(action,body) async=>{'success':true,'schoolId':school,'fileId':'own','fileUrl':'https://drive.google.com/file/d/own/view'});
      expect(safe['photoFileId'],'own');expect(safe['name'],'School A teacher');
    });
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
  });
  test('sync retry never acknowledges edits saved while an older version was uploading',() async {
    final ref=db.collection('teachers_directory').doc('same');
    await ref.set({'name':'First'});
    await WindowsPendingSchoolSync.flush(profileId:db.activeProfileId,send:(c,id,op,data) async {expect(data!['name'],'First');await ref.set({'name':'Second'});});
    expect((await db.collection('_windows_firebase_outbox').get()).docs,hasLength(1));
    await WindowsPendingSchoolSync.flush(profileId:db.activeProfileId,send:(c,id,op,data) async=>expect(data!['name'],'Second'));
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
  });
  test('pending offline branding wins over stale Drive registration at startup',() async {
    final restored=await WindowsSchoolProfileRestore.resolveEnrollment(schoolId:school,
      localProfile:{'schoolId':school,'schoolName':'New offline name','principalName':'Principal','logoUrl':'data:image/png;base64,YWJj'},
      preferLocalProfile:true,call:(action,body) async {
        expect(action,'managed/profile');expect(body['operation'],'read');
        return {'success':true,'schoolId':school,'registrationState':'complete','storageReady':true,
          'profile':{'schoolId':school,'schoolName':'Old cloud name','principalName':'Principal'}};
      });
    expect(restored['schoolName'],'New offline name');expect(restored['logoUrl'],'data:image/png;base64,YWJj');
  });

  test('native print images produce a local two-page print-only PDF without browser files',() async {
    final first=Uint8List.fromList(img.encodePng(img.Image(width:2,height:2)));
    final second=Uint8List.fromList(img.encodePng(img.Image(width:3,height:3)));
    final bytes=await WindowsPrintLayout.fromImages([
      (png:first,width:638,height:1011),(png:second,width:638,height:1011),
    ],actualSize:true);
    expect(bytes.take(5),[37,80,68,70,45]);
    expect(latin1.decode(bytes),contains('/Count 2'));
  });

  test('uploaded Drive images remain available offline and never enter another school cache',() async {
    final origin=db.activeProfileId;
    final original=img.encodePng(img.Image(width:2,height:2)..setPixelRgba(0,0,1,2,3,255));
    final dataUrl='data:image/png;base64,${base64Encode(original)}';
    expect(img.decodeImage(original),isNotNull);
    await WindowsSchoolImageCache.store(school,'own-logo',dataUrl);
    expect(await schoolImageBytes('https://drive.google.com/file/d/own-logo/view'),original);
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
    await db.resetVolatileSession();
    await db.switchProfile('temporary-logo-reopen',identity:{});
    await db.switchProfile(origin,identity:{'schoolId':school,'schoolSyncId':school});
    expect(await schoolImageBytes('https://drive.google.com/file/d/own-logo/view'),original);
    await db.switchProfile('image-school-B',identity:{'schoolSyncId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'});
    expect(await WindowsSchoolImageCache.read(school,'own-logo'),isNull);
    await expectLater(WindowsSchoolImageCache.store(school,'own-logo',dataUrl,profileId:origin),throwsStateError);
    expect((await db.collection('_windows_school_image_cache').get()).docs,isEmpty);
  });

  test('corrupt image data is retained as evidence but never returned as usable photo bytes',() async {
    await WindowsSchoolImageCache.store(school,'corrupt-logo','data:image/png;base64,YWJj');
    expect(await WindowsSchoolImageCache.read(school,'corrupt-logo'),isNull);
    final retained=(await db.collection('_windows_school_image_cache').get()).docs.single.data();
    expect(retained['dataUrl'],'data:image/png;base64,YWJj');
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
  });

  test('managed directory mutations work without Drive configuration and retain photos for deferred sync',() async {
    final response=await WindowsBackendBridge.post(Uri.parse(''),body:jsonEncode({'action':'add_teacher','name':'Own teacher','photoBase64':'YWJj','photoMimeType':'image/png'}));
    final result=jsonDecode(response.body);
    expect(response.statusCode,200);expect(result['schoolId'],school);expect(result['cloudSyncPending'],true);
    expect(result['teacherId'],isNotEmpty);expect(result['photoUrl'],'data:image/png;base64,YWJj');
    final deletion=jsonDecode((await WindowsBackendBridge.post(Uri.parse(''),body:jsonEncode({'action':'delete_student'}))).body);
    expect(deletion['cloudSyncPending'],true);expect(deletion['alreadyDeleted'],isNull);
    await db.switchProfile('directory-school-B',identity:{'schoolSyncId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'});
    await expectLater(WindowsBackendBridge.post(Uri.parse(''),body:jsonEncode({'action':'add_teacher'})),throwsStateError);
  });
  test('local student photo data preserves the actual image MIME before Drive is connected',() {
    final raw=WindowsSchoolImageCache.dataUrl([137,80,78,71,1,2]);
    expect(raw,startsWith('data:image/png;base64,'));expect(UriData.parse(raw).contentAsBytes(),[137,80,78,71,1,2]);
  });

  test('stale cloud pull and delete cannot overwrite a newer queued photo edit',() async {
    final ref=db.collection('students_directory').doc('same');
    final newer=ref.set({'name':'Newer edit','photoUrl':'data:image/png;base64,YWJj'});
    final stalePull=db.applySyncedDocument(ref,{'name':'Old cloud edit','photoUrl':'https://drive.google.com/file/d/old/view'});
    await newer;await stalePull;
    await db.applySyncedDocument(ref,null);
    expect((await ref.get()).data()?['name'],'Newer edit');
    expect((await ref.get()).data()?['photoUrl'],'data:image/png;base64,YWJj');
    final pending=(await db.collection('_windows_firebase_outbox').get()).docs.single;
    expect((pending.data()['data'] as Map)['name'],'Newer edit');
  });
  test('offline photo and pending sync reopen from disk; successful sync retains an offline image after reopen',() async {
    final origin=db.activeProfileId;
    final ref=db.collection('students_directory').doc('photo-pupil');
    final original=img.encodePng(img.Image(width:64,height:96));
    final local='data:image/png;base64,${base64Encode(original)}';
    await ref.set({'name':'Own pupil','schoolId':school,'photoUrl':local});
    await db.resetVolatileSession();
    await db.switchProfile('temporary-reopen',identity:{});
    await db.switchProfile(origin,identity:{'schoolId':school,'schoolSyncId':school});
    expect((await db.collection('students_directory').doc('photo-pupil').get()).data()?['photoUrl'],local);
    expect((await db.collection('_windows_firebase_outbox').get()).docs,hasLength(1));
    late Map<String,dynamic> published;
    await WindowsPendingSchoolSync.flush(profileId:origin,send:(c,id,op,data) async {
      published=await prepareManagedRecord(data!,school,(action,body) async=>{'success':true,'schoolId':school,'fileId':'own-photo','fileUrl':'https://drive.google.com/file/d/own-photo/view'});
    });
    await db.applySyncedDocument(db.collection('students_directory').doc('photo-pupil'),published);
    await db.resetVolatileSession();
    await db.switchProfile('temporary-second-reopen',identity:{});
    await db.switchProfile(origin,identity:{'schoolId':school,'schoolSyncId':school});
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
    expect(await schoolImageBytes((await db.collection('students_directory').doc('photo-pupil').get()).data()!['photoUrl'] as String),original);
  });

  test('nested other-staff photos retain usable local copies and cannot continue under another school', () async {
    final origin=db.activeProfileId;
    final original=img.encodePng(img.Image(width:64,height:96));
    final photo='data:image/png;base64,${base64Encode(original)}';
    final prepared=await prepareManagedRecord({'staff':[{'id':'staff:own','photoUrl':photo}]},school,(action,body) async => {'success':true,'schoolId':school,'fileId':'staff-photo','fileUrl':'https://drive.google.com/file/d/staff-photo/view'});
    expect((prepared['staff'] as List).single['photoUrl'],'https://drive.google.com/file/d/staff-photo/view');
    expect(await WindowsSchoolImageCache.read(school,'staff-photo'),original);
    var requests=0;
    await expectLater(prepareManagedRecord({'staff':[{'photoUrl':photo},{'photoUrl':photo}]},school,(action,body) async {
      requests++;
      await db.switchProfile('foreign-media',identity:{'schoolSyncId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'});
      return {'success':true,'schoolId':school,'fileId':'wrong-session','fileUrl':'https://drive.google.com/file/d/wrong-session/view'};
    }),throwsStateError);
    expect(requests,1);
    expect(await WindowsSchoolImageCache.read('vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb','staff-photo'),isNull);
    await db.switchProfile(origin,identity:{'schoolId':school,'schoolSyncId':school});
  });

  test('identical optimized portraits retain each distinct original and stable retry upload keys', () async {
    final a=img.Image(width:64,height:96)..textData={'Original':'A'};
    final b=img.Image(width:64,height:96)..textData={'Original':'B'};
    final originalA=img.encodePng(a),originalB=img.encodePng(b);
    expect(originalA,isNot(originalB));
    final requests=<Map<String,dynamic>>[];
    Future<Map<String,dynamic>> upload(String action,Map<String,dynamic> body) async {
      requests.add(Map<String,dynamic>.from(body));
      return {'success':true,'schoolId':school,'fileId':'own-${body['uploadKey']}',
        'fileUrl':'https://drive.google.com/file/d/own-${body['uploadKey']}/view'};
    }
    final first=await prepareManagedRecord({'schoolId':school,'photoUrl':'data:image/png;base64,${base64Encode(originalA)}'},school,upload);
    final second=await prepareManagedRecord({'schoolId':school,'photoUrl':'data:image/png;base64,${base64Encode(originalB)}'},school,upload);
    final retry=await prepareManagedRecord({'schoolId':school,'photoUrl':'data:image/png;base64,${base64Encode(originalA)}'},school,upload);
    expect(requests[0]['base64'],requests[1]['base64']);
    expect(requests[0]['uploadKey'],isNot(requests[1]['uploadKey']));
    expect(requests[0]['name'],isNot(requests[1]['name']));
    expect(requests[0]['uploadKey'],requests[2]['uploadKey']);
    expect(retry['photoFileId'],first['photoFileId']);
    expect(first['photoSourceHash'],sha256.convert(originalA).toString());
    expect(second['photoSourceHash'],sha256.convert(originalB).toString());
    expect(retry['photoSourceHash'],first['photoSourceHash']);
    expect(await WindowsSchoolImageCache.read(school,first['photoFileId']),originalA);
    expect(await WindowsSchoolImageCache.read(school,second['photoFileId']),originalB);
  });

  test('malformed portrait remains local and never reaches cloud upload', () async {
    var uploads=0;
    final original={'schoolId':school,'photoUrl':'data:image/png;base64,YWJj'};
    await expectLater(prepareManagedRecord(original,school,(action,body) async {
      uploads++;
      return {'success':true};
    }),throwsFormatException);
    expect(uploads,0);
    expect(original['photoUrl'],'data:image/png;base64,YWJj');
  });

  test('saved final results promote PASS offline, retain FAIL and reject unapproved override', () async {
    final exam={'examId':'final-local','examName':'Final','isFinal':true,
      'subjects':['English','Math'],'fullMarks':100,'passMarks':33};
    await db.collection('_local_exam_center_exams').doc('final-local').set(exam);
    await db.collection('students_directory').doc('passed').set({'name':'Passed pupil','class':'Class 1','rollNo':'1'});
    await db.collection('students_directory').doc('failed').set({'name':'Retained pupil','class':'Class 1','rollNo':'2'});
    await db.collection('exam_results').doc('final-local_passed').set({
      'examId':'final-local','studentId':'passed','result':'PASS',
      'marks':{'English':88,'Math':77},
    });
    await db.collection('exam_results').doc('final-local_failed').set({
      'examId':'final-local','studentId':'failed','result':'FAIL',
      'marks':{'English':25,'Math':70},
    });
    await db.collection('fee_payments').doc('fee-link').set({
      'studentId':'passed','amount':250,'receipt':'original',
    });
    await db.collection('attendance_records').doc('attendance-link').set({
      'studentId':'passed','status':'Present',
    });
    await db.collection('documents').doc('document-link').set({
      'studentId':'passed','documentRevision':'unchanged',
    });
    await SchoolPromotionService.apply(studentId:'passed',student:{},exam:exam,result:'PASS');
    final promoted=(await db.collection('students_directory').doc('passed').get()).data()!;
    expect(promoted['classMovement'],'PROMOTED');
    expect(promoted['class'],'Class 2');
    expect((await db.collection('students_directory').doc('Class 2_Roll_1').get()).exists,false);
    expect((await db.collection('students_directory').doc('passed').get()).exists,true);
    expect((await db.collection('fee_payments').doc('fee-link').get()).data()?['studentId'],'passed');
    expect((await db.collection('attendance_records').doc('attendance-link').get()).data()?['status'],'Present');
    expect((await db.collection('documents').doc('document-link').get()).data()?['documentRevision'],'unchanged');
    expect((await db.collection('exam_results').doc('final-local_passed').get()).exists,true);
    expect((await db.collection('school_settings').doc('promotion_event_final-local_passed_PROMOTED').get()).exists,true);
    await SchoolPromotionService.apply(studentId:'failed',student:{},exam:exam,result:'FAIL');
    expect((await db.collection('students_directory').doc('failed').get()).data()?['class'],'Class 1');
    expect((await db.collection('students_directory').doc('failed').get()).data()?['classMovement'],'RETAINED');
    await db.collection('school_settings').doc('promotion_policy').set({'allowForcedPromotion':true});
    await expectLater(SchoolPromotionService.apply(studentId:'failed',student:{},exam:exam,result:'FAIL',force:true),throwsStateError);
    await expectLater(
      SchoolPromotionService.apply(studentId:'failed',student:{},exam:exam,
        result:'FAIL',force:true,reason:'Approved remedial review'),
      throwsA(isA<StateError>().having((e)=>e.message,'message',
        contains('fresh independent Admin Password'))));
    final retained=(await db.collection('students_directory').doc('failed').get()).data()!;
    expect(retained['class'],'Class 1');
    expect(retained['classMovement'],'RETAINED');
    expect((await db.collection('students_directory').doc('Class 2_Roll_2').get()).exists,false);
    expect((await db.collection('school_settings').doc('promotion_event_final-local_failed_RETAINED').get()).exists,true);
    expect((await db.collection('school_settings').doc('promotion_event_final-local_failed_FORCE_PROMOTED').get()).exists,false);
  });

  test('standalone Admin Password authorizes only the requested action once', () async {
    FlutterSecureStorage.setMockInitialValues({});
    WindowsAdminSecurity.clearPanelSession();
    addTearDown(WindowsAdminSecurity.clearPanelSession);
    await WindowsLocalSecurity.initialize();
    await WindowsLocalSecurity.create(adminId:'School app',password:'local-app-lock');
    const adminPassword = 'Admin42!';
    const target = 'failed/final-local';
    await WindowsAdminSecurity.enroll(schoolPassword:'',newPassword:adminPassword);
    await expectLater(WindowsAdminSecurity.approve(password:'local-app-lock',
      scope:'force-promotion',target:target),throwsStateError);
    final ticket = await WindowsAdminSecurity.approve(password:adminPassword,
      scope:'force-promotion',target:target);
    await WindowsAdminSecurity.consumeApproval(token:ticket,
      scope:'force-promotion',target:target);
    await expectLater(WindowsAdminSecurity.requireConsumedAction(
      scope:'force-promotion',target:'other/final-local'),throwsStateError);
    await WindowsAdminSecurity.requireConsumedAction(
      scope:'force-promotion',target:target);
    await expectLater(WindowsAdminSecurity.requireConsumedAction(
      scope:'force-promotion',target:target),throwsStateError);
  });

  test('nested photo preparation leaves exam marks and payment structures unchanged', () async {
    final original={'marks':{'Math':80,'English':75},'payments':[{'id':'payment-1','amountPaise':15000}]};
    final prepared=await prepareManagedRecord(original,school,(_,__) async => throw StateError('No upload expected'));
    expect(prepared['schoolId'],school);
    expect(prepared['marks'],original['marks']);
    expect(prepared['payments'],original['payments']);
  });

  Future<void> waitForImageUi(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(ready(), isTrue, reason: 'School image UI did not finish its local I/O');
  }

  Future<void> imageIo(WidgetTester tester, Future<void> Function() action) async {
    var done = false;
    Object? failure;
    await tester.runAsync(() async {
      action().then<void>((_) { done = true; }, onError: (Object error) {
        failure = error; done = true;
      });
    });
    await waitForImageUi(tester, () => done);
    if (failure != null) throw failure!;
  }

  testWidgets(
    'school settings observes synced images without replacing an unsaved school name',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final ref = db.collection('school_config').doc('school_profile_cache');
      final first = WindowsSchoolImageCache.dataUrl(
        img.encodePng(img.Image(width: 2, height: 2)),
      );
      final next = WindowsSchoolImageCache.dataUrl(
        img.encodePng(img.Image(width: 3, height: 3)),
      );
      await imageIo(tester, () => WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
        () => ref.set({
          'schoolId': school,
          'schoolName': 'Original school',
          'principalName': 'Principal',
          'logoUrl': first,
        }),
      ));
      await tester.pumpWidget(const MaterialApp(home: SchoolSettingsScreen()));
      await waitForImageUi(tester, () => find.text('Original school').evaluate().isNotEmpty);
      await tester.enterText(find.byType(TextField).first, 'Unsaved name');
      await imageIo(tester, () => db.applySyncedDocument(ref, {
        'schoolId': school,
        'schoolName': 'Cloud school',
        'principalName': 'Principal',
        'logoUrl': next,
        'principalSignatureUrl': next,
      }));
      await waitForImageUi(tester, () => tester.widgetList<Image>(find.byType(Image)).any((image) => image.image is MemoryImage && base64Encode((image.image as MemoryImage).bytes) == next.substring(next.indexOf(',') + 1)));
      expect(find.text('Unsaved name'), findsOneWidget);
      final images = tester.widgetList<Image>(find.byType(Image));
      expect(
        images.where(
          (image) =>
              image.image is MemoryImage &&
              base64Encode((image.image as MemoryImage).bytes) ==
                  next.substring(next.indexOf(',') + 1),
        ),
        isNotEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      // Reopening must read the updated durable profile, not stale memory.
      await tester.pumpWidget(const MaterialApp(home: SchoolSettingsScreen()));
      await waitForImageUi(tester, () => find.text('Cloud school').evaluate().isNotEmpty);
      expect(find.text('Cloud school'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );


}
