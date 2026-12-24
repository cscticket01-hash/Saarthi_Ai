import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_ai/main_android.dart';
import 'package:saarthi_ai/mobile/school_session.dart';
import 'package:saarthi_ai/platform/platform_config.dart';
import 'package:saarthi_ai/windows/windows_backend_bridge.dart';
import 'package:saarthi_ai/windows_connect/central_school_cloud.dart';
import 'package:saarthi_ai/windows_local_firestore.dart';
import 'package:saarthi_ai/windows/windows_pending_school_sync.dart';
import 'package:saarthi_ai/windows_runtime_flags.dart';
import 'package:saarthi_ai/windows/windows_school_map.dart';
import 'package:saarthi_ai/windows/windows_school_map_dialog.dart';
import 'package:saarthi_ai/windows/windows_sync_recovery.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const school = 'vs-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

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
        'email': 'a@example.com',
        'storageReady': false,
      }),
    });
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    await FirebaseFirestore.instance.switchProfile(
      'documents-${DateTime.now().microsecondsSinceEpoch}',
      identity: {'schoolSyncId': school, 'schoolId': school},
    );
  });

  test(
    'self-repair clears stuck ACK_UNVERIFIED document cleanup when cloud is absent or already tombstoned',
    () async {
      final db = FirebaseFirestore.instance;
      const absentId = 'DOC-1795354329789-6714';
      const deletedId = 'DOC-1795354329790-9999';

      await db.collection('_windows_document_outbox').doc(absentId).set({
        'documentId': absentId,
        'schoolId': school,
        'studentId': 'S1',
        'deleted': true,
        'syncState': 'retry',
        'failureCategory': 'server',
        'failureCode': 'ACK_UNVERIFIED',
        'documentRevision': 'local-doc-rev-1',
        'baseCloudRevision': 'local-doc-rev-1',
        'cloudTicketId': 'ticket-stale-1',
        'retryCount': 4,
      });

      await db.collection('_windows_document_outbox').doc(deletedId).set({
        'documentId': deletedId,
        'schoolId': school,
        'studentId': 'S2',
        'deleted': true,
        'syncState': 'needsAttention',
        'failureCategory': 'server',
        'failureCode': 'ACK_UNVERIFIED',
        'documentRevision': 'local-doc-rev-2',
        'baseCloudRevision': 'local-doc-rev-2',
        'retryCount': 6,
      });

      expect(
        WindowsBackendBridge.cleanupDue(
          db.activeProfileId,
          absentId,
          (await db.collection('_windows_document_outbox').doc(absentId).get())
              .data()!,
        ),
        isTrue,
      );

      final repaired =
          await WindowsBackendBridge.repairIdenticalDocumentConflicts(
            school,
            readCloud: (id) async {
              if (id == absentId) {
                return {
                  'success': true,
                  'schoolId': school,
                  'pointRead': true,
                  'syncProtocol': 2,
                  'records': <String, dynamic>{},
                };
              }
              return {
                'success': true,
                'schoolId': school,
                'pointRead': true,
                'syncProtocol': 2,
                'records': {
                  deletedId: {
                    'id': deletedId,
                    'schoolId': school,
                    '_syncDeleted': true,
                    '_syncRevision': 'rev-cloud-deleted',
                  },
                },
              };
            },
          );

      expect(repaired, 2);
      expect(
        (await db.collection('_windows_document_outbox').doc(absentId).get())
            .exists,
        isFalse,
      );
      expect(
        (await db.collection('_windows_document_outbox').doc(deletedId).get())
            .exists,
        isFalse,
      );
    },
  );

  test(
    'local delete_student_document strips stale ticket/retry state and avoids fake local baseCloudRevision',
    () async {
      final db = FirebaseFirestore.instance;
      const docId = 'DOC-UNSYNCED-LOCAL-1';

      await db.collection('_local_student_documents').doc(docId).set({
        'documentId': docId,
        'schoolId': school,
        'studentId': 'S1',
        'documentRevision': 'local-rev-only',
        'syncState': 'cloudAccepted',
        'cloudTicketId': 'ticket-123',
        'failureCode': 'ACK_UNVERIFIED',
        'retryCount': 3,
      });

      final res = await WindowsBackendBridge.post(
        Uri.parse('https://unreachable.example'),
        body: jsonEncode({
          'action': 'delete_student_document',
          'studentId': 'S1',
          'documentId': docId,
        }),
      );
      expect((jsonDecode(res.body) as Map)['cloudSyncPending'], isTrue);

      final queued =
          (await db.collection('_windows_document_outbox').doc(docId).get())
              .data()!;
      expect(queued['deleted'], isTrue);
      expect(queued['syncState'], 'Pending');
      expect(queued['baseCloudRevision'], '');
      expect(queued.containsKey('cloudTicketId'), isFalse);
      expect(queued.containsKey('failureCode'), isFalse);
      expect(queued.containsKey('retryCount'), isFalse);
      expect(queued.containsKey('retryAtMillis'), isFalse);
    },
  );

  testWidgets('school map picker provides Center 1 km here and zoom controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => selectWindowsSchoolMapPin(
                context,
                schoolName: 'Test School',
                current: const SchoolMapPin(24.8702289, 92.5147331),
              ),
              child: const Text('Open Map'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Map'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Center 1 km here'), findsOneWidget);
    expect(find.byTooltip('Zoom in'), findsOneWidget);
    expect(find.byTooltip('Zoom out'), findsOneWidget);
    expect(find.textContaining('Selection area: 1 km'), findsOneWidget);
  });

  testWidgets('mobile login screen shows Check for App Update before login and opens App Update', (
    tester,
  ) async {
    await SchoolSession.instance.clear();
    await tester.pumpWidget(const SaarthiMobileApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final updateBtn = find.byKey(const ValueKey('mobile-prelogin-update'));
    expect(updateBtn, findsOneWidget);
    expect(find.text('Scan your school ID'), findsOneWidget);

    await tester.ensureVisible(updateBtn);
    await tester.tap(updateBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('App Update'), findsOneWidget);
    expect(find.text('Check for Updates'), findsOneWidget);
  });

  test('document outbox stops infinite retry at automaticRecordRetryLimit and self-repair heals transient upload & unverified delete', () async {
    final db = FirebaseFirestore.instance;
    final dir = await Directory.systemTemp.createTemp('doc-retry-cap-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}${Platform.pathSeparator}doc.pdf')
      ..writeAsBytesSync([1, 2, 3, 4]);

    await db.collection('_local_student_documents').doc('DOC-CAP-1').set({
      'documentId': 'DOC-CAP-1',
      'schoolId': school,
      'studentId': 'S1',
      'documentRevision': 'rev-doc-cap-1',
      'localPath': file.path,
      'deleted': false,
      'syncState': 'Pending',
    });
    await db.collection('_windows_document_outbox').doc('DOC-CAP-1').set({
      'documentId': 'DOC-CAP-1',
      'schoolId': school,
      'studentId': 'S1',
      'documentRevision': 'rev-doc-cap-1',
      'baseCloudRevision': '',
      'localPath': file.path,
      'deleted': false,
      'syncState': 'Pending',
      'retryCount': 0,
    });

    for (var i = 0; i < automaticRecordRetryLimit; i++) {
      await expectLater(
        WindowsBackendBridge.flushDocumentPending(
          respectBackoff: false,
          send: (_) async => throw CentralCloudException(503, 'school_cloud', 'DOWN'),
        ),
        throwsA(isA<CentralCloudException>()),
      );
    }

    final capped = (await db.collection('_windows_document_outbox').doc('DOC-CAP-1').get()).data()!;
    expect(capped['retryCount'], automaticRecordRetryLimit);
    expect(capped['syncState'], 'needsAttention');
    expect(WindowsBackendBridge.documentSelfRepairDue(db.activeProfileId, 'DOC-CAP-1', capped), isTrue);

    await db.collection('_windows_document_outbox').doc('DOC-DEL-UNV').set({
      'documentId': 'DOC-DEL-UNV',
      'schoolId': school,
      'studentId': 'S2',
      'deleted': true,
      'syncState': 'needsAttention',
      'failureCategory': 'server',
      'failureCode': 'DELETE_ACK_UNVERIFIED',
      'documentRevision': 'rev-del-unv',
      'baseCloudRevision': '',
    });

    final healed = await WindowsBackendBridge.repairIdenticalDocumentConflicts(
      school,
      readCloud: (_) async => {
        'success': true,
        'schoolId': school,
        'pointRead': true,
        'syncProtocol': 2,
        'records': <String, dynamic>{},
      },
    );
    expect(healed, 2);
    expect((await db.collection('_windows_document_outbox').doc('DOC-DEL-UNV').get()).exists, isFalse);
    final reopened = (await db.collection('_windows_document_outbox').doc('DOC-CAP-1').get()).data()!;
    expect(reopened['syncState'], 'retry');
    expect(reopened['autoReopenCount'], 1);
  });

  test('WindowsPendingSchoolSync.repair detects encoded managed manifest revision changes', () async {
    final db = FirebaseFirestore.instance;
    const opId = 'repair-op-manifest-000001';
    final encodedId = base64Url.encode(utf8.encode('managed\nschool_notices')).replaceAll('=', '');

    await db.collection('_windows_sync_manifest').doc(encodedId).set({
      'collection': 'school_notices',
      'revision': 'cloud-head-v1',
    });
    await db.collection('_windows_firebase_outbox').doc('row-1').set({
      'schoolId': school,
      'collection': 'school_notices',
      'documentId': 'notice-1',
      'operation': 'set',
      'operationId': opId,
      'baseCloudRevision': 'rev-base-1',
      'data': {'schoolId': school, 'title': 'A'},
      'syncState': 'needsAttention',
      'failureCategory': 'timeout',
      'retryCount': 5,
    });

    await WindowsPendingSchoolSync.repair(
      profileId: db.activeProfileId,
      school: school,
      read: (_, __) async => {
        'success': true,
        'schoolId': school,
        'syncProtocol': 2,
        'pointRead': true,
        'records': <String, dynamic>{},
      },
    );

    final journalAfterFirst = (await db.collection('_windows_sync_status').doc('repair-$opId').get()).data()!;
    expect(journalAfterFirst['cloudManifestRevision'], 'cloud-head-v1');

    // Update encoded manifest revision: repair must detect the new head even within cooldown!
    await db.collection('_windows_sync_manifest').doc(encodedId).set({
      'collection': 'school_notices',
      'revision': 'cloud-head-v2',
    });
    var reads = 0;
    await WindowsPendingSchoolSync.repair(
      profileId: db.activeProfileId,
      school: school,
      read: (_, __) async {
        reads++;
        return {
          'success': true,
          'schoolId': school,
          'syncProtocol': 2,
          'pointRead': true,
          'records': <String, dynamic>{},
        };
      },
    );
    expect(reads, 1);
    final journalAfterSecond = (await db.collection('_windows_sync_status').doc('repair-$opId').get()).data()!;
    expect(journalAfterSecond['cloudManifestRevision'], 'cloud-head-v2');
  });

  test('resumeDocumentOutboxAfterReconnect supports explicit reviewedServerRetry safely', () async {
    final db = FirebaseFirestore.instance;
    final ref = db.collection('_windows_document_outbox').doc('DOC-SRV-1');
    final row = {
      'documentId': 'DOC-SRV-1',
      'schoolId': school,
      'documentRevision': 'rev-srv-1',
      'deleted': false,
      'syncState': 'needsAttention',
      'failureCategory': 'server',
      'retryCount': 5,
    };
    await ref.set(row);

    expect(
      await db.resumeDocumentOutboxAfterReconnect(ref, row, schoolId: school, retryAtMillis: 1000),
      isFalse,
    );
    expect(
      await db.resumeDocumentOutboxAfterReconnect(
        ref,
        row,
        schoolId: school,
        retryAtMillis: 1000,
        reviewedServerRetry: true,
      ),
      isTrue,
    );
    final updated = (await ref.get()).data()!;
    expect(updated['syncState'], 'retry');
    expect(updated['retryCount'], 0);
  });
}
