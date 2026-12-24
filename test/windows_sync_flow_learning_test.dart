import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../lib/windows/windows_sync_evidence.dart';
import '../lib/windows/windows_sync_flow.dart';
import '../lib/windows/windows_learned_sync_rules.dart';
import '../lib/windows/windows_repair_memory.dart';
import '../lib/windows/windows_sync_projection.dart';
import '../lib/windows/windows_pending_school_sync.dart';
import '../lib/windows_local_firestore.dart';
import '../lib/windows_runtime_flags.dart';
import '../lib/windows/windows_ui_localization.dart' as ui;

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  const school='vs-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  Map<String,dynamic> event(String stage,{String op='operation-0000000001',String category='timeout'})=>{
    'schoolId':school,'collection':'school_notices','documentId':'n',
    'queueCollection':'_windows_firebase_outbox','operationId':op,
    'failureCategory':category,'stage':stage,
  };
  setUp(() {
    ui.WindowsUiLanguage.change('en');
    WindowsSyncEvidence.active.value={};
    WindowsSyncEvidence.uploads.value={};
  });
  tearDown(()=>ui.WindowsUiLanguage.change('en'));
  test('an idle local queue distinguishes a retryable Script timeout from a failed upload',(){
    expect(windowsIdleServerTimeoutWarning(
      retryableTimeout:true,displayState:'idle',pending:0,needsAttention:0),true);
    expect(windowsIdleServerTimeoutMessage,contains('no outgoing uploads'));
    expect(windowsIdleServerTimeoutMessage,contains('separate verified'));
    expect(windowsIdleServerTimeoutWarning(
      retryableTimeout:false,displayState:'idle',pending:0,needsAttention:0),false);
    expect(windowsIdleServerTimeoutWarning(
      retryableTimeout:true,displayState:'syncing',pending:0,needsAttention:0),false);
    expect(windowsIdleServerTimeoutWarning(
      retryableTimeout:true,displayState:'idle',pending:1,needsAttention:0),false);
    expect(windowsIdleServerTimeoutWarning(
      retryableTimeout:true,displayState:'idle',pending:0,needsAttention:1),false);
    expect(windowsIdleServerTimeoutWarning(
      retryableTimeout:true,displayState:null,pending:0,needsAttention:0),false);
  });
  test('24 hour expiry removes display events but preserves persistent successful rules',(){
    final rules=WindowsLearnedSyncRules();
    rules.observe(event('retry'),school);rules.observe(event('verified'),school);
    rules.observe(event('verified'),school);
    expect(rules.rules.single['successes'],1);
    const now=200000000;
    expect(recentRepairHistory([{'at':now-86400000},{'at':now-1}],now),[{'at':now-1}]);
    final restored=WindowsLearnedSyncRules()..restore(rules.snapshot(school),school);
    expect(restored.recommend(school,'school_notices','timeout'),'replay_original');
    expect(restored.recommend('foreign','school_notices','timeout'),isNull);
    expect(restored.recommend(school,'school_notices','quota'),isNull);
    restored.observe(event('learnedActionApplied',op:'operation-0000000002'),school);
    restored.observe(event('retry',op:'operation-0000000002'),school);
    expect(restored.recommend(school,'school_notices','timeout'),isNull);
  });
  test('unverified outcomes cannot train; conflicts only choose fresh verification',(){
    final rules=WindowsLearnedSyncRules();
    rules.observe(event('requestCompleted'),school);
    rules.observe({...event('repairDiagnosed',category:'conflict'),'outcome':'retry_admitted'},school);
    expect(rules.rules,isEmpty);
    rules.observe({...event('repairDiagnosed',category:'conflict'),'outcome':'verified_cloud_reconciled'},school);
    expect(rules.recommend(school,'school_notices','conflict'),'verify_original');
    expect((WindowsLearnedSyncRules()..restore(rules.snapshot(school),'foreign')).rules,isEmpty);
  });
  test('expiry prunes resolved per-operation history while keeping unresolved evidence',(){
    final memory=WindowsRepairMemory();
    memory.observe(event('retry'),school,1);memory.observe(event('verified'),school,2);
    memory.observe(event('conflict',op:'unresolved-operation'),school,3);
    memory.pruneResolved(86400002);
    expect(memory.entries.length,1);expect(memory.entries.single['status'],'reviewRequired');
  });
  test('only data-bearing successful idle cycles replace the last measured timing',(){
    final clock=VerifiedSyncTiming();
    expect(clock.complete(startSequence:0,micros:100,now:1,idle:true),false);
    clock.verified();expect(clock.complete(startSequence:0,micros:2400000,now:2,idle:false),false);
    expect(clock.complete(startSequence:0,micros:2400000,now:3,idle:true),true);
    expect(clock.complete(startSequence:1,micros:1,now:4,idle:true),false);
    expect(clock.lastMicros,2400000);
    final restored=VerifiedSyncTiming()..restore(clock.snapshot(school),school);
    expect(restored.lastMicros,2400000);
    expect((VerifiedSyncTiming()..restore(clock.snapshot(school),'foreign')).lastMicros,isNull);
    expect(projectWindowsSyncState([],nowMillis:0,incomingPending:1),'idle');
    expect(projectWindowsSyncState([],nowMillis:0,incomingPending:0),'idle');
    // Background reconciliation/Drive polling cannot keep device sync busy
    // once all locally durable, verified ACKs have removed the queue entries.
    expect(projectWindowsSyncState([],nowMillis:0,syncing:true),'idle');
    expect(projectWindowsSyncState([],nowMillis:0,syncing:true,incomingPending:1),'idle');
    expect(projectWindowsSyncState([{'syncState':'pending'}],nowMillis:0,syncing:true),'syncing');
    expect(projectWindowsSyncState([],nowMillis:0,syncing:true,reviewRequired:true),'needsAttention');
  });
  test('stalled self repair is own-school, delayed, bounded and never clears evidence',(){
    const foreign='vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    const collection='students_directory';
    const now=1800000000000;
    final stale={
      'schoolId':school,'collection':collection,'state':'downloading',
      'remaining':1,'observedAt':now-180000,'repairAttempts':0,
    };
    List<String> select(Iterable<Map<String,dynamic>> rows)=>windowsStalledDownloadRepairTargets(
      schoolId:school,downloads:rows,
      allowedCollections:{collection,'school_expenses'},nowMillis:now);
    expect(select([stale]),[collection]);
    expect(select([{...stale,'state':'needsReview'}]),[collection]);
    expect(select([{...stale,'schoolId':foreign}]),isEmpty);
    expect(select([{...stale,'state':'verified'}]),isEmpty);
    expect(select([{...stale,'remaining':0}]),isEmpty);
    expect(select([{...stale,'observedAt':now-30000}]),isEmpty);
    expect(select([{...stale,'collection':'unknown_collection'}]),isEmpty);
    expect(select([{...stale,'repairAttempts':2}]),isEmpty);
    expect(select([{...stale,'repairAttempts':1,
      'repairLastAttemptAt':now-60000}]),isEmpty);
    expect(select([{...stale,'repairAttempts':1,
      'repairLastAttemptAt':now-1000000}]),[collection]);
    expect(select([stale,{...stale,'collection':'school_expenses',
      'observedAt':now-300000}]),['school_expenses']);
    expect(stale['remaining'],1,reason:'selection must never complete a download');
  });
  test('incoming cloud check is not an upload, and school-scoped counts retain work',(){
    final breakdown=windowsIncomingPendingBreakdown(
      schoolId:school,
      downloads:[
        {'schoolId':school,'state':'downloading','remaining':2},
        {'schoolId':school,'state':'verified','remaining':4},
        {'schoolId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
         'state':'needsReview','remaining':100},
      ],
      remoteChangeQueued:true,
      binaryStatus:{'schoolId':school,'inventory':'MEASURED',
                    'pending':1,'failed':1,'interrupted':0},
    );
    expect(breakdown,{'recordDownloads':2,'remoteChecks':1,'mediaFiles':2,'total':5});
    expect(windowsSyncFlowPendingText(0,breakdown),'Incoming work');
    expect(windowsSyncFlowPendingText(2,breakdown),'2 uploads');
    final onlyCheck=windowsIncomingPendingBreakdown(
      schoolId:school,downloads:[],remoteChangeQueued:true,
      binaryStatus:{'schoolId':'foreign','inventory':'MEASURED','pending':9});
    expect(onlyCheck['total'],1);
    expect(windowsSyncFlowPendingText(0,onlyCheck),'Cloud check queued');
    expect(projectWindowsSyncState([],nowMillis:0,incomingPending:onlyCheck['total']!),'idle');
    expect(projectWindowsDevicePhase(
      durableState:'idle',uploadPending:0,syncing:true,
      transferActive:false,paused:false,stalled:false),'idle');
    expect(projectWindowsDevicePhase(
      durableState:'pending',uploadPending:1,syncing:true,
      transferActive:false,paused:false,stalled:false),'preparing');
    expect(projectWindowsDevicePhase(
      durableState:'pending',uploadPending:1,syncing:true,
      transferActive:true,paused:false,stalled:false),'syncing');
    expect(projectWindowsDevicePhase(
      durableState:'needsAttention',uploadPending:1,syncing:true,
      transferActive:false,paused:false,stalled:false),'needsAttention');
    for(final background in ['waiting','offline','needsAttention','syncing','stalled']) {
      expect(projectWindowsDevicePhase(
        durableState:background,uploadPending:0,syncing:true,
        transferActive:false,paused:false,stalled:true),'idle',
        reason:'Google-only / inbound $background cannot resurrect a finished PC upload');
    }
    expect(projectWindowsDevicePhase(
      durableState:'waiting',uploadPending:1,syncing:false,
      transferActive:false,paused:false,stalled:false),'waiting');
    expect(windowsIncomingPendingBreakdown(schoolId:school,
      downloads:[],remoteChangeQueued:false)['total'],0);
    expect(windowsSyncFlowPendingText(0,{}),'0 pending');
  });
  test('only latest original device ACK is shown, not a later Drive proof', () {
    const now=100000;
    final cloud={
      'schoolId':school,'stage':'cloudflareAccepted',
      'operationId':'receipt-1','at':now-1500,
    };
    expect(windowsLatestForegroundAck([cloud],school:school,nowMillis:now),cloud);
    final provider={
      'schoolId':school,'stage':'verified',
      'operationId':'receipt-1','at':now-100,
    };
    expect(windowsLatestForegroundAck([cloud,provider],
      school:school,nowMillis:now),cloud,
      reason:'old provider verification may never trigger a second PC success');
    expect(windowsLatestForegroundAck([cloud,provider],
      school:school,nowMillis:now+6000),isNull);
    expect(windowsLatestForegroundAck([{
      ...cloud,'schoolId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
    }],school:school,nowMillis:now),isNull);
    final nextCloud={...cloud,'operationId':'receipt-2','at':now-300};
    expect(windowsLatestForegroundAck([cloud,provider,nextCloud],
      school:school,nowMillis:now),nextCloud,
      reason:'genuinely new same-school original replaces prior success');
    final legacy={'schoolId':school,'stage':'verified',
      'operationId':'legacy-1','at':now-250};
    expect(windowsLatestForegroundAck([cloud,legacy],
      school:school,nowMillis:now),legacy);
  });
  test('Drive status and read-only cloud checks cannot wake completed device upload', () {
    final idle = <String,dynamic>{
      'displayState':'idle','pending':0,'cloudflareOwnedPendingDrive':2,
    };
    final checking = windowsCloudCheckSnapshot(idle, checkingCloud:true);
    expect(checking['displayState'],'idle');
    expect(checking['pending'],0);
    expect(checking['checkingCloud'],true);
    expect(windowsCloudCheckSnapshot(checking,checkingCloud:false)['displayState'],'idle');

    const now=10000;
    final cloudOwned=<String,dynamic>{
      'schoolId':school, 'collection':'students_directory',
      '_queueCollection':'_windows_firebase_outbox','syncState':'cloudAccepted',
    };
    final legacy=<String,dynamic>{
      'schoolId':school,'_queueCollection':'_windows_google_outbox',
      'syncState':'pending',
    };
    expect(windowsHasDueForegroundUpload([cloudOwned,legacy],
      school:school,nowMillis:now),false,
      reason:'Google Drive completion is not a new PC mutation');
    final retry=<String,dynamic>{
      'schoolId':school,'_queueCollection':'_windows_firebase_outbox',
      'syncState':'retry','retryAtMillis':now+2000,
    };
    expect(windowsHasDueForegroundUpload([retry],school:school,nowMillis:now),false);
    expect(windowsHasDueForegroundUpload([
      {...retry,'schoolId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'},
    ],school:school,nowMillis:now),false);
    final newEdit={...retry,'syncState':'pending','retryAtMillis':0};
    expect(windowsHasDueForegroundUpload([cloudOwned,newEdit],
      school:school,nowMillis:now),true,
      reason:'a separately saved new operation may upload after earlier Drive proof');
    expect(windowsHasDueForegroundUpload([
      {...newEdit,'_queueCollection':'_windows_document_outbox'},
    ],school:school,nowMillis:now),true);
    expect(windowsHasDueForegroundUpload([
      {...newEdit,'syncState':'conflict'},
    ],school:school,nowMillis:now),false);
  });
  test('parallel progress aggregates only measured own-school upload bytes', () {
    expect(WindowsSyncEvidence.measuredUpload(school),isNull);
    WindowsSyncEvidence.reportUpload('fileA',school,200,1000);
    expect(WindowsSyncEvidence.measuredUpload(school),(offset:200,total:1000));
    WindowsSyncEvidence.reportUpload('fileB',school,450,900);
    WindowsSyncEvidence.reportUpload('foreign','vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',8,8);
    expect(WindowsSyncEvidence.measuredUpload(school),(offset:650,total:1900));
    WindowsSyncEvidence.endUpload('fileA');
    expect(WindowsSyncEvidence.measuredUpload(school),(offset:450,total:900));
    WindowsSyncEvidence.reportUpload('fileB',school,901,900);
    expect(WindowsSyncEvidence.measuredUpload(school),isNull,
      reason:'invalid measurement must never invent percent');
    WindowsSyncEvidence.endUpload('fileB');
    expect(WindowsSyncEvidence.measuredUpload(school),isNull);
  });
  testWidgets('background Drive-only activity cannot restart the Idle ring', (tester) async {
    Future<void> pump(String phase, Set<String> active) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(
        body: WindowsSyncFlow(
          phase:phase,label:phase=='idle'?'Idle':'Syncing',
          local:'Saved',cloud:'Last ACK verified',
          drive:'Google Drive pending',pending:0,
          active:active,uploadProgress:(offset:200,total:1000),
        ),
      )));
      await tester.pump();
    }
    await pump('idle',{'drive'});
    expect(tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator)).value,0);
    await pump('idle',{'cloud'});
    expect(tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator)).value,0);
    await pump('syncing',{'drive'});
    expect(tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator)).value,0);
    await pump('syncing',{'cloud'});
    expect(tester.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator)).value,0.2);
  });
  testWidgets('zero-length or invalid progress never fabricates a percentage', (tester) async {
    for (final sample in [
      (offset:0,total:0), (offset:2,total:1), (offset:-1,total:10),
    ]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: WindowsSyncFlow(
        phase:'syncing',label:'Syncing',local:'Saved',cloud:'Uploading',
        drive:'Google Drive pending',pending:1,active:{'cloud'},
        uploadProgress:sample,
      ))));
      await tester.pump();
      expect(tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator)).value,isNull,
        reason:'unknown/untrusted measurement must use indeterminate progress');
      expect(find.byType(LinearProgressIndicator),findsNothing);
    }
  });
  test('activity is school scoped and subscriptions are not transfer animations',(){
    expect(WindowsSyncEvidence.dataAction('managed/events'),false);
    WindowsSyncEvidence.enter(school,'cloud');WindowsSyncEvidence.enter(school,'cloud');
    WindowsSyncEvidence.leave(school,'cloud');expect(WindowsSyncEvidence.lanes(school),{'cloud'});
    expect(WindowsSyncEvidence.lanes('foreign'),isEmpty);
    WindowsSyncEvidence.leave(school,'cloud');expect(WindowsSyncEvidence.lanes(school),isEmpty);
  });
  test('parallel admission is restricted to eligible independent school records', () {
    final item = <String,dynamic>{
      'schoolId':school,'collection':'school_notices','documentId':'notice-a',
      'operation':'set','operationId':'notice-operation-0001',
      'baseCloudRevision':'','syncState':'pending','data':{'text':'a'},
    };
    bool eligible(Map row) => canParallelStageRecord(row,school,edgeDeliverySupported:true);
    expect(eligible(item),true);
    expect(eligible({...item,'collection':'school_calendar'}),true);
    for(final collection in ['school_expenses','attendance_records',
      'attendance_logs','teacher_attendance']) {
      expect(eligible({...item,'collection':collection}),true);
    }
    expect(eligible({...item,'collection':'fee_payments'}),false);
    expect(eligible({...item,'collection':'students_directory'}),false);
    expect(eligible({...item,'schoolId':'foreign'}),false);
    expect(eligible({...item,'operation':'delete'}),false);
    expect(eligible({...item,'priorDeletion':{}}),false);
    expect(eligible({...item,'atomicBundleId':'bundle'}),false);
    expect(eligible({...item,'syncState':'cloudAccepted'}),false);
    expect(eligible({...item,'syncState':'retry',
      'retryAtMillis':DateTime.now().add(const Duration(hours:1)).millisecondsSinceEpoch}),false);
    expect(canParallelStageRecord(item,school,edgeDeliverySupported:false),false);
  });
  test('existing person concurrency is restricted to identity-bound contact patches', () {
    for(final collection in ['students_directory','teachers_directory']) {
      final key=collection=='students_directory'?'mobileStableId':'teacherId';
      final patch={'version':1,'identity':{key:'established-owner'},
        'set':{'phone':'synthetic-contact'},'remove':[]};
      final row={'schoolId':school,'collection':collection,'documentId':'person-a',
        'operation':'set','operationId':'contact-operation-001',
        'baseCloudRevision':'provider-revision','syncState':'pending','updateIntent':true,
        'data':{key:'established-owner','phone':'synthetic-contact'},'fieldPatch':patch};
      bool eligible(Map item)=>canParallelStageRecord(item,school,edgeDeliverySupported:true);
      expect(eligible(row),true);
      expect(eligible({...row,'createIntent':true}),false);
      expect(eligible({...row,'baseCloudRevision':'cf-temporary'}),false);
      expect(eligible({...row,'fieldPatch':{...patch,'set':{'active':false}}}),false);
      expect(eligible({...row,'data':{key:'different-owner'}}),false);
      expect(eligible({...row,'data':{...row['data'] as Map,'photoUrl':'data:image/jpeg;base64,AA=='}}),false);
      expect(eligible({...row,'wireMode':'snapshot2','wireData':row['data']}),false);
      expect(eligible({...row,'fieldPatch':{...patch,'remove':['address']}}),false);
    }
  });
  test('unrelated person and financial backlog cannot starve standalone expenses', () {
    final expense={'schoolId':school,'collection':'school_expenses',
      'documentId':'expense-a','operationId':'expense-operation-0001',
      'operation':'set','syncState':'pending','baseCloudRevision':'',
      'data':{'title':'Supplies'}};
    final rows=<Map<String,dynamic>>[
      expense,
      {'schoolId':school,'collection':'students_directory',
       'documentId':'student-a','operationId':'student-create-0001',
       'operation':'set','syncState':'cloudAccepted'},
      {'schoolId':school,'collection':'fee_payments',
       'documentId':'fee-a','operationId':'fee-operation-00001',
       'operation':'set','syncState':'pending'},
      {'schoolId':school,'collection':'documents',
       'documentId':'file-a','operationId':'document-operation-1',
       'operation':'set','syncState':'pending'},
    ];
    expect(canStageExpensePastUnrelatedOwners(expense,rows,school),true);
    expect(canStageExpensePastUnrelatedOwners(expense,[
      ...rows,{'schoolId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
       'collection':'school_notices','operation':'set'},
    ],school),false);
    expect(canStageExpensePastUnrelatedOwners(expense,[
      ...rows,{'schoolId':school,'collection':'fee_payments',
       'atomicBundleId':'reserved-transaction','operation':'set'},
    ],school),false);
    expect(canStageExpensePastUnrelatedOwners(expense,[
      ...rows,{'schoolId':school,'collection':'students_directory',
       'operation':'delete'},
    ],school),false);
    expect(canStageExpensePastUnrelatedOwners(expense,[
      ...rows,{'schoolId':school,'collection':'school_expenses',
       'documentId':'expense-a','operationId':'other-expense-op','operation':'set'},
    ],school),false);
    expect(canStageExpensePastUnrelatedOwners(
      {...expense,'schoolId':'foreign'},rows,school),false);
  });

  test('attendance admission keeps school policy and person dependencies ordered', () {
    final attendance={'schoolId':school,'collection':'attendance_records',
      'documentId':'attendance-a','operationId':'attendance-operation-001',
      'operation':'set','baseCloudRevision':'','syncState':'pending',
      'data':{'personId':'synthetic-person','present':true}};
    final safe=<Map<String,dynamic>>[
      attendance,
      {'schoolId':school,'collection':'fee_payments','documentId':'fee-a',
       'operationId':'fee-op-000000001','operation':'set','syncState':'pending'},
      {'schoolId':school,'collection':'documents','documentId':'document-a',
       'operationId':'file-op-000000001','operation':'set','syncState':'pending'},
    ];
    expect(canStageAttendancePastUnrelatedOwners(attendance,safe,school),true);
    for(final parent in ['students_directory','teachers_directory','school_config','school_settings']) {
      expect(canStageAttendancePastUnrelatedOwners(attendance,[
        ...safe,{'schoolId':school,'collection':parent,'operation':'set',
          'syncState':'cloudAccepted'},
      ],school),false);
    }
    expect(canStageAttendancePastUnrelatedOwners(attendance,[
      ...safe,{'schoolId':school,'collection':'attendance_records',
      'documentId':'attendance-a','operationId':'different-op','operation':'set'},
    ],school),false);
    expect(canStageAttendancePastUnrelatedOwners(attendance,[
      ...safe,{'schoolId':school,'collection':'school_calendar',
      'operation':'delete','syncState':'pending'},
    ],school),false);
    expect(canStageAttendancePastUnrelatedOwners(attendance,[
      ...safe,{'schoolId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      'collection':'school_notices','operation':'set'},
    ],school),false);
  });

  test('independent notices never bypass unsafe global or foreign queue barriers', () {
    final plain=<String,dynamic>{
      'schoolId':school,'collection':'school_notices','documentId':'notice-a',
      'operation':'set','operationId':'notice-operation-00001',
      'syncState':'pending','baseCloudRevision':'',
      'data':{'schoolId':school,'message':'Public school notice'},
    };
    final backlog=<Map<String,dynamic>>[
      plain,
      {'schoolId':school,'collection':'fee_payments',
       'documentId':'fee-b','operationId':'fee-operation-00001',
       'operation':'set','syncState':'pending'},
      {'schoolId':school,'collection':'documents',
       'documentId':'file-b','operationId':'file-operation-00001',
       'operation':'set','syncState':'pending'},
    ];
    bool allow(Map value,List<Map<String,dynamic>> rows)=>
        canStageStandaloneSchoolMessagePastUnrelatedOwners(value,rows,school);
    expect(allow(plain,backlog),true);
    expect(allow({...plain,'collection':'school_calendar'},backlog),true);
    for(final blocked in <Map<String,dynamic>>[
      {'schoolId':'vs-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
       'collection':'school_notices','operation':'set'},
      {'schoolId':school,'collection':'school_settings','operation':'set'},
      {'schoolId':school,'collection':'school_config','operation':'set'},
      {'schoolId':school,'collection':'fee_settings','operation':'set'},
      {'schoolId':school,'collection':'attendance_records','operation':'delete'},
      {'schoolId':school,'collection':'school_expenses','operation':'set',
       'atomicBundleId':'atomic-1'},
      {'schoolId':school,'collection':'students_directory','operation':'set',
       'priorCloudWrite':{'operationId':'prior'}},
      {'schoolId':school,'collection':'school_notices','documentId':'notice-a',
       'operationId':'newer-operation','operation':'set'},
    ]) {
      expect(allow(plain,[...backlog,blocked]),false,reason:'Barrier: ${blocked['collection']}');
    }
    for(final key in ['studentId','teacherId','classId','feeId',
      'paymentId','audienceStudentIds','targetPerson','documentId','photoFileId']) {
      expect(allow({...plain,'data':{...plain['data'] as Map,key:'linked'}},
        backlog),false,reason:'Targeted notice: $key');
    }
    expect(allow({...plain,'operation':'delete'},backlog),false);
    expect(allow({...plain,'schoolId':'foreign'},backlog),false);
    expect(allow({...plain,'data':{...plain['data'] as Map,
      'metadata':{'recipientId':'student-a'}}},backlog),false);
    expect(allow({...plain,'data':{...plain['data'] as Map,
      'schoolId':'foreign'}},backlog),false);
    expect(allow({...plain,'priorDeletion':{'id':'old'}},backlog),false);
  });

  test('established contact-only patch may bypass unrelated fee but not owner barriers', () {
    final patch={'version':1,'identity':{'teacherId':'teacher-a'},
      'set':{'phone':'1234567890'},'remove':[]};
    final teacher=<String,dynamic>{
      'schoolId':school,'collection':'teachers_directory','documentId':'teacher-a',
      'operation':'set','operationId':'teacher-patch-00001',
      'syncState':'pending','baseCloudRevision':'provider-rev-01',
      'updateIntent':true,
      'fieldPatch':patch,
      'data':{'schoolId':school,'teacherId':'teacher-a'},
    };
    final rows=<Map<String,dynamic>>[
      teacher,{'schoolId':school,'collection':'fee_ledger','documentId':'ledger-b',
        'operationId':'ledger-op-00000001','operation':'set'},
      {'schoolId':school,'collection':'documents','documentId':'document-b',
        'operationId':'doc-op-00000001','operation':'set'},
    ];
    bool allow(List<Map<String,dynamic>> all)=>
      canStageIndependentContactPatchPastUnrelatedOwners(teacher,all,school);
    expect(independentExistingPersonPatch(teacher),true);
    expect(allow(rows),true);
    expect(allow([...rows,{'schoolId':school,'collection':'teachers_directory',
      'documentId':'teacher-a','operationId':'earlier-patch','operation':'set'}]),false);
    expect(allow([...rows,{'schoolId':school,'collection':'students_directory',
      'operation':'delete'}]),false);
    expect(allow([...rows,{'schoolId':school,'collection':'school_settings',
      'operation':'set'}]),false);
    expect(allow([...rows,{'schoolId':'foreign','collection':'school_notices',
      'operation':'set'}]),false);
    expect(canStageIndependentContactPatchPastUnrelatedOwners(
      {...teacher,'fieldPatch':{...patch,'set':{'salary':'100'}}},rows,school),false);
    expect(canStageIndependentContactPatchPastUnrelatedOwners(
      {...teacher,'atomicBundleId':'bundle'},rows,school),false);
  });

  test('prepared new person creates share a bounded Cloudflare window only with safe originals',(){
    for(final collection in ['students_directory','teachers_directory']){
      final original=<String,dynamic>{
        'schoolId':school,'collection':collection,'documentId':'person-create-101',
        'operation':'set','operationId':'original-person-op-001',
        'baseCloudRevision':'','createIntent':true,'syncState':'pending',
        'data':{'schoolId':school,'mobileStableId':'p-${List.filled(64,'a').join()}',
          'mobileLinkToken':List.filled(32,'x').join(),
          'mobileIdentityVersion':1,'name':'Synthetic student'},
      };
      bool eligible(Map value)=>canParallelStageRecord(value,school,edgeDeliverySupported:true);
      bool independent(List<Map<String,dynamic>> rows)=>
          canStagePreparedPersonPastUnrelatedOwners(original,rows,school);
      expect(eligible(original),true);
      expect(independent([original]),true);
      expect(independent([original,{...original,'documentId':'person-create-202',
        'operationId':'original-person-op-002'}]),true);
      expect(eligible({...original,'createIntent':false}),false);
      expect(eligible({...original,'data':{...original['data'] as Map,'mobileIdentityVersion':0}}),false);
      expect(eligible({...original,'data':{...original['data'] as Map,'photoBase64':'data:image/jpeg;base64,AQ=='}}),false);
      expect(eligible({...original,'data':{...original['data'] as Map,'photoFileId':'already-uploaded-owner-file'}}),false);
      expect(eligible({...original,'data':{...original['data'] as Map,'replacesStudentGeneration':'prior'}}),false);
      expect(eligible({...original,'priorDeletion':{'id':'delete'}}),false);
      expect(eligible({...original,'atomicBundleId':'reserved'}),false);
      expect(independent([original,{'schoolId':school,'operation':'delete',
        'collection':'school_calendar'}]),false);
      expect(independent([original,{'schoolId':school,'collection':'school_config',
        'operation':'set'}]),false);
      expect(independent([original,{'schoolId':'foreign','collection':'school_expenses'}]),false);
    }
  });

  test('prepared person staging admits at most two creates at a time',() async {
    FlutterSecureStorage.setMockInitialValues({});
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    final db=FirebaseFirestore.instance;
    await db.switchProfile('parallel-person-${DateTime.now().microsecondsSinceEpoch}',
      identity:{'schoolSyncId':school,'schoolId':school});
    for(var i=0;i<3;i++){
      await db.collection(i==1?'teachers_directory':'students_directory').doc('fresh-$i').set({
        'schoolId':school,'name':'Synthetic pupil $i',
        'mobileStableId':'p-${List.filled(64,'abc'[i]).join()}',
        'mobileLinkToken':List.filled(32,'xyz'[i]).join(),
        'mobileIdentityVersion':1,
      });
    }
    final entered=Completer<void>(),release=Completer<void>();
    var submitted=0,active=0,peak=0;
    final work=WindowsPendingSchoolSync.flush(
      profileId:db.activeProfileId,
      send:(a,b,c,d)async{},
      sendVersioned:(row)async{
        submitted++;
        active++;
        if(active>peak)peak=active;
        if(submitted==2 && !entered.isCompleted)entered.complete();
        await release.future;
        active--;
        return 'provider-person-revision';
      },
      parallelAdmission:(item)=>canParallelStageRecord(item,school,
        edgeDeliverySupported:true),
    );
    try {await entered.future.timeout(const Duration(seconds:4));}
    finally {
      if(!release.isCompleted)release.complete();
      await work;
    }
    expect(submitted,3);
    expect(peak,2);
    expect((await db.collection('_windows_firebase_outbox').get()).docs,isEmpty);
  });

  test('bounded admission drains in-flight records before admitting another window',() async {
    FlutterSecureStorage.setMockInitialValues({});
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    final db=FirebaseFirestore.instance;
    await db.switchProfile('parallel-${DateTime.now().microsecondsSinceEpoch}',
      identity:{'schoolSyncId':school,'schoolId':school});
    for(var i=0;i<4;i++) {
      await db.collection('school_notices').doc('parallel-$i').set({'text':'notice $i'});
    }
    final ready=Completer<void>(), release=Completer<void>();
    var started=0, active=0, peak=0;
    var allow=true;
    final flush=WindowsPendingSchoolSync.flush(
      profileId:db.activeProfileId,
      canAdmit:()=>allow,
      parallelAdmission:(item)=>canParallelStageRecord(item,school,edgeDeliverySupported:true),
      send:(_,__,___,____) async {},
      sendVersioned:(item)async{
        started++;active++;
        if(active>peak)peak=active;
        if(started==3&&!ready.isCompleted)ready.complete();
        await release.future;
        active--;
        return 'revision-${item['operationId']}';
      },
    );
    try {
      await ready.future.timeout(const Duration(seconds:5));
      expect(started,3);
      expect(peak,3);
      allow=false;
    } finally {
      if(!release.isCompleted)release.complete();
      await flush;
    }
    expect(started,3);
    expect((await db.collection('_windows_firebase_outbox').get()).docs.length,1);
  });
  test('unresolved parent keeps attendance and expense admission serial',() async {
    FlutterSecureStorage.setMockInitialValues({});
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    final db=FirebaseFirestore.instance;
    await db.switchProfile('parallel-barrier-${DateTime.now().microsecondsSinceEpoch}',
        identity:{'schoolSyncId':school,'schoolId':school});
    final queue=db.collection('_windows_firebase_outbox');
    await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() async {
      await queue.doc('parent').set({
        'schoolId':school,'collection':'students_directory','documentId':'parent-a',
        'operation':'set','operationId':'parent-operation-0001','baseCloudRevision':'',
        'syncState':'needsAttention','data':{'name':'Retained parent'},
      });
      for(var i=0;i<3;i++) {
        await queue.doc('att-$i').set({
          'schoolId':school,'collection':'attendance_records','documentId':'att-$i',
          'operation':'set','operationId':'attendance-operation-000$i','baseCloudRevision':'',
          'syncState':'pending','data':{'status':'present'},
        });
      }
    });
    var active=0,peak=0,sends=0;
    await WindowsPendingSchoolSync.flush(
      profileId:db.activeProfileId,
      parallelAdmission:(item)=>canParallelStageRecord(item,school,edgeDeliverySupported:true),
      send:(_,__,___,____) async {},
      sendVersioned:(item)async{
        sends++;active++;if(active>peak)peak=active;
        await Future<void>.delayed(Duration.zero);active--;
        return 'revision-${item['operationId']}';
      });
    expect(sends,3);
    expect(peak,1);
    expect((await queue.doc('parent').get()).data()?['syncState'],'needsAttention');
  });
  test('learned retry retains the exact operation and cannot manufacture an ACK',()async{
    FlutterSecureStorage.setMockInitialValues({});
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    final db=FirebaseFirestore.instance;
    await db.switchProfile('learning-${DateTime.now().microsecondsSinceEpoch}',identity:{'schoolSyncId':school,'schoolId':school});
    await db.collection('school_notices').doc('n').set({'text':'Original'});
    final row=(await db.collection('_windows_firebase_outbox').get()).docs.single;
    await row.reference.update({'syncState':'needsAttention','failureCategory':'timeout'});
    final original=(await row.reference.get()).data()!;
    var reads=0;
    await WindowsPendingSchoolSync.repair(profileId:db.activeProfileId,school:school,
      learnedAction:(_,__)=>'replay_original',read:(_,id)async{reads++;return {'schoolId':school,'syncProtocol':2,'pointRead':true,'records':{}};});
    final retry=(await row.reference.get()).data()!;
    expect(reads,0);expect(retry['operationId'],original['operationId']);expect(retry['data'],original['data']);
    expect(retry['baseCloudRevision'],original['baseCloudRevision']);expect(retry['syncState'],'retry');
    expect((await db.collection('_windows_sync_receipts').get()).docs,isEmpty);
    await row.reference.update({'syncState':'conflict','failureCategory':'conflict'});
    await WindowsPendingSchoolSync.repair(profileId:db.activeProfileId,school:school,
      learnedAction:(_,__)=>'replay_original',read:(_,id)async{reads++;return {'schoolId':school,'syncProtocol':2,'pointRead':true,'records':{}};});
    expect(reads,1);expect((await row.reference.get()).exists,true);
  });
  for(final width in [320.0,1100.0]){
    testWidgets('three-node flow is responsive and language-aware at $width',(tester)async{
      await tester.binding.setSurfaceSize(Size(width,1000));addTearDown(()=>tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:SingleChildScrollView(child:MediaQuery(
        data:MediaQueryData(textScaler:TextScaler.linear(1.5)),child:WindowsSyncFlow(
          phase:'idle',label:'Idle',local:'D:\\ 10 GB / 100 GB',cloud:'No verified ACK yet',drive:'Unknown',pending:0,lastMicros:2400000))))));
      await tester.pumpAndSettle();
      expect(find.text('Local Save'),findsOneWidget);expect(find.text('Last sync: 2.40 sec'),findsOneWidget);
      final serverBox = find.byKey(const ValueKey('school-server-stage'));
      expect(find.descendant(of: serverBox, matching: find.text('School Server ACK')), findsOneWidget);
      expect(find.text('Waiting for verified ACK'), findsOneWidget);
      expect(find.text('Open Folder'),findsNothing);
      ui.WindowsUiLanguage.change('bn');await tester.pumpAndSettle();
      expect(find.text('ডিভাইসে সংরক্ষণ'),findsOneWidget);expect(find.text('শেষ সিঙ্ক: 2.40 সেকেন্ড'),findsOneWidget);
      expect(tester.takeException(),isNull);await tester.pumpWidget(const SizedBox());
    });
  }
}
