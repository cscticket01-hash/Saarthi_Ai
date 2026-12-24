import 'windows_sync_comparison.dart';
import '../sync/cloudflare_record_handoff.dart';
import 'windows_drive_delivery_queue.dart';
import '../shared/school_profile_policy.dart';
import '../shared/student_inventory_policy.dart';
import '../documents/document_processing_engine.dart';
import '../sync/school_qr_link.dart';
import '../id_card/id_card_engine.dart';
import '../shared/school_media_budgets.dart';

import 'package:crypto/crypto.dart' as crypto;

import 'dart:typed_data';

import '../document_pipeline.dart';
import 'windows_school_image_cache.dart';
import '../windows_connect/managed_school_session.dart';
import 'windows_school_map.dart';
import '../windows_connect/central_school_cloud.dart';
import '../windows_connect/managed_resumable_upload.dart';
import '../windows_connect/google_authorization.dart';

import 'dart:async';
import 'dart:convert';
import 'windows_sync_projection.dart';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../windows_local_firestore.dart';
import 'windows_exam_service.dart';
import 'windows_local_settings.dart';
import 'windows_local_storage.dart';
import 'windows_service_status.dart';
import 'windows_firebase_sync.dart';
import '../sync/school_backend_transport.dart';
import 'windows_sync_recovery.dart';
import '../sync/sync_recovery_policy.dart';

/// A document upload is admitted only for the same still-durable local
/// generation. A later save or delete owns its own operation and file bytes.
bool samePendingDocumentGeneration(
    Map original, Map current, String school) =>
  original['schoolId']==school && current['schoolId']==school &&
  original['documentRevision'] is String &&
  original['documentRevision']==current['documentRevision'] &&
  original['localPath']==current['localPath'] &&
  original['contentHash']==current['contentHash'] &&
  original['deleted']==current['deleted'] &&
  original['parentDeletionOperationId']==current['parentDeletionOperationId'] &&
  current['syncState']!='cloudAccepted' &&
  current['syncState']!='conflict' &&
  current['syncState']!='needsAttention';

/// Bounded concurrency is only for already durable, standalone student
/// scans with independent owners. Fee receipts, marksheets, ID publication,
/// deletes, replacements and unfinished parent identities retain their
/// established serialized provider + local CAS owners.
bool canParallelStageOriginalScan(
  Map row, String school, Iterable<Map<String,dynamic>> pendingRecords, {
  required bool documentStageSupported,
}) {
  if(!documentStageSupported ||
     row['schoolId']!=school ||
     row['syncState']!='Pending' && row['syncState']!='retry' ||
     row['deleted']!=false ||
     row['atomicBundleId']!=null ||
     row['priorDeletion']!=null ||
     row['priorCloudWrite']!=null ||
     row['parentDeletionOperationId']!=null ||
     row['scanQuotaVersion']!=1 ||
     row['baseCloudRevision']!='' ||
     row['baseCloudUploadedAt']!=null ||
     row['cloudTicketId']!=null ||
     row['documentKind']=='feeReceipt' ||
     row['documentKind']=='marksheet' ||
     row['documentKind']=='idCard' ||
     row['ownerRole']!='student' ||
     row['studentId'] is! String || (row['studentId'] as String).isEmpty ||
     row['personId'] is! String || (row['personId'] as String).isEmpty ||
     row['documentRevision'] is! String ||
     !RegExp(r'^[A-Za-z0-9_-]{16,100}$').hasMatch(row['documentRevision']) ||
     row['localPath'] is! String || (row['localPath'] as String).isEmpty ||
     row['contentHash'] is! String ||
     !RegExp(r'^[a-f0-9]{64}$').hasMatch(row['contentHash']))
    return false;
  for(final parent in pendingRecords) {
    if(parent['schoolId']!=school || parent['atomicBundleId']!=null ||
       {'school_config','school_settings'}.contains(parent['collection']))
      return false;
    if({'students_directory','teachers_directory'}.contains(parent['collection']) &&
       parent['documentId']==row['studentId'])
      return false;
    if(parent['collection']=='fee_payments' &&
       parent['data'] is Map &&
       (parent['data'] as Map)['studentId']==row['studentId'] &&
       parent['atomicBundleId']!=null)
      return false;
  }
  return true;
}

class WindowsBackendBridge {
  /// The exam editor is available even before a school connects its backend.
  /// Uses durable school-scoped storage and never labels a local save as cloud ACK.
  static Future<Map<String, dynamic>> localExamAction(
    Map<String, dynamic> body,
  ) async {
    final action = body['action']?.toString() ?? '';
    if (!const {
      'list_exam_center',
      'save_exam',
      'save_exam_result',
    }.contains(action)) {
      throw ArgumentError('Not an offline exam action');
    }
    await FirebaseFirestore.instance.ensureDurableSchoolRecords();
    return {
      ...await _handleLocal(action, body),
      'windowsLocalFallback': true,
      'sessionOnly': !await FirebaseFirestore.instance
          .localPersistenceEnabled(),
    };
  }

  WindowsBackendBridge._();

  /// Atomically commit the original payment and ledger. New Saves do not
  /// generate or queue a PDF; older explicitly supplied PDF receipts stay
  /// supported by their existing immutable document outbox.
  /// Only the existing sync owners may acknowledge the cloud generations.
  static Future<void> collectFeePayment({
    required String profileId,
    required String paymentId,
    required Map<String, dynamic> payment,
    required String ledgerId,
    required Map<String, dynamic> ledger,
    required double previousPaid,
    Uint8List? pdfBytes,
  }) => _documentWrite(() async {
    if (pdfBytes != null) SchoolMediaBudgets.enforcePdf('feeReceipt', pdfBytes);
    final db = FirebaseFirestore.instance;
    void scope() {
      if (db.activeProfileId != profileId)
        throw StateError('School changed. Reopen fees.');
    }

    scope();
    await db.ensureDurableSchoolRecords();
    scope();
    final school = db.activeProfileIdentity['schoolSyncId'];
    if (payment['schoolId'] != school ||
        payment['paymentId'] != paymentId ||
        (payment['receiptDocumentId'] != null &&
          payment['receiptDocumentId'] != 'FEE-$paymentId') ||
        (pdfBytes != null && payment['receiptDocumentId'] != 'FEE-$paymentId') ||
        payment['studentId'] is! String ||
        (payment['studentId'] as String).isEmpty)
      throw StateError('Receipt school or payment identity is invalid.');
    final amount = payment['installmentAmount'];
    final expected = payment['expectedAmount'];
    final total = payment['totalPaid'];
    bool exactPaise(num value) {
      final cents = value.toDouble() * 100;
      return cents.isFinite && (cents - cents.round()).abs() <= .000001;
    }
    final month = payment['month']?.toString() ?? '';
    final validMonth = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month);
    if (amount is! num ||
        !amount.isFinite ||
        amount <= 0 ||
        expected is! num ||
        !expected.isFinite ||
        expected <= 0 ||
        total is! num ||
        !total.isFinite ||
        !previousPaid.isFinite ||
        previousPaid < 0 ||
        !exactPaise(amount) || !exactPaise(expected) ||
        !exactPaise(total) || !exactPaise(previousPaid) ||
        !validMonth ||
        (total - previousPaid - amount).abs() > .001 ||
        total > expected ||
        ledger['totalPaid'] != total ||
        ledger['lastPaymentId'] != paymentId ||
        ledger['studentId'] != payment['studentId'] ||
        ledger['personId'] != payment['personId'] ||
        ledger['feeIdentity'] != payment['feeIdentity'] ||
        ledger['month'] != payment['month'] ||
        ledger['expectedAmount'] != expected ||
        ledger['balance'] != payment['balance'] ||
        (((payment['balance'] as num?)?.toDouble() ?? -1) - (expected - total)).abs() > .001)
      throw StateError('Payment totals are invalid.');
    final paymentRef = db.collection('fee_payments').doc(paymentId);
    final ledgerRef = db.collection('fee_ledger').doc(ledgerId);
    final existing = (await paymentRef.get()).data();
    final current = (await ledgerRef.get()).data();
    scope();
    if (existing != null) {
      if (!sameSavedRecord('fee_payments', existing, payment))
        throw StateError(
          'This payment ID already has different details. Original retained.',
        );
      return; // Same intent retry never creates another receipt or changes balances.
    }
    if (current != null && current.containsKey('totalPaid') &&
        current['totalPaid'] is! num) {
      throw StateError('Existing fee balance is invalid. Review history.');
    }
    final currentPaid = current?['totalPaid'] is num
        ? (current!['totalPaid'] as num).toDouble()
        : 0.0;
    final previousOwner = current?['personId']?.toString() ?? '';
    final paymentOwner = payment['personId']?.toString() ?? '';
    if (currentPaid != previousPaid ||
        current != null &&
            (previousOwner.isNotEmpty && previousOwner != paymentOwner &&
                 previousOwner != payment['studentId'] ||
                current['studentId'] != payment['studentId'] ||
                current['month'] != payment['month'] ||
                current['expectedAmount'] != expected ||
                (current['feeIdentity'] != null &&
                    current['feeIdentity'] != payment['feeIdentity'])))
      throw StateError(
        'Fee balance changed. Refresh and check history before collecting.',
      );
    final managed = pdfBytes != null &&
        (await CentralSchoolCloud.saved())['managed'] == true;
    scope();
    final batch = db.batch();
    batch.requireUnchanged(paymentRef, null);
    batch.requireUnchanged(ledgerRef, current);
    if (pdfBytes != null) await _saveLocalStudentDocument({
      'replaceDocumentId': 'FEE-$paymentId',
      'documentKind': 'feeReceipt',
      'studentId': payment['studentId'],
      'studentName': payment['studentName'],
      'studentClass': payment['class'],
      'rollNo': payment['rollNo'],
      'documentName': 'Fee receipt ${payment['receiptNo']}',
      'fileName': '${payment['receiptNo']}.pdf',
      'mimeType': 'application/pdf',
      'fileBase64': base64Encode(pdfBytes),
      'uploadedBy': payment['collectedBy'],
      '_queueCloud': managed,
    }, owningBatch: batch);
    scope();
    batch.set(paymentRef, payment);
    // The existing fee ledger belongs to this exact school. Retain the
    // original local batch; make its owner explicit for atomic Cloudflare CAS.
    batch.set(ledgerRef, {...ledger,'schoolId':school}, const SetOptions(merge: true));
    await batch.commit();
    // A callback failure cannot turn a committed financial intent into a failed save.
    try {
      onLocalDocumentCommitted?.call();
    } catch (_) {}
  });

  /// One original school-scoped Save for Exam Result + exact 150-KiB PDF.
  /// The existing record outbox and document outbox are committed in the same
  /// disk transaction. The ordinary Sync 3 owner publishes their atomic pair.
  static Future<Map<String,dynamic>> saveExamResultWithMarksheet({
    required String profileId,
    required Map<String,dynamic> result,
    required Uint8List pdfBytes,
  }) => _documentWrite(() async {
    SchoolMediaBudgets.verifyGeneratedPdf('marksheet',pdfBytes);
    final db=FirebaseFirestore.instance;
    void own() {
      if(db.activeProfileId!=profileId)
        throw StateError('School changed during original exam Save.');
    }
    own();
    await db.ensureDurableSchoolRecords();
    own();
    final school=db.activeProfileIdentity['schoolSyncId']?.toString()??'';
    final managed=await CentralSchoolCloud.saved();
    own();
    if(!const bool.fromEnvironment('SAARTHI_ATOMIC_BUNDLE_TEST')||
       managed['managed']!=true||managed['schoolId']!=school||
       !RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(school)||
       !await db.localPersistenceEnabled())
      throw StateError('Original exam bundle requires a durable TEST school.');
    final examId=result['examId']?.toString().trim()??'';
    final studentId=result['studentId']?.toString().trim()??'';
    final resultId='${examId}_$studentId';
    if(examId.isEmpty||studentId.isEmpty||resultId.length>200||
       examId.contains('/')||studentId.contains('/')||
       result['marks'] is! Map||(result['marks'] as Map).isEmpty)
      throw StateError('School exam result or subject marks are incomplete.');
    final student=(await db.collection('students_directory')
      .doc(studentId).get()).data();
    final exam=(await db.collection('exams').doc(examId).get()).data();
    own();
    if(student==null||exam==null||
       (student['schoolId']!=null&&student['schoolId']!=school)||
       (exam['schoolId']!=null&&exam['schoolId']!=school)||
       student['deleted']==true||student['_syncDeleted']==true||
       student['mobileStableId'] is! String||
       (student['mobileStableId'] as String).isEmpty||
       exam['examId']!=examId)
      throw StateError('Exam or student does not belong to active school.');
    final stablePerson=student['mobileStableId'] as String;
    final recordRef=db.collection('exam_center_results').doc(resultId);
    final old=(await recordRef.get()).data();
    own();
    if(old!=null && old['schoolId']!=school)
      throw StateError('Another school owns this exam result.');
    final docId='SHEET-${crypto.sha256.convert(
      utf8.encode(jsonEncode([school,examId,studentId]))).toString().substring(0,32)}';
    if(old?['marksheetDocumentId']==docId&&
       old?['personId']==stablePerson&&
       old?['result']==result['result']&&
       jsonEncode(old?['marks'])==jsonEncode(result['marks'])) {
      final existing=(await db.collection('_local_student_documents')
        .doc(docId).get()).data();
      own();
      if(existing!=null&&existing['documentKind']=='marksheet'&&
         existing['examResultId']==resultId&&
         existing['contentHash'] is String)
        return {'success':true,'examResultId':resultId,
          'marksheetDocumentId':docId,'unchanged':true};
    }
    final data=<String,dynamic>{
      ...result,'schoolId':school,'examId':examId,
      'studentId':studentId,'personId':stablePerson,
      'marksheetDocumentId':docId,
      'academicSession':result['academicSession']??exam['academicSession'],
      'examName':result['examName']??exam['examName'],
      'timestamp':result['timestamp']??DateTime.now().millisecondsSinceEpoch,
    }..remove('action')..remove('pdfBase64');
    final batch=db.batch();
    batch.requireUnchanged(recordRef,old);
    await _saveLocalStudentDocument({
      '_queueCloud':true,'replaceDocumentId':docId,
      'documentKind':'marksheet','examId':examId,'examResultId':resultId,
      'studentId':studentId,'studentName':result['studentName']??student['name'],
      'studentClass':result['studentClass']??student['class'],
      'rollNo':result['rollNo']??student['rollNo'],
      'documentName':'Marksheet ${exam['examName']??examId}',
      'fileName':'Marksheet-$examId.pdf',
      'mimeType':'application/pdf',
      'fileBase64':base64Encode(pdfBytes),
      'uploadedBy':'Exam Center',
    },owningBatch:batch);
    own();
    batch.set(recordRef,data,const SetOptions(merge:true));
    await batch.commit();
    try{onLocalDocumentCommitted?.call();}catch(_){}
    return {'success':true,'examResultId':resultId,
      'marksheetDocumentId':docId,'cloudSyncPending':true};
  });

  // Response's default Latin-1 encoder rejects multilingual JSON metadata.
  static http.Response _jsonResponse(
    String body,
    int status, {
    Map<String, String>? headers,
  }) => http.Response.bytes(
    utf8.encode(body),
    status,
    headers: {...?headers, 'content-type': 'application/json; charset=utf-8'},
  );

  static String? normalizedDocumentPath(dynamic value) {
    if (value is! String) return null;
    final path = value.trim();
    if (path.isEmpty || path.startsWith('{') || path.startsWith('[') ||
        RegExp(r'[\x00-\x1f]').hasMatch(path) ||
        RegExp(r'[\uD800-\uDFFF]', unicode: true).hasMatch(path) ||
        RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(path)) return null;
    if (Platform.isWindows) {
      if (!RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path) &&
          !RegExp(r'^\\\\[^\\/]+[\\/][^\\/]+[\\/]').hasMatch(path)) return null;
      if (RegExp(r'[<>"|?*]').hasMatch(path.substring(2)) ||
          path.substring(2).contains(':')) return null;
    } else if (!path.startsWith('/')) {
      return null;
    }
    return File(path).absolute.path;
  }

  static Future<void> _documentTail = Future<void>.value();
  static bool _documentDraining = false;
  static Future<T> _documentWrite<T>(Future<T> Function() action) {
    final next = _documentTail.then((_) => action());
    _documentTail = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return next;
  }

  static Future<void> changeLocalStorageLocation(String path) => _documentWrite(
    () => FirebaseFirestore.instance.changeLocalStorageLocation(path),
  );

  /// Lazy authenticated asset restore. Stable revision/hash filename avoids
  /// repeatedly downloading unchanged files; originals on this PC remain intact.
  static final Map<String, Future<Uint8List>> _documentRestores = {};
  static Future<Uint8List> documentBytes(
    Map<String, dynamic> document, {
    bool preferOptimized = false,
    Future<Map<String, dynamic>> Function(String school, String fileId)? fetch,
  }) async {
    final profile = FirebaseFirestore.instance.activeProfileId;
    final key = jsonEncode([
      profile,
      document['schoolId'],
      document['fileId'],
      document['fileUrl'],
      document['documentRevision'],
      document['uploadedAt'],
      document['contentHash'],
      document['originalPath'],
      document['localPath'],
      document['optimizedPath'],
      preferOptimized,
    ]);
    final existing = _documentRestores[key];
    if (existing != null) return existing;
    final pending = _restoreDocumentBytes(document, fetch: fetch, preferOptimized: preferOptimized);
    _documentRestores[key] = pending;
    try {
      return await pending;
    } finally {
      if (identical(_documentRestores[key], pending))
        _documentRestores.remove(key);
    }
  }

  static Future<Uint8List> _restoreDocumentBytes(
    Map<String, dynamic> document, {
    required bool preferOptimized,
    Future<Map<String, dynamic>> Function(String school, String fileId)? fetch,
  }) async {
    final db = FirebaseFirestore.instance,
        origin = FirebaseFirestore.instance.activeProfileId;
    final saved = await CentralSchoolCloud.saved(),
        school = saved['schoolId']?.toString() ?? db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
    void own() {
      if (db.activeProfileId != origin ||
          (db.activeProfileIdentity['schoolSyncId']?.toString() ?? '') != school ||
          (document['schoolId']?.toString() ?? '') != school)
        throw StateError('Foreign school document blocked.');
    }

    own();
    if (!await db.localPersistenceEnabled())
      throw StateError('Verified local school context required.');
    final root = await WindowsLocalStorage.localFilesDirectory();
    final schoolRoot = Directory(
      '${root.path}${Platform.pathSeparator}${_safeFileName(origin)}',
    );
    final sources = preferOptimized
        ? [document['optimizedPath'],
           // Old generations may use localPath for the exact optimized bytes.
           if (document['optimizedPath'] == null) document['localPath']]
        : [document['originalPath'], document['localPath']];
    for (final source in sources) {
      final local = normalizedDocumentPath(source);
      if (local == null) continue;
      try {
        if (!await File(local).exists()) continue;
        final canonical = await File(local).resolveSymbolicLinks(),
            safeRoot = await schoolRoot.resolveSymbolicLinks();
        // A legacy/other-PC path is metadata, not permission to read that file.
        // Recover via the authenticated own-school cloud file instead.
        if (!canonical.startsWith('$safeRoot${Platform.pathSeparator}')) continue;
        own();
        final bytes = await File(canonical).readAsBytes();
        own();
        if ({'feeReceipt','marksheet'}.contains(document['documentKind']) &&
            document['contentHash'] != crypto.sha256.convert(bytes).toString())
          throw StateError('Original school PDF hash mismatch. File retained for review.');
        if (preferOptimized && document['contentHash'] is String &&
            document['contentHash'] != crypto.sha256.convert(bytes).toString()) {
          continue; // Do not display a mismatched or uncropped generation.
        }
        if (bytes.isNotEmpty) return bytes;
      } on FileSystemException { /* Retain the path; try authenticated restore. */ }
    }
    // Prefer the exact SHA-verified cloud-staged PDF of a published atomic
    // Person/Card bundle, even when the Google Drive file is not accessible
    // yet. Only the authenticated school broker can authorize these bytes.
    // Old/legacy documents continue using the existing verified Drive path.
    final bundleId=document['bundleId'],bundleMedia=document['bundleMedia'];
    final atomicPdfKind=document['documentKind']=='marksheet'?'marksheet':'idCard';
    final atomicPdfLimit=atomicPdfKind=='marksheet'?150*1024:85*1024;
    if(bundleId is String &&
        RegExp(r'^[A-Za-z0-9_-]{16,100}$').hasMatch(bundleId) &&
        bundleMedia is List) {
      final matches=bundleMedia.whereType<Map>().where((part)=>
        part['kind']==atomicPdfKind && part['id'] is String &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(part['id'] as String) &&
        part['sha256'] is String &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(part['sha256'] as String) &&
        part['sizeBytes'] is int &&
        (part['sizeBytes'] as int)>0 && (part['sizeBytes'] as int)<=atomicPdfLimit
      ).toList();
      if(matches.length==1) {
        final media=matches.single;
        try {
          final result=await ManagedSchoolSession.callForSchool(school,
            'managed/live/bundle-media',{'liveProtocol':1,'bundleId':bundleId,
              'kind':atomicPdfKind,'id':media['id']});
          own();
          if(result['success']==true && result['schoolId']==school &&
              result['bundleProtocol']==1 && result['bundleId']==bundleId &&
              result['id']==media['id'] &&
              result['mime']=='application/pdf' &&
              result['sha256']==media['sha256'] &&
              result['sizeBytes']==media['sizeBytes'] &&
              result['base64'] is String) {
            final cloud=Uint8List.fromList(base64Decode(result['base64'] as String));
            if(cloud.length==media['sizeBytes'] &&
                crypto.sha256.convert(cloud).toString()==media['sha256'] &&
                (document['contentHash']==null ||
                 document['contentHash']==media['sha256'])) {
              own(); return cloud;
            }
          }
        } catch (_) {
          own();
          // Signed staging is optional during staged rollout/after 24h.
          // Drive fallback below still checks the original document hash.
        }
      }
    }
    final id =
        document['fileId']?.toString() ??
        schoolDriveFileIdForDocument(document['fileUrl']?.toString() ?? '');
    if (!RegExp(r'^[A-Za-z0-9_-]{1,200}$').hasMatch(id))
      throw StateError('Document cloud file is not available yet.');
    final key = crypto.sha256
        .convert(
          utf8.encode(
            '$school:$id:${document['documentRevision'] ?? document['uploadedAt']}',
          ),
        )
        .toString();
    final directory = Directory(
      '${root.path}${Platform.pathSeparator}${_safeFileName(origin)}${Platform.pathSeparator}restored_documents',
    );
    final cached = File('${directory.path}${Platform.pathSeparator}$key');
    if (await cached.exists()) {
      own();
      final bytes = await cached.readAsBytes();
      final hash = document['contentHash'];
      if (bytes.isNotEmpty &&
          bytes.length <= 20 * 1024 * 1024 &&
          (hash is! String ||
              crypto.sha256.convert(bytes).toString() == hash)) {
        own();
        return bytes;
      }
      // Retain a corrupt cache for diagnosis; replace it only after a valid download.
    }
    final result =
        await (fetch ??
            ((s, id) => ManagedSchoolSession.callForSchool(
              s,
              'managed/file/read',
              {'fileId': id},
            )))(school, id);
    own();
    if (result['success'] != true ||
        result['schoolId'] != school ||
        result['base64'] is! String)
      throw StateError('School document restore failed.');
    final bytes = Uint8List.fromList(base64Decode(result['base64']));
    if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024)
      throw StateError('Invalid restored document size.');
    if (document['contentHash'] is String &&
        crypto.sha256.convert(bytes).toString() != document['contentHash'])
      throw StateError('Document hash mismatch.');
    await directory.create(recursive: true);
    own();
    final pending = File('${cached.path}.pending');
    await pending.writeAsBytes(bytes, flush: true);
    own();
    await pending.rename(cached.path);
    own();
    return bytes;
  }

  static String schoolDriveFileIdForDocument(String source) {
    final uri = Uri.tryParse(source);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'drive.google.com' ||
        uri.userInfo.isNotEmpty)
      return '';
    return RegExp(
          r'^/file/d/([A-Za-z0-9_-]{1,200})/view$',
        ).firstMatch(uri.path)?.group(1) ??
        '';
  }

  /// Read-only proof from the owner-managed immutable local generation.
  static Future<Map<String, dynamic>> documentReviewPayload(
    String id,
    Map<String, dynamic> record,
  ) async {
    final db = FirebaseFirestore.instance,
        origin = FirebaseFirestore.instance.activeProfileId;
    if (record['schoolId'] != db.activeProfileIdentity['schoolSyncId'] ||
        record['deleted'] == true) {
      throw StateError(
        'Live same-school document required. Original retained.',
      );
    }
    final path = (record['optimizedPath'] ?? record['localPath'])?.toString() ?? '';
    if (path.isEmpty) throw StateError('Pending document file is missing.');
    final bytes = await File(path).readAsBytes();
    if (db.activeProfileId != origin)
      throw StateError('School changed. Reopen review.');
    return {
      ...record,
      'documentId': id,
      'action': 'upload_student_document',
      'contentHash': crypto.sha256.convert(bytes).toString(),
      'fileName': record['optimizedFileName'] ?? record['fileName'],
      'mimeType': record['optimizedMimeType'] ?? record['mimeType'],
    };
  }

  /// Explicit administrator readback resolution. Never uploads or changes cloud files.
  static Future<void> recordVerifiedDocumentReview(
    String id,
    Map<String, dynamic> expected, {
    Future<Map<String,dynamic>> Function()? readCloud,
  }
  ) async {
    final db = FirebaseFirestore.instance,
        origin = FirebaseFirestore.instance.activeProfileId;
    final payload = await documentReviewPayload(id, expected);
    final reply = await (readCloud?.call() ?? ManagedSchoolSession.callForSchool(
      expected['schoolId'] as String,
      'managed/records',
      {'operation': 'read', 'collection': 'documents', 'syncProtocol': 2},
    ));
    if (reply['syncProtocol'] != 2) throw const MissingSyncAcknowledgement();
    final cloud = (reply['records'] as Map?)?[id];
    final result = documentAcknowledgementFromReadback(payload, reply);
    if (!verifiedDocumentAcknowledgement(payload, result))
      throw const MissingSyncAcknowledgement();
    await _documentWrite(() async {
      if (db.activeProfileId != origin) throw StateError('School changed. Reopen review.');
      final queueRef = db.collection('_windows_document_outbox').doc(id);
      final current = (await queueRef.get()).data();
      if (current == null || syncPayloadHash(current) != syncPayloadHash(expected)) {
        throw StateError('Pending generation changed. Verify again.');
      }
      final freshPayload = await documentReviewPayload(id,current);
      if (!identicalDocumentPayload(freshPayload,cloud as Map)) throw const MissingSyncAcknowledgement();
      final localRef = db.collection('_local_student_documents').doc(id);
      final local = (await localRef.get()).data();
      if (local?['documentRevision'] != expected['documentRevision'] || local?['localPath'] != expected['localPath']) {
        throw StateError('Local generation changed. Verify again.');
      }
      final key = 'document-$id-${expected['documentRevision']}';
      final batch = db.batch();
      batch.set(db.collection('_windows_sync_conflict_history').doc(key), {
        ...expected,
        'verifiedCloud': cloud,
        'resolution': 'identical authenticated readback',
      });
      batch.set(db.collection('_windows_sync_receipts').doc(key), {
        'schoolId': expected['schoolId'],
        'operationId': expected['documentRevision'],
        'documentId': id,
        'collection': 'documents',
        'recordRevision': cloud['_syncRevision'],
        'contentHash': freshPayload['contentHash'],
        'verification': 'authenticated readback',
        'acknowledgedAt': DateTime.now().millisecondsSinceEpoch,
      });
      batch.set(localRef, {
        'syncState': 'Synced',
        'cloudFileUrl': cloud['fileUrl'],
        'cloudRevision': cloud['documentRevision'],
        'cloudUploadedAt': cloud['uploadedAt'],
      }, SetOptions(merge: true));
      batch.delete(
        queueRef,
      ); // Exact owner-locked acknowledged row only; original file retained.
      await batch.commit();
    });
  }

  static final Map<String,DateTime> _documentRepairChecks={};
  /// Regenerate derived ID output only after its owner has verified current
  /// source inputs against authenticated cloud records. Never applies to PDFs
  /// uploaded by a user or to financial receipts. All previous files survive.
  static Future<void> regenerateVerifiedIdConflict({
    required String id,required Map<String,dynamic> expected,
    required Map<String,dynamic> cloud,required Map<String,dynamic> person,
    required String qr,required String inputRevision,required Uint8List bytes,
    required List<DocumentSnapshot> dependencies,
  }) async {
    final db=FirebaseFirestore.instance,origin=db.activeProfileId;
    final school=expected['schoolId'];
    final link=SchoolLink.parse(qr);
    if(expected['documentKind']!='idCard' || expected['inventoryCategory']!='generatedIdCard' ||
      expected['syncState']!='conflict' || expected['deleted']==true ||
      school!=db.activeProfileIdentity['schoolSyncId'] || !link.managed || link.schoolId!=school ||
      link.role!=expected['ownerRole'] || link.personId!=expected['studentId'] ||
      person['mobileLinkToken']!=link.linkToken ||
      (person['mobileStableId']??link.personId)!=expected['personId'] ||
      cloud['schoolId']!=school || cloud['id']!=id || cloud['_syncDeleted']==true ||
      cloud['documentKind']!='idCard' || cloud['ownerRole']!=expected['ownerRole'] ||
      cloud['studentId']!=expected['studentId'] || cloud['personId']!=expected['personId'] ||
      cloud['_syncRevision'] is! String || cloud['_syncRevision'].isEmpty ||
      cloud['documentRevision'] is! String || cloud['documentRevision'].isEmpty ||
      dependencies.length!=3 || !RegExp(r'^[a-f0-9]{64}$').hasMatch(inputRevision) ||
      bytes.isEmpty || bytes.length>20*1024*1024 || !await db.localPersistenceEnabled())
      throw StateError('Verified current ID source and ownership required.');
    final paths=dependencies.map((s)=>'${s.reference.collectionPath}/${s.id}').toSet();
    final sources={
      '${link.role=='student'?'students_directory':'teachers_directory'}/${link.personId}',
      'school_config/school_profile_cache','school_settings/document_templates'};
    if(paths.length!=3 || !paths.containsAll(sources) ||
      dependencies.any((s)=>s.reference.originProfile!=origin))
      throw StateError('Current school ID source dependencies required.');
    final proof=await documentReviewPayload(id,expected);
    await IdCardEngine.verifyExport(bytes,qr);
    await _documentWrite(() async {
      if(db.activeProfileId!=origin)throw StateError('School changed during ID repair.');
      final queue=db.collection('_windows_document_outbox').doc(id);
      final local=db.collection('_local_student_documents').doc(id);
      final current=(await queue.get()).data(),previous=(await local.get()).data();
      if(current==null || syncPayloadHash(current)!=syncPayloadHash(expected) ||
        previous?['documentRevision']!=expected['documentRevision'] ||
        previous?['localPath']!=expected['localPath'] ||
        (await documentReviewPayload(id,current))['contentHash']!=proof['contentHash'])
        throw StateError('ID generation changed during repair.');
      final batch=db.batch();
      final result=await _saveLocalStudentDocument({
        '_queueCloud':true,'replaceDocumentId':id,'studentId':expected['studentId'],
        'studentName':person['name'],'studentClass':person['class'],'rollNo':person['rollNo'],
        'documentKind':'idCard','ownerRole':expected['ownerRole'],'personId':expected['personId'],
        'inputRevision':inputRevision,'qr':qr,'documentName':'School ID card • Front & back',
        'fileName':'$id.pdf','mimeType':'application/pdf','fileBase64':base64Encode(bytes),
      },owningBatch:batch);
      final replacement=Map<String,dynamic>.from(result['document'] as Map)
        ..addAll({'baseCloudRevision':cloud['documentRevision'],
          'baseCloudUploadedAt':cloud['uploadedAt'],'cloudRevision':cloud['documentRevision'],
          'reviewedRecordRevision':cloud['_syncRevision'],'syncState':'Pending',
          'retryCount':0,'retryAtMillis':0,'contentHash':crypto.sha256.convert(bytes).toString()});
      final disk=File(replacement['localPath'] as String);
      if((await crypto.sha256.bind(disk.openRead()).first).toString()!=replacement['contentHash'])
        throw StateError('Regenerated ID disk verification failed.');
      await db.commitRegeneratedIdConflict(id:id,expected:expected,remote:cloud,
        selected:replacement,localHash:proof['contentHash'] as String,sources:dependencies);
    });
    onLocalDocumentCommitted?.call();
  }

  // Deletion has no local PDF to compare. A point read can authorize one
  // version-pinned retry, never a receipt or deletion of a replacement.
  static bool cleanupMatches(Map item, Map cloud) {
    final revision=cloud['documentRevision'];
    final base=item['baseCloudRevision'];
    if(item['deleted']!=true || item['schoolId']!=cloud['schoolId'] ||
       item['documentId']!=cloud['id'] || cloud['_syncRevision'] is! String ||
       cloud['_syncRevision']=='' || base is! String ||
       cloud['documentId']!=null && cloud['documentId']!=item['documentId'] ||
       cloud['_syncDeletedOwner']!=null && cloud['_syncDeletedOwner']!=item['personId'])return false;
    if(cloud['_syncDeleted']==true) {
      return revision==base || revision==null && (base.isEmpty ||
          (cloud['_syncRevision'] as String).startsWith('live-') &&
          cloud['_syncOperationId'] is String && cloud['_syncOperationId']!='');
    }
    if(cloud['deleted']==true || cloud['_syncRecreatesDeletedRevision']!=null ||
       cloud['_syncRecreatesDeletedOperationId']!=null ||
       revision is! String || revision.isEmpty ||
       (item['parentDeletionOperationId']==null
          ? revision!=item['documentRevision']
          : item['ownerDeleteBaselineVerified']!=true || revision!=base ||
            item['personId'] is! String || item['personId']=='') ||
       base.isNotEmpty && base!=revision ||
       item['studentId'] is! String || item['studentId']=='' ||
       item['studentId']!=cloud['studentId'] || item['personId']!=cloud['personId'] ||
       item['ownerRole']!=cloud['ownerRole'] || item['documentKind']!=cloud['documentKind'] ||
       item['contentHash']!=cloud['contentHash'] ||
       !RegExp(r'^[0-9a-f]{64}$').hasMatch(item['contentHash']?.toString()??''))return false;
    return true;
  }

  static bool _isAckUnverifiedCleanup(Map item) =>
      item['deleted'] == true &&
      (item['syncState'] == 'retry' || item['syncState'] == 'needsAttention') &&
      const {
        'ACK_UNVERIFIED',
        'DELETE_ACK_UNVERIFIED',
        'DRIVE_ACK_UNVERIFIED',
      }.contains(item['failureCode']);

  static Future<bool> reconcileDocumentCleanup(String id, Map<String,dynamic> item,{
    required Future<Map<String,dynamic>> Function() readCloud,
    Map<String,dynamic>? keepReviewedCloud,
    bool Function()? canAdmit,
  }) async {
    final db=FirebaseFirestore.instance,origin=db.activeProfileId,school=item['schoolId'];
    bool current()=>db.activeProfileId==origin && db.activeProfileIdentity['schoolSyncId']==school &&
        db.activeProfileIdentity['blocked']!=true && canAdmit?.call()!=false;
    final ackUnverified=_isAckUnverifiedCleanup(item);
    if(!current() || school is! String || school.isEmpty || item['documentId']!=id ||
        (item['syncState']!='conflict' && !ackUnverified)||item['deleted']!=true||
        item['studentId'] is! String || item['studentId']=='' ||
        item['atomicBundleId']!=null||(item['cloudTicketId']!=null && !ackUnverified)||
        item['documentRevision'] is! String||item['documentRevision']==''||
        (keepReviewedCloud==null && item['cleanupAttemptVersion']==2))return false;
    if(item['parentDeletionOperationId']!=null && item['ownerDeleteBaselineVerified']!=true)return false;
    final reply=await readCloud();
    final rows=reply['records'];
    if(!current() || reply['success']!=true || reply['schoolId']!=school ||
        reply['pointRead']!=true || reply['syncProtocol']!=2 ||
        reply['partial']==true || reply['partialRecords']==true || reply['unchanged']==true ||
        reply['missingRecords']!=null && (reply['missingRecords'] is! List ||
        (reply['missingRecords'] as List).isNotEmpty) || rows is! Map)return false;
    if(ackUnverified && keepReviewedCloud==null && rows.isEmpty &&
        (item['cloudRevision']==null || item['cloudRevision']=='')) {
      _documentRepairChecks['$origin:$id:${item['documentRevision']}']=DateTime.now();
      var removed=false;
      await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() async {
        final queue=db.collection('_windows_document_outbox').doc(id);
        final cur=(await queue.get()).data();
        if(cur!=null && current() && cur['documentRevision']==item['documentRevision'] &&
            cur['deleted']==true && _isAckUnverifiedCleanup(cur)) {
          final batch=db.batch();
          batch.delete(queue);
          batch.set(db.collection('_windows_sync_receipts').doc('doc_cleanup_${id}_${item['documentRevision']}'), {
            'schoolId':school,'collection':'documents','documentId':id,'operation':'delete',
            'outcome':'verified_cloud_absent_reconciled','verifiedAt':DateTime.now().millisecondsSinceEpoch,
          }, const SetOptions(merge:true));
          await batch.commit();
          removed=true;
        }
      });
      return removed;
    }
    if(rows.length!=1 || rows[id] is! Map)return false;
    final cloud=<String,dynamic>{'id':id,...Map<String,dynamic>.from(rows[id] as Map)};
    if(ackUnverified && keepReviewedCloud==null && cloud['schoolId']==school &&
        cloud['_syncDeleted']==true &&
        (cloud['documentRevision']==null || cloud['documentRevision']=='') &&
        (item['cloudRevision']==null || item['cloudRevision']=='')) {
      _documentRepairChecks['$origin:$id:${item['documentRevision']}']=DateTime.now();
      var removed=false;
      await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() async {
        final queue=db.collection('_windows_document_outbox').doc(id);
        final cur=(await queue.get()).data();
        if(cur!=null && current() && cur['documentRevision']==item['documentRevision'] &&
            cur['deleted']==true && _isAckUnverifiedCleanup(cur)) {
          final batch=db.batch();
          batch.delete(queue);
          batch.set(db.collection('_windows_sync_receipts').doc('doc_cleanup_${id}_${item['documentRevision']}'), {
            'schoolId':school,'collection':'documents','documentId':id,'operation':'delete',
            'outcome':'verified_cloud_deleted_reconciled','verifiedAt':DateTime.now().millisecondsSinceEpoch,
          }, const SetOptions(merge:true));
          await batch.commit();
          removed=true;
        }
      });
      return removed;
    }
    if(cloud['schoolId']!=school || cloud['id']!=id ||
        cloud['documentId']!=null && cloud['documentId']!=id ||
        cloud['_syncRevision'] is! String || cloud['_syncRevision']=='')return false;
    final keep=keepReviewedCloud!=null;
    if(keepReviewedCloud!=null){
      if(item['parentDeletionOperationId']!=null || cloud['_syncDeleted']==true ||
          cloud['deleted']==true || cloud['studentId']!=item['studentId'] ||
          cloud['documentKind']!=item['documentKind'] ||
          cloud['fileUrl'] is! String || Uri.tryParse(cloud['fileUrl'])?.scheme!='https' ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(cloud['contentHash']?.toString()??'') ||
          cloud['personId']!=item['personId'] || cloud['ownerRole']!=item['ownerRole'] ||
          cloud['documentRevision'] is! String || cloud['documentRevision']=='' ||
          keepReviewedCloud['_syncRevision']!=cloud['_syncRevision'] ||
          !sameSavedRecord('documents',keepReviewedCloud,cloud))return false;
    }else if(!cleanupMatches(item,cloud) ||
        cloud['_syncDeleted']==true && cloud['documentRevision']==null &&
        item['baseCloudRevision']!='' &&
        (reply['liveProtocol']!=1 || reply['recordAuthority']!='cloudflare-live'))return false;
    return _documentWrite<bool>(() async {
      if(!current())return false;
      final queue=db.collection('_windows_document_outbox').doc(id);
      final local=db.collection('_local_student_documents').doc(id);
      final saved=(await local.get()).data();
      if(!current() || saved==null || saved['deleted']!=true || saved['schoolId']!=school ||
         saved['documentRevision']!=item['documentRevision'] ||
         saved['parentDeletionOperationId']!=item['parentDeletionOperationId'] ||
         saved['personId']!=item['personId'] || saved['ownerRole']!=item['ownerRole'] ||
         saved['documentKind']!=item['documentKind'] || saved['contentHash']!=item['contentHash'] ||
         saved['studentId']!=item['studentId'] || saved['localPath']!=item['localPath'])return false;
      final audit=db.collection('_windows_sync_conflict_history')
          .doc('cleanup-v2-${keep?'keep':'retry'}-${documentDeleteOperationId(id,item)}');
      final batch=db.batch();
      batch.requireUnchanged(queue,item);
      batch.requireUnchanged(local,saved);
      batch.requireUnchanged(audit,null);
      batch.set(audit,{'schoolId':school,'original':item,'verifiedCloud':cloud,
        'resolution':keep?'cancel cleanup and keep reviewed cloud document':'retry exact cleanup, awaiting ACK',
        'at':Timestamp.now()});
      if(keep){
        batch.delete(queue);
        // Restore the remote listing only. Never trust a remote local file path.
        batch.set(local,<String,dynamic>{
          for(final key in const ['schoolId','studentId','personId','ownerRole','documentKind',
              'documentName','fileName','mimeType','uploadedAt','contentHash','documentRevision',
              'inputRevision','fileId','fileUrl','sizeBytes','studentName','studentClass','rollNo'])
            if(cloud[key]!=null)key:cloud[key],
          'documentId':id,'deleted':false,'syncState':'Synced',
          'cloudFileUrl':cloud['fileUrl'],'cloudRevision':cloud['documentRevision'],
          'cloudUploadedAt':cloud['uploadedAt'],'reviewHistoryId':audit.id,
        });
      }else{
        final change={'reviewedRecordRevision':cloud['_syncRevision'],
          'cleanupRetryRevision':cloud['_syncRevision'],'cleanupAttemptVersion':2,'syncState':'Pending',
          'baseCloudRevision':cloud['documentRevision']??item['baseCloudRevision'],'retryCount':0};
        // Ordinary Save intentionally retains conflict state. Update just
        // the reviewed fields under the queue + local + audit CAS above.
        batch.update(queue,{...change,'lastError':FieldValue.delete(),
          'retryAtMillis':FieldValue.delete(),'failureCategory':FieldValue.delete(),
          'failureCode':FieldValue.delete()});
        batch.set(local,change,SetOptions(merge:true));
      }
      await batch.commit();
      return true;
    });
  }

  static bool cleanupDue(String profile,String id,Map row) {
    final ackUnverified=_isAckUnverifiedCleanup(row);
    if(row['deleted']!=true || (row['syncState']!='conflict' && !ackUnverified) ||
        row['cleanupAttemptVersion']==2 || (row['cloudTicketId']!=null && !ackUnverified) ||
        row['atomicBundleId']!=null)return false;
    final last=_documentRepairChecks['$profile:$id:${row['documentRevision']}'];
    return last==null || DateTime.now().difference(last)>=const Duration(minutes:5);
  }

  static bool documentSelfRepairDue(String profile, String id, Map row) {
    if (cleanupDue(profile, id, row)) return true;
    if (row['deleted'] == true ||
        row['syncState'] != 'needsAttention' ||
        !const {'networkPath', 'timeout', 'server'}.contains(row['failureCategory']) ||
        row['atomicBundleId'] != null ||
        row['cloudTicketId'] != null ||
        (row['autoReopenCount'] as num? ?? 0) >= 2) {
      return false;
    }
    final last = _documentRepairChecks['$profile:$id:${row['documentRevision']}'];
    return last == null || DateTime.now().difference(last) >= const Duration(minutes: 5);
  }

  static Future<int> repairIdenticalDocumentConflicts(String school,{
    Future<Map<String,dynamic>> Function(String)? readCloud,
    bool Function()? canAdmit,
  }) async {
    final db=FirebaseFirestore.instance,origin=db.activeProfileId;
    if(db.activeProfileIdentity['schoolSyncId']!=school)return 0;
    final rows=await db.collection('_windows_document_outbox').get();
    var checked=0,repaired=0;
    for(final row in rows.docs){
      if(checked>=3 || canAdmit?.call()==false || db.activeProfileId!=origin)break;
      final value=row.data();
      final ackUnverified=_isAckUnverifiedCleanup(value);
      final recoverableTransientUpload = value['deleted'] != true &&
          value['syncState'] == 'needsAttention' &&
          const {'networkPath', 'timeout', 'server'}.contains(value['failureCategory']) &&
          value['atomicBundleId'] == null &&
          value['cloudTicketId'] == null &&
          (value['autoReopenCount'] as num? ?? 0) < 2;
      if(value['schoolId']!=school ||
         (value['syncState']!='conflict' && !ackUnverified && !recoverableTransientUpload))continue;
      if(value['deleted']==true && !cleanupDue(origin,row.id,value))continue;
      final key='$origin:${row.id}:${value['documentRevision']}';
      final prior=_documentRepairChecks[key],now=DateTime.now();
      if(prior!=null && now.difference(prior)<const Duration(minutes:5))continue;
      if(_documentRepairChecks.length>=128)_documentRepairChecks.remove(_documentRepairChecks.keys.first);
      _documentRepairChecks[key]=now;checked++;
      try{
        if(value['deleted']==true){
          if(await reconcileDocumentCleanup(row.id,value,canAdmit:canAdmit,
              readCloud:()=>readCloud?.call(row.id) ?? readManagedDocument(school,row.id)))repaired++;
          continue;
        }
        try {
          await recordVerifiedDocumentReview(row.id,value,
            readCloud:()=>readCloud?.call(row.id) ?? readManagedDocument(school,row.id));
          repaired++;
        } on MissingSyncAcknowledgement {
          if (!recoverableTransientUpload) rethrow;
          final reply = await (readCloud?.call(row.id) ?? readManagedDocument(school, row.id));
          if (reply['success'] != true || reply['schoolId'] != school ||
              reply['pointRead'] != true || reply['syncProtocol'] != 2 ||
              reply['partial'] == true || reply['partialRecords'] == true) continue;
          final records = reply['records'];
          if (records is! Map) continue;
          final cloud = records[row.id];
          final base = value['baseCloudRevision']?.toString() ?? '';
          final safeToReopen = records.isEmpty && base.isEmpty ||
              cloud is Map &&
              cloud['schoolId'] == school &&
              cloud['_syncDeleted'] != true &&
              cloud['documentRevision'] == base;
          if (!safeToReopen) continue;
          final reopened = await _documentWrite<bool>(() async {
            if (db.activeProfileId != origin) return false;
            final current = (await row.reference.get()).data();
            if (current == null || syncPayloadHash(current) != syncPayloadHash(value)) return false;
            return db.resumeDocumentOutboxAfterReconnect(
              row.reference,
              current,
              schoolId: school,
              retryAtMillis: DateTime.now().millisecondsSinceEpoch,
              reviewedServerRetry: current['failureCategory'] == 'server',
              trackAutoReopen: true,
            );
          });
          if (reopened) repaired++;
        }
      }catch(_){/* No proof of identical durable content: retain the conflict. */}
    }
    return repaired;
  }

  /// Explicit same-school owner decision. No cloud write occurs here; local
  /// choice only queues a new immutable operation through the existing owner.
  static Future<void> resolveReviewedDocument({
    required String id,
    required Map<String, dynamic> expected,
    required Map<String, dynamic> reviewedCloud,
    required String choice,
    required String reason,
    required String reviewedLocalHash,
    Future<Map<String, dynamic>> Function()? readCloud,
    Future<Uint8List> Function(Map<String, dynamic>)? fetchBytes,
  }) async {
    final db = FirebaseFirestore.instance,
        origin = FirebaseFirestore.instance.activeProfileId;
    void guard() {
      if (db.activeProfileId != origin ||
          db.activeProfileIdentity['schoolSyncId'] != expected['schoolId'] ||
          db.activeProfileIdentity['blocked'] == true) {
        throw StateError('School changed or blocked. Reopen review.');
      }
    }

    guard();
    if (!{'local', 'cloud'}.contains(choice) ||
        reason.trim().isEmpty ||
        reason.length > 1000 ||
        expected['syncState'] != 'conflict' ||
        expected['deleted'] == true ||
        !await db.localPersistenceEnabled()) {
      throw StateError('Explicit live document conflict review required.');
    }
    final localProof = await documentReviewPayload(id, expected);
    if (localProof['contentHash'] != reviewedLocalHash)
      throw StateError('Local bytes changed since review. Verify again.');
    Future<Map<String, dynamic>> currentCloud() async {
      guard();
      final reply =
          await (readCloud?.call() ??
              ManagedSchoolSession.callForSchool(
                expected['schoolId'] as String,
                'managed/records',
                {
                  'operation': 'read',
                  'collection': 'documents',
                  'syncProtocol': 2,
                },
              ));
      guard();
      final row = (reply['records'] as Map?)?[id];
      if (reply['syncProtocol'] != 2 ||
          reply['schoolId'] != expected['schoolId'] ||
          row is! Map) {
        throw StateError('Authenticated same-school cloud readback required.');
      }
      final cloud = {...Map<String, dynamic>.from(row), 'id': id};
      if (row['id'] != null && row['id'] != id ||
          cloud['schoolId'] != expected['schoolId'] ||
          cloud['_syncDeleted'] == true ||
          cloud['studentId'] != expected['studentId'] ||
          cloud['documentKind'] != expected['documentKind'] ||
          cloud['ownerRole'] != expected['ownerRole'] ||
          cloud['personId'] != expected['personId'] ||
          cloud['documentRevision'] is! String ||
          cloud['documentRevision'].isEmpty ||
          cloud['_syncRevision'] is! String ||
          cloud['_syncRevision'].isEmpty ||
          cloud['contentHash'] is! String ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(cloud['contentHash']) ||
          jsonEncode(cloud) != jsonEncode(reviewedCloud)) {
        throw StateError(
          'Cloud version or document ownership changed. Verify again.',
        );
      }
      return cloud;
    }

    final cloud = await currentCloud();
    Uint8List? bytes;
    if (choice == 'cloud') {
      // Remote paths are untrusted metadata, never a local read capability.
      final source = {...cloud}
        ..remove('localPath')
        ..remove('originalPath');
      bytes = await (fetchBytes?.call(source) ?? documentBytes(source));
      guard();
      if (bytes.isEmpty ||
          bytes.length > 20 * 1024 * 1024 ||
          crypto.sha256.convert(bytes).toString() != cloud['contentHash']) {
        throw StateError(
          'Selected cloud bytes failed verification. Original retained.',
        );
      }
      await currentCloud();
    }
    await _documentWrite(() async {
      guard();
      final queueRef = db.collection('_windows_document_outbox').doc(id);
      final localRef = db.collection('_local_student_documents').doc(id);
      final current = (await queueRef.get()).data(),
          local = (await localRef.get()).data();
      if (current == null ||
          syncPayloadHash(current) != syncPayloadHash(expected) ||
          local?['documentRevision'] != expected['documentRevision'] ||
          local?['localPath'] != expected['localPath']) {
        throw StateError('Pending generation changed. Verify again.');
      }
      final freshProof = await documentReviewPayload(id, current);
      if (freshProof['contentHash'] != localProof['contentHash']) {
        throw StateError('Local bytes changed. Verify again.');
      }
      final historyKey = 'document-$id-${expected['documentRevision']}';
      late Map<String, dynamic> replacement;
      if (choice == 'local') {
        // New operation identity prevents uncertain old attempts from being
        // replayed with a changed CAS baseline. Both generations remain archived.
        replacement =
            {
                ...current,
                'documentRevision': secureSetupToken(24),
                'baseCloudRevision': cloud['documentRevision'],
                'baseCloudUploadedAt': cloud['uploadedAt'],
                'syncState': 'Pending',
                'retryCount': 0,
                'retryAtMillis': 0,
                'uploadedAt': DateTime.now().millisecondsSinceEpoch,
                'reviewedRecordRevision': cloud['_syncRevision'],
                'reviewHistoryId': historyKey,
              }
              ..remove('lastError')
              ..remove('failureCategory');
      } else {
        final root = await WindowsLocalStorage.localFilesDirectory();
        final directory = Directory(
          '${root.path}/${_safeFileName(origin)}/reviewed_documents',
        );
        await directory.create(recursive: true);
        guard();
        final extension=switch(cloud['mimeType']){'application/pdf'=>'pdf','image/png'=>'png','image/jpeg'=>'jpg',_=>'bin'};
        final file = File('${directory.path}/${secureSetupToken(24)}.$extension');
        await file.writeAsBytes(bytes!, flush: true);
        guard();
        final diskHash=await crypto.sha256.bind(file.openRead()).first;
        if(await file.length()!=bytes!.length || diskHash.toString()!=cloud['contentHash'])throw StateError('Retained cloud copy failed independent disk verification. Originals retained.');
        guard();
        // A chosen cloud copy is a readback, never an ACK of the rejected local upload.
        replacement = {
          ...cloud,
          'documentId': id,
          'localPath': file.path,
          'originalPath': file.path,
          'optimizedPath': file.path,
          'processedPath': file.path,
          'optimizedFileName': cloud['fileName'],
          'optimizedMimeType': cloud['mimeType'],
          'fileUrl': Uri.file(file.path).toString(),
          'cloudFileUrl': cloud['fileUrl'],
          'cloudRevision': cloud['documentRevision'],
          'cloudUploadedAt': cloud['uploadedAt'],
          'baseCloudRevision': cloud['documentRevision'],
          'baseCloudUploadedAt': cloud['uploadedAt'],
          'syncState': 'Synced',
          'deleted': false,
          if (expected['inputRevision'] is String)
            'ownerCloudChoiceInputRevision': expected['inputRevision'],
          'reviewHistoryId': historyKey,
          'retainedPaths': [
            ...(local?['retainedPaths'] as List? ?? []),
            expected['localPath'],
          ],
        };
      }
      guard();
      await db.commitReviewedDocument(
        id: id,
        expected: expected,
        remote: cloud,
        selected: replacement,
        choice: choice,
        reason: reason,
        localHash: reviewedLocalHash,
      );
    });
    onLocalDocumentCommitted?.call();
  }

  // A changed CAS target cannot reuse the rejected Cloudflare request's
  // immutable fingerprint. Network retries of the same review stay identical.
  static String documentDeleteOperationId(String id, Map data) => crypto.sha256
      .convert(utf8.encode(data['cleanupAttemptVersion']==2
          ? jsonEncode(['cleanup-v2',data['schoolId'],id,data['documentRevision'],
              data['baseCloudRevision'],data['cleanupRetryRevision']])
          : '$id:${data['documentRevision'] ?? data['baseCloudRevision'] ?? ''}:delete'))
      .toString();

  static Future<bool> _prepareOwnerDocumentDeletion(String id, Map<String,dynamic> record, {Future<Map<String,dynamic>> Function(String)? readCloud}) async {
    final db = FirebaseFirestore.instance, origin = FirebaseFirestore.instance.activeProfileId;
    Future<Map<String,dynamic>?> evidence() async {
      final proof = (await db.collection('_windows_local_deletions').doc(record['parentDeletionOperationId']).get()).data();
      if (db.activeProfileId != origin || proof?['schoolId'] != record['schoolId'] ||
          proof?['operationId'] != record['parentDeletionOperationId'] ||
          proof?['collection'] != record['parentCollection'] || proof?['documentId'] != record['parentPersonId'] ||
          proof?['cloudDeletionVerified'] != true || proof?['deletedRevision'] is! String ||
          (proof!['deletedRevision'] as String).isEmpty ||
          (await db.collection(record['parentCollection']).doc(record['parentPersonId']).get()).exists) return null;
      return proof;
    }
    if (await evidence() == null) return false; // Wait for the parent's verified tombstone.
    // A separately admitted metadata operation must settle before the file owner deletes.
    final metadataQueue = await db.collection('_windows_firebase_outbox').get();
    if (metadataQueue.docs.any((d) => d.data()['collection'] == 'documents' &&
        d.data()['documentId'] == id)) return false;
    if (record['ownerDeleteBaselineVerified'] == true) return true;
    final reply = await (readCloud?.call(record['schoolId'] as String) ?? ManagedSchoolSession.callForSchool(record['schoolId'] as String,
      'managed/records', {'operation':'read','collection':'documents','syncProtocol':2}));
    if (db.activeProfileId != origin || reply['success'] != true || reply['syncProtocol'] != 2 ||
        reply['schoolId'] != record['schoolId'] || reply['records'] is! Map)
      throw const MissingSyncAcknowledgement();
    final remote = (reply['records'] as Map)[id];
    final role = record['parentCollection'] == 'students_directory' ? 'student' : 'teacher';
    final tombstone = remote is Map && remote['_syncDeleted'] == true;
    if (remote != null && (remote is! Map || remote['schoolId'] != record['schoolId'] ||
        (remote['id'] != null && remote['id'] != id) || (remote['documentId'] != null && remote['documentId'] != id) ||
        (!tombstone && (remote['studentId'] != record['studentId'] || remote['personId'] != record['personId'] ||
        (remote['ownerRole'] ?? (remote['studentId'] != null ? 'student' : null)) != role)) ||
        remote['_syncRevision'] is! String || (remote['_syncRevision'] as String).isEmpty ||
        (tombstone && remote['documentRevision'] != null && remote['documentRevision'] is! String) ||
        (!tombstone && (remote['documentRevision'] is! String || (remote['documentRevision'] as String).isEmpty))))
      throw StateError('Cloud document ownership changed. Review required.');
    return _documentWrite(() async {
      if (await evidence() == null) return false;
      final ref = db.collection('_windows_document_outbox').doc(id);
      final current = (await ref.get()).data();
      if (current == null || syncPayloadHash(current) != syncPayloadHash(record) || db.activeProfileId != origin) return false;
      final baseline = <String,dynamic>{
        'baseCloudRevision':remote is Map ? remote['documentRevision'] ?? '' : '',
        'baseCloudUploadedAt':remote is Map ? remote['uploadedAt'] : null,
        'reviewedRecordRevision':remote is Map ? remote['_syncRevision'] : '',
        'ownerDeleteBaselineVerified':true,
      };
      final batch = db.batch();
      batch.set(db.collection('_windows_sync_conflict_history').doc('owner-delete-cloud-$id-${record['documentRevision']}'), {
        'schoolId':record['schoolId'],'parentDeletionOperationId':record['parentDeletionOperationId'],
        'verifiedCloud':remote, 'resolution':'verified parent deletion; document tombstone queued',
      });
      batch.set(ref, baseline, SetOptions(merge:true));
      batch.set(db.collection('_local_student_documents').doc(id), baseline, SetOptions(merge:true));
      await batch.commit();
      record.addAll(baseline);
      return true;
    });
  }

  /// Same document writer as Save/ACK: a reconnect cannot overwrite a newer file.
  static Future<int> resumeNetworkDocuments(String profile, String school) =>
      _documentWrite(() async {
    final db=FirebaseFirestore.instance;
    if(db.activeProfileId!=profile)return 0;
    var resumed=0;
    final rows=await db.collection('_windows_document_outbox').get();
    for(final row in rows.docs) {
      final item=row.data();
      if(item['schoolId']!=school || !networkRecoveryCandidate(item))continue;
      if(db.activeProfileId!=profile)return resumed;
      // The local outbox writer does the final compare-and-swap. This read
      // may be stale after a concurrent Save or a verified ACK.
      if(await db.resumeDocumentOutboxAfterReconnect(
        row.reference,item,schoolId:school,
        retryAtMillis:DateTime.now().millisecondsSinceEpoch)) {
        resumed++;
      }
    }
    return resumed;
  });

  static Future<void> flushDocumentPending({
    Future<Map<String,dynamic>> Function(String)? readDeletionCloud,
    Future<Map<String, dynamic>> Function(Map<String, dynamic>)? send,
    bool Function()? canAdmit,
    bool respectBackoff = false,
    bool Function(String, Map<String, dynamic>)? admitRow,
    void Function(Map<String, dynamic>)? onActivity,
  }) async {
    if (_documentDraining) return;
    _documentDraining = true;
    final origin = FirebaseFirestore.instance.activeProfileId;
    Object? firstDocumentFailure;
    StackTrace? documentFailureStack;
    try {
      final db=FirebaseFirestore.instance;
      final school=db.activeProfileIdentity['schoolSyncId'];
      if(school is! String || !RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(school))
        throw StateError('A verified school is required for document upload.');
      void requireDocumentScope() {
        if(db.activeProfileId!=origin || db.activeProfileIdentity['schoolSyncId']!=school)
          throw StateError('School changed during document sync.');
      }
      requireDocumentScope();
      await db.reconcileDeletedOwnerDocuments();
      requireDocumentScope();
      final queue=await db.collection('_windows_document_outbox').get();
      requireDocumentScope();
      // A foreign/unbound queued document means the local school scope needs
      // repair. Never concurrently stage any school bytes past that boundary.
      if(queue.docs.any((row)=>row.data()['schoolId']!=school))
        throw StateError('Document outbox contains a foreign or unbound school owner.');
      final stagedJournals=school is String
        ? (await FirebaseFirestore.instance.collection(WindowsDriveDeliveryQueue.collection).get()).docs
          .map((row)=>row.data()).where((row)=>row['schoolId']==school &&
            row['handoffAuthorized']==true && row['state']=='pending').toList()
        : <Map<String,dynamic>>[];
      requireDocumentScope();
      Future<void> processDocument(QueryDocumentSnapshot<Map<String,dynamic>> queued) async {
        if (canAdmit?.call() == false) return;
        requireDocumentScope();
        var record = queued.data();
        if(record['schoolId']!=school)
          throw StateError('Pending document belongs to another school.');
        // Stage, publish and Drive readback are handled by the SAME original
        // atomic queue owner. Uploading here would duplicate the ID PDF.
        if(record['atomicBundleId']!=null){
          if(record['atomicBundleId'] is! String||
              !RegExp(r'^[A-Za-z0-9_-]{16,100}$').hasMatch(record['atomicBundleId'])||
              !{'reserved','committed'}.contains(record['atomicState'])||
              record['schoolId']!=FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'])
            throw StateError('Invalid same-school atomic document reservation.');
          return;
        }
        if (admitRow?.call(queued.id, record) == false) return;
        if (respectBackoff && admitRow == null && (record['retryAtMillis'] as num? ?? 0) > DateTime.now().millisecondsSinceEpoch) return;
        void report(String stage, {String? category, DateTime? retryAt}) {
          try {
            onActivity?.call({
              'queueCollection': '_windows_document_outbox',
              'collection':'documents','documentId':record['documentId']??queued.id,
              'queueId': queued.id,
              'operationId': record['documentRevision'],
              'schoolId': record['schoolId'],
              'stage': stage,
              'at': DateTime.now().millisecondsSinceEpoch,
              'isRetryable':
                  stage == 'retry' &&
                  {'networkPath', 'timeout', 'server'}.contains(category),
              if (category != null) 'failureCategory': category,
              if (retryAt != null) 'retryAt': retryAt.millisecondsSinceEpoch,
            });
          } catch (_) {}
        }

        // A signed, immutable Cloudflare file+metadata ticket already owns
        // this original. Local proof remains until server-side Drive readback.
        if (record['syncState'] == 'cloudAccepted') return;
        if(school is String) {
          final bound=stagedJournals.where((journal)=>
              recoverableStagedDocumentJournal(record,journal,school,queued.id)).toList();
          if(bound.isNotEmpty) {
            if(bound.map((j)=>j['ticketId']).toSet().length!=1)
              throw StateError('Multiple document stage identities retained for review.');
            final restored=await WindowsDriveDeliveryQueue.recoverDocumentHandoff(
              queued.reference,record,bound.first,school);
            if(restored)report('cloudflareAccepted');
            // Even when a newer CAS won, never resend this stale snapshot.
            return;
          }
        }
        if (record['syncState'] == 'conflict' ||
            record['syncState'] == 'needsAttention')
          return;
        var failureStage = 'prepare';
        try {
          final identity = await CentralSchoolCloud.saved();
          if (record['schoolId'] != identity['schoolId'] ||
              FirebaseFirestore.instance.activeProfileId != origin)
            throw StateError('Pending document belongs to another school.');
          if(smartSyncDecision(record,school:identity['schoolId'] as String,
              nowMillis:DateTime.now().millisecondsSinceEpoch,
              respectBackoff:respectBackoff&&admitRow==null)['canAttempt']!=true)return;
          if (record['parentDeletionOperationId'] is String) {
            if (!await _prepareOwnerDocumentDeletion(queued.id, record, readCloud:readDeletionCloud)) return;
          }
          failureStage = 'readLocalFile';
          final path =
              record['optimizedPath']?.toString() ??
              record['localPath']?.toString() ??
              '';
          final generationPath = record['localPath'];
          if (path.isEmpty && record['deleted'] != true)
            throw StateError('Pending document file is missing.');
          final bytes = record['deleted'] == true
              ? <int>[]
              : await File(path).readAsBytes();
          if (FirebaseFirestore.instance.activeProfileId != origin)
            throw StateError('School changed before upload.');
          final measuredHash=crypto.sha256.convert(bytes).toString();
          // Older local scans did not persist contentHash. Bind that exact
          // on-disk generation to both durable local owners before staging.
          // No remote upload, receipt or success is inferred by this repair.
          if(record['deleted']!=true && record['contentHash']==null) {
            final adopted=await _documentWrite<bool>(() async {
              requireDocumentScope();
              final current=(await queued.reference.get()).data();
              final localRef=db.collection('_local_student_documents').doc(queued.id);
              final local=(await localRef.get()).data();
              requireDocumentScope();
              if(current==null || local==null ||
                 current['schoolId']!=school || local['schoolId']!=school ||
                 current['documentRevision']!=record['documentRevision'] ||
                 local['documentRevision']!=record['documentRevision'] ||
                 current['localPath']!=record['localPath'] ||
                 local['localPath']!=record['localPath'] ||
                 current['optimizedPath']!=record['optimizedPath'] ||
                 local['optimizedPath']!=record['optimizedPath'] ||
                 current['deleted']!=record['deleted'] ||
                 current['contentHash']!=null ||
                 (local['contentHash']!=null && local['contentHash']!=measuredHash))
                return false;
              final batch=db.batch();
              batch.requireUnchanged(queued.reference,current);
              batch.requireUnchanged(localRef,local);
              batch.set(queued.reference,{'contentHash':measuredHash},const SetOptions(merge:true));
              batch.set(localRef,{'contentHash':measuredHash},const SetOptions(merge:true));
              await batch.commit();
              requireDocumentScope();
              return true;
            });
            if(!adopted)return; // A newer document generation won the CAS.
            record={...record,'contentHash':measuredHash};
          }
          if(record['deleted']!=true && record['contentHash']!=measuredHash)
            throw StateError('Original document file digest mismatch. Upload retained for review.');
          final payload = <String, dynamic>{
            for (final key in [
              'studentId',
              'studentName',
              'studentClass',
              'rollNo',
              'documentName',
              'fileName',
              'mimeType',
              'uploadedBy',
              'documentKind',
              'ownerRole',
              'personId',
              'inputRevision',
            ])
              key: record[key],
            'action': record['deleted'] == true
                ? 'delete_student_document'
                : 'upload_student_document',
            'fileName': record['optimizedFileName'] ?? record['fileName'],
            'mimeType': record['optimizedMimeType'] ?? record['mimeType'],
            'documentId': queued.id,
            if (record['deleted'] == true) 'deleteOperationId':documentDeleteOperationId(queued.id, record),
            'schoolId': record['schoolId'],
            'documentRevision': record['documentRevision'],
            if (record['uploadedAt'] is num && record['uploadedAt'] > 0) 'uploadedAt':record['uploadedAt'],
            'sizeBytes': record['sizeBytes'],
            'sourceBytes': record['sourceBytes'],
            if (record['pageCount'] is int) 'pageCount': record['pageCount'],
            if (record['scanQuotaVersion'] == 1) 'scanQuotaVersion': 1,
            'contentHash': crypto.sha256.convert(bytes).toString(),
            'cleanupStatus': record['cleanupStatus'],
            'targetMet': record['targetMet'],
            'baseCloudRevision': record['baseCloudRevision'] ?? '',
            'baseCloudUploadedAt': record['baseCloudUploadedAt'],
            if (record['deleted']==true && record['cleanupRetryRevision']!=null)
              'cleanupRetryRevision':record['cleanupRetryRevision'],
            if (record['deleted']==true && record['cleanupAttemptVersion']==2)
              'cleanupAttemptVersion':2,
            if (record['reviewedRecordRevision'] is String)
              'reviewedRecordRevision': record['reviewedRecordRevision'],
            'fileBase64': base64Encode(bytes),
          };
          // A pause can arrive while preparing file bytes. Finish an admitted
          // upload and its ACK atomically, but do not start another request.
          if (canAdmit?.call() == false) return;
          if (admitRow?.call(queued.id, record) == false) return;
          // Local bytes may take time to read/optimize. Do not upload an old
          // generation if a newer save or owner deletion replaced it meanwhile.
          requireDocumentScope();
          final currentBeforeSend=(await queued.reference.get()).data();
          requireDocumentScope();
          if(currentBeforeSend==null ||
              !samePendingDocumentGeneration(record,currentBeforeSend,school))
            return;
          report('cloudRequest');
          failureStage = 'requestAndReadback';
          final response = (send ?? _handleCentral)(payload);
          report('waitingForAck');
          final result = await response;
          if (result['cloudflareHandoffVersion'] == 1) {
            // Do not label R2 staging as a Google Drive file receipt.
            final ticket = result['delivery'];
            final expectedKey = crypto.sha256.convert(
              utf8.encode('${queued.id}:${record['documentRevision']}'),
            ).toString();
            final expectedTicket = crypto.sha256.convert(
              utf8.encode(jsonEncode([record['schoolId'], expectedKey])),
            ).toString();
            if (result['success'] != true ||
                result['cloudflareAccepted'] != true ||
                !(result['driveState'] == 'pending' ||
                  result['driveState'] == 'verified' && result['committed']==true &&
                  result['fileId'] is String && (result['fileId'] as String).isNotEmpty) ||
                result['schoolId'] != record['schoolId'] ||
                ticket is! Map ||
                ticket['id'] != expectedTicket ||
                ticket['lane'] != 'file-$expectedTicket' ||
                payload['contentHash'] !=
                    crypto.sha256.convert(bytes).toString()) {
              throw const MissingSyncAcknowledgement();
            }
            final committed = await _documentWrite<bool>(() async {
              if (FirebaseFirestore.instance.activeProfileId != origin)
                throw StateError('School changed before document Cloudflare receipt.');
              final current = (await queued.reference.get()).data();
              if (current == null ||
                  current['documentRevision'] != record['documentRevision'] ||
                  current['localPath'] != generationPath ||
                  current['schoolId'] != record['schoolId'] ||
                  current['contentHash'] != payload['contentHash']) {
                // A newer local generation must not be cleared by an older ACK.
                return false;
              }
              final localRef = FirebaseFirestore.instance
                  .collection('_local_student_documents').doc(queued.id);
              final localBefore = (await localRef.get()).data();
              if (localBefore == null ||
                  localBefore['schoolId'] != record['schoolId'] ||
                  localBefore['documentRevision'] != record['documentRevision'] ||
                  localBefore['contentHash'] != payload['contentHash']) return false;
              final batch = FirebaseFirestore.instance.batch();
              batch.requireUnchanged(queued.reference, current);
              batch.requireUnchanged(localRef, localBefore);
              batch.set(queued.reference, {
                'syncState': 'cloudAccepted',
                'cloudTicketId': expectedTicket,
                'cloudTicketLane': 'file-$expectedTicket',
                'cloudContentHash': payload['contentHash'],
                'cloudAcceptedAt': DateTime.now().millisecondsSinceEpoch,
              }, SetOptions(merge: true));
              batch.set(localRef,
                {'syncState': 'CloudflareSaved'},
                SetOptions(merge: true),
              );
              await batch.commit();
              return true;
            });
            if(committed)report('cloudflareAccepted');
            return;
          }
          failureStage = 'verifyAcknowledgement';
          if (!verifiedDocumentAcknowledgement(payload, result))
            throw const MissingSyncAcknowledgement();
          failureStage = 'commitLocalReceipt';
          final settled=await _documentWrite<bool>(() async {
            if (FirebaseFirestore.instance.activeProfileId != origin)
              throw StateError('School changed during document sync.');
            final ref = FirebaseFirestore.instance
                .collection('_local_student_documents')
                .doc(queued.id);
            final current = (await ref.get()).data();
            final receiptId = 'document-${queued.id}-${record['documentRevision']}';
            await FirebaseFirestore.instance.collection('_windows_sync_receipts').doc(receiptId).set({
              'schoolId':record['schoolId'], 'operationId':record['documentRevision'],
              'collection':'documents', 'documentId':queued.id,
              'recordRevision':result['document']['_syncRevision'],
              'contentHash':payload['contentHash'], 'verification':result['verification'] ?? 'authenticated readback',
              'acknowledgedAt':DateTime.now().millisecondsSinceEpoch,
            });
            if (current?['documentRevision'] != record['documentRevision'] ||
                current?['localPath'] != generationPath ||
                current?['deleted'] != record['deleted']) {
              // The earlier version reached the cloud, but the replacement is
              // still pending. Advance only its compare-and-set baseline.
              if (current != null &&
                  current['baseCloudRevision'] == record['baseCloudRevision']) {
                final baseline = result['document'] is Map
                    ? result['document']['documentRevision']
                    : null;
                if (baseline != null) {
                  final batch = FirebaseFirestore.instance.batch();
                  batch.set(ref, {
                    'cloudRevision': baseline,
                    'baseCloudRevision': baseline,
                  }, SetOptions(merge: true));
                  batch.set(
                    FirebaseFirestore.instance
                        .collection('_windows_document_outbox')
                        .doc(queued.id),
                    {'baseCloudRevision': baseline},
                    SetOptions(merge: true),
                  );
                  await batch.commit();
                }
              }
              return false;
            }
            final batch = FirebaseFirestore.instance.batch();
            batch.set(ref, {
              'cloudFileUrl': result['fileUrl'],
              'cloudRevision': result['document'] is Map
                  ? result['document']['documentRevision']
                  : record['baseCloudRevision'],
              'cloudUploadedAt': result['document'] is Map
                  ? result['document']['uploadedAt']
                  : record['baseCloudUploadedAt'],
              'syncState': 'Synced',
            }, SetOptions(merge: true));
            batch.delete(
              FirebaseFirestore.instance
                  .collection('_windows_document_outbox')
                  .doc(queued.id),
            );
            await batch.commit();
            return true;
          });
          // Verified provider delivery of a superseded generation does not
          // ACK or delete the current newer local document operation.
          if(settled)report('verified');
        } catch (error, stack) {
          final decision = windowsSyncRecovery(error);
          final attempts = (record['retryCount'] as num? ?? 0).toInt() + 1;
          final automaticRetry = decision.retry && attempts < automaticRecordRetryLimit;
          final retryAt = automaticRetry
              ? DateTime.now().add(decision.delay(attempts))
              : null;
          report(
            decision.kind == SyncFailureKind.conflict
                ? 'conflict'
                : decision.kind == SyncFailureKind.authorization
                ? 'unauthorized'
                : automaticRetry
                ? 'retry'
                : 'needsAttention',
            category: decision.kind.name,
            retryAt: retryAt,
          );
          if (FirebaseFirestore.instance.activeProfileId == origin)
            await _documentWrite(() async {
              final current = (await queued.reference.get()).data();
              if (current != null &&
                  current['documentRevision'] == record['documentRevision'] &&
                  current['localPath'] == record['localPath']) {
                final conflict = decision.kind == SyncFailureKind.conflict;
                await queued.reference.set({
                  'syncState': conflict ? 'conflict' : automaticRetry ? 'retry' : 'needsAttention',
                  'failureCategory':decision.kind.name,
                  ...documentFailureDiagnostic(error, failureStage),
                  if(retryAt!=null)'retryAtMillis':retryAt.millisecondsSinceEpoch,
                  'retryCount':
                      (current['retryCount'] as num? ?? 0).toInt() + 1,
                  'lastError': error is MissingSyncAcknowledgement ? error.toString() : decision.message,
                }, SetOptions(merge: true));
              }
            });
          final isolatedFileFailure=failureStage=='readLocalFile' && decision.kind==SyncFailureKind.fileMissing;
          if (isolatedFileFailure || failureStage!='commitLocalReceipt' && independentDocumentFailure(error)) {
            firstDocumentFailure ??= isolatedFileFailure ? const PendingDocumentFileFailure() : error;
            documentFailureStack ??= stack;
            return; // Retain the failed row; independent documents may still sync.
          }
          rethrow;
        }
      }
      // Cloudflare can accept two independent original scans at once, while
      // the existing school/owner CAS and provider order stay authoritative.
      final pendingRecords=(await db.collection('_windows_firebase_outbox').get()).docs
          .map((row)=>row.data()).toList(growable:false);
      requireDocumentScope();
      final outgoing=queue.docs.toList(growable:false);
      bool parallelScan(QueryDocumentSnapshot<Map<String,dynamic>> candidate) {
        final value=candidate.data();
        if(admitRow!=null ||
           (respectBackoff && (value['retryAtMillis'] as num? ?? 0)>
             DateTime.now().millisecondsSinceEpoch) ||
           !canParallelStageOriginalScan(value,school,pendingRecords,
             documentStageSupported:WindowsFirebaseRemote.documentStageSupported))
          return false;
        // A queued delete/replacement of this person still owns this lane.
        return !outgoing.any((other)=>other.id!=candidate.id &&
            other.data()['studentId']==value['studentId'] &&
            (other.data()['deleted']==true || other.data()['atomicBundleId']!=null ||
             other.data()['parentDeletionOperationId']!=null));
      }
      var offset=0;
      while(offset<outgoing.length) {
        requireDocumentScope();
        if(canAdmit?.call()==false)break;
        final first=outgoing[offset++];
        if(!parallelScan(first)){
          await processDocument(first);
          continue;
        }
        final window=<QueryDocumentSnapshot<Map<String,dynamic>>>[first];
        final studentIds=<String>{first.data()['studentId'] as String};
        final personIds=<String>{first.data()['personId'] as String};
        while(offset<outgoing.length && window.length<2 &&
              canAdmit?.call()!=false && parallelScan(outgoing[offset]) &&
              !studentIds.contains(outgoing[offset].data()['studentId']) &&
              !personIds.contains(outgoing[offset].data()['personId'])) {
          final next=outgoing[offset++];
          window.add(next);
          studentIds.add(next.data()['studentId'] as String);
          personIds.add(next.data()['personId'] as String);
        }
        await Future.wait<void>(window.map(processDocument),eagerError:false);
      }
      final failure = firstDocumentFailure;
      if (failure != null) {
        Error.throwWithStackTrace(failure, documentFailureStack!);
      }
    } finally {
      _documentDraining = false;
    }
  }

  static FutureOr<void> Function()? onRemoteAvailable;
  static FutureOr<void> Function()? onLocalDocumentCommitted;

  static const Set<String> _mutatingActions = <String>{
    'add_student',
    'edit_student',
    'delete_student',
    'change_student_class',
    'add_teacher',
    'edit_teacher',
    'delete_teacher',
    'update_teacher_schedule',
    'save_fee_payment',
    'upload_student_document',
    'delete_student_document',
    'save_exam',
    'save_exam_result',
    'mark_attendance',
    'mark_student_attendance',
    'mark_teacher_attendance',
    'save_school_profile',
  };

  static Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) async {
    final status = WindowsServiceStatus.instance;
    final originProfile = FirebaseFirestore.instance.activeProfileId;
    final savedIdentity = await CentralSchoolCloud.saved();
    final localAction = _decodeBody(body);
    // Managed schools use the signed mobile attendance protocol. Keep the
    // legacy Windows QR route available only for non-managed legacy schools.
    if (const {'mark_attendance','mark_student_attendance','mark_teacher_attendance'}
            .contains(localAction['action'])) {
      return _jsonResponse(jsonEncode({'success':false,'code':'MOBILE_ATTENDANCE_ONLY',
        'message':'Attendance must be captured using the mobile app.'}),403);
    }
    // The exam editor's existing POST path must use the SAME durable
    // local Exam Center Save as the Windows native exam service. In TEST
    // pilots, never bypass the Result+Marksheet batch with a direct
    // Drive-first legacy API call.
    if(savedIdentity['managed']==true &&
       const bool.fromEnvironment('SAARTHI_ATOMIC_BUNDLE_TEST')&&
       {'list_exam_center','save_exam','save_exam_result'}
         .contains(localAction['action'])) {
      if(FirebaseFirestore.instance.activeProfileId!=originProfile||
         FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']!=
           savedIdentity['schoolId']||
         !await FirebaseFirestore.instance.localPersistenceEnabled())
        throw StateError('School changed before Exam Center Save.');
      final result=await WindowsExamService.request(localAction);
      return _jsonResponse(jsonEncode(result),200);
    }
    if (savedIdentity['managed'] == true &&
        {
          'list_student_documents',
          'upload_student_document',
          'delete_student_document',
        }.contains(localAction['action'])) {
      if (FirebaseFirestore.instance.activeProfileIdentity['blocked'] == true ||
          FirebaseFirestore.instance.activeProfileId != originProfile ||
          FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] !=
              savedIdentity['schoolId'])
        throw StateError('School changed. Reopen documents.');
      if (localAction['action'] == 'list_student_documents') {
        final remote = await FirebaseFirestore.instance
            .collection('documents')
            .where('studentId', isEqualTo: localAction['studentId'])
            .get();
        final local = await FirebaseFirestore.instance
            .collection('_local_student_documents')
            .where('studentId', isEqualTo: localAction['studentId'])
            .get();
        if (FirebaseFirestore.instance.activeProfileId != originProfile)
          throw StateError('School changed while loading documents.');
        final manifest =
            (await FirebaseFirestore.instance
                    .collection('_windows_sync_manifest')
                    .get())
                .docs
                .where((d) => d.data()['collection'] == 'documents')
                .expand((d) => d.data()['deletedIds'] as List? ?? [])
                .toSet();
        final rows = <String, Map<String, dynamic>>{
          for (final d in remote.docs) d.id: {...d.data(), 'documentId': d.id},
          for (final d in local.docs)
            d.id:
                d.data()['syncState'] == 'Synced' &&
                    remote.docs.any((r) => r.id == d.id)
                ? {
                    ...d.data(),
                    ...remote.docs.firstWhere((r) => r.id == d.id).data(),
                    if (d.data()['cloudRevision'] !=
                        remote.docs
                            .firstWhere((r) => r.id == d.id)
                            .data()['documentRevision']) ...{
                      'originalPath': null,
                      'localPath': null,
                    },
                  }
                : d.data(),
        };
        return _jsonResponse(
          jsonEncode({
            'success': true,
            'documents': rows.values
                .where(
                  (r) =>
                      StudentInventoryPolicy.visible(r) &&
                      r['deleted'] != true &&
                      r['_syncDeleted'] != true &&
                      !(r['syncState'] == 'Synced' &&
                          manifest.contains(r['documentId'])),
                )
                .toList(),
            'localFirst': true,
          }),
          200,
        );
      }
      if (!await FirebaseFirestore.instance.localPersistenceEnabled())
        throw StateError(
          'Current school durable document storage is unavailable.',
        );
      if (localAction['action'] == 'delete_student_document') {
        final result = await _documentWrite(() async {
          if (FirebaseFirestore.instance.activeProfileId != originProfile)
            throw StateError('School changed before document removal.');
          final id = localAction['documentId']?.toString() ?? '';
          if (id.isEmpty || id.contains('/'))
            throw StateError('Invalid document ID.');
          final ref = FirebaseFirestore.instance
              .collection('_local_student_documents')
              .doc(id);
          final old =
              (await ref.get()).data() ??
              (await FirebaseFirestore.instance
                      .collection('documents')
                      .doc(id)
                      .get())
                  .data();
          if (old == null) return {'success': true};
          if (old['studentId'] != localAction['studentId'])
            throw StateError('Document belongs to another student.');
          final cleanedOld = Map<String, dynamic>.from(old)
            ..remove('cloudTicketId')
            ..remove('cloudTicketLane')
            ..remove('cloudContentHash')
            ..remove('cloudAcceptedAt')
            ..remove('cloudflarePayloadVersion')
            ..remove('failureCode')
            ..remove('failureCategory')
            ..remove('lastError')
            ..remove('retryAtMillis')
            ..remove('retryCount')
            ..remove('cleanupAttemptVersion')
            ..remove('cleanupRetryRevision')
            ..remove('reviewedRecordRevision');
          final metadata = {
            ...cleanedOld,
            'documentId': id,
            'schoolId': savedIdentity['schoolId'],
            'deleted': true,
            'baseCloudRevision':
                old['cloudRevision'] ??
                old['baseCloudRevision'] ??
                (old['syncState'] == 'Synced' || old['syncState'] == 'verified'
                    ? old['documentRevision']
                    : null) ??
                '',
            'baseCloudUploadedAt':
                old['cloudUploadedAt'] ??
                old['baseCloudUploadedAt'] ??
                old['uploadedAt'],
            'localPath': old['localPath'] ?? '',
            'syncState': 'Pending',
          };
          final batch = FirebaseFirestore.instance.batch();
          batch.set(ref, metadata);
          batch.set(
            FirebaseFirestore.instance
                .collection('_windows_document_outbox')
                .doc(id),
            metadata,
          );
          await batch.commit();
          return {'success': true, 'cloudSyncPending': true};
        });
        onLocalDocumentCommitted?.call();
        return _jsonResponse(jsonEncode(result), 200);
      }
      final result = await _documentWrite(() {
        if (FirebaseFirestore.instance.activeProfileId != originProfile)
          throw StateError('School changed before document save.');
        return _saveLocalStudentDocument({...localAction, '_queueCloud': true});
      });
      onLocalDocumentCommitted?.call();
      return _jsonResponse(
        jsonEncode({...result, 'cloudSyncPending': true}),
        200,
      );
    }
    if (savedIdentity['managed'] == true &&
        {
          'add_student',
          'edit_student',
          'delete_student',
          'change_student_class',
          'add_teacher',
          'edit_teacher',
          'delete_teacher',
          'update_teacher_schedule',
        }.contains(localAction['action'])) {
      if (FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] !=
          savedIdentity['schoolId']) {
        throw StateError('School changed. Reopen the directory.');
      }
      if (!await FirebaseFirestore.instance.localPersistenceEnabled())
        throw StateError('Current school durable storage is unavailable.');
      final currentIdentity = await CentralSchoolCloud.saved();
      if (FirebaseFirestore.instance.activeProfileId != originProfile ||
          currentIdentity['schoolId'] != savedIdentity['schoolId'] ||
          currentIdentity['uid'] != savedIdentity['uid'])
        throw StateError('School changed. Reopen the directory.');
      // Directory screens commit the final record to the local database and
      // durable outbox. Keep photos local until that background sync uploads them.
      final raw = localAction['photoBase64']?.toString() ?? '';
      final photo = raw.isEmpty
          ? localAction['photoUrl']?.toString() ?? ''
          : raw.startsWith('data:')
          ? raw
          : 'data:${localAction['photoMimeType'] ?? 'image/jpeg'};base64,$raw';
      return _jsonResponse(
        jsonEncode({
          'success': true,
          'windowsLocalFallback': true,
          'cloudSyncPending': true,
          'schoolId': savedIdentity['schoolId'],
          'photoUrl': photo,
          if (localAction['action'] == 'add_teacher')
            'teacherId':
                localAction['teacherId'] ?? 'T-${secureSetupToken(12)}',
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    status.checking(
      WindowsServiceType.googleDrive,
      'Google Drive / Apps Script request chal raha hai...',
    );

    // Hard isolation guard: a stale page/profile is never allowed to send a
    // request to an old school's Apps Script after the active Drive changes.
    final activeUrl = await WindowsExternalConnections.googleScriptUrl();
    if (activeUrl.isEmpty ||
        _normalizedUrl(activeUrl) != _normalizedUrl(url.toString())) {
      status.unhealthy(
        WindowsServiceType.googleDrive,
        'Inactive/old Google backend blocked by school isolation.',
      );
      return _localFallback(
        body,
        remoteError: 'Inactive Google backend blocked',
      );
    }

    final central = await CentralSchoolCloud.saved();
    if (central.isNotEmpty) {
      try {
        return _jsonResponse(
          jsonEncode(await _handleCentral(_decodeBody(body))),
          200,
          headers: {'content-type': 'application/json'},
        );
      } catch (_) {
        return _jsonResponse(
          jsonEncode({
            'success': false,
            'message': 'School cloud operation failed. Reconnect or retry the same school. Existing files are retained.',
          }),
          503,
          headers: {'content-type': 'application/json'},
        );
      }
    }
    Object? requestBody = body;
    try {
      final decoded = _decodeBody(body);
      final schoolSyncId =
          FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']
              ?.toString()
              .trim() ??
          '';
      if (schoolSyncId.isNotEmpty) {
        decoded['_windowsSchoolSyncId'] = schoolSyncId;
        requestBody = jsonEncode(decoded);
      }
    } catch (_) {
      // Keep the original body; normal validation/fallback will handle it.
    }

    try {
      final response = await _postFollowingAppsScriptRedirects(
        url,
        headers: headers,
        body: requestBody,
        encoding: encoding,
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map) {
            final result = Map<String, dynamic>.from(decoded);
            final code = result['code']?.toString().trim().toUpperCase() ?? '';

            if (result['success'] == false) {
              status.unhealthy(
                WindowsServiceType.googleDrive,
                result['message']?.toString() ??
                    'School backend rejected the request.',
              );
              return response;
            }

            final school = await WindowsFirebaseRemote.status();
            if (!school.authenticated ||
                result['projectId'] != school.projectId) {
              status.unhealthy(
                WindowsServiceType.googleDrive,
                'School identity mismatch or secure Google backend update required.',
              );
              return _jsonResponse(
                jsonEncode({
                  'success': false,
                  'code': 'SCHOOL_PROJECT_MISMATCH',
                  'message': 'Connect the matching school Firebase and updated Google backend.',
                }),
                409,
                headers: {'content-type': 'application/json'},
              );
            }

            if (code == 'SCHOOL_SYNC_ID_MISMATCH') {
              status.unhealthy(
                WindowsServiceType.googleDrive,
                'Google backend blocked: School Sync ID mismatch.',
              );
              return response;
            }

            status.healthy(
              WindowsServiceType.googleDrive,
              'Google backend actual response OK (${response.statusCode}).',
            );

            final callback = onRemoteAvailable;
            if (callback != null) {
              Future<void>.microtask(() async {
                try {
                  await callback();
                } catch (_) {}
              });
            }

            return response;
          }
        } catch (_) {}

        status.unhealthy(
          WindowsServiceType.googleDrive,
          'Google backend response JSON invalid hai.',
        );
        return _localFallback(
          requestBody,
          remoteError: 'Invalid JSON response',
        );
      }

      status.unhealthy(
        WindowsServiceType.googleDrive,
        'Google backend HTTP ${response.statusCode}. Local fallback active hai.',
      );

      await _queueFailedMutation(url, headers: headers, body: requestBody);

      return _localFallback(
        requestBody,
        remoteError: 'HTTP ${response.statusCode}',
      );
    } catch (e) {
      status.unhealthy(
        WindowsServiceType.googleDrive,
        'Google backend unavailable: $e. Local fallback active hai.',
      );

      await _queueFailedMutation(url, headers: headers, body: requestBody);

      return _localFallback(requestBody, remoteError: e.toString());
    }
  }

  static Future<int> pendingMutationCount() async {
    final snapshot = await FirebaseFirestore.instance
        .collection('_windows_google_outbox')
        .get();
    return snapshot.docs.length;
  }

  static Future<int> flushPending({bool Function()? canAdmit, bool respectBackoff = false,
    void Function(Map<String, dynamic>)? onActivity,
    Future<String> Function()? readActiveUrl,
    Future<http.Response> Function(Uri, Map<String, String>, String)? send,
  }) async {
    final snapshot = await FirebaseFirestore.instance
        .collection('_windows_google_outbox')
        .get();

    if (snapshot.docs.isEmpty) {
      return 0;
    }

    var completed = 0;
    final activeUrl = await (readActiveUrl ?? WindowsExternalConnections.googleScriptUrl)();

    final docs = snapshot.docs.toList()
      ..sort((a, b) {
        final av = _millis(a.data()['queuedAt']);
        final bv = _millis(b.data()['queuedAt']);
        return av.compareTo(bv);
      });

    for (final queued in docs) {
      if (canAdmit?.call() == false) break;
      final data = queued.data();
      final urlText = data['url']?.toString().trim() ?? '';
      final bodyData = data['body'];
      void report(String stage, {String? category}) {
        try {
          onActivity?.call({
            'queueCollection': '_windows_google_outbox',
            'queueId': queued.id,
            'operationId': bodyData is Map ? bodyData['operationId'] : null,
            'schoolId': bodyData is Map ? bodyData['schoolId'] : null,
            'stage': stage,
            'at': DateTime.now().millisecondsSinceEpoch,
            'isRetryable': false,
            if (category != null) 'failureCategory': category,
          });
        } catch (_) {}
      }

      if (urlText.isEmpty || bodyData is! Map) {
        await queued.reference.update({
          'syncState': 'needsAttention',
          'lastError': 'Invalid pending request retained for administrator review.',
        });
        continue;
      }
      if (data['syncState'] == 'needsAttention' || data['syncState'] == 'conflict') continue;
      if(respectBackoff && (data['retryAtMillis'] as num? ?? 0)>DateTime.now().millisecondsSinceEpoch) continue;

      if (activeUrl.isEmpty ||
          _normalizedUrl(urlText) != _normalizedUrl(activeUrl)) {
        // Queue belongs to a different Drive profile. Never replay it into
        // the currently active school's backend.
        continue;
      }

      final headersRaw = data['headers'];
      final headers = <String, String>{};

      if (headersRaw is Map) {
        for (final entry in headersRaw.entries) {
          headers[entry.key.toString()] = entry.value.toString();
        }
      }

      try {
        if (canAdmit?.call() == false) break;
        report('cloudRequest');
        final requestHeaders = headers.isEmpty
            ? const {'Content-Type': 'text/plain;charset=utf-8'}
            : headers;
        final requestBody = jsonEncode(Map<String, dynamic>.from(bodyData));
        final pendingResponse =
            (send != null
                    ? send(Uri.parse(urlText), requestHeaders, requestBody)
                    : _postFollowingAppsScriptRedirects(
                        Uri.parse(urlText),
                        headers: requestHeaders,
                        body: requestBody,
                      ))
                .timeout(const Duration(seconds: 30));
        report('waitingForAck');
        final response = await pendingResponse;

        if (response.statusCode < 200 || response.statusCode >= 300) {
          final decision = SyncRecoveryDecision.classify(
            status: response.statusCode,
          );
          report(
            decision.retry ? 'retry' : 'needsAttention',
            category: decision.kind.name,
          );
          break;
        }

        final decoded = jsonDecode(response.body);

        if (decoded is! Map) {
          break;
        }

        final result = Map<String, dynamic>.from(decoded);

        final action = data['action']?.toString() ?? '';

        if (!_replayApplied(action, result)) {
          await queued.reference.update({
            'syncState': 'needsAttention',
            'lastError':
                'Legacy response did not verify the original mutation. Administrator review required.',
          });
          report('needsAttention', category: 'unknown');
          break;
        }
        final current=(await queued.reference.get()).data();
        if(current==null || jsonEncode(current['body'])!=jsonEncode(bodyData) || current['url']!=data['url']) {
          report('needsAttention',category:'unknown');
          break;
        }

        await queued.reference.delete();
        completed++;
        report('verified');
      } catch (error) {
        final decision = windowsSyncRecovery(error);
        report(
          decision.retry ? 'retry' : 'needsAttention',
          category: decision.kind.name,
        );
        break;
      }
    }

    return completed;
  }

  static Future<void> _queueFailedMutation(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    Map<String, dynamic> decoded;

    try {
      decoded = _decodeBody(body);
    } catch (_) {
      return;
    }

    final action = decoded['action']?.toString().trim() ?? '';

    if (!_mutatingActions.contains(action)) {
      return;
    }

    final reference = FirebaseFirestore.instance
        .collection('_windows_google_outbox')
        .doc();

    await reference.set(<String, dynamic>{
      'action': action,
      'url': url.toString(),
      'headers':
          headers ??
          const <String, String>{'Content-Type': 'text/plain;charset=utf-8'},
      'body': decoded,
      'queuedAt': FieldValue.serverTimestamp(),
    });
  }

  static bool _replayApplied(String action, Map<String, dynamic> result) {
    if (result['success'] == true) {
      return true;
    }

    // Duplicate and missing-record text cannot verify the original intent.
    // Retain it for explicit authoritative readback rather than guessing ACK.
    return false;
  }

  static int _millis(dynamic value) {
    if (value is Timestamp) {
      return value.millisecondsSinceEpoch;
    }

    if (value is DateTime) {
      return value.millisecondsSinceEpoch;
    }

    if (value is num) {
      return value.toInt();
    }

    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static Future<http.Response> _postFollowingAppsScriptRedirects(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) async {
    // Proof is refreshed only for the outgoing request and is never stored in
    // the offline mutation queue or exposed through an ID-card QR.
    Object? verifiedBody = body;
    try {
      final data = _decodeBody(body);
      final school = await WindowsFirebaseRemote.status();
      if (school.authenticated) {
        data['schoolAdminIdToken'] = await WindowsFirebaseRemote.freshIdToken();
        data['schoolProjectId'] = school.projectId;
        verifiedBody = jsonEncode(data);
      }
    } catch (_) {}
    final client = http.Client();
    try {
      Future<http.Response> sendPost(Uri target) async {
        requireSchoolBackendUri(target);
        final request = http.Request('POST', target);
        if (headers != null) request.headers.addAll(headers);
        if (verifiedBody is String) {
          request.body = verifiedBody;
          if (encoding != null) request.encoding = encoding;
        } else if (verifiedBody is List<int>) {
          request.bodyBytes = verifiedBody;
        } else if (verifiedBody is Map<String, String>) {
          request.bodyFields = verifiedBody;
          if (encoding != null) request.encoding = encoding;
        } else if (verifiedBody != null) {
          request.body = verifiedBody.toString();
          if (encoding != null) request.encoding = encoding;
        }
        request.followRedirects = false;
        final streamed = await client.send(request);
        return http.Response.fromStream(streamed);
      }

      Future<http.Response> sendGet(Uri target) async {
        requireSchoolBackendUri(target);
        final request = http.Request('GET', target);
        request.headers['Accept'] = 'application/json,text/plain,*/*';
        request.followRedirects = false;
        final streamed = await client.send(request);
        return http.Response.fromStream(streamed);
      }

      var current = url;
      var response = await sendPost(current);
      for (var redirectCount = 0; redirectCount < 8; redirectCount++) {
        final code = response.statusCode;
        final isRedirect =
            code == 301 ||
            code == 302 ||
            code == 303 ||
            code == 307 ||
            code == 308;
        if (!isRedirect) return response;
        final location = response.headers['location']?.trim() ?? '';
        if (location.isEmpty) return response;
        current = current.resolve(location);
        response = (code == 301 || code == 302 || code == 303)
            ? await sendGet(current)
            : await sendPost(current);
      }
      return response;
    } finally {
      client.close();
    }
  }

  static Future<bool> testRemote(Uri url) async {
    final central = await CentralSchoolCloud.saved();
    if (central.isNotEmpty) {
      if (url.toString() != await WindowsExternalConnections.googleScriptUrl())
        return false;
      final cloud = CentralSchoolCloud(endpoint: central['endpoint']);
      try {
        if (central['managed'] == true) {
          final result = await ManagedSchoolSession.call(
            'managed/storage/check',
          );
          return result['storageReady'] == true;
        }
        final token = await cloud.googleToken(central);
        final folder = await cloud.send(
          'GET',
          url.replace(queryParameters: {'fields': 'id,trashed,appProperties'}),
          token: token,
        );
        return folder['trashed'] != true &&
            folder['appProperties']?['schoolId'] == central['schoolId'];
      } catch (_) {
        return false;
      } finally {
        cloud.close();
      }
    }
    final status = WindowsServiceStatus.instance;

    status.checking(
      WindowsServiceType.googleDrive,
      'Google Drive + Apps Script health check chal raha hai...',
    );

    try {
      // Use the same real health endpoint that is verified in the browser.
      // Existing Website / Android POST actions are untouched.
      final healthUrl = url.replace(
        queryParameters: <String, String>{
          ...url.queryParameters,
          'action': 'health_check',
          '_t': DateTime.now().millisecondsSinceEpoch.toString(),
        },
      );

      final response = await http
          .get(
            healthUrl,
            headers: const {
              'Accept': 'application/json',
              'Cache-Control': 'no-cache',
            },
          )
          .timeout(const Duration(seconds: 25));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        status.unhealthy(
          WindowsServiceType.googleDrive,
          'Google health check HTTP ${response.statusCode}.',
        );
        return false;
      }

      final decoded = jsonDecode(response.body);

      if (decoded is! Map) {
        throw const FormatException(
          'Google health-check response JSON map nahi hai.',
        );
      }

      final data = Map<String, dynamic>.from(decoded);

      final success = data['success'] == true;
      final working = data['working'] == true;
      final rootAccessible = data['rootFolderAccessible'] != false;

      if (!success || !working || !rootAccessible) {
        final message = data['error']?.toString().trim().isNotEmpty == true
            ? data['error'].toString()
            : data['message']?.toString().trim().isNotEmpty == true
            ? data['message'].toString()
            : 'Google Drive health check failed.';

        status.unhealthy(WindowsServiceType.googleDrive, message);
        return false;
      }

      final version = data['version']?.toString().trim() ?? '';

      status.healthy(
        WindowsServiceType.googleDrive,
        version.isEmpty
            ? 'Google Apps Script + Google Drive actual health check successful.'
            : 'Google Apps Script + Google Drive working • $version',
      );

      return true;
    } catch (e) {
      status.unhealthy(
        WindowsServiceType.googleDrive,
        'Google Drive health check fail: $e',
      );
      return false;
    }
  }

  static Future<http.Response> _localFallback(
    Object? rawBody, {
    required String remoteError,
  }) async {
    try {
      if (!await FirebaseFirestore.instance.localPersistenceEnabled()) {
        return _jsonResponse(
          jsonEncode({
            'success': false,
            'message': 'Local Data OFF hai; local fallback/save disabled.',
            'windowsLocalFallback': false,
            'remoteError': remoteError,
          }),
          200,
          headers: const {'content-type': 'application/json'},
        );
      }
      final body = _decodeBody(rawBody);
      final action = body['action']?.toString().trim() ?? '';
      final result = await _handleLocal(action, body);
      return _jsonResponse(
        jsonEncode({
          ...result,
          'windowsLocalFallback': true,
          'remoteError': remoteError,
        }),
        200,
        headers: const {'content-type': 'application/json'},
      );
    } catch (e) {
      return _jsonResponse(
        jsonEncode({
          'success': false,
          'message': 'Local fallback error: $e',
          'windowsLocalFallback': true,
          'remoteError': remoteError,
        }),
        200,
        headers: const {'content-type': 'application/json'},
      );
    }
  }

  static Map<String, dynamic> _decodeBody(Object? rawBody) {
    if (rawBody is Map) {
      return Map<String, dynamic>.from(rawBody);
    }
    final text = rawBody?.toString() ?? '';
    if (text.trim().isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(text);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw const FormatException('Request body JSON map nahi hai.');
  }

  static Future<Map<String, dynamic>> _handleCentral(
    Map<String, dynamic> body,
  ) async {
    final connection = await CentralSchoolCloud.saved();
    final school = connection['schoolId'];
    if (body['schoolId'] != null && body['schoolId'] != school)
      throw StateError('Document school mismatch.');
    if (FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] !=
        school)
      throw StateError('Inactive school profile blocked.');
    final cloud = CentralSchoolCloud(
      endpoint: connection['endpoint'],
      expectedSchoolId: school,
    );
    final token = await WindowsFirebaseRemote.freshIdToken();
    Future<void> ensureSchool() async {
      if ((await CentralSchoolCloud.saved())['schoolId'] != school ||
          FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] !=
              school)
        throw StateError('School changed during operation.');
    }

    final action = body['action']?.toString() ?? '';
    final originalDocumentRevision = body['baseCloudRevision']?.toString() ?? '';
    final originalRecordRevision = body['reviewedRecordRevision']?.toString() ?? '';
    final newDocumentStage = originalDocumentRevision.isEmpty && originalRecordRevision.isEmpty;
    final replacementStage = originalDocumentRevision.isNotEmpty &&
        originalRecordRevision.isNotEmpty &&
        WindowsFirebaseRemote.documentReplacementStageSupported;
    // A replacement may stage only when the exact original document and record
    // revisions were locally verified. The broker performs the final owner CAS.
    if (connection['managed'] == true &&
        action == 'upload_student_document' &&
        (newDocumentStage || replacementStage) &&
        (body['documentId'] ?? body['replaceDocumentId']) is String &&
        body['documentRevision'] is String) {
      final id = (body['documentId'] ?? body['replaceDocumentId']) as String;
      final revision = body['documentRevision'] as String;
      if (id.isNotEmpty && id.length <= 200 && !id.contains('/') &&
          RegExp(r'^[A-Za-z0-9_-]{16,100}$').hasMatch(revision)) {
        // Capability was verified by this school's authenticated sync owner
        // at connection/health setup. Save never synchronously waits for
        // Google Apps Script health: Cloudflare takes immutable custody now.
        if (WindowsFirebaseRemote.documentStageSupported) {
          final raw = body['fileBase64']?.toString() ?? '';
          final bytes = Uint8List.fromList(base64Decode(
            raw.contains(',') ? raw.split(',').last : raw,
          ));
          if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024)
            throw StateError('Document is outside the verified Cloudflare file size.');
          final hash = crypto.sha256.convert(bytes).toString();
          if (body['contentHash'] != hash)
            throw StateError('Original document SHA-256 changed during Cloudflare upload.');
          final data = <String, dynamic>{
            for (final key in [
              'studentId','studentName','studentClass','rollNo',
              'documentName','fileName','mimeType','uploadedBy',
              'documentKind','ownerRole','personId','inputRevision',
              'documentRevision','uploadedAt','sizeBytes','sourceBytes','pageCount','scanQuotaVersion',
              'contentHash','cleanupStatus','targetMet',
            ])
              if (body[key] != null) key: body[key],
            'schoolId': school,
            'documentId': id,
            'contentHash': hash,
          };
          final uploadKey = crypto.sha256.convert(
            utf8.encode('$id:$revision'),
          ).toString();
          final document = <String, dynamic>{
            'version': 1, 'schoolId': school, 'id': id,
            'operationId': revision,
            'expectedRecordRevision': originalRecordRevision,
            if (replacementStage) 'expectedRevision': originalDocumentRevision,
            if (replacementStage && body['baseCloudUploadedAt'] is num)
              'expectedUploadedAt': body['baseCloudUploadedAt'],
            'data': data,
          };
          final staged = await uploadManagedChunks(
            schoolId: school, uploadKey: uploadKey,
            name: 'Document_$uploadKey.${body['mimeType'] == 'application/pdf' ? 'pdf' : 'jpg'}',
            mime: body['mimeType']?.toString() ?? 'application/octet-stream',
            bytes: bytes, action: 'managed/document/stage/resumable',
            document: document, acceptDurableCloudflareHandoff: true,
            request: (part) async {
              await ensureSchool();
              return cloud.api(part, token: token,
                returnAfterDurableCloudflareHandoff: true);
            },
          );
          await ensureSchool();
          if (staged['cloudflareHandoffVersion'] == 1)
            return staged; // Background Drive owner has the exact whole file.
          // A rare immediate Drive completion uses the existing canonical
          // document readback/compare-and-swap path below.
        }
      }
    }
    Map<String, dynamic>? initialDocumentRead;
    Map<String, dynamic>? documentWriteAck;
    if (connection['managed'] == true &&
        {'upload_student_document', 'delete_student_document'}.contains(action)) {
      final requestedId = (body['documentId'] ?? body['replaceDocumentId'])?.toString() ?? '';
      final checks = await Future.wait<Map<String, dynamic>>([
        cloud.api({'action': 'managed/storage/check', 'schoolId': school}, token: token),
        if (requestedId.isNotEmpty &&
            requestedId.length <= 200 && !requestedId.contains('/'))
          readManagedDocument(school, requestedId),
      ]);
      await ensureSchool();
      if (checks.first['documentVersions'] != 1)
        throw StateError('School storage needs the version-safe document adapter upgrade. Local originals and pending changes are retained.');
      if (checks.length > 1) initialDocumentRead = checks[1];
    }
    Future<Map<String, dynamic>> read(String collection) =>
        WindowsFirebaseRemote.readCollection(
          projectId: connection['projectId'],
          idToken: token,
          collection: collection,
        );
    Future<Map<String, dynamic>> documentReceipt(String id, Map payload, {Map? deleteAcknowledgement}) async {
      if (connection['managed'] != true)
        throw const MissingSyncAcknowledgement();
      final reply = await readManagedDocument(school, id);
      await ensureSchool();
      final receipt = documentAcknowledgementFromReadback(
        {...payload, 'schoolId': school, 'documentId': id}, reply, deleteAcknowledgement:deleteAcknowledgement,
      );
      if (!verifiedDocumentAcknowledgement({
        ...payload,
        'schoolId': school,
        'documentId': id,
      }, receipt, action:action)) {
        throw const MissingSyncAcknowledgement();
      }
      return receipt;
    }

    Future<void> save(
      String collection,
      String id,
      Map<String, dynamic> data, {
      String? expectedRevision,
      num? expectedUploadedAt,
      String? recordRevision,
    }) async {
      if ((await CentralSchoolCloud.saved())['schoolId'] != school ||
          FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] !=
              school)
        throw StateError('School changed during operation.');
      await WindowsFirebaseRemote.writeDocument(
        projectId: connection['projectId'],
        idToken: token,
        collection: collection,
        documentId: id,
        data: data,
        expectedRevision: expectedRevision,
        expectedUploadedAt: expectedUploadedAt,
        reviewedRecordRevision: recordRevision,
        onManagedAcknowledgement: collection == 'documents'
          ? (ack) => documentWriteAck = ack : null,
      );
      await ensureSchool();
      await FirebaseFirestore.instance.applySyncedDocument(
        FirebaseFirestore.instance.collection(collection).doc(id),
        centralSchoolData(data, school),
      );
    }

    try {
      final data = Map<String, dynamic>.from(body)..remove('action');
      if (action == 'add_teacher' &&
          (data['teacherId']?.toString() ?? '').isEmpty)
        data['teacherId'] = 'T-${secureSetupToken(12)}';
      if ((data['photoBase64']?.toString() ?? '').isNotEmpty) {
        final file = await cloud.upload(
          data['photoFileName']?.toString() ?? 'School_Photo.jpg',
          data['photoMimeType']?.toString() ?? 'image/jpeg',
          data['photoBase64'],
          uploadKey: CentralSchoolCloud.uploadIdentity(school,
            (data['teacherId'] ?? data['studentId'] ?? data['personId'] ?? data['id'] ?? '').toString(),
            'photo', data['photoBase64'].toString()),
        );
        data.addAll({
          'photoUrl': file['fileUrl'],
          'photoFileId': file['fileId'],
        });
      }
      if (action == 'save_school_profile') {
        final existing =
            (await read('school_config'))['school_profile_cache'] ?? {};
        requireSchoolProfile(data);
        final profile = mergeSchoolProfileSafely(
          Map<String, dynamic>.from(existing),
          data,
        );
        for (final prefix in ['logo', 'seal', 'principalSignature', 'cover']) {
          final raw = data['${prefix}Base64']?.toString() ?? '';
          if (raw.isNotEmpty) {
            final file = await cloud.upload(
              data['${prefix}FileName']?.toString() ?? '$prefix.png',
              data['${prefix}MimeType']?.toString() ?? 'image/png',
              raw,
              uploadKey: CentralSchoolCloud.uploadIdentity(school, 'school_profile', prefix, raw),
            );
            profile['${prefix}Url'] = file['fileUrl'];
            profile['${prefix}FileId'] = file['fileId'];
          }
        }
        final latitude = double.tryParse(profile['latitude']?.toString() ?? '');
        final longitude = double.tryParse(
          profile['longitude']?.toString() ?? '',
        );
        if (latitude == null ||
            longitude == null ||
            !SchoolMapPin(latitude, longitude).valid) {
          throw StateError('Valid school exact location required.');
        }
        final radius = parseSchoolAttendanceRadius(
          profile['attendanceRadiusMeters'] ?? schoolAttendanceRadiusMeters,
        );
        if (radius == null)
          throw StateError('School attendance range must be 25–200 metres.');
        profile['attendanceRadiusMeters'] = radius;
        final safe = centralSchoolData(profile, school);
        await save('school_config', 'school_profile_cache', safe);
        await save('school_settings', 'school_location', {
          'latitude': latitude,
          'longitude': longitude,
          'radiusMeters': radius,
        });
        return {'success': true, 'profile': safe};
      }
      if (action == 'get_school_profile')
        return {
          'success': true,
          'profile':
              (await read('school_config'))['school_profile_cache'] ?? {},
        };
      if (action == 'upload_student_document') {
        final requestedId =
            (data['documentId'] ?? data['replaceDocumentId'])?.toString() ?? '';
        final id = requestedId.isEmpty
            ? 'DOC-${secureSetupToken(18)}'
            : requestedId;
        if (id.contains('/') || id.length > 200)
          throw StateError('Invalid document ID.');
        final old = connection['managed'] == true
          ? ((initialDocumentRead ?? await readManagedDocument(school, id))['records'] as Map)[id]
          : (await read('documents'))[id];
        if (old != null && old['studentId'] != data['studentId'])
          throw StateError('Document belongs to another student.');
        final revision = data['documentRevision']?.toString() ?? '';
        if (revision.isEmpty || revision.length > 100)
          throw StateError('Document revision missing.');
        if (old?['documentRevision'] == revision) {
          if (!identicalDocumentPayload({...data, 'schoolId':school}, old!)) {
            throw StateError('Sync operation ID conflict');
          }
          return await documentReceipt(id, data);
        }
        final base = data['baseCloudRevision']?.toString() ?? '';
        if ((old?['documentRevision']?.toString() ?? '') != base)
          throw StateError(
            'Newer cloud document retained; resolve version conflict.',
          );
        final uploadKey = crypto.sha256
            .convert(utf8.encode('$id:$revision'))
            .toString();
        final file = await cloud.upload(
          'Document_$uploadKey.${data['mimeType'] == 'application/pdf' ? 'pdf' : 'jpg'}',
          data['mimeType']?.toString() ?? 'application/octet-stream',
          data['fileBase64']?.toString() ?? '',
          uploadKey: uploadKey,
        );
        final document = centralSchoolData({
          ...data,
          ...file,
          'documentId': id,
          // Use the durable generation time on replay, never rebuild its request identity.
          'uploadedAt': data['uploadedAt'] is num && data['uploadedAt'] > 0
              ? data['uploadedAt'] : DateTime.now().millisecondsSinceEpoch,
        }, school);
        await save(
          'documents',
          id,
          document,
          expectedRevision: base,
          recordRevision:
              data['reviewedRecordRevision'] as String? ??
              old?['_syncRevision'] as String? ??
              '',
          expectedUploadedAt: data['baseCloudUploadedAt'] as num?,
        );
        if (documentWriteAck != null) {
          final receipt = documentAcknowledgementFromWrite(
            {...data, ...file, 'documentId': id, 'schoolId': school}, documentWriteAck!);
          if (receipt != null) {
            await ensureSchool();
            await FirebaseFirestore.instance.applySyncedDocument(
              FirebaseFirestore.instance.collection('documents').doc(id),
              Map<String, dynamic>.from(receipt['document'] as Map));
            return receipt;
          }
        }
        return await documentReceipt(id, data);
      }
      if (action == 'delete_student_document') {
        final id = data['documentId']?.toString() ?? '';
        final old = initialDocumentRead==null ? (await read('documents'))[id]
            : (initialDocumentRead['records'] as Map)[id];
        if (old!=null && (old is! Map || old['schoolId']!=school ||
            old['id']!=null && old['id']!=id || old['documentId']!=null && old['documentId']!=id))
          throw const MissingSyncAcknowledgement();
        if (data['cleanupRetryRevision']!=null &&
            (initialDocumentRead?['pointRead']!=true || old==null ||
             old['_syncRevision']!=data['cleanupRetryRevision'] ||
             data['reviewedRecordRevision']!=data['cleanupRetryRevision'])) {
          throw StateError('Record revision conflict');
        }
        // Live CAS protects the record revision. Also verify the file
        // generation before using a new point read as the delete baseline.
        if (initialDocumentRead?['recordAuthority']=='cloudflare-live' &&
            old?['_syncDeleted']!=true &&
            ((old?['documentRevision']??'')!=(data['baseCloudRevision']??'') ||
             old!=null && (old['personId']!=data['personId'] ||
                old['ownerRole']!=data['ownerRole'] ||
                old['documentKind']!=data['documentKind']))) {
          throw StateError('Newer cloud document retained; resolve version conflict.');
        }
        // Retry the remote delete even if standard reads already hide its tombstone.
        // A prior attempt may have committed metadata before file cleanup failed.
        if (old != null && old['_syncDeleted']!=true && old['studentId'] != data['studentId'])
          throw StateError('Document belongs to another student.');
        // The adapter writes a durable tombstone and removes only a verified,
        // exclusively owned immutable document upload. Shared/legacy files remain safe.
        final operationId = documentDeleteOperationId(id, data);
        Map<String,dynamic>? deleteAck;
        await WindowsFirebaseRemote.deleteDocument(
          projectId: connection['projectId'],
          idToken: token,
          collection: 'documents',
          documentId: id,
          expectedRevision: data['baseCloudRevision']?.toString() ?? '',
          operationId:operationId,
          onManagedAcknowledgement:(ack) => deleteAck = ack,
          expectedRecordRevision:data['reviewedRecordRevision'] as String? ?? old?['_syncRevision'] as String? ?? '',
          expectedUploadedAt: data['baseCloudUploadedAt'] as num?,
        );
        await ensureSchool();
        await FirebaseFirestore.instance.applySyncedDocument(
          FirebaseFirestore.instance
              .collection('documents')
              .doc(data['documentId']),
          null,
        );
        return await documentReceipt(id, {...data,'deleteOperationId':operationId}, deleteAcknowledgement:deleteAck);
      }
      final lists = {
        'list_student_documents': ('documents', 'documents'),
        'list_fee_payments': ('fee_payments', 'payments'),
        'list_school_expenses': ('school_expenses', 'expenses'),
      };
      if (lists.containsKey(action)) {
        final pair = lists[action]!;
        final rows = (await read(
          pair.$1,
        )).entries.map((e) => {'documentId': e.key, ...e.value});
        return {
          'success': true,
          pair.$2: rows
              .where(
                (e) =>
                    action != 'list_student_documents' ||
                    (e['studentId'] == data['studentId'] && StudentInventoryPolicy.visible(e)),
              )
              .toList(),
        };
      }
      if (action == 'delete_school_expense') {
        final id = data['expenseId']?.toString() ?? '';
        await WindowsFirebaseRemote.deleteDocument(
          projectId: connection['projectId'],
          idToken: token,
          collection: 'school_expenses',
          documentId: id,
        );
        await ensureSchool();
        await FirebaseFirestore.instance
            .collection('school_expenses')
            .doc(id)
            .delete();
        return {'success': true};
      }
      if (action == 'save_school_expense') {
        final id =
            data['expenseId']?.toString() ?? 'EXP-${secureSetupToken(12)}';
        await save('school_expenses', id, data);
        return {'success': true, 'expenseId': id};
      }
      if (action == 'save_fee_payment') {
        final id = data['paymentId']?.toString() ??
            data['receiptNo']?.toString() ?? 'FEE-${secureSetupToken(12)}';
        final file = await cloud.upload(
          '${data['receiptNo'] ?? id}.pdf',
          'application/pdf',
          data['pdfBase64']?.toString() ?? '',
          uploadKey: CentralSchoolCloud.uploadIdentity(school,
            id, 'fee_receipt', data['pdfBase64']?.toString() ?? ''),
        );
        final record = {...data, ...file, 'paymentId': id}..remove('pdfBase64');
        await save('fee_payments', id, record);
        return {'success': true, ...file, 'sheetUrl': ''};
      }
      if (action == 'save_exam' || action == 'save_exam_result') {
        final id = action == 'save_exam'
            ? data['examId']?.toString() ?? 'EXAM-${secureSetupToken(12)}'
            : '${data['examId']}_${data['studentId']}';
        final record = Map<String, dynamic>.from(data)..remove('pdfBase64');
        // Save Marks is record-only on every supported Windows path.
        // Legacy PDF links can still be read; incoming PDF bytes are ignored.
        await save(
          action == 'save_exam' ? 'exams' : 'exam_center_results',
          id,
          record,
        );
        return {
          'success': true,
          'examId': id,
          if (record['reportCardUrl'] != null)
            'reportCardUrl': record['reportCardUrl'],
        };
      }
      if (action == 'list_exam_center')
        return {
          'success': true,
          'exams': (await read(
            'exams',
          )).entries.map((e) => {'examId': e.key, ...e.value}).toList(),
          'results': (await read('exam_center_results')).values.toList(),
        };
      if (action == 'mark_teacher_attendance' ||
          action == 'mark_student_attendance' ||
          action == 'mark_attendance') {
        final person = data['teacherId'] ?? data['studentId'];
        final day = DateTime.now().toIso8601String().split('T').first;
        final id = '${person}_${day}_${data['mode'] ?? 'IN'}';
        await save(
          action == 'mark_teacher_attendance'
              ? 'teacher_attendance'
              : 'attendance_records',
          id,
          {
            ...data,
            'attendanceId': id,
            'date': day,
            'timestamp': DateTime.now().millisecondsSinceEpoch,
          },
        );
        return {
          'success': true,
          'attendanceId': id,
          'message': 'Attendance saved',
        };
      }
      // Directory screens already persist text through their tracked Firestore
      // writes. The adapter supplies uploaded Drive photo references.
      if ({
        'add_student',
        'edit_student',
        'delete_student',
        'change_student_class',
        'add_teacher',
        'edit_teacher',
        'delete_teacher',
        'update_teacher_schedule',
      }.contains(action)) {
        return {
          'success': true,
          if (data['teacherId'] != null) 'teacherId': data['teacherId'],
          if (data['studentId'] != null) 'studentId': data['studentId'],
          'photoUrl': data['photoUrl'] ?? '',
        };
      }
      throw StateError('Unsupported central school operation: $action');
    } finally {
      cloud.close();
    }
  }

  static Future<Map<String, dynamic>> _handleLocal(
    String action,
    Map<String, dynamic> body,
  ) async {
    switch (action) {
      case 'windows_sync_snapshot':
        return _localSyncSnapshot();

      case 'get_school_profile':
        final doc = await FirebaseFirestore.instance
            .collection('school_config')
            .doc('school_profile_cache')
            .get();
        return {'success': true, 'profile': doc.data() ?? <String, dynamic>{}};

      case 'save_school_profile':
        final profile = <String, dynamic>{
          'schoolName': body['schoolName'] ?? '',
          'principalName': body['principalName'] ?? '',
          'schoolContactNo': body['schoolContactNo'] ?? '',
          'updatedBy': body['updatedBy'] ?? 'Admin',
        };
        final old = await FirebaseFirestore.instance
            .collection('school_config')
            .doc('school_profile_cache')
            .get();
        requireSchoolProfile(profile);
        final merged = mergeSchoolProfileSafely(old.data() ?? {}, profile);
        await FirebaseFirestore.instance
            .collection('school_config')
            .doc('school_profile_cache')
            .set(merged, SetOptions(merge: true));
        return {'success': true, 'profile': merged};

      case 'list_exam_center':
        final exams = await FirebaseFirestore.instance.collection('exams').get();
        final legacyExams = await FirebaseFirestore.instance.collection('_local_exam_center_exams').get();
        final results = await FirebaseFirestore.instance.collection('exam_center_results').get();
        final legacyResults = await FirebaseFirestore.instance.collection('_local_exam_center_results').get();
        return {
          'success': true,
          'exams': {
            for (final d in legacyExams.docs)
              d.id: {'examId': d.id, ...d.data()},
            for (final d in exams.docs) d.id: {'examId': d.id, ...d.data()},
          }.values.toList(),
          'results': {
            for (final d in legacyResults.docs) d.id: d.data(),
            for (final d in results.docs) d.id: d.data(),
          }.values.toList(),
        };

      case 'save_exam':
        final examId = body['examId']?.toString().trim().isNotEmpty == true
            ? body['examId'].toString().trim()
            : 'EXAM-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999).toString().padLeft(4, '0')}';
        final data = <String, dynamic>{
          ...body,
          'examId': examId,
          'timestamp':
              body['timestamp'] ?? DateTime.now().millisecondsSinceEpoch,
        }..remove('action');
        await FirebaseFirestore.instance
            .collection('exams')
            .doc(examId)
            .set(data, SetOptions(merge: true));
        return {'success': true, 'examId': examId};

      case 'save_exam_result':
        final examId = body['examId']?.toString() ?? '';
        final studentId = body['studentId']?.toString() ?? '';
        if (examId.isEmpty || studentId.isEmpty) {
          return {'success': false, 'message': 'Exam/Student ID missing.'};
        }
        final data =
            <String, dynamic>{
                ...body,
                'timestamp':
                    body['timestamp'] ?? DateTime.now().millisecondsSinceEpoch,
              }
              ..remove('action')
              ..remove('pdfBase64');
        await FirebaseFirestore.instance
            .collection('exam_center_results')
            .doc('${examId}_$studentId')
            .set(data, SetOptions(merge: true));
        return {'success': true};

      case 'list_fee_payments':
        final payments = await FirebaseFirestore.instance
            .collection('fee_payments')
            .get();
        return {
          'success': true,
          'payments': payments.docs.map((d) {
            final data = Map<String, dynamic>.from(d.data());
            data.putIfAbsent('studentClass', () => data['class'] ?? '');
            data.putIfAbsent('paymentId', () => d.id);
            return data;
          }).toList(),
        };

      case 'save_fee_payment':
        return {
          'success': true,
          'fileUrl': '',
          'sheetUrl': '',
          'message': 'Google unavailable; fee local database me save hoga.',
        };

      case 'list_student_documents':
        final studentId = body['studentId']?.toString() ?? '';
        final snapshot = await FirebaseFirestore.instance
            .collection('_local_student_documents')
            .where('studentId', isEqualTo: studentId)
            .get();
        return {
          'success': true,
          'documents': snapshot.docs.map((d) => d.data()).where(StudentInventoryPolicy.visible).toList(),
        };

      case 'upload_student_document':
        return _saveLocalStudentDocument(body);

      case 'delete_student_document':
        return _deleteLocalStudentDocument(body);

      case 'add_teacher':
        final teacherId =
            body['teacherId']?.toString().trim().isNotEmpty == true
            ? body['teacherId'].toString().trim()
            : 'T-${DateTime.now().millisecondsSinceEpoch}';
        return {
          'success': true,
          'teacherId': teacherId,
          'photoUrl': body['photoUrl']?.toString() ?? '',
        };

      case 'edit_teacher':
      case 'update_teacher_schedule':
        return {
          'success': true,
          'teacherId': body['teacherId']?.toString() ?? '',
          'photoUrl': body['photoUrl']?.toString() ?? '',
        };

      case 'delete_teacher':
      case 'add_student':
      case 'edit_student':
      case 'delete_student':
      case 'change_student_class':
        return {'success': true};

      default:
        return {
          'success': true,
          'message': 'Windows local fallback handled: $action',
        };
    }
  }

  static Future<Map<String, dynamic>> _localSyncSnapshot() async {
    Future<List<Map<String, dynamic>>> read(
      String collection, {
      String idField = 'id',
    }) async {
      final snapshot = await FirebaseFirestore.instance
          .collection(collection)
          .get();

      return snapshot.docs.map((doc) {
        final data = Map<String, dynamic>.from(doc.data());
        data.putIfAbsent(idField, () => doc.id);
        return data;
      }).toList();
    }

    final profile = await FirebaseFirestore.instance
        .collection('school_config')
        .doc('school_profile_cache')
        .get();

    return <String, dynamic>{
      'success': true,
      'windowsLocalFallback': true,
      'students': await read('students_directory', idField: 'documentId'),
      'teachers': await read('teachers_directory', idField: 'documentId'),
      'feePayments': await read('fee_payments', idField: 'paymentId'),
      'documents': await read(
        '_local_student_documents',
        idField: 'documentId',
      ),
      'studentAttendance': await read(
        '_local_student_attendance',
        idField: 'attendanceId',
      ),
      'teacherAttendance': await read(
        '_local_teacher_attendance',
        idField: 'attendanceId',
      ),
      'exams': await read('_local_exam_center_exams', idField: 'examId'),
      'results': await read(
        '_local_exam_center_results',
        idField: 'documentId',
      ),
      'schoolProfile': profile.data() ?? <String, dynamic>{},
    };
  }

  static String publishedIdCardOwnerId(String role, String personId) {
    if(!{'student','teacher'}.contains(role)||personId.isEmpty||personId.length>200||personId.contains('/'))throw StateError('Invalid ID owner.');
    return 'ID-${crypto.sha256.convert(utf8.encode('$role/$personId'))}';
  }

  /// A reused class/roll slot is a new owner, not permission to resurrect the
  /// retired owner's deleted card. Keep the original identity for legacy owners.
  static String publishedIdCardOwnerIdForPerson(String role, String personId, Map person) {
    final legacy=publishedIdCardOwnerId(role,personId);
    final generation=person['mobileStableId'];
    final retired=person['_syncRetiredStudentGenerations'];
    final previous=person['replacesStudentGeneration'];
    final pattern=RegExp(r'^p-[a-f0-9]{32,64}$');
    final replaced=retired is List && retired.any((value)=>value is String&&pattern.hasMatch(value)&&value!=generation) ||
        previous is String && pattern.hasMatch(previous)&&previous!=generation;
    if(!replaced)return legacy;
    if(generation is! String||!pattern.hasMatch(generation)||retired is List&&retired.contains(generation))
      throw StateError('Current ID owner generation requires review.');
    return 'ID-${crypto.sha256.convert(utf8.encode('$role/$personId/$generation'))}';
  }

  static String publishedIdCardId(String qr) {
    final link = SchoolLink.parse(qr);
    return publishedIdCardOwnerId(link.role,link.personId);
  }

  /// Restore the SAME retained PDF operation only after an authoritative read
  /// proves there is no cloud card. Never replace a published version/tombstone.
  static Future<void> requeueUnpublishedIdCard(String id, {
    required Future<Map<String, dynamic>> Function() readPublished,
  }) async {
    final db = FirebaseFirestore.instance, origin = FirebaseFirestore.instance.activeProfileId;
    final school = db.activeProfileIdentity['schoolSyncId'];
    final local = (await db.collection('_local_student_documents').doc(id).get()).data();
    if (local == null || local['schoolId'] != school || local['documentKind'] != 'idCard')
      throw StateError('Verified local ID required.');
    final reply = await readPublished();
    if (db.activeProfileId != origin || reply['schoolId'] != school || reply['syncProtocol'] != 2 || reply['records'] is! Map)
      throw StateError('School ID inventory verification failed.');
    final remote = (reply['records'] as Map)[id];
    if (remote != null) {
      if (remote is! Map || remote['schoolId'] != school)
        throw StateError('School ID inventory owner mismatch.');
      await db.applySyncedDocument(db.collection('documents').doc(id), Map<String, dynamic>.from(remote));
      return;
    }
    final path = local['localPath'];
    if (path is! String || !await File(path).exists())
      throw StateError('Original ID PDF requires school review; no replacement created.');
    var queued = false;
    await _documentWrite(() async {
      if (db.activeProfileId != origin) throw StateError('School changed during ID recovery.');
      final current = (await db.collection('_local_student_documents').doc(id).get()).data();
      final pending = (await db.collection('_windows_document_outbox').doc(id).get()).data();
      final cloud = (await db.collection('documents').doc(id).get()).data();
      if (current == null || current['documentRevision'] != local['documentRevision'] || current['localPath'] != path)
        throw StateError('Original ID changed during recovery.');
      if (holdAutomaticIdCard(current, pending, cloud, school as String) || pending != null || cloud != null) return;
      if (current['documentRevision'] is! String || (current['documentRevision'] as String).isEmpty)
        throw StateError('Original ID revision requires school review.');
      // Preserve original documentRevision, files and CAS baseline; no queue reset.
      final batch = db.batch();
      final retained = {...current, 'syncState': 'Pending'};
      batch.set(db.collection('_windows_document_outbox').doc(id), retained);
      batch.set(db.collection('_local_student_documents').doc(id), {'syncState': 'Pending'}, SetOptions(merge: true));
      await batch.commit(); queued = true;
    });
    if (queued) onLocalDocumentCommitted?.call();
  }

  /// A bounded owner read; the verified capability decides whether old Scripts
  /// retain their full-inventory path. Never infer absence from an invalid reply.
  static Future<Map<String, dynamic>> readManagedDocument(String school, String id) async {
    final point = WindowsFirebaseRemote.recordPointReadSupported;
    final reply = await ManagedSchoolSession.callForSchool(school, 'managed/records', {
      'operation': 'read', 'collection': 'documents', 'syncProtocol': 2,
      if (point) 'id': id,
    });
    if (reply['schoolId'] != school || reply['syncProtocol'] != 2 ||
        reply['records'] is! Map || point && (reply['pointRead'] != true ||
          (reply['records'] as Map).keys.any((key) => key != id))) {
      throw const MissingSyncAcknowledgement();
    }
    return reply;
  }

  static Future<void> publishIdCard({
    Uint8List? bytes,
    Future<Uint8List?> Function()? prepareBytes,
    required String qr,
    required String kind,
    required Map<String, dynamic> person,
    required String inputRevision,
    Future<Map<String, dynamic>> Function()? readPublished,
    bool automatic=false,
  }) async {
    final link = SchoolLink.parse(qr), db = FirebaseFirestore.instance;
    if (!link.managed ||
        link.schoolId != db.activeProfileIdentity['schoolSyncId'] ||
        person['mobileLinkToken'] != link.linkToken)
      throw StateError('Verified school ID owner required.');
    if (!await db.localPersistenceEnabled())
      throw StateError('Durable local school context required.');
    final id = publishedIdCardOwnerIdForPerson(link.role,link.personId,person), origin = db.activeProfileId;
    final captured =
        (await db.collection('_local_student_documents').doc(id).get()).data();
    final pendingBeforeRead=(await db.collection('_windows_document_outbox').doc(id).get()).data();
    final cachedBeforeRead=(await db.collection('documents').doc(id).get()).data();
    if(db.activeProfileId!=origin)throw StateError('School changed during ID publication.');
    if(automatic&&holdAutomaticIdCard(captured,pendingBeforeRead,cachedBeforeRead,link.schoolId))return;
    if(pendingBeforeRead!=null && (captured==null || {'conflict','needsAttention'}.contains(pendingBeforeRead['syncState'])))throw StateError('Existing ID generation requires owner review. Original queue retained.');
    Map<String, dynamic>? existingCloud;
    // A retained local PDF is not proof of a cloud baseline (e.g. restored
    // device/old client). Verify before automatic regeneration, just as on a
    // new device, instead of manufacturing an unbased replacement conflict.
    final missingBaseline=automatic && pendingBeforeRead==null &&
        captured?['inputRevision']!=inputRevision &&
        captured?['ownerCloudChoiceInputRevision']!=inputRevision &&
        (captured?['cloudRevision']?.toString().isNotEmpty!=true);
    if (captured == null || missingBaseline) {
      Map<String, dynamic>? reply;
      try {
        reply =
            await (readPublished?.call() ??
                readManagedDocument(link.schoolId, id));
      } on TimeoutException {
        /* Offline generation remains safely queued; CAS still required. */
      } on SocketException {
        /* No cloud evidence; never grant a replacement baseline. */
      } on CentralCloudException catch(error) {
        if(!{429,502,503,504}.contains(error.status))rethrow;
        // A retryable inventory outage cannot block durable offline generation.
        // The existing owner CAS must still prove absence before cloud creation.
      }
      if (db.activeProfileId != origin ||
          db.activeProfileIdentity['schoolSyncId'] != link.schoolId) {
        throw StateError('School changed during ID publication.');
      }
      if (reply != null) {
        if (reply['schoolId'] != link.schoolId ||
            reply['syncProtocol'] != 2 ||
            reply['records'] is! Map ||
            reply['unchanged'] == true) {
          throw StateError(
            'Published ID inventory not verified. Local originals retained.',
          );
        }
        final row = (reply['records'] as Map)[id];
        if (row != null) {
          if(automatic && row is Map && row['schoolId']==link.schoolId &&
              row['_syncDeleted']==true && row['_syncRevision'] is String &&
              (row['_syncRevision'] as String).isNotEmpty &&
              (row['id']==null||row['id']==id) &&
              (row['documentId']==null||row['documentId']==id))return;
          if (row is! Map ||
              row['schoolId'] != link.schoolId ||
              row['studentId'] != link.personId ||
              row['ownerRole'] != link.role ||
              row['personId'] != (person['mobileStableId'] ?? link.personId) ||
              row['documentKind'] != 'idCard' ||
              row['_syncDeleted'] == true ||
              row['documentRevision'] is! String || row['documentRevision'].isEmpty ||
              row['_syncRevision'] is! String || row['_syncRevision'].isEmpty ||
              row['contentHash'] is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(row['contentHash'])) {
            throw StateError('Existing cloud ID requires owner review.');
          }
          existingCloud = Map<String, dynamic>.from(row);
          if (automatic && existingCloud['inputRevision'] != inputRevision) {
            // A new device has no local generation proving that these inputs
            // supersede the published card. Do not manufacture a conflicting
            // PDF just because its first local fingerprint differs.
            throw PublishedIdInputConflict(schoolId: link.schoolId, documentId: id,
              ownerRole: link.role, personDocId: link.personId,
              personId: (person['mobileStableId'] ?? link.personId).toString(),
              inputRevision: inputRevision, cloudRevision: existingCloud['_syncRevision'] as String);
          }

        }
      }
    }
    // Decide whether an automatic receiver needs a package before rendering.
    // A verified existing card (or input conflict above) needs no new PDF.
    // Keep expensive rendering outside the document writer as well.
    final reuseCloud = existingCloud?['inputRevision'] == inputRevision;
    final reuseLocal = captured?['deleted'] != true &&
        (captured?['inputRevision'] == inputRevision || captured?['ownerCloudChoiceInputRevision'] == inputRevision);
    final package = reuseCloud || reuseLocal ? null : bytes ?? await prepareBytes?.call();
    if (!reuseCloud && !reuseLocal && (package == null || package.isEmpty)) {
      throw StateError('Selected ID renderer returned no package.');
    }
    if (package != null) SchoolMediaBudgets.enforcePdf('idCard', package);
    // Cloud waits happen outside the local document writer, so another offline
    // document save can complete while this bounded inventory read is pending.
    var publicationQueued=false;
    await _documentWrite(() async {
      if (db.activeProfileId != origin)
        throw StateError('School changed during ID publication.');
      final old =
          (await db.collection('_local_student_documents').doc(id).get())
              .data();
      final retainedQueue =
          (await db.collection('_windows_document_outbox').doc(id).get())
              .data();
      final cached=(await db.collection('documents').doc(id).get()).data();
      if(automatic&&holdAutomaticIdCard(old,retainedQueue,cached,link.schoolId)){
        return;
      }
      if (retainedQueue != null &&
          (old == null ||
              {
                'conflict',
                'needsAttention',
              }.contains(retainedQueue['syncState']))) {
        throw StateError(
          'Existing ID generation requires owner review. Original queue retained.',
        );
      }
      if ((old?['inputRevision'] == inputRevision ||
              old?['ownerCloudChoiceInputRevision'] == inputRevision) &&
          old?['deleted'] != true)
        return;
      if (existingCloud?['inputRevision'] == inputRevision && retainedQueue==null) {
        // Same inputs already published: metadata restore is not a byte ACK.
        await db.applySyncedDocument(
          db.collection('documents').doc(id),
          existingCloud!,
        );
        return;
      }
      if (package == null) {
        throw StateError('ID publication changed during preparation. Retry the current revision.');
      }
      await _saveLocalStudentDocument({
        '_queueCloud': true,
        if (old == null && existingCloud != null)
          '_cloudGenerationConflict': existingCloud,
        'replaceDocumentId': id,
        'studentId': link.personId,
        'studentName': person['name'],
        'studentClass': person['class'],
        'rollNo': person['rollNo'],
        'documentKind': 'idCard',
        'inventoryCategory': 'generatedIdCard',
        'ownerRole': link.role,
        'personId': person['mobileStableId'] ?? link.personId,
        'inputRevision': inputRevision,
        'qr': qr,
        'documentName': 'School ID card • Front & back',
        'fileName': '$id.pdf',
        'mimeType': 'application/pdf',
        'fileBase64': base64Encode(package),
      });
      publicationQueued = true;
    });
    if(publicationQueued)onLocalDocumentCommitted?.call();
  }

  static Future<Map<String, dynamic>> _saveLocalStudentDocument(
    Map<String, dynamic> body,
  {
    WriteBatch? owningBatch,
  }) async {
    final originProfile = FirebaseFirestore.instance.activeProfileId;
    final owner = body['_queueCloud'] == true
        ? await CentralSchoolCloud.saved()
        : <String, dynamic>{};
    final studentId = body['studentId']?.toString().trim() ?? '';
    if (studentId.isEmpty) {
      return {'success': false, 'message': 'Student ID missing.'};
    }

    final replaceId = body['replaceDocumentId']?.toString().trim() ?? '';
    final documentId = replaceId.isNotEmpty
        ? replaceId
        : 'DOC-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
    final ref = FirebaseFirestore.instance
        .collection('_local_student_documents')
        .doc(documentId);
    final previous = (await ref.get()).data();
    final remoteBase =
        (await FirebaseFirestore.instance
                .collection('documents')
                .doc(documentId)
                .get())
            .data();
    if ((previous != null && previous['studentId'] != studentId) ||
        (remoteBase != null && remoteBase['studentId'] != studentId)) {
      throw StateError('Document belongs to another student.');
    }
    final raw = body['fileBase64']?.toString() ?? '';
    final bytes = _decodeDataUri(raw);
    if (bytes.isEmpty || bytes.length > 50 * 1024 * 1024)
      throw StateError('Document must be between 1 byte and 50 MB.');
    final safeName = _safeFileName(
      body['fileName']?.toString() ?? '$documentId.bin',
    );

    final root = await WindowsLocalStorage.localFilesDirectory();
    final profileFolder = Directory(
      '${root.path}${Platform.pathSeparator}'
      '${_safeFileName(originProfile)}',
    );
    final studentFolder = Directory(
      '${profileFolder.path}${Platform.pathSeparator}${_safeFileName(studentId)}',
    );
    await studentFolder.create(recursive: true);
    final file = File(
      '${studentFolder.path}${Platform.pathSeparator}${_safeFileName(documentId)}_${secureSetupToken(12)}_$safeName',
    );
    Uint8List? optimized;
    Uint8List? highQuality;
    Map<String, dynamic> processing = {};
    String? processingWarning;
    try {
      if (body['documentKind'] == 'feeReceipt' ||
          body['documentKind'] == 'marksheet') {
        // Financial and exam PDF originals must never be rasterized or recompressed.
        if (!utf8
            .decode(bytes.take(5).toList(), allowMalformed: true)
            .startsWith('%PDF-'))
          throw StateError('A valid immutable PDF is required.');
        processing = {
          'optimized': Uint8List.fromList(bytes),
          'highQuality': Uint8List.fromList(bytes),
          'mimeType': 'application/pdf',
          'sourceRetained': true,
          'cleanupStatus': 'Exact original school PDF retained',
        };
      } else if (body['documentKind'] == 'idCard') {
        await IdCardEngine.verifyExport(
          Uint8List.fromList(bytes),
          body['qr'].toString(),
        );
        processing = {
          'optimized': Uint8List.fromList(bytes),
          'highQuality': Uint8List.fromList(bytes),
          'mimeType': 'application/pdf',
          'targetMet': bytes.length <= DocumentProcessingEngine.setTarget ~/ 8,
          'cleanupStatus': 'Exact verified school-rendered front/back ID; vector/QR preserved',
        };
      } else
        processing = await DocumentPipeline.process(
          Uint8List.fromList(bytes),
          body['mimeType']?.toString() ?? '',
          scope: originProfile,
          edits: body['scanEdits'] == null ? null :
              Map<String, dynamic>.from(body['scanEdits'] as Map),
        );
      optimized = processing['optimized'] as Uint8List;
      highQuality = processing['highQuality'] as Uint8List;
    } catch (e) {
      if (body['_queueCloud'] == true ||
          StudentInventoryPolicy.isScan(body) ||
          {'feeReceipt','marksheet'}.contains(body['documentKind'])) rethrow;
      processingWarning =
          'Processing unavailable; original retained. ${e.runtimeType}';
    }
    if (body['_queueCloud'] == true) {
      final current = await CentralSchoolCloud.saved();
      if (current['managed'] != true ||
          current['uid'] != owner['uid'] ||
          current['schoolId'] != owner['schoolId'] ||
          current['schoolId'] !=
              FirebaseFirestore
                  .instance
                  .activeProfileIdentity['schoolSyncId'] ||
          FirebaseFirestore.instance.activeProfileId != originProfile ||
          !await FirebaseFirestore.instance.localPersistenceEnabled()) {
        throw StateError('School changed before durable document save.');
      }
    }
    // Recheck the shared quota inside the managed document-write lock,
    // against local and cached cloud rows. The UI snapshot alone is not enough.
    if (StudentInventoryPolicy.isScan(body)) {
      final db = FirebaseFirestore.instance;
      if (db.activeProfileId != originProfile) {
        throw StateError('School changed before document quota validation.');
      }
      final localRows = await db.collection('_local_student_documents')
          .where('studentId', isEqualTo: studentId).get();
      final cloudRows = await db.collection('documents')
          .where('studentId', isEqualTo: studentId).get();
      final manifest = (await db.collection('_windows_sync_manifest').get())
          .docs.where((d) => d.data()['collection'] == 'documents')
          .expand((d) => d.data()['deletedIds'] as List? ?? [])
          .toSet();
      if (db.activeProfileId != originProfile) {
        throw StateError('School changed before document save.');
      }
      final rows = <String, Map<String, dynamic>>{
        for (final row in cloudRows.docs)
          row.id: {...row.data(), 'documentId': row.id},
        for (final row in localRows.docs)
          row.id: {
            ...row.data(),
            if (row.data()['syncState'] == 'Synced' &&
                cloudRows.docs.any((remote) => remote.id == row.id))
              ...cloudRows.docs.firstWhere((remote) => remote.id == row.id).data(),
            'documentId': row.id,
          },
      };
      final usage = StudentInventoryPolicy.usage(
        rows.values.where((row) =>
            !(row['syncState'] == 'Synced' && manifest.contains(row['documentId']))),
        replacingId: documentId,
      );
      final problem = usage.problem(
        addingBytes: optimized?.length ?? 0,
        addingPages: processing['pageCount'] as int? ?? 0,
      );
      if (problem != null) throw FormatException(problem);
    }

    await file.writeAsBytes(bytes, flush: true);
    final optimizedExtension = processing['mimeType'] == 'application/pdf'
        ? 'pdf'
        : processing['mimeType'] == 'image/png'
        ? 'png'
        : 'jpg';
    final exactOriginal = {
      'idCard',
      'feeReceipt',
      'marksheet',
    }.contains(body['documentKind'] );
    final optimizedFile =exactOriginal
        ? file : File('${file.path}.optimized.$optimizedExtension');
    final highFile = exactOriginal
        ? file : File(
      '${file.path}.processed.${processing['mimeType'] == 'application/pdf' ? 'pdf' : 'jpg'}',
    );
    if (optimized != null && optimizedFile.path != file.path)
      await optimizedFile.writeAsBytes(optimized, flush: true);
    if (highQuality != null && highFile.path != file.path)
      await highFile.writeAsBytes(highQuality, flush: true);

    if (FirebaseFirestore.instance.activeProfileId != originProfile)
      throw StateError('School changed. Reopen documents.');
    final ownerRecord=body['documentKind']=='idCard'?null:
        (await FirebaseFirestore.instance.collection('students_directory').doc(studentId).get()).data();
    if (FirebaseFirestore.instance.activeProfileId != originProfile)
      throw StateError('School changed. Reopen documents.');
    // Immutable generations preserve the original and previous copy until an
    // explicit retention policy removes them; a failed metadata write rolls back.
    final metadata = <String, dynamic>{
      'documentId': documentId,
      // Persist the exact upload-file digest for every document kind. An
      // original scanned document without this hash could never finish its
      // Cloudflare-to-local CAS handoff after the broker accepted the bytes.
      'contentHash': crypto.sha256.convert(
        optimized != null && optimizedFile.path != file.path ? optimized : bytes,
      ).toString(),
      if (body['documentKind'] == 'feeReceipt') ...{
        'documentKind': 'feeReceipt',
        'inventoryCategory': 'feeReceipt',

      },
      if (body['documentKind'] == 'marksheet') ...{
        'documentKind': 'marksheet',
        'inventoryCategory': 'examMarksheet',
        'examId': body['examId'],
        'examResultId': body['examResultId'],

      },
      if (ownerRecord?['mobileStableId'] is String) ...{
        'personId':ownerRecord!['mobileStableId'], 'ownerRole':'student',
      },
      if (body['documentKind'] == 'idCard') ...{
        'documentKind': 'idCard',
        'inventoryCategory': 'generatedIdCard',
        'ownerRole': body['ownerRole'],
        'personId': body['personId'],
        'inputRevision': body['inputRevision'],
      },
      'schoolId':
          FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'],
      'studentId': studentId,
      'studentName': body['studentName'] ?? '',
      'studentClass': body['studentClass'] ?? '',
      'rollNo': body['rollNo'] ?? '',
      'documentName': body['documentName'] ?? 'Document',
      'fileName': safeName,
      'mimeType': body['mimeType'] ?? '',
      'sizeBytes': optimized?.length ?? bytes.length,
      'sourceBytes': bytes.length,
      if (StudentInventoryPolicy.isScan(body)) ...{
        'pageCount': processing['pageCount'],
        'scanQuotaVersion': 1,
      },
      'documentRevision': secureSetupToken(24),
      'baseCloudRevision':
          previous?['cloudRevision'] ??
          previous?['baseCloudRevision'] ??
          remoteBase?['documentRevision'] ??
          '',
      'baseCloudUploadedAt':
          previous?['cloudUploadedAt'] ??
          previous?['baseCloudUploadedAt'] ??
          remoteBase?['uploadedAt'],
      'cloudRevision':
          previous?['cloudRevision'] ?? remoteBase?['documentRevision'] ?? '',
      'optimizedPath': optimized != null ? optimizedFile.path : file.path,
      'processedPath': highQuality != null ? highFile.path : file.path,
      'optimizedMimeType': processing['mimeType'] ?? body['mimeType'],
      'optimizedFileName': optimized != null
          ? '$documentId.$optimizedExtension'
          : safeName,
      'targetMet': processing['targetMet'] == true,
      'cleanupStatus': processing['cleanupStatus'] ?? processingWarning,
      'optimizationReason': processing['optimizationReason'],
      'sourceRetained': processing['sourceRetained'] == true,
      'deleted': false,
      'syncState': body['_cloudGenerationConflict'] != null
          ? 'conflict'
          : body['_queueCloud'] == true
          ? 'Pending'
          : 'Local',
      if (body['_cloudGenerationConflict'] is Map) ...{
        'observedCloud': body['_cloudGenerationConflict'],
        'failureCategory': 'conflict',
        'lastError':
            'Existing published ID has different inputs; review both originals before upload.',
        'diagnosticId': 'ID_CLOUD_GENERATION_REVIEW_REQUIRED',
        'suspectedCause':
            'Missing local generation with an existing different cloud ID; revision order unknown.',
        'sourceFile': 'lib/windows_backend_bridge.dart',
        'requiredOwnerAction':
            'Sync details → Review → Verify cloud version → inspect PDFs and explicitly choose.',
      },
      'localPath': file.path,
      'originalPath': file.path,
      'retainedPaths': [
        ...(previous?['retainedPaths'] as List? ?? []),
        if (previous?['localPath'] is String) previous!['localPath'],
      ],
      'fileUrl': Uri.file(file.path).toString(),
      'uploadedBy': body['uploadedBy'] ?? 'Admin',
      'uploadedAt': DateTime.now().millisecondsSinceEpoch,
    };

    final batch = owningBatch ?? FirebaseFirestore.instance.batch();
    batch.set(ref, metadata, SetOptions(merge: true));
    if (body['_queueCloud'] == true)
      batch.set(
        FirebaseFirestore.instance
            .collection('_windows_document_outbox')
            .doc(documentId),
        metadata,
      );
    if (owningBatch == null) await batch.commit();

    return {
      'success': true,
      'documentId': documentId,
      'fileUrl': metadata['fileUrl'],
      'document': metadata,
    };
  }

  static Future<Map<String, dynamic>> _deleteLocalStudentDocument(
    Map<String, dynamic> body,
  ) async {
    final id = body['documentId']?.toString().trim() ?? '';
    if (id.isEmpty) return {'success': true};

    final ref = FirebaseFirestore.instance
        .collection('_local_student_documents')
        .doc(id);
    // Remove the index only; immutable original files remain available for recovery.
    await ref.delete();
    return {'success': true};
  }

  static List<int> _decodeDataUri(String value) {
    final clean = value.trim();
    final marker = clean.indexOf('base64,');
    final encoded = marker >= 0 ? clean.substring(marker + 7) : clean;
    if (encoded.isEmpty) return const <int>[];
    return base64Decode(encoded);
  }

  static String _normalizedUrl(String input) {
    final value = input.trim();
    final uri = Uri.tryParse(value);
    if (uri == null) return value;
    return uri.replace(fragment: '').toString();
  }

  static String _safeFileName(String input) {
    final value = input
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ');
    return value.isEmpty ? 'file' : value;
  }
}
