import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:qr/qr.dart' as qr_pixels;
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';
import 'package:printing/src/method_channel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import '../lib/windows/windows_sync_conflict_review.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../lib/windows/windows_document_templates.dart';
import '../lib/windows/windows_id_card_reviews.dart';
import '../lib/windows/windows_sync_recovery.dart';
import '../lib/windows/windows_school_image_cache.dart';
import '../lib/windows/windows_backend_bridge.dart';
import '../lib/windows_local_firestore.dart';
import '../lib/windows_runtime_flags.dart';
import '../lib/windows_connect/central_school_cloud.dart';
import '../lib/platform/platform_config.dart';
import '../lib/sync/school_qr_link.dart';
import '../lib/id_card/id_card_engine.dart';
import '../lib/id_card/id_card_manifest.dart';

// Simulated OS raster boundary for owner-state tests. Production QR decoding
// still runs; actual composed PDF pixels are separately checked by the existing
// 13-sample final-raster acceptance suite. This is not native printer proof.
class OwnerReviewRaster extends PdfRaster {
  OwnerReviewRaster(img.Image image)
    : png = Uint8List.fromList(img.encodePng(image)),
      super(
        image.width,
        image.height,
        image.getBytes(order: img.ChannelOrder.rgba),
      );
  final Uint8List png;
  @override
  Future<Uint8List> toPng() async => png;
}

class OwnerReviewPrinting extends MethodChannelPrinting {
  OwnerReviewPrinting(this.qr);
  final String qr;
  @override
  Stream<PdfRaster> raster(
    Uint8List document,
    List<int>? pages,
    double dpi,
  ) async* {
    final code = qr_pixels.QrImage(
      qr_pixels.QrCode.fromData(
        data: qr,
        errorCorrectLevel: qr_pixels.QrErrorCorrectLevel.M,
      ),
    );
    const scale = 6, quiet = 4;
    final image = img.Image(
      width: (code.moduleCount + quiet * 2) * scale,
      height: (code.moduleCount + quiet * 2) * scale,
      numChannels: 4,
    );
    img.fill(image, color: img.ColorRgba8(255, 255, 255, 255));
    for (var y = 0; y < code.moduleCount; y++)
      for (var x = 0; x < code.moduleCount; x++)
        if (code.isDark(y, x))
          img.fillRect(
            image,
            x1: (x + quiet) * scale,
            y1: (y + quiet) * scale,
            x2: (x + quiet + 1) * scale - 1,
            y2: (y + quiet + 1) * scale - 1,
            color: img.ColorRgba8(0, 0, 0, 255),
          );
    yield OwnerReviewRaster(image);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const school = 'vs-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  final db = FirebaseFirestore.instance;
  late Directory dir;
  late Map<String, dynamic> local, cloud;
  const id = 'review-document';
  Future<Map<String, dynamic>> read() async => {
    'schoolId': school,
    'syncProtocol': 2,
    'records': {id: cloud},
  };
  Future<void> resolve(
    String choice, {
    Map<String, dynamic>? expected,
    Map<String, dynamic>? reviewed,
    Future<Map<String, dynamic>> Function()? reader,
    Future<Uint8List> Function(Map<String, dynamic>)? fetch,
  }) => WindowsBackendBridge.resolveReviewedDocument(
    id: id,
    expected: expected ?? local,
    reviewedCloud: reviewed ?? cloud,
    choice: choice,
    reason: 'Reviewed retained originals',
    reviewedLocalHash: sha256.convert([1, 2, 3]).toString(),
    readCloud: reader ?? read,
    fetchBytes: fetch ?? (_) async => Uint8List.fromList([4, 5, 6]),
  );
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({
      CentralSchoolCloud.key: jsonEncode({
        'managed': true,
        'schoolId': school,
        'uid': 'A',
        'projectId': platformProjectId,
        'endpoint': 'https://unreachable.example/school-cloud',
        'folderId': 'managed',
        'firebaseRefreshToken': 'saved-refresh',
        'storageReady': false,
      }),
    });
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    await db.switchProfile(
      'owner-review-${DateTime.now().microsecondsSinceEpoch}',
      identity: {'schoolId': school, 'schoolSyncId': school},
    );
    dir = await Directory.systemTemp.createTemp('review-original-');
    final file = File('${dir.path}/local.pdf');
    await file.writeAsBytes([1, 2, 3]);
    local = {
      'documentId': id,
      'schoolId': school,
      'studentId': 'S1',
      'localPath': file.path,
      'optimizedPath': file.path,
      'documentRevision': 'local-op-original',
      'documentKind': 'idCard',
      'ownerRole': 'student',
      'personId': 'S1',
      'inputRevision': 'local-input',
      'syncState': 'conflict',
      'deleted': false,
      'mimeType': 'application/pdf',
      'fileName': 'ID.pdf',
      'baseCloudRevision': '',
    };
    cloud = {
      'id': id,
      'schoolId': school,
      'studentId': 'S1',
      'documentRevision': 'cloud-op-original',
      '_syncRevision': 'cloud-record-original',
      'documentKind': 'idCard',
      'ownerRole': 'student',
      'personId': 'S1',
      'inputRevision': 'cloud-input',
      'contentHash': sha256.convert([4, 5, 6]).toString(),
      'fileId': 'cloud-immutable',
      'fileUrl': 'https://drive.google.com/file/d/cloud-immutable/view',
      'mimeType': 'application/pdf',
      'fileName': 'ID.pdf',
      'uploadedAt': 42,
    };
    await db.collection('_local_student_documents').doc(id).set(local);
    await db.collection('_windows_document_outbox').doc(id).set(local);
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  for(final mode in ['verified','unsynced-input','source-race','foreign-school']) {
    test('derived ID conflict regeneration: $mode retains source authority and originals',()async{
      await CentralSchoolCloud.updateSession(school,{'endpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud'});
      final person=<String,dynamic>{'schoolId':school,'_syncRevision':'person-r1',
        'mobileLinkToken':'x'*48,'mobileStableId':'S1','name':'Synthetic Student','class':'Class 1','rollNo':'12'};
      final profile=<String,dynamic>{'schoolId':school,'_syncRevision':'profile-r1',
        'schoolName':'Synthetic School','principalName':'Principal','schoolContactNo':'0000000000'};
      final templates=<String,dynamic>{'schoolId':school,'_syncRevision':'templates-r1','studentId':'manifest:student-maroon-gold-v1'};
      await db.collection('students_directory').doc('S1').set(person);
      await db.collection('school_config').doc('school_profile_cache').set(profile);
      await db.collection('school_settings').doc('document_templates').set(templates);
      final qr=SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,
        'schoolId':school,'centralEndpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud',
        'firebaseProjectId':platformProjectId,'type':'student','personId':'S1','linkToken':person['mobileLinkToken']});
      final card=WindowsBackendBridge.publishedIdCardOwnerIdForPerson('student','S1',person);
      final pending={...local,'documentId':card,'inventoryCategory':'generatedIdCard'};
      final published={...cloud,'id':card,'documentId':card};
      await db.collection('_local_student_documents').doc(card).set(pending);
      await db.collection('_windows_document_outbox').doc(card).set(pending);
      var personReads=0;
      Future<Map<String,dynamic>> readSources(String collection,String key)async{
        Map<String,dynamic>? row;
        if(collection=='students_directory'){
          personReads++;
          row={...person,if(mode=='unsynced-input')'name':'Different school input'};
          if(mode=='source-race'&&personReads==2)
            await db.collection('students_directory').doc('S1').update({'name':'Edited during render'});
        } else if(collection=='school_config')row=profile;
        else if(collection=='school_settings')row=templates;
        else row={...published,if(mode=='foreign-school')'schoolId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'};
        return {'success':true,'schoolId':school,'syncProtocol':2,'records':{key:row}};
      }
      final printing=PrintingPlatform.instance;PrintingPlatform.instance=OwnerReviewPrinting(qr);
      try{
        final count=await WindowsDocumentTemplates.repairQueuedIdCards(school,readRecord:readSources);
        final result=(await db.collection('_windows_document_outbox').doc(card).get()).data()!;
        if(mode=='verified'){
          expect(count,1);expect(result['syncState'],'Pending');
          expect(result['documentRevision'],isNot(pending['documentRevision']));
          expect(result['baseCloudRevision'],published['documentRevision']);
          expect(result['reviewedRecordRevision'],published['_syncRevision']);
          expect(result['localPath'],isNot(pending['localPath']));
          expect(await File(result['localPath']).exists(),true);
          expect((await db.collection('_windows_sync_conflict_history').get()).docs,isNotEmpty);
        }else{expect(count,0);expect(result,pending);}
        expect(await File(pending['localPath'] as String).exists(),true);
        expect((await db.collection('_windows_sync_receipts').get()).docs,isEmpty);
      }finally{PrintingPlatform.instance=printing;}
    });
  }
  Future<void> stageCleanup() async {
    local={...local,'deleted':true,'baseCloudRevision':local['documentRevision'],
      'contentHash':sha256.convert([1,2,3]).toString()};
    await db.collection('_local_student_documents').doc(id).set(local);
    await db.collection('_windows_document_outbox').doc(id).update(local);
  }
  Future<Map<String,dynamic>> point() async => {...await read(),'success':true,'pointRead':true};
  test('v1 cleanup conflict gets a distinct stable operation for a live tombstone',()async{
    await stageCleanup();
    local={...local,'cleanupRetryRevision':'r0','reviewedRecordRevision':'r0'};
    await db.collection('_windows_document_outbox').doc(id).update(local);
    cloud={'schoolId':school,'_syncDeleted':true,'_syncOperationId':'original-delete',
        '_syncRevision':'live-deleted'};
    expect(await WindowsBackendBridge.reconcileDocumentCleanup(id,local,readCloud:point),false);
    expect(await WindowsBackendBridge.reconcileDocumentCleanup(id,local,readCloud:()async=>{
      ...await point(),'recordAuthority':'cloudflare-live','liveProtocol':1}),true);
    final next=(await db.collection('_windows_document_outbox').doc(id).get()).data()!;
    final op=WindowsBackendBridge.documentDeleteOperationId(id,next);
    expect(op,isNot(WindowsBackendBridge.documentDeleteOperationId(id,local)));
    expect(next['baseCloudRevision'],local['baseCloudRevision']);
    expect(WindowsBackendBridge.documentDeleteOperationId(id,{...next,'retryCount':2}),op);
    expect(WindowsBackendBridge.cleanupDue(db.activeProfileId,id,{...next,'syncState':'conflict'}),false);
  });
  test('cleanup without a PDF retries the matching tombstone once and waits for a real delete ACK',()async{
    await stageCleanup();
    await File(local['localPath']).delete();
    cloud={'schoolId':school,'_syncDeleted':true,'_syncDeletedOwner':'S1',
      '_syncRevision':'record-deleted','documentRevision':local['documentRevision']};
    expect(await WindowsBackendBridge.repairIdenticalDocumentConflicts(school,readCloud:(_)=>point()),1);
    final ref=db.collection('_windows_document_outbox').doc(id);
    final pending=(await ref.get()).data()!;
    expect(pending['syncState'],'Pending');
    expect(pending['reviewedRecordRevision'],'record-deleted');
    expect((await db.collection('_windows_sync_receipts').get()).docs,isEmpty);
    expect(await WindowsBackendBridge.reconcileDocumentCleanup(id,{...pending,'syncState':'conflict'},readCloud:point),false);
    await WindowsBackendBridge.flushDocumentPending(send:(body)async{
      expect(body['action'],'delete_student_document');
      expect(body['reviewedRecordRevision'],'record-deleted');
      return {'success':true,'schoolId':school,'cloudVerified':true,'document':{...cloud,'id':id},
        'deleteAcknowledgement':{'success':true,'syncProtocol':2,'schoolId':school,'collection':'documents',
          'documentId':id,'operationId':body['deleteOperationId'],'recordRevision':'record-deleted'}};
    });
    expect((await ref.get()).exists,false);
  });
  test('cleanup rejects partial evidence, changed owners, replacements and local races',()async{
    await stageCleanup();
    Future<bool> retry()=>WindowsBackendBridge.reconcileDocumentCleanup(id,local,readCloud:point);
    expect(await retry(),false);
    cloud={...cloud,'documentRevision':local['documentRevision'],'contentHash':local['contentHash']};
    expect(await WindowsBackendBridge.reconcileDocumentCleanup(id,local,
      readCloud:()async=>{...await point(),'partial':true}),false);
    for(final field in ['studentId','ownerRole','personId','contentHash','schoolId','documentRevision']){
      expect(WindowsBackendBridge.cleanupMatches(local,{...cloud,field:'different'}),false);
    }
    expect(WindowsBackendBridge.cleanupMatches(local,cloud),true);
    final cascade={...local,'documentRevision':'parent-delete','parentDeletionOperationId':'parent'};
    expect(WindowsBackendBridge.cleanupMatches(cascade,cloud),false);
    expect(WindowsBackendBridge.cleanupMatches({...cascade,'ownerDeleteBaselineVerified':true},cloud),true);
    await db.collection('_local_student_documents').doc(id).set({...local,'deleted':false});
    expect(await retry(),false);
    expect((await db.collection('_windows_document_outbox').doc(id).get()).data()!['syncState'],'conflict');
  });
  test('cancel cleanup retains the reviewed cloud listing and original file without a delete receipt',()async{
    await stageCleanup();
    final stale={...cloud};
    cloud={...cloud,'_syncRevision':'newer','localPath':'untrusted'};
    expect(await WindowsBackendBridge.reconcileDocumentCleanup(id,local,readCloud:point,keepReviewedCloud:stale),false);
    expect(await WindowsBackendBridge.reconcileDocumentCleanup(id,local,readCloud:point,keepReviewedCloud:cloud),true);
    expect((await db.collection('_windows_document_outbox').doc(id).get()).exists,false);
    final restored=(await db.collection('_local_student_documents').doc(id).get()).data()!;
    expect(restored['localPath'],isNull);
    expect(restored['cloudRevision'],cloud['documentRevision']);
    expect(await File(local['localPath']).exists(),true);
    expect((await db.collection('_windows_sync_conflict_history').get()).docs,hasLength(1));
    expect((await db.collection('_windows_sync_receipts').get()).docs,isEmpty);
  });
  test('self repair clears only an identical authenticated document ACK; differing inputs remain retained',()async{
    cloud={...local,'id':id,'_syncRevision':'verified-record',
      'contentHash':sha256.convert([1,2,3]).toString(),
      'fileUrl':'https://drive.google.com/file/d/own-file/view'};
    expect(await WindowsBackendBridge.repairIdenticalDocumentConflicts(school,readCloud:(_)=>read()),1);
    expect((await db.collection('_windows_document_outbox').doc(id).get()).exists,false);
    expect(await File(local['localPath'] as String).exists(),true);
    final other='different-generation';
    await db.collection('_local_student_documents').doc(other).set({...local,'documentId':other});
    await db.collection('_windows_document_outbox').doc(other).set({...local,'documentId':other});
    expect(await WindowsBackendBridge.repairIdenticalDocumentConflicts(school,readCloud:(_)async=>{
      'schoolId':school,'syncProtocol':2,'records':{other:{...cloud,'id':other,'documentId':other,'inputRevision':'different-input'}}}),0);
    expect((await db.collection('_windows_document_outbox').doc(other).get()).exists,true);
  });
  test('restored local ID without cloud baseline verifies before regenerating a conflicting PDF',()async{
    final person={'mobileLinkToken':'x'*48,'mobileStableId':'S1','name':'Synthetic Student','class':'1','rollNo':1};
    final qr=SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,
      'schoolId':school,'centralEndpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud',
      'type':'student','personId':'S1','linkToken':person['mobileLinkToken']});
    final cardId=WindowsBackendBridge.publishedIdCardOwnerIdForPerson('student','S1',person);
    await db.collection('_local_student_documents').doc(cardId).set({
      ...local,'documentId':cardId,'syncState':'Synced','inputRevision':'old-local-input'});
    var renders=0,reads=0;
    await expectLater(WindowsBackendBridge.publishIdCard(qr:qr,kind:'studentId',person:person,
      inputRevision:'current-input',automatic:true,prepareBytes:()async{renders++;return Uint8List.fromList([9]);},
      readPublished:()async{reads++;return {'schoolId':school,'syncProtocol':2,'records':{
        cardId:{...cloud,'id':cardId,'documentId':cardId}}};}),throwsA(isA<PublishedIdInputConflict>()));
    expect(reads,1);expect(renders,0);
    expect((await db.collection('_windows_document_outbox').doc(cardId).get()).exists,false);
    expect(await File(local['localPath'] as String).exists(),true);
  });
  for(final source in ['local-deletion','pending-deletion','cloud-tombstone','deletion-during-read']) {
    test('automatic ID decision retains $source without a replacement upload', () async {
      final person={'mobileLinkToken':'x'*48,'mobileStableId':'S1','name':'Synthetic Student','class':'1','rollNo':1};
      final qr=SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,
        'schoolId':school,'centralEndpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud',
        'type':'student','personId':'S1','linkToken':person['mobileLinkToken']});
      final cardId=WindowsBackendBridge.publishedIdCardId(qr);
      final deletion={...local,'documentId':cardId,'deleted':true,'syncState':'Synced'};
      if(source=='local-deletion')await db.collection('_local_student_documents').doc(cardId).set(deletion);
      if(source=='pending-deletion')await db.collection('_windows_document_outbox').doc(cardId).set({...deletion,'syncState':'Pending'});
      final originalQueue=(await db.collection('_windows_document_outbox').get()).docs.map((r)=>r.id).toList();
      var reads=0;
      await WindowsBackendBridge.publishIdCard(bytes:Uint8List.fromList([1]),qr:qr,kind:'studentId',
        person:person,inputRevision:'new-input',automatic:true,readPublished:()async{
          reads++;
          if(source=='deletion-during-read')await db.collection('_local_student_documents').doc(cardId).set(deletion);
          return {'schoolId':school,'syncProtocol':2,'records':{
            if(source=='cloud-tombstone')cardId:{'schoolId':school,'_syncDeleted':true,'_syncRevision':'verified-delete'},
          }};
        });
      expect(reads,source=='local-deletion'||source=='pending-deletion'?0:1);
      expect((await db.collection('_windows_document_outbox').get()).docs.map((r)=>r.id).toList(),originalQueue);
      final retained=(await db.collection('_local_student_documents').doc(cardId).get()).data();
      if(source=='local-deletion'||source=='deletion-during-read')expect(retained,deletion);
      else expect(retained,isNull);
      expect(await File(local['localPath'] as String).exists(),true);
      expect((await db.collection('_windows_sync_receipts').get()).docs,isEmpty);
    });
  }
  test('empty ID targets do not initialize unrelated people or read inventory', () async {
    await db.collection('students_directory').doc('unrelated').set({'name': 'Unrelated'});
    final before = (await db.collection('students_directory').doc('unrelated').get()).data();
    final queueBefore = (await db.collection('_windows_document_outbox').get()).docs.map((row) => row.id).toList();
    await WindowsDocumentTemplates.publishChangedIdCards(
      affectedPeople: {},
      readInventory: () async => throw StateError('Unrelated cloud read'),
    );
    expect((await db.collection('students_directory').doc('unrelated').get()).data(), before);
    expect((await db.collection('_windows_document_outbox').get()).docs.map((row) => row.id).toList(), queueBefore);
  });

  test('one unavailable owner image does not starve a slow valid image or replace prepared IDs on retry', () async {
    await CentralSchoolCloud.updateSession(school, {'endpoint': 'https://saarthi-oauth-staging.onrender.com/school-cloud'});
    final person = {'mobileLinkToken': 'x' * 48, 'mobileStableId': 'p-${'a' * 64}',
      'mobileIdentityVersion': 1, 'name': 'Ready Student', 'class': '1', 'rollNo': '1',
      'photoUrl': 'https://school.example/photo.png'};
    await db.collection('students_directory').doc('broken').set({...person,
      'photoUrl': 'data:image/png;base64,%%%'});
    await db.collection('students_directory').doc('ready').set(person);
    await db.collection('school_config').doc('school_profile_cache').set({'schoolName': 'Synthetic School'});
    await db.collection('school_settings').doc('document_templates').set({'studentId': 'manifest:student-maroon-gold-v1'});
    final qr = SchoolLink.encodeCompact({'app': 'VIDYA_SAARTHI', 'v': 2, 'managed': true,
      'schoolId': school, 'centralEndpoint': 'https://saarthi-oauth-staging.onrender.com/school-cloud',
      'firebaseProjectId': platformProjectId, 'type': 'student', 'personId': 'ready',
      'linkToken': person['mobileLinkToken']});
    final card = WindowsBackendBridge.publishedIdCardId(qr);
    final printing = PrintingPlatform.instance;
    PrintingPlatform.instance = OwnerReviewPrinting(qr);
    final photo = img.encodePng(img.Image(width: 16, height: 24));
    var imageReads = 0;
    Future<void> publish() => http.runWithClient(
      () => WindowsDocumentTemplates.publishChangedIdCards(
        affectedPeople: {'studentId': {'broken', 'ready'}},
        readInventory: () async => {'schoolId': school, 'syncProtocol': 2, 'records': <String, dynamic>{}}),
      () => MockClient((request) async {
        expect(request.url.toString(), 'https://school.example/photo.png');
        imageReads++;
        // A valid school image need not complete inside the former 600ms.
        await Future<void>.delayed(const Duration(milliseconds: 800));
        return http.Response.bytes(photo, 200, headers: {'content-type': 'image/png'});
      }));
    try {
      await expectLater(publish(), throwsStateError);
      final prepared = (await db.collection('_windows_document_outbox').doc(card).get()).data()!;
      final original = await File(prepared['localPath']).readAsBytes();
      expect(prepared['studentId'], 'ready');
      expect(imageReads, greaterThanOrEqualTo(2));
      expect((await db.collection('_windows_document_outbox').doc(
        WindowsBackendBridge.publishedIdCardOwnerId('student', 'broken')).get()).exists, false);
      await expectLater(publish(), throwsStateError);
      final retry = (await db.collection('_windows_document_outbox').doc(card).get()).data()!;
      expect(retry['documentRevision'], prepared['documentRevision']);
      expect(retry['localPath'], prepared['localPath']);
      expect(await File(retry['localPath']).readAsBytes(), original);
    } finally { PrintingPlatform.instance = printing; }
  });

  test('unchanged published ID survives photo upload references, retry and restart without new files', () async {
    await CentralSchoolCloud.updateSession(school, {'endpoint': 'https://saarthi-oauth-staging.onrender.com/school-cloud'});
    final photo = Uint8List.fromList(img.encodePng(img.Image(width: 16, height: 24)));
    final person = {'mobileLinkToken': 'x' * 48, 'mobileStableId': 'p-${'a' * 64}',
      'mobileIdentityVersion': 1, 'name': 'Synthetic Student', 'class': '1', 'rollNo': '1',
      'photoUrl': WindowsSchoolImageCache.dataUrl(photo)};
    final qr = SchoolLink.encodeCompact({'app': 'VIDYA_SAARTHI', 'v': 2, 'managed': true,
      'schoolId': school, 'centralEndpoint': 'https://saarthi-oauth-staging.onrender.com/school-cloud',
      'firebaseProjectId': platformProjectId, 'type': 'student', 'personId': 'S1',
      'linkToken': person['mobileLinkToken']});
    final cardId = WindowsBackendBridge.publishedIdCardId(qr);
    await db.collection('students_directory').doc('S1').set(person);
    await db.collection('school_config').doc('school_profile_cache').set({
      'schoolName': 'Synthetic School', 'principalName': 'Principal', 'schoolContactNo': '0000000000'});
    await db.collection('school_settings').doc('document_templates').set({'studentId': 'manifest:student-maroon-gold-v1'});
    var reads = 0;
    Future<Map<String, dynamic>> inventory() async { reads++; return {'schoolId': school, 'syncProtocol': 2, 'records': <String,dynamic>{}}; }
    final printing = PrintingPlatform.instance;
    PrintingPlatform.instance = OwnerReviewPrinting(qr);
    try {
      await db.collection('students_directory').doc('untouched').set({'name': 'Other Student'});
      await WindowsDocumentTemplates.publishChangedIdCards(
        readInventory: inventory, affectedPeople: {'studentId': {'S1'}});
      expect((await db.collection('students_directory').doc('untouched').get()).data()?['mobileLinkToken'], isNull);
      await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
        () => db.collection('students_directory').doc('untouched').delete());
      final first = (await db.collection('_local_student_documents').doc(cardId).get()).data()!;
      final file = File(first['localPath']);
      expect(first['optimizedPath'], file.path); expect(first['processedPath'], file.path);
      final files = file.parent.listSync().whereType<File>().map((f) => f.path).toSet();
      expect(files, {file.path});
      await WindowsSchoolImageCache.store(school, 'own-photo', WindowsSchoolImageCache.dataUrl(photo));
      await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() => db.collection('students_directory').doc('S1').set({
        ...person, 'schoolId': school, 'photoUrl': 'https://drive.google.com/file/d/own-photo/view',
        'photoFileId': 'own-photo', '_syncRevision': 'verified-person', 'updatedAt': Timestamp.fromDate(DateTime.now())}));
      // Still pending: retries must retain exactly the same generation/operation.
      await WindowsDocumentTemplates.publishChangedIdCards(readInventory: inventory);
      expect((await db.collection('_local_student_documents').doc(cardId).get()).data()?['documentRevision'], first['documentRevision']);
      // Simulate only the verified local receipt commit, without cloud traffic.
      final batch = db.batch();
      batch.set(db.collection('_local_student_documents').doc(cardId), {'syncState': 'Synced'}, const SetOptions(merge: true));
      batch.delete(db.collection('_windows_document_outbox').doc(cardId)); await batch.commit();
      final profile = db.activeProfileId;
      await db.resetVolatileSession();
      await db.switchProfile(profile, identity: {'schoolId': school, 'schoolSyncId': school});
      for (var i = 0; i < 3; i++) await WindowsDocumentTemplates.publishChangedIdCards(readInventory: inventory);
      expect((await db.collection('_windows_document_outbox').doc(cardId).get()).exists, false);
      expect((await db.collection('_local_student_documents').doc(cardId).get()).data()?['documentRevision'], first['documentRevision']);
      expect(file.parent.listSync().whereType<File>().map((f) => f.path).toSet(), files);
      expect(reads, 1);
      // A real visual edit still creates one new immutable generation.
      await db.collection('students_directory').doc('S1').update({'name': 'Changed Student'});
      await WindowsDocumentTemplates.publishChangedIdCards(readInventory: inventory);
      expect((await db.collection('_local_student_documents').doc(cardId).get()).data()?['documentRevision'], isNot(first['documentRevision']));
      expect(file.parent.listSync().whereType<File>().length, files.length + 1);
      expect(await file.exists(), true);
    } finally { PrintingPlatform.instance = printing; }
  });
  test('missing package discovery targets only own undeleted owners without a card or retained queue', () async {
    for (final id in ['missing', 'published', 'deleted', 'queued', 'conflicted', 'foreign']) {
      await db.collection('students_directory').doc(id).set({'name': id,
        if (id == 'foreign') 'schoolId': 'foreign-school'});
    }
    String card(String id) => WindowsBackendBridge.publishedIdCardOwnerId('student', id);
    await db.collection('documents').doc(card('published')).set({'schoolId': school, 'documentKind': 'idCard'});
    await db.collection('documents').doc(card('deleted')).set({'schoolId': school, '_syncDeleted': true});
    await db.collection('_windows_document_outbox').doc(card('queued')).set({'schoolId': school, 'syncState': 'Pending'});
    await db.collection('_windows_document_outbox').doc(card('conflicted')).set({'schoolId': school, 'syncState': 'conflict'});
    final result = await WindowsDocumentTemplates.missingIdCardTargets();
    expect(result, {'studentId': {'missing'}});
    expect((await db.collection('_windows_document_outbox').get()).docs.map((d) => d.id).toSet(), {id, card('queued'), card('conflicted')});
  });
  test('recreated class/roll owner gets a different card identity without reviving old deletions', () async {
    final oldGeneration='p-${'a'*64}',currentGeneration='p-${'b'*64}';
    final person={'name':'Current pupil','schoolId':school,'mobileStableId':currentGeneration,'_syncRetiredStudentGenerations':[oldGeneration],'mobileLinkToken':'x'*48,'mobileIdentityVersion':1,'class':'1','rollNo':'1'};
    final legacy=WindowsBackendBridge.publishedIdCardOwnerId('student','reused-slot');
    final current=WindowsBackendBridge.publishedIdCardOwnerIdForPerson('student','reused-slot',person);
    expect(current,isNot(legacy));
    expect(current,WindowsBackendBridge.publishedIdCardOwnerIdForPerson('student','reused-slot',person));
    expect(WindowsBackendBridge.publishedIdCardOwnerIdForPerson('student','reused-slot',{'mobileStableId':currentGeneration}),legacy);
    await db.collection('students_directory').doc('reused-slot').set(person);
    await db.collection('documents').doc(legacy).set({'schoolId':school,'_syncDeleted':true,'_syncDeletedOwner':oldGeneration});
    final targets=await WindowsDocumentTemplates.missingIdCardTargets();
    expect(targets['studentId'],contains('reused-slot'));
    expect((await db.collection('documents').doc(legacy).get()).data()?['_syncDeleted'],true);
    await CentralSchoolCloud.updateSession(school, {'endpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud'});
    await db.collection('school_config').doc('school_profile_cache').set({'schoolName':'Synthetic School'});
    await db.collection('school_settings').doc('document_templates').set({'studentId':'manifest:student-maroon-gold-v1'});
    final qr=SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,'schoolId':school,'centralEndpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud','firebaseProjectId':platformProjectId,'type':'student','personId':'reused-slot','linkToken':person['mobileLinkToken']});
    final printing=PrintingPlatform.instance;PrintingPlatform.instance=OwnerReviewPrinting(qr);
    try{
      await WindowsDocumentTemplates.publishChangedIdCards(affectedPeople:{'studentId':{'reused-slot'}},readInventory:()async=>{'schoolId':school,'syncProtocol':2,'records':{legacy:{'schoolId':school,'_syncDeleted':true,'_syncRevision':'old-delete','_syncDeletedOwner':oldGeneration}}});
      final queued=(await db.collection('_windows_document_outbox').doc(current).get()).data()!;
      expect(queued['personId'],currentGeneration);
      expect(queued['studentId'],'reused-slot');
      expect(await File(queued['localPath']).exists(),true);
      expect((await db.collection('documents').doc(legacy).get()).data()?['_syncDeleted'],true);
    }finally{PrintingPlatform.instance=printing;}
    await db.collection('documents').doc(current).set({'schoolId':school,'_syncDeleted':true,'_syncDeletedOwner':currentGeneration});
    expect((await WindowsDocumentTemplates.missingIdCardTargets())['studentId']?.contains('reused-slot')??false,isFalse);
  });
  test('unpublished original is requeued with exactly its original operation, path and CAS baseline', () async {
    const recoveryId = 'RECOVERY-original';
    final retained = {...local, 'documentId': recoveryId, 'syncState': 'Local', 'baseCloudRevision': 'original-baseline'};
    await db.collection('_local_student_documents').doc(recoveryId).set(retained);
    await WindowsBackendBridge.requeueUnpublishedIdCard(recoveryId, readPublished: () async =>
      {'schoolId': school, 'syncProtocol': 2, 'records': {}});
    final queued = (await db.collection('_windows_document_outbox').doc(recoveryId).get()).data()!;
    expect(queued['documentRevision'], retained['documentRevision']);
    expect(queued['localPath'], retained['localPath']);
    expect(queued['baseCloudRevision'], 'original-baseline');
    expect(await File(retained['localPath'] as String).readAsBytes(), [1,2,3]);
  });
  test('cloud deletion or foreign inventory can never recreate an ID queue', () async {
    const recoveryId = 'RECOVERY-deleted';
    await db.collection('_local_student_documents').doc(recoveryId).set({...local, 'documentId': recoveryId, 'syncState': 'Local'});
    await expectLater(WindowsBackendBridge.requeueUnpublishedIdCard(recoveryId, readPublished: () async =>
      {'schoolId': 'foreign-school', 'syncProtocol': 2, 'records': {}}), throwsStateError);
    expect((await db.collection('_windows_document_outbox').doc(recoveryId).get()).exists, false);
    await WindowsBackendBridge.requeueUnpublishedIdCard(recoveryId, readPublished: () async =>
      {'schoolId': school, 'syncProtocol': 2, 'records': {recoveryId: {...cloud, 'id': recoveryId, 'documentId': recoveryId, '_syncDeleted': true}}});
    expect((await db.collection('_windows_document_outbox').doc(recoveryId).get()).exists, false);
    expect((await db.collection('documents').doc(recoveryId).get()).data()?['_syncDeleted'], true);
  });
  test('a second PC reuses the published ID despite a different optimized photo cache', () async {
    await CentralSchoolCloud.updateSession(school, {'endpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud'});
    final original=Uint8List.fromList(img.encodePng(img.Image(width:16,height:24)));
    final optimized=Uint8List.fromList(img.encodeJpg(img.Image(width:16,height:24)));
    expect(original,isNot(optimized));
    final person={'mobileLinkToken':'x'*48,'mobileStableId':'p-${'a'*64}',
      'mobileIdentityVersion':1,'name':'Same Student','class':'1','rollNo':'1',
      'photoUrl':WindowsSchoolImageCache.dataUrl(original)};
    final profile={'schoolName':'Same School','principalName':'Principal'};
    final template={'studentId':'manifest:student-maroon-gold-v1'};
    final qr=SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,
      'schoolId':school,'centralEndpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud',
      'firebaseProjectId':platformProjectId,'type':'student','personId':'S1','linkToken':person['mobileLinkToken']});
    final cardId=WindowsBackendBridge.publishedIdCardId(qr);
    await db.collection('students_directory').doc('S1').set(person);
    await db.collection('school_config').doc('school_profile_cache').set(profile);
    await db.collection('school_settings').doc('document_templates').set(template);
    final printing=PrintingPlatform.instance;
    PrintingPlatform.instance=OwnerReviewPrinting(qr);
    try {
      await WindowsDocumentTemplates.publishChangedIdCards(readInventory:()async=>{'schoolId':school,'syncProtocol':2,'records':{}});
      final first=(await db.collection('_local_student_documents').doc(cardId).get()).data()!;
      final published={...first,'schoolId':school,'documentRevision':first['documentRevision'],
        '_syncRevision':'verified-card','contentHash':sha256.convert(await File(first['localPath']).readAsBytes()).toString()};
      final origin=db.activeProfileId;
      await db.switchProfile('second-pc-${DateTime.now().microsecondsSinceEpoch}',identity:{'schoolId':school,'schoolSyncId':school});
      await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() async {
        await db.collection('students_directory').doc('S1').set({...person,'schoolId':school,
          'photoUrl':'https://drive.google.com/file/d/cloud-photo/view','photoFileId':'cloud-photo',
          'photoSourceHash':sha256.convert(original).toString(),'_syncRevision':'verified-person'});
        await db.collection('school_config').doc('school_profile_cache').set({...profile,'schoolId':school});
        await db.collection('school_settings').doc('document_templates').set(template);
        await db.applySyncedDocument(db.collection('documents').doc(cardId),published);
      });
      await WindowsSchoolImageCache.store(school,'cloud-photo',WindowsSchoolImageCache.dataUrl(optimized));
      for(var attempt=0;attempt<3;attempt++) {
        await WindowsDocumentTemplates.publishChangedIdCards(readInventory:()async=>throw StateError('Verified downloaded card must be reused'));
        expect((await db.collection('_local_student_documents').doc(cardId).get()).exists,false);
        expect((await db.collection('_windows_document_outbox').get()).docs,isEmpty);
        expect((await db.collection('documents').doc(cardId).get()).data()?['documentRevision'],first['documentRevision']);
      }
      // A changed remote photo URL cannot borrow the old file's source hash.
      final changed=Uint8List.fromList(img.encodePng(img.Image(width:20,height:30)));
      await WindowsSchoolImageCache.store(school,'changed-photo',WindowsSchoolImageCache.dataUrl(changed));
      await db.collection('students_directory').doc('S1').update({'photoUrl':'https://drive.google.com/file/d/changed-photo/view'});
      var pointReads=0;
      await WindowsDocumentTemplates.publishChangedIdCards(readDocument:(id)async {
        pointReads++;
        expect(id,cardId);
        return {'schoolId':school,'syncProtocol':2,'records':{cardId:published}};
      });
      expect(pointReads,1,reason:'Mismatch recovery must reuse its verified point read without a full inventory request');
      expect(await WindowsIdCardReviews.pending(school), isEmpty);
      final repaired = (await db.collection(WindowsIdCardReviews.collection).doc(cardId).get()).data()!;
      expect(repaired['status'], 'autoRetained');
      await WindowsDocumentTemplates.publishChangedIdCards(readInventory:() async => throw StateError('Automatically retained card must not regenerate'));
      // Previous manual-review version upgrades to automatic retry/recovery.
      await db.collection(WindowsIdCardReviews.collection).doc(cardId).update({'status': 'needsReview'});
      await WindowsIdCardReviews.repairPending(school,
        read: () async => {'schoolId': 'foreign', 'syncProtocol': 2, 'records': {cardId: published}});
      expect(await WindowsIdCardReviews.pending(school), hasLength(1));
      final receiptsBefore = (await db.collection('_windows_sync_receipts').get()).docs.length;
      await WindowsIdCardReviews.repairPending(school, explicitRetry: true,
        read: () async => {'schoolId': school, 'syncProtocol': 2, 'records': {cardId: published}});
      expect(await WindowsIdCardReviews.pending(school), isEmpty);
      expect((await db.collection('_windows_sync_receipts').get()).docs.length, receiptsBefore);
      expect((await db.collection('_local_student_documents').doc(cardId).get()).exists,false);
      expect((await db.collection('_windows_document_outbox').get()).docs,isEmpty);
      await db.switchProfile(origin,identity:{'schoolId':school,'schoolSyncId':school});
      expect(await File(first['localPath']).exists(),true);
    } finally {PrintingPlatform.instance=printing;}
  });
  test('automatic new-device fingerprint mismatch never saves a conflicting PDF or changes queues', () async {
    final person={'mobileLinkToken':'c'*32,'mobileStableId':'S1'};
    final qr=SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,
      'schoolId':school,'centralEndpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud',
      'firebaseProjectId':platformProjectId,'type':'student','personId':'S1','linkToken':person['mobileLinkToken']});
    final cardId=WindowsBackendBridge.publishedIdCardId(qr);
    final queues=(await db.collection('_windows_document_outbox').get()).docs.map((d)=>d.data()).toList();
    var renders = 0;
    await expectLater(WindowsBackendBridge.publishIdCard(prepareBytes:()async{renders++;return Uint8List.fromList([1]);},qr:qr,kind:'studentId',person:person,
      inputRevision:'different-device-input',automatic:true,
      readPublished:()async=>{'schoolId':school,'syncProtocol':2,'records':{cardId:{...cloud,'id':cardId}}}),
      throwsA(isA<PublishedIdInputConflict>()));
    expect(renders,0,reason:'Cloud input conflict must be found before PDF rendering');
    expect((await db.collection('_local_student_documents').doc(cardId).get()).exists,false);
    expect((await db.collection('_windows_document_outbox').get()).docs.map((d)=>d.data()).toList(),queues);
    expect(await File(local['localPath']).readAsBytes(),[1,2,3]);
  });
  test('unchanged local publication needs neither another cloud read nor a render', () async {
    final person={'mobileLinkToken':'c'*32,'mobileStableId':'S1'};
    final qr=SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,
      'schoolId':school,'centralEndpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud',
      'firebaseProjectId':platformProjectId,'type':'student','personId':'S1','linkToken':person['mobileLinkToken']});
    final cardId=WindowsBackendBridge.publishedIdCardId(qr);
    await db.collection('_local_student_documents').doc(cardId).set({...local,'documentId':cardId,'inputRevision':'same','syncState':'Synced'});
    await WindowsBackendBridge.publishIdCard(qr:qr,kind:'studentId',person:person,inputRevision:'same',automatic:true,
      prepareBytes:()async=>throw StateError('Unchanged card must not render'),
      readPublished:()async=>throw StateError('Existing local generation must not re-read cloud'));
    expect((await db.collection('_local_student_documents').doc(cardId).get()).data()?['inputRevision'],'same');
    expect((await db.collection('_windows_document_outbox').doc(cardId).get()).exists,false);
    expect(await File(local['localPath']).readAsBytes(),[1,2,3]);
  });
  test('verified same-input cloud card skips rendering and never claims local PDF bytes', () async {
    final person={'mobileLinkToken':'c'*32,'mobileStableId':'S1'};
    final qr=SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,
      'schoolId':school,'centralEndpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud',
      'firebaseProjectId':platformProjectId,'type':'student','personId':'S1','linkToken':person['mobileLinkToken']});
    final cardId=WindowsBackendBridge.publishedIdCardId(qr);
    var reads=0;
    await WindowsBackendBridge.publishIdCard(qr:qr,kind:'studentId',person:person,
      inputRevision:cloud['inputRevision'] as String,automatic:true,
      prepareBytes:() async=>throw StateError('Existing cloud card must not render'),
      readPublished:()async{reads++;return {'schoolId':school,'syncProtocol':2,'records':{cardId:{...cloud,'id':cardId}}};});
    expect(reads,1);
    expect((await db.collection('documents').doc(cardId).get()).data()?['_syncRevision'],cloud['_syncRevision']);
    expect((await db.collection('_local_student_documents').doc(cardId).get()).exists,false);
    expect((await db.collection('_windows_document_outbox').doc(cardId).get()).exists,false);
    expect(await File(local['localPath']).readAsBytes(),[1,2,3]);
  });
  test('local ID renderer stays usable with retained publication conflict and offline cloud', () async {
    final person = {'mobileLinkToken':'x' * 48, 'mobileStableId':'S1',
      'name':'Synthetic Student', 'class':'1', 'rollNo':1};
    final qr = SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,
      'schoolId':school,'centralEndpoint':'https://saarthi-oauth-staging.onrender.com/school-cloud',
      'type':'student','personId':'S1','linkToken':person['mobileLinkToken']});
    final cardId = WindowsBackendBridge.publishedIdCardId(qr);
    await db.collection('students_directory').doc('S1').set(person);
    await db.collection('school_config').doc('school_profile_cache').set({'schoolName':'Synthetic School','principalName':'Synthetic Principal','schoolContactNo':'0000000000'});
    final queue = db.collection('_windows_document_outbox').doc(cardId);
    await queue.set({...local,'documentId':cardId});
    final before = (await queue.get()).data();
    await db.collection('school_settings').doc('document_templates').set({'studentId':'manifest:student-maroon-gold-v1'});
    final printing = PrintingPlatform.instance;
    PrintingPlatform.instance = OwnerReviewPrinting(qr);
    try {
      final bytes = await WindowsDocumentTemplates.selected('studentId',
        {...person,'schoolId':school,'schoolName':'Synthetic School'},qr:qr);
      expect(bytes, isNotNull);
      expect(String.fromCharCodes(bytes!.take(4)), '%PDF');
      expect((await queue.get()).data(),before);
    } finally { PrintingPlatform.instance = printing; }
  });
  test(
    'local review creates a fresh CAS operation without upload or ACK and retains original',
    () async {
      await resolve('local');
      final queued =
          (await db.collection('_windows_document_outbox').doc(id).get())
              .data()!;
      expect(queued['syncState'], 'Pending');
      expect(queued['documentRevision'], isNot(local['documentRevision']));
      expect(queued['baseCloudRevision'], cloud['documentRevision']);
      expect(queued['reviewedRecordRevision'], cloud['_syncRevision']);
      expect(queued['localPath'], local['localPath']);
      expect(await File(local['localPath'] as String).readAsBytes(), [1, 2, 3]);
      expect(
        (await db.collection('_windows_sync_receipts').get()).docs,
        isEmpty,
      );
      expect(
        (await db.collection('_windows_sync_conflict_history').get())
            .docs
            .single
            .data()['documentRevision'],
        local['documentRevision'],
      );
      await expectLater(resolve('local'), throwsStateError);
      expect(
        (await db.collection('_windows_document_outbox').doc(id).get()).data(),
        queued,
      );
      final origin = db.activeProfileId;
      await db.resetVolatileSession();
      await db.switchProfile(
        origin,
        identity: {'schoolId': school, 'schoolSyncId': school},
      );
      expect(
        (await db.collection('_windows_document_outbox').doc(id).get())
            .data()?['documentRevision'],
        queued['documentRevision'],
      );
    },
  );
  test(
    'cloud review verifies bytes and archives exact rejected operation; never ACKs local revision',
    () async {
      await resolve('cloud');
      expect(
        (await db.collection('_windows_document_outbox').doc(id).get()).exists,
        false,
      );
      final selected =
          (await db.collection('_local_student_documents').doc(id).get())
              .data()!;
      expect(selected['documentRevision'], cloud['documentRevision']);
      expect(selected['localPath'],endsWith('.pdf'));
      expect(selected['ownerCloudChoiceInputRevision'], 'local-input');
      expect(await File(selected['localPath'] as String).readAsBytes(), [
        4,
        5,
        6,
      ]);
      expect(await File(local['localPath'] as String).readAsBytes(), [1, 2, 3]);
      final receipt = (await db.collection('_windows_sync_receipts').get())
          .docs
          .single
          .data();
      expect(receipt['operationId'], cloud['documentRevision']);
      expect(receipt['rejectedLocalRevision'], local['documentRevision']);
    },
  );
  test(
    'bad cloud bytes retain queue, history and original unchanged',
    () async {
      await expectLater(
        resolve('cloud', fetch: (_) async => Uint8List.fromList([9])),
        throwsStateError,
      );
      expect(
        (await db.collection('_windows_document_outbox').doc(id).get()).data(),
        local,
      );
      expect(
        (await db.collection('_windows_sync_receipts').get()).docs,
        isEmpty,
      );
      expect(
        (await db.collection('_windows_sync_conflict_history').get()).docs,
        isEmpty,
      );
    },
  );
  test('cloud change after download rejects stale decision', () async {
    await expectLater(
      resolve(
        'cloud',
        fetch: (_) async {
          cloud = {...cloud, '_syncRevision': 'changed'};
          return Uint8List.fromList([4, 5, 6]);
        },
      ),
      throwsStateError,
    );
    expect(
      (await db.collection('_windows_document_outbox').doc(id).get()).data(),
      local,
    );
  });
  test('local edit during slow cloud read preserves newest queue', () async {
    final newer = {...local, 'documentRevision': 'newer-local'};
    await expectLater(
      resolve(
        'local',
        reader: () async {
          await db.collection('_windows_document_outbox').doc(id).set(newer);
          return await read();
        },
      ),
      throwsStateError,
    );
    expect(
      (await db.collection('_windows_document_outbox').doc(id).get()).data(),
      newer,
    );
  });
  test('school switch during slow read never resolves old school', () async {
    await expectLater(
      resolve(
        'local',
        reader: () async {
          await db.switchProfile(
            'foreign-review',
            identity: {'schoolId': 'foreign', 'schoolSyncId': 'foreign'},
          );
          return await read();
        },
      ),
      throwsStateError,
    );
    expect((await db.collection('_windows_sync_receipts').get()).docs, isEmpty);
  });
  test(
    'unsafe identity, deletion and unverified cloud replies remain blocked',
    () async {
      for (final row in [
        {...cloud, 'studentId': 'Other'},
        {...cloud, 'schoolId': 'foreign'},
        {...cloud, '_syncDeleted': true},
        {...cloud, '_syncRevision': ''},
      ]) {
        await expectLater(
          resolve(
            'local',
            reviewed: row,
            reader: () async => {
              'schoolId': school,
              'syncProtocol': 2,
              'records': {id: row},
            },
          ),
          throwsStateError,
        );
      }
      await expectLater(
        resolve('local', expected: {...local, 'deleted': true}),
        throwsStateError,
      );
      expect(
        (await db.collection('_windows_document_outbox').doc(id).get()).data(),
        local,
      );
    },
  );
  test(
    'timeout after possible commit replays one stable reviewed operation then verifies readback',
    () async {
      await resolve('local');
      Map<String, dynamic>? committed;
      await expectLater(
        WindowsBackendBridge.flushDocumentPending(
          send: (payload) async {
            committed = {...payload};
            throw TimeoutException('possible remote commit; response lost');
          },
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(
        (await db.collection('_windows_document_outbox').doc(id).get()).exists,
        true,
      );
      expect(
        (await db.collection('_windows_sync_receipts').get()).docs,
        isEmpty,
      );
      await WindowsBackendBridge.flushDocumentPending(
        send: (payload) async {
          expect(payload, committed);
          return {
            'success': true,
            'cloudVerified': true,
            'schoolId': school,
            'fileUrl': cloud['fileUrl'],
            'document': {
              ...payload,
              'id': id,
              '_syncRevision': 'verified-new-record',
              'fileUrl': cloud['fileUrl'],
            },
          };
        },
      );
      expect(
        (await db.collection('_windows_document_outbox').doc(id).get()).exists,
        false,
      );
      expect(await File(local['localPath'] as String).readAsBytes(), [1, 2, 3]);
      expect(
        (await db.collection('_windows_sync_conflict_history').get()).docs,
        isNotEmpty,
      );
    },
  );
  test(
    'local bytes changed since displayed review cannot become a selected upload',
    () async {
      await File(local['localPath'] as String).writeAsBytes([7, 8, 9]);
      await expectLater(resolve('local'), throwsStateError);
      expect(
        (await db.collection('_windows_document_outbox').doc(id).get()).data(),
        local,
      );
      expect(
        (await db.collection('_windows_sync_receipts').get()).docs,
        isEmpty,
      );
    },
  );
  testWidgets(
    'differing PDF verification exposes owner choices and preview controls',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showWindowsConflictReview(context, {
                  'id': id,
                  ...local,
                  '_queueCollection': '_windows_document_outbox',
                }, cloudReader: (_) => read()),
                child: const Text('Review'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Verify cloud version'));
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();
      expect(find.text('Use local version'), findsOneWidget);
      expect(find.text('Use cloud version'), findsOneWidget);
      expect(find.text('Preview local PDF'), findsOneWidget);
      expect(find.text('Preview cloud PDF'), findsOneWidget);
      await tester.runAsync(()async{
      expect(
        (await db.collection('_windows_document_outbox').doc(id).get()).data(),
        local,
      );
      expect(
        (await db.collection('_windows_sync_receipts').get()).docs,
        isEmpty,
      );
      });
      await tester.tap(find.text('Close'));await tester.pumpAndSettle();
    },
  );
  test(
    'different restored ID inputs retain both versions for review without uploading',
    () async {
      final person = {
        'mobileLinkToken': 'x' * 48,
        'mobileStableId': 'S1',
        'name': 'Student',
        'class': '1',
        'rollNo': 1,
      };
      final qr = SchoolLink.encodeCompact({
        'app': 'VIDYA_SAARTHI',
        'v': 2,
        'managed': true,
        'schoolId': school,
        'centralEndpoint':
            'https://saarthi-oauth-staging.onrender.com/school-cloud',
        'type': 'student',
        'personId': 'S1',
        'linkToken': person['mobileLinkToken'],
      });
      final cardId = WindowsBackendBridge.publishedIdCardId(qr);
      final template = IdCardManifest.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(
            File('assets/school_id_manifest_v1.json').readAsStringSync(),
          ),
        ),
      );
      final bytes = await IdCardEngine.render(template, {
        ...person,
        'schoolName': 'Synthetic School',
      }, qr: qr);
      final printing = PrintingPlatform.instance;
      PrintingPlatform.instance = OwnerReviewPrinting(qr);
      try {
        await WindowsBackendBridge.publishIdCard(
          bytes: bytes,
          qr: qr,
          kind: 'studentId',
          person: person,
          inputRevision: 'new-input',
          readPublished: () async => {
            'schoolId': school,
            'syncProtocol': 2,
            'records': {
              cardId: {...cloud, 'id': cardId},
            },
          },
        );
      } finally {
        PrintingPlatform.instance = printing;
      }
      final retained =
          (await db.collection('_windows_document_outbox').doc(cardId).get())
              .data()!;
      expect(retained['syncState'], 'conflict');
      expect(retained['diagnosticId'], 'ID_CLOUD_GENERATION_REVIEW_REQUIRED');
      expect(
        retained['observedCloud']['documentRevision'],
        cloud['documentRevision'],
      );
      expect(await File(retained['localPath'] as String).readAsBytes(), bytes);
      expect(
        (await db.collection('_windows_sync_receipts').get()).docs,
        isEmpty,
      );
      await WindowsBackendBridge.flushDocumentPending(
        send: (_) async => fail('Conflicted generation cannot upload'),
      );
    },
  );
  test(
    'retryable cloud inventory outage permits offline ID save but authorization denial does not',
    () async {
      final person = {
        'mobileLinkToken': 'x' * 48,
        'mobileStableId': 'S1',
        'name': 'Student',
        'class': '1',
        'rollNo': 1,
      };
      final qr = SchoolLink.encodeCompact({
        'app': 'VIDYA_SAARTHI',
        'v': 2,
        'managed': true,
        'schoolId': school,
        'centralEndpoint':
            'https://saarthi-oauth-staging.onrender.com/school-cloud',
        'type': 'student',
        'personId': 'S1',
        'linkToken': person['mobileLinkToken'],
      });
      final cardId = WindowsBackendBridge.publishedIdCardId(qr);
      await expectLater(
        WindowsBackendBridge.publishIdCard(
          bytes: Uint8List(0),
          qr: qr,
          kind: 'studentId',
          person: person,
          inputRevision: 'new-input',
          readPublished: () async =>
              throw CentralCloudException(403, 'school_cloud', 'denied'),
        ),
        throwsA(isA<CentralCloudException>()),
      );
      expect(
        (await db.collection('_windows_document_outbox').doc(cardId).get())
            .exists,
        false,
      );
      final template = IdCardManifest.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(
            File('assets/school_id_manifest_v1.json').readAsStringSync(),
          ),
        ),
      );
      final bytes = await IdCardEngine.render(template, {
        ...person,
        'schoolName': 'Synthetic School',
      }, qr: qr);
      final printing = PrintingPlatform.instance;
      PrintingPlatform.instance = OwnerReviewPrinting(qr);
      try {
        await WindowsBackendBridge.publishIdCard(
          bytes: bytes,
          qr: qr,
          kind: 'studentId',
          person: person,
          inputRevision: 'new-input',
          readPublished: () async =>
              throw CentralCloudException(503, 'school_cloud', 'offline'),
        );
      } finally {
        PrintingPlatform.instance = printing;
      }
      final queued =
          (await db.collection('_windows_document_outbox').doc(cardId).get())
              .data()!;
      expect(queued['syncState'], 'Pending');
      expect(queued['baseCloudRevision'], '');
      expect(await File(queued['localPath'] as String).readAsBytes(), bytes);
      expect(
        (await db.collection('_windows_sync_receipts').get()).docs,
        isEmpty,
      );
    },
  );
  test(
    'protected pending ID is rejected before cloud lookup or regeneration',
    () async {
      final person = {'mobileLinkToken': 'x' * 48, 'mobileStableId': 'S1'};
      final qr = SchoolLink.encodeCompact({
        'app': 'VIDYA_SAARTHI',
        'v': 2,
        'managed': true,
        'schoolId': school,
        'centralEndpoint':
            'https://saarthi-oauth-staging.onrender.com/school-cloud',
        'type': 'student',
        'personId': 'S1',
        'linkToken': person['mobileLinkToken'],
      });
      final cardId = WindowsBackendBridge.publishedIdCardId(qr);
      await db.collection('_windows_document_outbox').doc(cardId).set(local);
      await expectLater(
        WindowsBackendBridge.publishIdCard(
          bytes: Uint8List(0),
          qr: qr,
          kind: 'studentId',
          person: person,
          inputRevision: 'new-input',
          readPublished: () async =>
              fail('Protected queue must not trigger a cloud lookup'),
        ),
        throwsStateError,
      );
      expect(
        (await db.collection('_windows_document_outbox').doc(cardId).get())
            .data(),
        local,
      );
    },
  );
  test(
    'restored same-input cloud ID does not regenerate or upload another PDF',
    () async {
      final person = {
        'mobileLinkToken': 'c'.padRight(32, 'c'),
        'mobileStableId': 'S1',
        'name': 'Student',
        'class': '1',
        'rollNo': 1,
      };
      final qr = SchoolLink.encodeCompact({
        'app': 'VIDYA_SAARTHI',
        'v': 2,
        'managed': true,
        'schoolId': school,
        'centralEndpoint':
            'https://saarthi-oauth-staging.onrender.com/school-cloud',
        'firebaseProjectId': platformProjectId,
        'type': 'student',
        'personId': 'S1',
        'linkToken': person['mobileLinkToken'],
      });
      final cardId = WindowsBackendBridge.publishedIdCardId(qr);
      final row = {...cloud, 'id': cardId, 'inputRevision': 'same-input'};
      final listener = WindowsBackendBridge.onLocalDocumentCommitted;
      var notifications = 0;
      WindowsBackendBridge.onLocalDocumentCommitted = () { notifications++; };
      try {
      await WindowsBackendBridge.publishIdCard(
        bytes: Uint8List(0),
        qr: qr,
        kind: 'studentId',
        person: person,
        inputRevision: 'same-input',
        readPublished: () async => {
          'schoolId': school,
          'syncProtocol': 2,
          'records': {cardId: row},
        },
      );
      } finally { WindowsBackendBridge.onLocalDocumentCommitted = listener; }
      expect(notifications, 0);
      expect(
        (await db.collection('_local_student_documents').doc(cardId).get())
            .exists,
        false,
      );
      expect(
        (await db.collection('_windows_document_outbox').doc(cardId).get())
            .exists,
        false,
      );
      expect(
        (await db.collection('documents').doc(cardId).get())
            .data()?['documentRevision'],
        row['documentRevision'],
      );
    },
  );
}
