import 'dart:io';
import 'dart:convert';

import '../lib/windows/windows_sync_recovery.dart';
import '../lib/sync/sync_recovery_policy.dart';

import 'package:flutter_test/flutter_test.dart';

import '../lib/windows/windows_sync_comparison.dart';
import '../lib/windows/windows_sync_projection.dart';
import '../lib/windows_connect/central_school_cloud.dart';

void main() {
  test('smart decisions honor identity, conflicts, backoff and verified deletion dependencies', () {
    Map decide(Map row,{bool backoff=true})=>smartSyncDecision(row,school:'school',nowMillis:100,respectBackoff:backoff);
    expect(decide({'schoolId':'foreign'})['canAttempt'],false);
    expect(decide({'syncState':'conflict','retryAtMillis':200})['action'],'Review versions');
    expect(decide({'syncState':'needsAttention','failureCategory':'fileMissing'})['action'],'Restore local file');
    expect(decide({'syncState':'needsAttention','failureCategory':'authorization'})['canAttempt'],false);
    expect(decide({'retryAtMillis':200,'failureCode':'ACK_UNVERIFIED'})['action'],'Wait for retry');
    expect(decide({'retryAtMillis':200,'failureCode':'ACK_UNVERIFIED'},backoff:false)['action'],'Verify receipt');
    expect(decide({'parentDeletionOperationId':'parent'})['action'],'Verify parent deletion');
    expect(decide({'_queueCollection':'_windows_google_outbox'})['canAttempt'],false);
    final row={'schoolId':'school','documentRevision':'same-op','retryCount':57,'failureCode':'ACK_UNVERIFIED'};
    final before=jsonEncode(row);expect(decide(row)['canAttempt'],true);expect(jsonEncode(row),before);
    expect(holdAutomaticIdCard({'deleted':true},null,null,'school'),true);
    expect(holdAutomaticIdCard(null,{'deleted':true},null,'school'),true);
    expect(holdAutomaticIdCard(null,null,{'schoolId':'school','_syncDeleted':true},'school'),true);
    expect(holdAutomaticIdCard(null,null,{'schoolId':'foreign','_syncDeleted':true},'school'),false);
    expect(holdAutomaticIdCard({},null,null,'school'),false);
  });
  test('record-scoped document failure permits download but never becomes success', () async {
    for(final failure in <Object>[const MissingSyncAcknowledgement(),
      const PendingDocumentFileFailure(),
      CentralCloudException(409,'school_cloud','private message',diagnosticCode:'RECORD_REVISION_CONFLICT')]) {
      var downloaded=false;
      await expectLater(runDocumentAndDownloadStages(documents:()async=>throw failure,
        download:()async{downloaded=true;}),throwsA(same(failure)));
      expect(downloaded,true);
    }
    for(final failure in <Object>[CentralCloudException(401,'school_cloud','private'),
      CentralCloudException(429,'school_cloud','private'),
      const SocketException('private network'),FileSystemException('database storage failed'),
      StateError('unknown failure')]) {
      var downloaded=false;
      await expectLater(runDocumentAndDownloadStages(documents:()async=>throw failure,
        download:()async{downloaded=true;}),throwsA(same(failure)));
      expect(downloaded,false);
    }
    final downloadFailure=StateError('download failed');
    await expectLater(runDocumentAndDownloadStages(documents:()async=>throw const MissingSyncAcknowledgement(),
      download:()async=>throw downloadFailure),throwsA(same(downloadFailure)));
  });
  test('lane projection preserves unknown media and separates document metadata from records', () {
    final lanes=windowsSyncLanes([
      {'_queueCollection':'_windows_firebase_outbox','collection':'students_directory'},
      {'_queueCollection':'_windows_firebase_outbox','collection':'documents','syncState':'conflict'},
      {'_queueCollection':'_windows_document_outbox','syncState':'retry','retryAtMillis':200},
      {'_queueCollection':'_windows_google_outbox'},
    ],100);
    expect(lanes['records']!['pending'],1);
    expect(lanes['documents']!['pending'],2);
    expect(lanes['documents']!['retry'],1);
    expect(lanes['documents']!['review'],1);
    expect(lanes['documents']!['nextRetryMillis'],200);
    expect(lanes['other']!['pending'],1);
    final diagnostic=documentFailureDiagnostic(CentralCloudException(502,'school_cloud',
      'secret response with private-url',diagnosticCode:'SCRIPT_HTTP_ERROR'),'requestAndReadback');
    expect(documentFailureExplanation(diagnostic),contains('HTTP 502'));
    expect(documentFailureExplanation(diagnostic),contains('Server request / cloud readback'));
    expect(jsonEncode(diagnostic),isNot(contains('private-url')));
    expect(documentFailureExplanation({'lastError':'private response'}),'');
  });
  test('actual Apps Script deletion shapes verify exact mutation ACK plus readback', () {
    final cases = jsonDecode(File('test/fixtures/managed_document_delete_contract.json').readAsStringSync()) as List;
    for(final c in cases) {
      final payload = Map<String,dynamic>.from(c['payload'] as Map);
      final reply = Map<String,dynamic>.from(c['readback'] as Map);
      final ack = <String,dynamic>{...Map<String,dynamic>.from(c['deleteResponse'] as Map),
        'collection':'documents','documentId':payload['documentId'],'operationId':payload['deleteOperationId']};
      Map receipt(Map response, Map? proof) => documentAcknowledgementFromReadback(payload,response,deleteAcknowledgement:proof);
      expect(verifiedDocumentAcknowledgement(payload,receipt(reply,ack)),true,reason:c['name']);
      // _handleCentral removes action before dispatch. Its receipt verifier
      // must use the captured action, just as the outer queue still does.
      final dispatched = Map<String,dynamic>.from(payload)..remove('action');
      expect(verifiedDocumentAcknowledgement(dispatched,receipt(reply,ack)),false);
      expect(verifiedDocumentAcknowledgement(dispatched,receipt(reply,ack),
        action:'delete_student_document'),true,reason:'dispatch ${c['name']}');
      expect(verifiedDocumentAcknowledgement(dispatched,receipt(reply,null),
        action:'delete_student_document'),false);
      expect(verifiedDocumentAcknowledgement(dispatched,
        receipt(reply,{...ack,'recordRevision':'wrong'}),
        action:'delete_student_document'),false);
      expect(verifiedDocumentAcknowledgement(payload,receipt(reply,null)),false);
      for(final change in [
        {'success':false},{'syncProtocol':1},{'schoolId':'foreign'},{'collection':'students_directory'},
        {'documentId':'other'},{'operationId':'b'*64},{'recordRevision':'different'},
      ]) expect(verifiedDocumentAcknowledgement(payload,receipt(reply,{...ack,...change})),false);
      final row = Map<String,dynamic>.from((reply['records'] as Map)[payload['documentId']] as Map);
      for(final change in [{'_syncDeleted':false},{'_syncRevision':'different'},{'schoolId':'foreign'},
        {'documentRevision':'unrelated-generation'},{'documentId':'other'}]) {
        expect(verifiedDocumentAcknowledgement(payload,receipt({...reply,'records':{payload['documentId']:{...row,...change}}},ack)),false);
      }
      if(c['name']!='existing') {
        expect(row.containsKey('documentRevision'),false);
        expect(verifiedDocumentAcknowledgement({...payload,'baseCloudRevision':'unverified-nonempty'},receipt(reply,ack)),false);
      }
    }
  });
  test('minimal live delete requires matching committed receipt plus a fresh point read',(){
    final op='a'*64;
    final payload={'action':'delete_student_document','documentId':'d','schoolId':'s',
      'baseCloudRevision':'original','deleteOperationId':op,'reviewedRecordRevision':'live-r1'};
    final row={'schoolId':'s','_syncDeleted':true,'_syncRevision':'live-r1','_syncOperationId':'earlier'};
    final common={'success':true,'schoolId':'s','syncProtocol':2,'liveProtocol':1,
      'recordAuthority':'cloudflare-live'};
    final ack={...common,'record':row,'recordRevision':'live-r1','operationId':op,'unchanged':true,
      'cloudState':'committed','backupState':'pending','collection':'documents','documentId':'d'};
    bool accepts(Map changes,Map ackChanges)=>verifiedDocumentAcknowledgement(payload,
      documentAcknowledgementFromReadback(payload,{...common,'pointRead':true,'records':{'d':row},
        ...changes},deleteAcknowledgement:{...ack,...ackChanges}));
    expect(accepts({},{}),true);
    for(final change in [{'pointRead':false},{'partial':true},{'schoolId':'other'},{'recordAuthority':'other'}]){
      expect(accepts(change,{}),false);
    }
    for(final change in [{'unchanged':false},{'recordRevision':'other'},{'operationId':'b'*64},
        {'record':{...row,'_syncOperationId':'different'}},{'cloudState':'pending'}]){
      expect(accepts({},change),false);
    }
  });
  test('document differences report content and identity fields, never local file paths', () {
    final local = {'schoolId':'s','documentRevision':'a','contentHash':'hash','localPath':'private'};
    final cloud = {'schoolId':'s','documentRevision':'b','contentHash':'hash'};
    expect(documentDifferenceFields(local,cloud),['documentRevision']);
  });

  test('managed map-key readback verifies documents without embedded id', () {
    final payload = {
      'action': 'upload_student_document', 'documentId': 'd', 'schoolId': 's',
      'documentRevision': 'op', 'contentHash': 'a' * 64,
    };
    final row = {...payload, '_syncRevision': 'receipt'};
    final reply = {'success': true, 'schoolId': 's', 'syncProtocol': 2,
      'records': {'d': row}};
    Map receipt(Map response) => documentAcknowledgementFromReadback(payload, response);
    expect(verifiedDocumentAcknowledgement(payload, receipt(reply)), isTrue);
    expect(row.containsKey('id'), isFalse); // Never mutate readback/source data.
    for (final bad in [
      {...reply, 'schoolId': 'other'},
      {...reply, 'success': false},
      {...reply, 'syncProtocol': 1},
      {...reply, 'records': {'other': row}},
      for (final change in [
        {'id': 'other'}, {'documentId': 'other'}, {'schoolId': 'other'},
        {'_syncRevision': ''}, {'contentHash': 'b' * 64},
        {'documentRevision': 'other'}, {'studentId': 'other'},
      ]) {...reply, 'records': {'d': {...row, ...change}}},
    ]) {
      expect(verifiedDocumentAcknowledgement(payload, receipt(bad)), isFalse);
    }
    final deletion = {...payload, 'action': 'delete_student_document',
      'baseCloudRevision': 'op', 'deleteOperationId':'a'*64};
    final tombstone = {'schoolId': 's', '_syncDeleted': true,
      '_syncRevision': 'deleted-receipt', 'documentRevision': 'op'};
    expect(verifiedDocumentAcknowledgement(deletion,
      documentAcknowledgementFromReadback(deletion,
        {...reply, 'records': {'d': tombstone}}, deleteAcknowledgement:{
          'success':true,'syncProtocol':2,'schoolId':'s','collection':'documents','documentId':'d',
          'operationId':'a'*64,'recordRevision':'deleted-receipt'})), isTrue);
  });
  test(
    'only same-school durable readback may update document ACK evidence',
    () {
      final payload = {
        'action': 'upload_student_document',
        'documentId': 'd',
        'schoolId': 's',
        'documentRevision': 'op',
        'contentHash': 'a' * 64,
      };
      final reply = {
        'success': true,
        'cloudVerified': true,
        'schoolId': 's',
        'document': {...payload, 'id': 'd', '_syncRevision': 'receipt'},
      };
      expect(verifiedDocumentAcknowledgement(payload, reply), isTrue);
      expect(
        verifiedDocumentAcknowledgement(payload, {'success': true}),
        isFalse,
      );
      expect(
        verifiedDocumentAcknowledgement(payload, {
          ...reply,
          'schoolId': 'other',
        }),
        isFalse,
      );
      expect(
        verifiedDocumentAcknowledgement(payload, {
          ...reply,
          'cloudVerified': false,
        }),
        isFalse,
      );
    },
  );
  test(
    'invalid records and missing files require review, never automatic retry',
    () {
      expect(
        windowsSyncRecovery(const FileSystemException('secret path')).kind,
        SyncFailureKind.fileMissing,
      );
      expect(
        SyncRecoveryDecision.classify(status: 422).kind,
        SyncFailureKind.validation,
      );
      expect(SyncRecoveryDecision.classify(status: 422).retry, isFalse);
      expect(
        SyncRecoveryDecision.classify(status: 502).kind,
        SyncFailureKind.server,
      );
      expect(
        SyncRecoveryDecision.classify(status: 403).kind,
        SyncFailureKind.authorization,
      );
      expect(
        SyncRecoveryDecision.classify(networkPathFailed: true).kind,
        SyncFailureKind.networkPath,
      );
    },
  );
  final row = {
    'schoolId': 'school-a',
    'documentRevision': 'operation-a',
    'contentHash': 'a' * 64,
    'studentId': 'student-a',
    'documentName': 'ID',
  };
  test('exact replay is idempotent, metadata or bytes divergence is not', () {
    expect(
      identicalDocumentPayload(row, {...row, '_syncRevision': 'receipt'}),
      isTrue,
    );
    for (final changed in [
      {'contentHash': 'b' * 64},
      {'studentId': 'other'},
      {'documentName': 'changed'},
      {'schoolId': 'other'},
      {'_syncDeleted': true},
    ]) {
      expect(identicalDocumentPayload(row, {...row, ...changed}), isFalse);
    }
  });
  test(
    'canonical comparison ignores key order, never invents revision ordering',
    () {
      final local = {'schoolId': 's', 'amount': 100};
      expect(
        compareSyncVersions(
          {'schoolId': 's', 'data': local},
          {'amount': 100, 'schoolId': 's', '_syncRevision': 'uuid'},
        ),
        'identical',
      );
      expect(
        compareSyncVersions(
          {'schoolId': 's', 'data': local},
          {'amount': 200, 'schoolId': 's', '_syncRevision': 'uuid'},
        ),
        contains('differs'),
      );
    },
  );
}
