import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../lib/windows/windows_document_templates.dart';
import '../lib/windows_local_firestore.dart';
import '../lib/windows_runtime_flags.dart';
import '../lib/id_card/id_card_school_branding.dart';
import '../lib/windows/windows_school_image_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const school = 'vs-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  final db = FirebaseFirestore.instance;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await WindowsRuntimeFlags.setLocalStorageEnabled(true);
    final dir = await Directory.systemTemp.createTemp('id-preview-');
    await db.changeLocalStorageLocation(dir.path);
    await db.switchProfile(dir.path,
        identity: {'schoolSyncId': school, 'schoolId': school});
  });
  tearDown(() async => db.resetVolatileSession());
  for (final kind in ['studentId', 'teacherId', 'otherStaffId']) {
    test('$kind without a photo has no interactive preview', () async {
      expect(await WindowsDocumentTemplates.selected(kind,
          {'schoolId': school, 'name': 'Synthetic TEST'}, previewOnly: true),
          isNull);
      expect((await db.collection('_windows_document_outbox').get()).docs,
          isEmpty);
    });
  }
  test('native manifest preparation reads student and staff designs without writing a PDF or queue', () async {
    for (final kind in ['studentId','teacherId','otherStaffId']) {
      final card=await WindowsDocumentTemplates.nativePersonCard(kind,{
        'schoolId':school, 'name':'Synthetic TEST', 'class':'1',
        'rollNo':'1','schoolName':'TEST Sync V2',
      });
      expect(card,isNotNull);
      expect(card!.data['name'],'Synthetic TEST');
      expect(card.template.id,'school-id-v1');
      expect(card.backgrounds,isEmpty);
      expect(card.template.regions.any((r)=>r.side=='front'),isTrue);
      expect(card.template.regions.any((r)=>r.side=='back'),isTrue);
    }
    expect((await db.collection('_windows_document_outbox').get()).docs,isEmpty);
  });
  test('explicit white ID preview does not rewrite automatic issuance selection', () async {
    await db.collection('school_settings').doc('document_templates').set({'studentId':'plain'});
    final card=await WindowsDocumentTemplates.nativePersonCard('studentId',{
      'schoolId':school,'schoolName':'Test school','name':'Synthetic student'});
    expect(card!.template.id,'school-id-v1');
    expect(WindowsDocumentTemplates.studentCardSelection('plain'),
      WindowsDocumentTemplates.studentCardSelection(null));
    expect((await db.collection('_windows_document_outbox').get()).docs,isEmpty);
  });
  test('student preview and export validate the stored template category', () async {
    await db.collection('school_settings').doc('document_templates').set({
      'studentId': 'manifest:school-id-v1',
    });
    final person = {'schoolId': school, 'name': 'Synthetic Student'};
    await expectLater(
      WindowsDocumentTemplates.nativePersonCard('studentId', person),
      throwsStateError,
    );
    await expectLater(
      WindowsDocumentTemplates.selected('studentId', person),
      throwsStateError,
    );
  });
  test('native manifest preparation rejects foreign school', () async {
    await expectLater(WindowsDocumentTemplates.nativePersonCard('studentId',{
      'schoolId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
    }),throwsStateError);
  });
  test('preview rejects a foreign school before looking for its photo', () async {
    await expectLater(WindowsDocumentTemplates.selected('studentId',
        {'schoolId': 'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'},
        previewOnly: true), throwsStateError);
  });
  test('normal no-photo PDF generation remains available for publication', () async {
    final bytes = await WindowsDocumentTemplates.selected('studentId', {
      'schoolId': school, 'name': 'Synthetic TEST', 'class': '1',
      'rollNo': '1', 'schoolName': 'TEST Sync V2',
    });
    expect(bytes, isNotNull);
    expect(bytes!.take(5).toList(), [37, 80, 68, 70, 45]);
    expect(bytes.length, lessThanOrEqualTo(85 * 1024));
    expect((await db.collection('_windows_document_outbox').get()).docs, isEmpty);
  });
  for(final field in ['logoUrl','principalSignatureUrl','sealUrl']) {
    test('unavailable configured $field cannot produce an incomplete replacement ID',()async {
      await db.collection('school_config').doc('school_profile_cache').set({
        'schoolId':school,'schoolName':'Synthetic TEST',field:'data:image/png;base64,%%%'});
      await expectLater(WindowsDocumentTemplates.selected('studentId',{
        'schoolId':school,'name':'Synthetic TEST','class':'1','rollNo':'1'}),throwsStateError);
      expect((await db.collection('_windows_document_outbox').get()).docs,isEmpty);
    });
  }
  test('native ID uses only saved school branding and template slots', () async {
    const pixel = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMwaDgAAAJUAXHIMWMAAAAAAElFTkSuQmCC';
    const saved = 'data:image/png;base64,$pixel';
    const stale = 'data:image/png;base64,%%%';
    await db.collection('school_config').doc('school_profile_cache').set({
      'schoolId': school, 'schoolName': 'Saved School',
      'logoUrl': saved, 'principalSignatureUrl': saved, 'sealUrl': saved,
    });
    for (final kind in ['studentId', 'teacherId', 'otherStaffId']) {
      final card = await WindowsDocumentTemplates.nativePersonCard(kind, {
        'schoolId': school, 'name': 'Synthetic', 'schoolName': 'Old School',
        'schoolLogoUrl': stale, 'principalSignatureUrl': stale,
        'schoolSealUrl': stale,
      });
      expect(card!.data['schoolName'], 'Saved School');
      for (final key in ['logo', 'signature', 'seal']) {
        expect(card.images[key], orderedEquals(base64Decode(pixel)));
      }
    }
    final decorative = await WindowsDocumentTemplates.nativePersonCard(
      'studentId', {'schoolId': school, 'name': 'Synthetic'},
      selection: 'manifest:student-maroon-gold-v1');
    expect(decorative!.images.containsKey('seal'), isFalse);
    expect(decorative.images['logo'], orderedEquals(base64Decode(pixel)));
    expect((await db.collection('_windows_document_outbox').get()).docs, isEmpty);
  });

  test('missing saved branding leaves slots empty and ignores stale person copies', () async {
    await db.collection('school_config').doc('school_profile_cache').set({
      'schoolId': school, 'schoolName': 'Saved School',
    });
    final card = await WindowsDocumentTemplates.nativePersonCard('studentId', {
      'schoolId': school, 'name': 'Synthetic',
      'schoolLogoUrl': 'data:image/png;base64,%%%',
      'principalSignatureUrl': 'data:image/png;base64,%%%',
    });
    expect(card!.images, isEmpty);
    const pixel = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMwaDgAAAJUAXHIMWMAAAAAAElFTkSuQmCC';
    await db.collection('school_config').doc('school_profile_cache').set({
      'schoolId': school, 'schoolName': 'Saved School',
      'logoUrl': 'data:image/png;base64,$pixel',
    });
    final reopened = await WindowsDocumentTemplates.nativePersonCard(
      'studentId', {'schoolId': school, 'name': 'Synthetic'});
    expect(reopened!.images['logo'], orderedEquals(base64Decode(pixel)));
    expect(card.images, isEmpty); // Previously displayed snapshot remains exact.
  });

  test('unused seal never blocks a decorative student preview', () async {
    await db.collection('school_config').doc('school_profile_cache').set({
      'schoolId': school, 'schoolName': 'Saved School',
      'sealUrl': 'data:image/png;base64,%%%',
    });
    final card = await WindowsDocumentTemplates.nativePersonCard(
      'studentId', {'schoolId': school, 'name': 'Synthetic'},
      selection: 'manifest:student-svn-navy-green-v1');
    expect(card!.images.containsKey('seal'), isFalse);
    await expectLater(WindowsDocumentTemplates.nativePersonCard(
      'otherStaffId', {'schoolId': school, 'name': 'Synthetic'}), throwsStateError);
  });
  test('Green Blue saved branding supports inline and school-scoped cached file IDs', () async {
    const pixel = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMwaDgAAAJUAXHIMWMAAAAAAElFTkSuQmCC';
    await WindowsSchoolImageCache.store(school,'synthetic-logo','data:image/png;base64,$pixel');
    await db.collection('school_config').doc('school_profile_cache').set({
      'schoolId': school, 'schoolName':'Saved School','address':'Saved address',
      'logoFileId':'synthetic-logo','principalSignatureBase64':pixel,
      'sealBase64':'data:image/png;base64,$pixel',
    });
    // The URL resolver must preserve existing private-school Drive identity.
    expect(idCardBrandingSource({'logoFileId':'synthetic-logo'},'logo'),
      'https://drive.google.com/file/d/synthetic-logo/view');
    // Inline values need no connection; test them independently from managed cloud.
    await db.collection('school_config').doc('school_profile_cache').set({
      'schoolId':school,'schoolName':'Saved School','address':'Saved address',
      'logoBase64':pixel,'principalSignatureBase64':pixel,
      'sealBase64':'data:image/png;base64,$pixel',
    });
    final card = await WindowsDocumentTemplates.nativePersonCard('studentId',{
      'schoolId':school,'name':'Synthetic student','roll':'7',
    },selection:'manifest:student-green-blue-modern-v1');
    expect(card!.data['schoolLocation'],'Saved address');
    expect(card.data['rollNo'],'7');
    for(final key in ['logo','signature','seal']) {
      expect(card.images[key],orderedEquals(base64Decode(pixel)));
    }
    expect((await db.collection('_windows_document_outbox').get()).docs,isEmpty);
    expect(idCardBrandingSource({'logoUrl':'data:image/png;base64,%%%', 'logoBase64':pixel},'logo'),
      'data:image/png;base64,%%%');
  });
  test('a photo-backed ID keeps its interactive PDF preview', () async {
    final bytes = await WindowsDocumentTemplates.selected('studentId', {
      'schoolId': school, 'name': 'Synthetic TEST', 'class': '1',
      'rollNo': '1', 'schoolName': 'TEST Sync V2',
      'photoBase64': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMwaDgAAAJUAXHIMWMAAAAAAElFTkSuQmCC',
    }, previewOnly: true);
    expect(bytes, isNotNull);
    expect(bytes!.length, lessThanOrEqualTo(85 * 1024));
    expect((await db.collection('_windows_document_outbox').get()).docs, isEmpty);
  });
}
