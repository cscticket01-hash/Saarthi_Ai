import '../lib/windows/windows_template_reconciliation.dart';
import '../lib/windows/windows_pending_school_sync.dart';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../lib/platform/platform_config.dart';
import '../lib/windows_connect/central_school_cloud.dart';
import '../lib/windows_local_firestore.dart';
import '../lib/windows_runtime_flags.dart';
import '../lib/windows/windows_firebase_sync.dart';
import '../lib/windows/windows_sync_recovery.dart';
import '../lib/windows/windows_record_change_policy.dart';
import '../lib/windows/windows_document_templates.dart';
import '../lib/windows/windows_student_id_cards.dart';
import '../lib/windows/windows_sync_dependencies.dart';
import '../lib/windows/windows_backend_bridge.dart';
import '../lib/sync/school_qr_link.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  const school='vs-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const endpoint='https://saarthi-oauth-staging.onrender.com/school-cloud';
  final db=FirebaseFirestore.instance;
  Map<String,dynamic> person(String revision)=>{'id':'S1','schoolId':school,'name':'Ananya',
    'mobileStableId':'p-${sha256.convert(utf8.encode('c'*32))}','mobileLinkToken':'c'*32,'mobileIdentityVersion':1,
    'teacherId':'teacher-1','class':'4','rollNo':'2','parentContact':'9999999999','salary':100,
    '_syncRevision':revision,'_syncOperationId':'cloud-operation-$revision'};
  String qr(String role)=>SchoolLink.encodeCompact({'app':'VIDYA_SAARTHI','v':2,'managed':true,
    'schoolId':school,'centralEndpoint':endpoint,'firebaseProjectId':platformProjectId,
    'type':role,'personId':'S1','linkToken':'c'*32});
  Future<QueryDocumentSnapshot<Map<String,dynamic>>> queued()async=>(await db.collection('_windows_firebase_outbox').get()).docs.single;
  setUp(()async{
    FlutterSecureStorage.setMockInitialValues({});
    await WindowsRuntimeFlags.setLocalStorageEnabled(true);
    final dir=await Directory.systemTemp.createTemp('changed-fields-only-');
    await db.changeLocalStorageLocation(dir.path);
    await db.switchProfile('delta-${DateTime.now().microsecondsSinceEpoch}',identity:{'schoolId':school,'schoolSyncId':school});
    WindowsFirebaseRemote.recordFieldPatchSupported=true;
    WindowsFirebaseRemote.recordPointReadSupported=true;
  });
  tearDown(()async{WindowsFirebaseRemote.recordFieldPatchSupported=false;WindowsFirebaseRemote.recordPointReadSupported=false;await db.resetVolatileSession();});
  const settingsId='document_templates';
  final selectedLayout='manifest:gid-${'c'*32}';
  Future<bool> repairLayout(Map<String,dynamic> records,{bool partial=false}) =>
    reconcileMissingLayouts(school:school,profile:db.activeProfileId,allowed:()=>true,
      read:() async => {'success':true,'schoolId':school,'syncProtocol':2,
        'pointRead':true,'partial':partial,'records':records});
  for (final role in ['studentId','teacherId','otherStaffId']) {
    test('first $role selection survives a receipt created on another PC',() async {
      final ref=db.collection('school_settings').doc(settingsId);
      await ref.set({role:selectedLayout,'updatedAt':FieldValue.serverTimestamp()},const SetOptions(merge:true));
      final q=await queued();
      final intent=q.data();
      expect(intent['createIntent'],true);
      final remote={'schoolId':school,'id':settingsId,'_syncRevision':'r2',
        '_syncOperationId':'another-pc-operation','receipt':2};
      await db.recordOutboxConflict(q.reference,intent,remote);
      expect((await ref.get()).data()![role],selectedLayout);
      expect((await queued()).data()['syncState'],'conflict');
      expect(await repairLayout({settingsId:remote}),true);
      final next=(await queued()).data();
      expect(next['wireData'][role],selectedLayout);
      expect(next['wireData']['receipt'],2);
      expect(next['baseCloudRevision'],'r2');
      expect(next['operationId'],isNot(intent['operationId']));
      expect(await repairLayout({settingsId:remote}),false);
    });
  }
  test('restored exact row adds missing role when another already matches',() async {
    final ref=db.collection('school_settings').doc(settingsId);
    final remote={'schoolId':school,'teacherId':selectedLayout,'_syncRevision':'r1'};
    await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() =>
        ref.set({...remote,'studentId':selectedLayout}));
    expect(await repairLayout({settingsId:{...remote,'_syncRevision':'new'}}),false);
    expect(await repairLayout({settingsId:remote}),true);
    final wire=(await queued()).data()['wireData'];
    expect(wire['teacherId'],selectedLayout);
    expect(wire['studentId'],selectedLayout);
  });
  test('revision-only historical ACK requires the exact remote revision for missing roles',() async {
    final ref=db.collection('school_settings').doc(settingsId);
    await ref.set({'receipt':1});
    final row=await queued();
    await db.acknowledgeOutbox(row.reference,row.data(),revision:'receipt-r1');
    await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() =>
        ref.set({'studentId':selectedLayout},const SetOptions(merge:true)));
    final remote={'schoolId':school,'receipt':1,'_syncRevision':'receipt-r1'};
    expect(await repairLayout({settingsId:{...remote,'_syncRevision':'changed'}}),false);
    expect(await repairLayout({settingsId:remote}),true);
    expect((await queued()).data()['baseCloudRevision'],'receipt-r1');
  });
  test('a previously acknowledged selection must not revive after server removal',() async {
    final ref=db.collection('school_settings').doc(settingsId);
    final old={'schoolId':school,'studentId':selectedLayout,'_syncRevision':'r1'};
    await db.applySyncedDocument(ref,old);
    expect(await repairLayout({settingsId:{'schoolId':school,'_syncRevision':'r2'}}),false);
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
  });
  test('a rejected frozen first choice is replaced only against a verified missing role',() async {
    final ref=db.collection('school_settings').doc(settingsId);
    await ref.set({'studentId':selectedLayout});
    final row=await queued();
    await row.reference.update({'wireData':{'schoolId':school,'studentId':selectedLayout},
      'wireMode':'snapshot2','syncState':'conflict'});
    final remote={'schoolId':school,'_syncRevision':'r1','receipt':1};
    expect(await repairLayout({settingsId:{...remote,'studentId':'plain'}}),false);
    expect(await repairLayout({settingsId:remote}),true);
    expect((await queued()).data()['wireData']['receipt'],1);
  });
  test('orphaned local layout is queued once without a fake ACK',() async {
    final ref=db.collection('school_settings').doc(settingsId);
    await db.applySyncedDocument(ref,{'studentId':selectedLayout});
    expect(await repairLayout({}),isTrue);
    final row=(await queued()).data();
    expect(row['createIntent'],true);
    expect(row['wireData'],{'schoolId':school,'studentId':selectedLayout});
    expect(row['syncState'],'pending');
    expect(await repairLayout({}),isFalse);
    expect((await queued()).data()['operationId'],row['operationId']);
  });
  test('missing role preserves remote receipt and other role under exact revision',() async {
    final ref=db.collection('school_settings').doc(settingsId);
    await db.applySyncedDocument(ref,{'otherStaffId':selectedLayout});
    final remote={'schoolId':school,'receipt':2,'teacherId':'plain','_syncRevision':'r2'};
    expect(await repairLayout({settingsId:remote}),isTrue);
    final row=(await queued()).data();
    expect(row['baseCloudRevision'],'r2');
    expect(row['wireData'],{'schoolId':school,'receipt':2,'teacherId':'plain','otherStaffId':selectedLayout});
  });
  test('never replace another PC choice, restore removed role or trust partial reads',() async {
    final ref=db.collection('school_settings').doc(settingsId);
    await db.applySyncedDocument(ref,{'teacherId':selectedLayout});
    expect(await repairLayout({},partial:true),isFalse);
    for(final extra in [{'teacherId':'plain'},{'_syncDeleted':true},
        {'_syncFieldRevisions':{'teacherId':'deleted'}},{'schoolId':'other'}]){
      expect(await repairLayout({settingsId:{'schoolId':school,'_syncRevision':'r2',...extra}}),isFalse);
    }
    await db.applySyncedDocument(ref,{'schoolId':school,'teacherId':selectedLayout,'_syncRevision':'r1'});
    expect(await repairLayout({}),isFalse);
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
  });
  for (final kind in ['studentId','teacherId','otherStaffId']) {
    test('template $kind repairs rejected edit and preserves receipt and original revision',() async {
      final ref=db.collection('school_settings').doc('document_templates');
      final original={'id':ref.id,'schoolId':school,'_syncRevision':'r1','receipt':1,
        if(kind=='teacherId') 'teacherId':'manifest:gid-${'b'*32}'};
      final selected='manifest:gid-${'a'*32}';
      await db.applySyncedDocument(ref,original);
      await ref.set({kind:selected},const SetOptions(merge:true));
      final row=await queued();
      final old=row.data()['operationId'];
      await row.reference.update({'syncState':'conflict'});
      Future<Map<String,dynamic>> read(String c,String id) async => {
        'success':true,'schoolId':school,'syncProtocol':2,'pointRead':true,
        'records':{id:original},
      };
      expect(await WindowsPendingSchoolSync.repair(
        profileId:db.activeProfileId,school:school,read:read),1);
      final next=await queued();
      expect(next.data()['operationId'],isNot(old));
      expect(next.data()['layoutRepairOf'],old);
      final bound=await WindowsFirebaseRemote.prepareQueuedRecord(
        next.reference,next.data(),school,readRecord:read);
      expect(bound!['baseCloudRevision'],'r1');
      expect(bound['wireMode'],'snapshot2');
      expect(bound['wireData'],{'schoolId':school,'receipt':1,kind:selected});
      expect(bound['syncState'],'pending');
    });
  }
  for(final collection in ['students_directory','teachers_directory']) {
    test('$collection sends only photo through media preparation and frozen wire',()async{
      final ref=db.collection(collection).doc('S1');await db.applySyncedDocument(ref,person('r1'));
      await ref.update({'photoUrl':'data:image/png;base64,AQID'});
      final q=await queued();var preparations=0;
      final prepared=await WindowsFirebaseRemote.prepareQueuedRecord(q.reference,q.data(),school,prepareData:(data)async{
        preparations++;expect(data.keys,['photoUrl']);
        return {'schoolId':school,'photoUrl':'https://drive.google.com/file/d/new-photo/view','photoFileId':'new-photo','photoSourceHash':'abc'};
      });
      expect(preparations,1);expect(prepared!['wireMode'],'fieldPatch1');
      expect((prepared['wireData']['_syncFieldPatch']['set'] as Map).keys,unorderedEquals(['photoUrl','photoFileId','photoSourceHash']));
      expect(prepared['operationId'],q.data()['operationId']);expect(prepared['baseCloudRevision'],'r1');
    });
  }
  test('missing baseline record recovers from original local revision across multiple offline edits',()async{
    final ref=db.collection('students_directory').doc('S1');await db.applySyncedDocument(ref,person('r1'));
    final key=base64Url.encode(utf8.encode(r'students_directory\nS1')).replaceAll('=','');
    await db.collection('_windows_sync_baselines').doc(key).delete();
    await ref.update({'name':'Corrected'});await ref.update({'salary':200});
    final item=(await queued()).data();
    expect(item['baseCloudRevision'],'r1');expect(item['fieldPatchBase']['name'],'Ananya');
    expect((item['fieldPatch']['set'] as Map).keys,unorderedEquals(['name','salary']));
  });
  test('old unbound edit reconstructs a delta only from the matching authenticated revision',()async{
    final ref=db.collection('teachers_directory').doc('S1');await db.applySyncedDocument(ref,person('r1'));
    await ref.update({'name':'Corrected'});final q=await queued();await q.reference.update({'fieldPatch':FieldValue.delete()});
    final item=(await q.reference.get()).data()!;
    final prepared=await WindowsFirebaseRemote.prepareQueuedRecord(q.reference,item,school,
      readRecord:(_,__)async=>{'schoolId':school,'syncProtocol':2,'pointRead':true,'records':{'S1':person('r1')}},
      prepareData:(data)async{expect(data.keys,['name']);return {'schoolId':school,...data};});
    expect(prepared!['wireMode'],'fieldPatch1');expect(prepared['operationId'],item['operationId']);
  });
  test('unsupported patch capability never converts a registered edit into snapshot upload',()async{
    final ref=db.collection('teachers_directory').doc('S1');await db.applySyncedDocument(ref,person('r1'));
    await ref.update({'name':'Corrected'});final q=await queued();WindowsFirebaseRemote.recordFieldPatchSupported=false;
    await expectLater(WindowsFirebaseRemote.prepareQueuedRecord(q.reference,q.data(),school,
      prepareData:(_)async=>fail('No full-record/media preparation allowed')),throwsA(isA<FieldDeltaUnavailable>()));
    expect((await q.reference.get()).data()?['wireData'],isNull);
  });
  test('edits after verified recreation are deltas, while a fresh generation retains lifecycle protection',(){
    final base={...person('r1'),'replacesStudentGeneration':'old-person','_syncRecreatesDeletedRevision':'old-delete'};
    expect(buildRecordFieldPatch('students_directory',base,{...base,'name':'Corrected'})?['set'],{'name':'Corrected'});
    expect(buildRecordFieldPatch('students_directory',base,{...base,'replacesStudentGeneration':'different'}),isNull);
  });
  for(final role in ['student','teacher']) {
    test('$role card identity ignores salary and unused profile data but follows visible fields',()async{
      final profile={'schoolName':'School','address':'Main Road','license':'one','gpsRadius':50};
      final base=person('r1');final design=role=='student'?studentIdTemplateId:0;
      final first=await WindowsDocumentTemplates.inputRevisions(base,profile,design,qr(role));
      final unrelated=await WindowsDocumentTemplates.inputRevisions({...base,'salary':200},
        {...profile,'license':'two','gpsRadius':100},design,qr(role));
      expect(first.visual,unrelated.visual);expect(first.legacy,isNot(unrelated.legacy));
      final changed=await WindowsDocumentTemplates.inputRevisions({...base,'name':'New name'},profile,design,qr(role));
      expect(first.visual,isNot(changed.visual));
      final photo=await WindowsDocumentTemplates.inputRevisions({...base,'photoUrl':'data:image/png;base64,AQID'},profile,design,qr(role));
      expect(first.visual,isNot(photo.visual));
    });
  }
  test('legacy published card survives a nonvisual edit without rendering, uploading, or changing registration',()async{
    FlutterSecureStorage.setMockInitialValues({CentralSchoolCloud.key:jsonEncode({'managed':true,'schoolId':school,
      'uid':'owner','projectId':platformProjectId,'endpoint':endpoint,'folderId':'managed','firebaseRefreshToken':'test'})});
    final before=person('r1'),after={...person('r2'),'salary':200};
    final profile={'schoolName':'School','address':'Main Road'};
    await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(()async{
      await db.collection('school_config').doc('school_profile_cache').set(profile);
      await db.applySyncedDocument(db.collection('students_directory').doc('S1'),after);
    });
    final old=await WindowsDocumentTemplates.inputRevisions(before,profile,studentIdTemplateId,qr('student'));
    final id=WindowsBackendBridge.publishedIdCardOwnerIdForPerson('student','S1',before);
    await db.collection('_local_student_documents').doc(id).set({'schoolId':school,'studentId':'S1',
      'personId':before['mobileStableId'],'ownerRole':'student','documentKind':'idCard','inputRevision':old.legacy,'syncState':'Synced'});
    await WindowsSyncDependencies.retain(school,'students_directory','S1','r2',previousRecord:before);
    await WindowsDocumentTemplates.publishChangedIdCards(affectedPeople:{'studentId':{'S1'}},
      readInventory:()async=>fail('No cloud/PDF publication for unchanged visible content'));
    final retained=(await db.collection('_local_student_documents').doc(id).get()).data()!;
    expect(retained['inputRevision'],old.legacy);expect(retained['visualInputRevision'],old.visual);
    expect((await db.collection('_windows_document_outbox').get()).docs,isEmpty);
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
    expect((await db.collection('students_directory').doc('S1').get()).data()?['mobileLinkToken'],before['mobileLinkToken']);
  });

  test('student photo edit strips *Base64 from set/before and replaces stale cached wireData', () async {
    final ref = db.collection('students_directory').doc('Class 1_Roll_1');
    await db.applySyncedDocument(ref, {
      ...person('r1'),
      'id': 'Class 1_Roll_1',
      'class': 'Class 1',
      'rollNo': '1',
    });
    await ref.update({
      'photoBase64': 'data:image/jpeg;base64,/9j/4AAQSkZJRg==',
      'photoFileId': '',
      'photoSourceHash': '',
    });
    final q = await queued();
    // Simulate legacy stale wireData containing photoBase64 in before.
    await q.reference.update({
      'wireMode': 'fieldPatch1',
      'wireData': {
        'schoolId': school,
        '_syncFieldPatch': {
          'version': 1,
          'set': {'photoUrl': 'https://drive.google.com/file/d/old/view'},
          'remove': [],
          'before': {
            'photoBase64': {'exists': false, 'revision': 'absent'},
          },
          'identity': {'mobileStableId': person('r1')['mobileStableId']},
        },
      },
    });
    final staleItem = (await q.reference.get()).data()!;
    final prepared = await WindowsFirebaseRemote.prepareQueuedRecord(
      q.reference,
      staleItem,
      school,
      prepareData: (src) async {
        final copy = Map<String, dynamic>.from(src);
        copy.remove('photoBase64');
        copy['photoUrl'] = 'https://drive.google.com/file/d/new123/view';
        copy['photoFileId'] = 'new123';
        copy['photoSourceHash'] = 'hash123';
        return copy;
      },
    );
    expect(prepared, isNotNull);
    final patch = prepared!['wireData']['_syncFieldPatch'] as Map<String, dynamic>;
    final setMap = patch['set'] as Map<String, dynamic>;
    final beforeMap = patch['before'] as Map<String, dynamic>;
    expect(setMap.containsKey('photoBase64'), isFalse);
    expect(beforeMap.containsKey('photoBase64'), isFalse);
    expect(setMap['photoFileId'], 'new123');
    expect(jsonEncode(prepared['wireData']).toLowerCase().contains('photobase64'), isFalse);
  });
}
