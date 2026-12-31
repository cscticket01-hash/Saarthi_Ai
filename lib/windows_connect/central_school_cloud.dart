import 'package:crypto/crypto.dart' as edge_crypto;
import 'managed_resumable_upload.dart';
import '../shared/school_timestamp.dart' show Timestamp;
import '../sync/edge_delivery_retry.dart';
import '../sync/live_sync_protocol.dart';

import 'dart:convert';
import 'dart:async';

import '../windows_secure_storage.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../platform/platform_config.dart';
import 'google_authorization.dart';
import 'firebase_token_cache.dart';
import 'managed_device_credentials.dart';

Object? migrationJsonValue(Object? value) {
  if (value is Timestamp)
    return {'__vsTimestamp': value.toDate().toUtc().toIso8601String()};
  if (value is DateTime)
    return {'__vsTimestamp': value.toUtc().toIso8601String()};
  if (value is Map)
    return value.map((k, v) => MapEntry(k.toString(), migrationJsonValue(v)));
  if (value is List) return value.map(migrationJsonValue).toList();
  return value;
}

bool validSchoolId(String id) => RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(id);
String tenantCollectionPath(String schoolId, String collection) {
  if (!validSchoolId(schoolId) ||
      !RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(collection)) {
    throw StateError('Invalid school data path.');
  }
  return 'schools/$schoolId/$collection';
}

Map<String, dynamic> managedSessionConfiguration(
  Map<String, dynamic> session,
  String schoolId,
  String uid,
) {
  if (session['success'] != true ||
      session['schoolId'] != schoolId ||
      session['uid'] != uid ||
      session['projectId'] != platformProjectId ||
      session['storageReady'] is! bool) {
    throw StateError('School session identity verification failed.');
  }
  final script = session['scriptUrl']?.toString() ?? '';
  final storageMode = session['storageMode']?.toString() ?? '';
  final oauthMode = storageMode == 'oauth_drive' && script.isEmpty;
  if (session['storageReady'] == true &&
      !oauthMode &&
      !RegExp(
        r'^https://script\.google\.com/macros/s/[A-Za-z0-9_-]{10,300}/exec$',
      ).hasMatch(script)) {
    throw StateError('Saved school storage configuration is invalid.');
  }
  final ready = session['storageReady'] == true;
  final googleEmail = session['googleEmail']?.toString() ?? '';
  return {
    'scriptUrl': ready ? script : '',
    'storageReady': session['storageReady'],
    'storageMode': ready ? storageMode : '',
    'googleEmail': ready ? googleEmail : '',
  };
}

Map<String, dynamic> centralSchoolData(
  Map<String, dynamic> data,
  String schoolId,
) {
  if (!validSchoolId(schoolId)) throw StateError('Invalid school identity.');
  Object? scrub(Object? value) {
    if (value is Map) {
      final result = <String, dynamic>{};
      for (final entry in value.entries) {
        final key = entry.key.toString();
        final normalized = key.toLowerCase();
        if (normalized.contains('password') ||
            (normalized.contains('token') && normalized != 'mobilelinktoken') ||
            normalized.endsWith('base64') ||
            {
              'private_key',
              'client_secret',
              'localpath',
            }.contains(normalized) ||
            (entry.value is String &&
                (entry.value as String).startsWith('data:')))
          continue;
        result[key] = scrub(entry.value);
      }
      return result;
    }
    if (value is List) return value.map(scrub).toList();
    return value;
  }

  final result = scrub(data) as Map<String, dynamic>;
  result['schoolId'] = schoolId;
  return result;
}

/// New central connection is stored separately from legacy links/authentication.
/// Disconnecting it restores the existing installation without deleting data.
enum CentralTimeoutStage { responseHeaders, responseBody }

/// Fixed sanitized stage only; retains TimeoutException owner classification.
class CentralRequestTimeout extends TimeoutException {
  CentralRequestTimeout(this.stage, [Duration budget = const Duration(seconds: 45)])
      : super('School response deadline exceeded during ${stage.name}. Pending work remains owner-managed.',
              budget);
  final CentralTimeoutStage stage;
}

class CentralSchoolCloud {
  CentralSchoolCloud({
    http.Client? client,
    this.closeClient = true,
    this.endpoint = apiUrl,
    this.expectedSchoolId,
    this.storage = const FlutterSecureStorage(),
  }) : client = client ?? http.Client();
  /// Receipt metadata only. Windows persists this before continuing a staged
  /// request; the observer never acknowledges a business record outbox.
  static Future<void> Function(Map<String, dynamic> notice)? onEdgeDelivery;
  static String Function()? edgeDeliveryProfile;
  static const apiUrl = String.fromEnvironment('SAARTHI_SCHOOL_CLOUD_URL');
  static const key = 'vidya_saarthi_central_school_v2';
  static Future<void> _pendingSessionWrite = Future<void>.value();
  static final _firebaseTokens = FirebaseTokenCache();
  static void clearFirebaseToken() => _firebaseTokens.clear();
  static Future<void> updateSession(
    String schoolId,
    Map<String, dynamic> updates, {
    String? expectedUid,
    String? expectedRefreshToken,
  }) {
    final next = _pendingSessionWrite
        .catchError((_) {})
        .then(
          (_) => WindowsSecureStorage.run(() async {
            final raw = await const FlutterSecureStorage().read(key: key);
            final current = raw == null
                ? <String, dynamic>{}
                : decodeSaved(raw);
            if (current['schoolId'] != schoolId ||
                expectedUid != null && current['uid'] != expectedUid)
              throw StateError('School connection changed.');
            if (expectedRefreshToken != null &&
                current['firebaseRefreshToken'] != expectedRefreshToken)
              throw StateError('School login changed during refresh.');
            final previousClock = current['lastLocalSeenAt'];
            final previousAccess = current['verifiedAccess'];
            current.addAll(updates);
            final nextAccess = current['verifiedAccess'];
            if (previousAccess is Map &&
                nextAccess is Map &&
                (previousAccess['serverTime'] as num? ?? 0) >
                    (nextAccess['serverTime'] as num? ?? 0))
              current['verifiedAccess'] = previousAccess;
            if (previousClock is num &&
                current['lastLocalSeenAt'] is num &&
                previousClock > current['lastLocalSeenAt'])
              current['lastLocalSeenAt'] = previousClock;
            await const FlutterSecureStorage().write(
              key: key,
              value: jsonEncode(current),
            );
          }),
        );
    _pendingSessionWrite = next.then<void>(
      (_) {},
      onError: (Object e, StackTrace s) {},
    );
    return next;
  }

  final String endpoint;
  final String? expectedSchoolId;
  final FlutterSecureStorage storage;
  final http.Client client;
  final bool closeClient;
  bool cancelled = false;
  String? _diagnosticToken;
  String? _diagnosticSchool;
  static const _reasons = {
    'SERVICE_DISABLED',
    'ACCESS_TOKEN_SCOPE_INSUFFICIENT',
    'API_KEY_SERVICE_BLOCKED',
    'API_KEY_HTTP_REFERRER_BLOCKED',
    'API_KEY_IP_ADDRESS_BLOCKED',
    'PERMISSION_DENIED',
    'UNAUTHENTICATED',
    'RATE_LIMIT_EXCEEDED',
    'RESOURCE_EXHAUSTED',
    'accessNotConfigured',
    'insufficientPermissions',
    'forbidden',
  };
  String _stage(String method, Uri uri) {
    if (uri.host == 'identitytoolkit.googleapis.com') return 'firebase_login';
    if (uri.host == 'securetoken.googleapis.com') return 'firebase_refresh';
    if (uri.host == 'firestore.googleapis.com') return 'firestore_verify';
    if (uri.host == 'www.googleapis.com' && uri.path.startsWith('/upload/'))
      return 'drive_upload';
    if (uri.host == 'www.googleapis.com' &&
        uri.path.startsWith('/drive/v3/files')) {
      return method == 'POST'
          ? 'drive_create'
          : uri.path == '/drive/v3/files'
          ? 'drive_list'
          : 'drive_read';
    }
    return 'school_cloud';
  }

  Future<void> _reportFailure(String stage, int status, String reason) async {
    if (_diagnosticToken == null ||
        _diagnosticSchool == null ||
        stage == 'school_cloud')
      return;
    try {
      // Allowlisted diagnostic metadata only. No upstream body, file ID, key or Google token.
      final request = http.Request('POST', Uri.parse(endpoint))
        ..followRedirects = false;
      request.headers.addAll({
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $_diagnosticToken',
      });
      request.body = jsonEncode({
        'action': 'setup/diagnostic',
        'schoolId': _diagnosticSchool,
        'stage': stage,
        'httpStatus': status,
        'reason': reason,
      });
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 5));
      await response.stream.drain<void>().timeout(const Duration(seconds: 5));
    } catch (_) {
      /* Never replace the original setup failure. */
    }
  }

  static bool validEndpoint(String value) {
    final u = Uri.tryParse(value);
    return u != null &&
        u.scheme == 'https' &&
        u.host.isNotEmpty &&
        u.userInfo.isEmpty &&
        !u.hasQuery &&
        !u.hasFragment &&
        (!u.hasPort || u.port == 443);
  }

  static bool get configured => validEndpoint(apiUrl);
  static Future<Map<String, dynamic>> saved() async {
    final raw = await const WindowsSecureStorage().read(key: key);
    if (raw == null) return {};
    return decodeSaved(raw);
  }

  static Map<String, dynamic> decodeSaved(String raw) {
    final value = jsonDecode(raw);
    if (value is! Map ||
        value['projectId'] != platformProjectId ||
        !validSchoolId(value['schoolId']?.toString() ?? '') ||
        (value['authProvider'] != 'cloudflare_d1' &&
            value['firebaseRefreshToken'] is! String) ||
        !validEndpoint(value['endpoint']?.toString() ?? '') ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,200}$')
            .hasMatch(value['folderId']?.toString() ?? '')) {
      throw StateError(
        'Saved school cloud identity is invalid. Existing data was retained.',
      );
    }
    return Map<String, dynamic>.from(value);
  }

  void check() {
    if (cancelled) throw SetupCancelled();
  }

  Future<Map<String, dynamic>> send(
    String method,
    Uri uri, {
    String? token,
    Object? body,
    String? contentType,
  }) async {
    check();
    final r = http.Request(method, uri)..followRedirects = false;
    if (token != null) r.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      r.headers['Content-Type'] = contentType ?? 'application/json';
      r.body = body is String ? body : jsonEncode(body);
    }
    if (uri.toString()==endpoint && uri.scheme=='https' && token!=null &&
        !r.headers.keys.any((key)=>key.toLowerCase()=='x-vidya-device-id')) {
      final identity=await saved();
      if(identity['managed']==true && identity['endpoint']==endpoint && identity['uid'] is String) {
        r.headers.addAll(await ManagedDeviceCredentials.headers(
          accountUid:identity['uid'],endpoint:endpoint));
      }
    }
    // Managed storage can spend up to 90 seconds in Apps Script. Leave room
    // for broker preparation and a sleeping host without replaying mutations.
    final action = body is Map ? body['action'] : null;
    final budget = uri.toString() == endpoint &&
            action is String &&
            action.isNotEmpty
        ? const Duration(seconds: 120)
        : const Duration(seconds: 45);
    var headersReceived = false;
    // A single budget covers headers AND the complete response body.
    // Timing out the caller does not prove the server failed to commit; only
    // the existing owner may retry the same durable operation and verify ACK.
    final response = await (() async {
      final stream = await client.send(r);
      headersReceived = true;
      return http.Response.fromStream(stream);
    })().timeout(budget, onTimeout: () =>
      throw CentralRequestTimeout(headersReceived
        ? CentralTimeoutStage.responseBody : CentralTimeoutStage.responseHeaders, budget));
    check();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final stage = _stage(method, uri);
      Map errorBody = {};
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map) errorBody = parsed;
      } catch (_) {}
      final error = errorBody['error'];
      String reason = 'UNKNOWN';
      if (error is Map) {
        final details = error['details'];
        final errors = error['errors'];
        final candidates = [
          error['status'],
          if (details is List)
            ...details.whereType<Map>().map((d) => d['reason']),
          if (errors is List)
            ...errors.whereType<Map>().map((d) => d['reason']),
        ];
        for (final candidate in candidates.reversed) {
          if (_reasons.contains(candidate)) {
            reason = candidate;
            break;
          }
        }
      }
      await _reportFailure(stage, response.statusCode, reason);
      final labels = {
        'firebase_login': 'Firebase sign-in',
        'firebase_refresh': 'Firebase refresh',
        'firestore_verify': 'Firestore verification',
        'drive_list': 'Google Drive folder search',
        'drive_create': 'Google Drive folder creation',
        'drive_read': 'Google Drive access',
        'drive_upload': 'Google Drive upload',
        'school_cloud': 'Central school API',
      };
      String detail = reason == 'UNKNOWN' ? '' : ' [$reason]';
      final recordConflict = uri.toString() == endpoint &&
          response.statusCode == 409 && body is Map &&
          body['action'] == 'managed/records' &&
          (errorBody['code'] == 'RECORD_REVISION_CONFLICT' ||
              errorBody['code'] == 'OPERATION_ID_CONFLICT' ||
              errorBody['message'] == 'Record revision conflict');
      if (recordConflict) detail = ' Record revision conflict.';
      const syncFailures = {
        'DEVICE_ROLLOUT_DISABLED': 'Device management is not enabled for this server.',
        'REAUTHORIZATION_REQUIRES_NEW_CREDENTIAL': 'Fresh school login must authorize a new PC credential.',
        'DEVICE_LIMIT_REACHED': 'Five PCs are already authorized. Revoke another PC before adding this one.',
        'DEVICE_AUTHORIZATION_REJECTED': 'This PC authorization was revoked or is invalid. School login is required.',
        'DEVICE_PROOF_REQUIRED': 'PC authorization proof is required.',
        'DEVICE_FRESH_LOGIN_REQUIRED': 'Fresh school password login is required to authorize this PC.',
        'DEVICE_CREDENTIAL_CONFLICT': 'PC authorization needs school administrator review.',
        'IMPORT_DISABLED': 'Controlled student import is not enabled on this server.',
        'IMPORT_SOURCE_CHANGED': 'Import Sheet changed after preview. Review a new preview before committing.',
        'SCRIPT_OPERATION_FAILED': 'School Google storage rejected the operation. Existing data and pending changes are retained; owner diagnostics are required.',
        'SCRIPT_TIMEOUT': 'School Google storage timed out. Pending changes are retained; retry is delayed.',
        'SCRIPT_QUOTA_EXCEEDED': 'School Google storage quota is temporarily exhausted. Pending changes are retained.',
        'FIREBASE_QUOTA_EXCEEDED': 'Central database quota is temporarily exceeded. Retry shortly or upgrade the backend plan.',
        'CLOUDFLARE_QUOTA_EXCEEDED': 'Cloudflare edge sync quota is temporarily exceeded. Pending changes are retained.',
        'PROVIDER_PRESSURE_UNAVAILABLE': 'Central sync coordination is temporarily unavailable. Pending changes are retained.',
        'SCRIPT_PERMISSION_DENIED': 'School Google storage authorization needs owner review. Pending changes are retained.',
        'RECORD_REVISION_CONFLICT': 'Record revision conflict.',
        'OPERATION_ID_CONFLICT': 'Sync operation ID conflict. Original operation retained; review before retrying.',
        'SCHOOL_STORAGE_NOT_CONNECTED': 'School storage is not connected. Ask the developer to verify the existing school storage binding.',
        'SCRIPT_MIGRATION_PENDING': 'School data organization is in progress. Pending changes are retained.',
        'LIVE_LEGACY_WRITE_FENCED': 'School sync migration is in progress. Saved changes are retained.',
        'LIVE_MIGRATION_NOT_ACTIVE': 'Live delivery is not active for this collection. Saved changes are retained.',
        'LIVE_MIGRATION_ADMISSION_BUSY': 'School sync is busy. Saved changes are retained for retry.',
        'LIVE_SNAPSHOT_REQUIRED': 'Retained live history requires a verified school snapshot. Saved changes are retained.',
        'LIVE_PROTOCOL_REQUIRED': 'This school requires the current sync app. Saved changes are retained.',
        'SCRIPT_MIGRATION_CONFLICT': 'School migration needs review. Both versions are retained.',
        'SCRIPT_IDENTITY_MISMATCH': 'School storage identity verification failed. Pending changes are retained.',
        'SCRIPT_SIGNED_RESPONSE_UNVERIFIED': 'The school Apps Script returned no authenticated school identity. Verify the existing school /exec deployment and its school-bound credentials; pending changes are retained.',
      };
      final diagnosticCode = uri.toString() == endpoint &&
              syncFailures.containsKey(errorBody['code'])
          ? errorBody['code'] as String
          : '';
      if (diagnosticCode.isNotEmpty) {
        detail = ' [$diagnosticCode] ${syncFailures[diagnosticCode]}';
      }
      // Server messages are accepted only from the configured central endpoint,
      // and only when they exactly match a fixed, non-secret public explanation.
      const publicMessages = {
        'Import preview changed or expired',
        'School membership is inactive',
        'Another school is not accessible',
        'Legacy school administrator proof is required',
        'Legacy school is already assigned to another tenant',
        'Drive must belong to the same school Google account',
        'School Drive folder is not accessible',
        'Drive ownership or school marker is invalid',
        'Verify the existing installation trial first',
        'Update and prepare the managed Apps Script for this School ID',
        'Script is not prepared for this school',
        'Developer must connect this school Apps Script first',
        'Existing storage retained. Developer must approve replacing this school Drive connection',
      };
      if (uri.toString() == endpoint &&
          diagnosticCode.isEmpty &&
          publicMessages.contains(errorBody['message']))
        detail = ' ${errorBody['message']}.';
      final action = uri.toString() == endpoint && body is Map
          ? body['action']
          : null;
      final actionLabel = {
        'onboard': 'onboarding',
        'status': 'identity verification',
        'migration/import': 'legacy migration',
        'drive/link': 'Drive ownership verification',
        'profile/initialize': 'school profile setup',
      }[action];
      final endpointLabel =
          labels[stage]! + (actionLabel == null ? '' : ' ($actionLabel)');
      final help =
          {
            'SERVICE_DISABLED': 'The developer must enable this API in the OAuth project; school data is retained.',
            'accessNotConfigured': 'The developer must enable Google Drive API in the OAuth project; school data is retained.',
            'ACCESS_TOKEN_SCOPE_INSUFFICIENT':
                'Reconnect the same Google account and allow Drive permission.',
            'insufficientPermissions':
                'Reconnect the same Google account and allow Drive permission.',
          }[reason] ??
          (recordConflict
              ? 'Both versions are retained. Review the conflicting record before retrying.'
              : response.statusCode == 401
              ? 'Reconnect the same school Google account.'
              : 'Retry the same school; existing data is retained.');
      final reference = errorBody['requestId'];
      final ref =
          reference is String &&
              RegExp(r'^[a-f0-9-]{36}$').hasMatch(reference) &&
              uri.toString() == endpoint
          ? ' Ref: $reference.'
          : '';
      throw CentralCloudException(
        response.statusCode,
        stage,
        '$endpointLabel failed (HTTP ${response.statusCode}).$detail $help$ref',
        diagnosticCode: diagnosticCode,
        retryAfterMs: errorBody['retryAfterMs'] is num
            ? (errorBody['retryAfterMs'] as num).toInt().clamp(0, 86400000).toInt() : 0,
        invalidRefresh:
            stage == 'firebase_refresh' &&
            response.statusCode == 400 &&
            {
              'INVALID_REFRESH_TOKEN',
              'TOKEN_EXPIRED',
              'USER_DISABLED',
              'USER_NOT_FOUND',
              'INVALID_GRANT',
            }.contains(error is Map ? error['message'] : error),
      );
    }
    if (response.body.isEmpty) return {};
    final value = jsonDecode(response.body);
    if (value is! Map) throw StateError('Invalid school cloud response.');
    return Map<String, dynamic>.from(value);
  }

  static String uploadIdentity(String school, String owner, String slot, String raw) {
    if (school.isEmpty || owner.isEmpty || slot.isEmpty) throw StateError('Stable school/file owner required.');
    final encoded = raw.contains(',') ? raw.split(',').last : raw;
    return edge_crypto.sha256.convert(utf8.encode(jsonEncode([school, owner, slot,
      edge_crypto.sha256.convert(base64Decode(encoded)).toString()]))).toString();
  }

  /// Match the broker's immutable single-record queue ticket. A 64-char
  /// opaque token by itself is not proof that the staged operation is ours.
  static String expectedRecordStageTicket(Map<String,dynamic> body) {
    final school=body['schoolId'],collection=body['collection'],
        id=body['id'],operationId=body['operationId'];
    if(school is! String||!validSchoolId(school)||
        collection is! String||collection.isEmpty||
        id is! String||id.isEmpty||
        operationId is! String||
        !RegExp(r'^[A-Za-z0-9_-]{16,100}$').hasMatch(operationId))
      throw StateError('Original school-scoped operation identity required.');
    return edge_crypto.sha256.convert(utf8.encode(
      jsonEncode([school,'managed_records',[collection,id,operationId]]))).toString();
  }

  Future<Map<String, dynamic>> api(
    Map<String, dynamic> body, {
    String? token,
    // Opt-in *transport* boundary for a future two-phase queue owner.
    // The existing version-safe record/file callers MUST keep the default:
    // a staged receipt is not a canonical revision or a Drive file ID.
    bool returnAfterDurableCloudflareHandoff = false,
  }) async {
    final receiptProfile = edgeDeliveryProfile?.call();
    final origin = expectedSchoolId != null ? await saved() : null;
    if (expectedSchoolId != null &&
        (origin?['schoolId'] != expectedSchoolId ||
         (body['schoolId'] != null && body['schoolId'] != expectedSchoolId) ||
         (receiptProfile != null && edgeDeliveryProfile?.call() != receiptProfile))) {
      throw StateError('School changed or foreign operation blocked.');
    }
    if (!validEndpoint(endpoint))
      throw StateError(
        'Developer must configure the central school cloud service. Schools do not need Firebase configuration.',
      );
    final action=body['action'];
    final documentStage = action=='managed/document/stage/resumable' &&
        body['document'] is Map && body['uploadKey'] is String;
    final mediaRecordStage = action=='managed/record/media/stage/resumable' &&
        body['record'] is Map && body['uploadKey'] is String;
    final fileSidecarStage = documentStage || mediaRecordStage;
    final staged = action=='managed/records' && body['operation']!='read' && body['syncProtocol']==2
        || action=='managed/records/batch'
        || {'managed/file/upload','managed/file/upload/resumable'}.contains(action) && body['uploadKey'] is String
        || fileSidecarStage;
    Object? ordered(Object? value) {
      if (value is Map) {
        final keys = value.keys.map((key) => key.toString()).toList()..sort();
        return {for (final key in keys) key: ordered(value[key])};
      }
      if (value is List) return value.map(ordered).toList();
      return value;
    }
    final source = fileSidecarStage && onEdgeDelivery != null
        // The identity remains stable across every chunk and after a retry.
        ? edge_crypto.sha256.convert(utf8.encode(jsonEncode([
            body['schoolId'], body['uploadKey'],
            ((documentStage ? body['document'] : body['record']) as Map)['operationId'],
            body['sha256'],
          ]))).toString()
        : staged && action != 'managed/file/upload/resumable' && onEdgeDelivery != null
        ? edge_crypto.sha256.convert(utf8.encode(
            jsonEncode(ordered(migrationJsonValue(body))))).toString()
        : null;
    if (returnAfterDurableCloudflareHandoff &&
        (!staged || source == null || onEdgeDelivery == null)) {
      throw StateError(
        'Durable Cloudflare handoff requires an installed school-scoped receipt journal.',
      );
    }
    Future<void> observe(Map<String, dynamic> proof) async {
      final observer = onEdgeDelivery;
      if (source == null || observer == null ||
          proof['cloudflareAccepted'] != true ||
          proof['edgeDeliveryVersion'] != 1 && proof['driveState'] != 'verified') return;
      await observer({
        'source': source, 'schoolId': body['schoolId'], 'action': action,
        'profileId': receiptProfile,
        if (action == 'managed/records' && returnAfterDurableCloudflareHandoff &&
            {'pending','verified'}.contains(proof['driveState']) &&
            proof['delivery'] is Map &&
            (proof['delivery'] as Map)['lane']=='records' &&
            (proof['delivery'] as Map)['id']==expectedRecordStageTicket(body))
          'handoffAuthorized': true,
        if (fileSidecarStage && returnAfterDurableCloudflareHandoff &&
            {'pending','verified'}.contains(proof['driveState'])) ...{
          'handoffAuthorized': true,
          'fileSha256': body['sha256'],
          if (mediaRecordStage) 'mediaSourceHash': (body['record'] as Map)['sourceHash'],
        },
        if (documentStage) ...{
          'collection': 'documents',
          'id': (body['document'] as Map)['id'],
          'originalOperationId': (body['document'] as Map)['operationId'],
          'operation': 'write',
        },
        if (mediaRecordStage) ...{
          'collection': (body['record'] as Map)['collection'],
          'id': (body['record'] as Map)['id'],
          'originalOperationId': (body['record'] as Map)['operationId'],
          'operation': 'write',
        },
        if (!fileSidecarStage && body['collection'] is String) 'collection': body['collection'],
        if (!fileSidecarStage && body['id'] is String) 'id': body['id'],
        if (!fileSidecarStage && body['operationId'] is String) 'originalOperationId': body['operationId'],
        if (!fileSidecarStage && (body['operation'] == 'write' || body['operation'] == 'delete')) 'operation': body['operation'],
        'proof': {
          for (final key in ['success', 'schoolId', 'cloudflareAccepted',
            'edgeDeliveryVersion', 'driveState', 'delivery', 'committed', 'fileId'])
            if (proof.containsKey(key)) key: proof[key],
          'edgeDeliveryVersion': 1,
          if (action == 'managed/records/batch' && proof['driveState'] == 'verified')
            'batchComplete': proof['acknowledgements'] is List &&
                (proof['acknowledgements'] as List).isNotEmpty &&
                (proof['acknowledgements'] as List).every((row) => row is Map && row['success'] == true),
        },
      });
    }

    var result=await send('POST', Uri.parse(endpoint), token: token,
        body: {...negotiateLiveSync(body), if(staged) 'edgeDeliveryVersion': 1});
    // The independent receipt owner already controls polling schedules.
    // An explicit authenticated status request is a single read, not a
    // foreground mutation that needs an implicit long-poll to completion.
    if (action == 'managed/cloudflare/operation') {
      final ticket = result['delivery'];
      if (result['success'] != true ||
          result['schoolId'] != body['schoolId'] ||
          result['cloudflareAccepted'] != true ||
          !{'pending','verified'}.contains(result['driveState']) ||
          (result['driveState'] == 'pending' &&
            (result['edgeDeliveryVersion'] != 1 || ticket is! Map ||
             ticket['lane'] != body['lane'] || ticket['id'] != body['id']))) {
        throw StateError('Unverified Cloudflare delivery status; original retained.');
      }
      check();
      if (origin != null) {
        final current = await saved();
        if (current['schoolId'] != origin['schoolId'] ||
            current['uid'] != origin['uid']) {
          throw StateError('School changed during delivery status.');
        }
      }
      return result;
    }
    final deadline=DateTime.now().add(const Duration(seconds: 90));
    Map<String, dynamic>? acceptedTicket;
    var receiptRetained = false;
    while(result['edgeDeliveryVersion']==1 && result['delivery'] is Map) {
      final ticket=Map<String,dynamic>.from(result['delivery'] as Map);
      if(result['success']!=true || result['schoolId']!=body['schoolId'] ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(ticket['id']?.toString()??'') ||
          !RegExp(r'^(records|file-[a-f0-9]{64})$').hasMatch(ticket['lane']?.toString()??'')) {
        throw StateError('Unverified Cloudflare delivery receipt; local work retained.');
      }
      if ((ticket['lane'].toString().startsWith('file-') &&
              ticket['lane'] != 'file-${ticket['id']}') ||
          (acceptedTicket != null &&
              (acceptedTicket['lane'] != ticket['lane'] ||
               acceptedTicket['id'] != ticket['id']))) {
        throw StateError('Cloudflare delivery identity changed; local work retained.');
      }
      if (returnAfterDurableCloudflareHandoff) {
        if (fileSidecarStage) {
          final expected = edge_crypto.sha256.convert(utf8.encode(jsonEncode([
            body['schoolId'], body['uploadKey'],
          ]))).toString();
          if (ticket['lane'] != 'file-$expected' || ticket['id'] != expected)
            throw StateError('Cloudflare document ticket is not bound to its file.');
        } else if (action!='managed/records' ||
                   ticket['lane']!='records' ||
                   ticket['id']!=expectedRecordStageTicket(body)) {
          throw StateError('Cloudflare stage ticket is not bound to the original operation.');
        }
      }
      acceptedTicket ??= ticket;
      check();
      if(origin!=null){final current=await saved();if(current['schoolId']!=origin['schoolId']||current['uid']!=origin['uid'])throw StateError('School changed during delivery.');}
      if (!receiptRetained) {
        await observe(result);
        receiptRetained = true;
      }
      // A future two-phase client owner can stop foreground network waiting
      // here only after the exact stage ticket was persisted. This result
      // must never be passed to acknowledgeOutbox or a fileId consumer.
      // Existing callers keep polling for their original canonical Drive
      // revision because this opt-in is deliberately disabled by default.
      if (returnAfterDurableCloudflareHandoff &&
          result['cloudflareAccepted'] == true &&
          result['driveState'] == 'pending') {
        return {...result, 'cloudflareHandoffVersion': 1};
      }
      final retry = edgeDeliveryRetry(result['deliveryStatus'], DateTime.now());
      if (retry != null) {
        throw CentralCloudException(503, 'school_cloud',
            'Cloudflare retained the request; Google storage delivery will retry. '
            '[${retry.code}]', diagnosticCode: retry.code,
            retryAfterMs: retry.retryAfterMs);
      }
      if(DateTime.now().isAfter(deadline))throw CentralCloudException(503,'school_cloud',
          'Cloudflare retained the request; Google Drive verification is pending.',diagnosticCode:'EDGE_DELIVERY_PENDING');
      // Long-poll the authenticated owner; never resend a new business operation.
      result=await send('POST',Uri.parse(endpoint),token:token,body:{'action':'managed/cloudflare/operation',
        'schoolId':body['schoolId'],'lane':ticket['lane'],'id':ticket['id'],'waitMillis':20000});
    }
    if (returnAfterDurableCloudflareHandoff && fileSidecarStage &&
        result['success'] == true &&
        result['schoolId'] == body['schoolId'] &&
        result['cloudflareAccepted'] == true &&
        result['driveState'] == 'verified') {
      // A replay may already have finished at Google. It still has an
      // immutable R2/DO owner and must first persist its authenticated
      // ticket; no second original business operation may be submitted.
      final proof = documentStage
          ? result['documentRecord'] : result['mediaRecord'];
      if (proof is! Map || proof['fileId'] != result['fileId'] ||
          proof['recordRevision'] is! String ||
          (proof['recordRevision'] as String).isEmpty) {
        throw StateError('Provider file completion has no matching record proof.');
      }
      final expected = edge_crypto.sha256.convert(utf8.encode(jsonEncode([
        body['schoolId'],body['uploadKey'],
      ]))).toString();
      final verified = <String,dynamic>{
        ...result,'edgeDeliveryVersion':1,
        'delivery':{'id':expected,'lane':'file-$expected'},
      };
      // Journal stays pending until the existing local CAS owner commits.
      // Replay of an already completed server file must not strand that CAS
      // behind a locally completed receipt that will never be polled again.
      await observe(verified);
      return {...verified,'cloudflareHandoffVersion':1};
    }
    if (acceptedTicket != null &&
        (result['schoolId'] != body['schoolId'] ||
         result['success'] != true || result['driveState'] != 'verified')) {
      throw StateError('Google Drive acknowledgement unverified; local work retained.');
    }
    if (result['success'] == true && result['schoolId'] == body['schoolId'] &&
        result['driveState'] == 'verified') await observe(result);
    return result;
  }

  Future<Map<String, dynamic>> connect(
    GoogleSetupAccount account,
    String name, {
    Map<String, dynamic>? migration,
    void Function(String stage)? progress,
  }) async {
    final old = await saved();
    final result = await api({
      'action': 'onboard',
      'schoolName': name,
      'googleAccessToken': account.accessToken,
      if (old.isNotEmpty) 'expectedSchoolId': old['schoolId'],
    });
    final school = result['schoolId']?.toString() ?? '';
    if (!validSchoolId(school) ||
        result['projectId'] != platformProjectId ||
        result['email'] != account.email ||
        result['customToken'] is! String ||
        result['uid'] is! String ||
        (result['uid'] as String).isEmpty ||
        (old.isNotEmpty && old['schoolId'] != school))
      throw StateError('School cloud identity verification failed.');
    final auth = await send(
      'POST',
      Uri.https(
        'identitytoolkit.googleapis.com',
        '/v1/accounts:signInWithCustomToken',
        {'key': platformApiKey},
      ),
      body: {'token': result['customToken'], 'returnSecureToken': true},
    );
    if (auth['idToken'] is! String ||
        auth['refreshToken'] is! String ||
        (auth['idToken'] as String).isEmpty ||
        (auth['refreshToken'] as String).isEmpty)
      throw StateError('School Firebase login failed.');
    // The official custom-token response has no localId. Bind the session to
    // the UID verified from this ID token by the authenticated central API.
    final verified = await api({
      'action': 'status',
      'schoolId': school,
    }, token: auth['idToken']);
    if (verified['uid'] != result['uid'] ||
        verified['schoolId'] != school ||
        verified['projectId'] != platformProjectId ||
        (auth['localId'] != null && auth['localId'] != verified['uid']))
      throw StateError('School Firebase identity verification failed.');
    _diagnosticToken = auth['idToken'];
    _diagnosticSchool = school;
    // Also verify deployed security rules allow this tenant before saving.
    await send(
      'GET',
      Uri.parse(
        '$platformFirestoreUrl/schools/$school/school_config?pageSize=1',
      ),
      token: auth['idToken'],
    );
    progress?.call('firebase');
    if (migration != null) {
      final records = migration['records'] as List;
      // Small independently retryable create-only batches. Never overwrite target
      // records or remove source records/files/credentials.
      for (var i = 0; i < records.length; i += 10) {
        await api({
          'action': 'migration/import',
          'schoolId': school,
          'sourceProjectId': migration['projectId'],
          'sourceAdminToken': migration['token'],
          'records': migrationJsonValue(
            records.sublist(i, (i + 10).clamp(0, records.length)),
          ),
        }, token: auth['idToken']);
      }
    }
    final folder = await ensureFolder(
      account.accessToken,
      school,
      old['folderId']?.toString(),
    );
    await api({
      'action': 'drive/link',
      'schoolId': school,
      'folderId': folder,
      'googleAccessToken': account.accessToken,
    }, token: auth['idToken']);
    progress?.call('drive');
    final connection = <String, dynamic>{
      'schemaVersion': 2,
      'projectId': platformProjectId,
      'schoolId': school,
      'schoolName': name,
      'uid': verified['uid'],
      'email': account.email,
      'photoUrl': account.photoUrl,
      'displayName': account.displayName,
      'accountSub': account.subject,
      'endpoint': endpoint,
      'folderId': folder,
      'firebaseRefreshToken': auth['refreshToken'],
      'googleRefreshToken': account.refreshToken.isNotEmpty
          ? account.refreshToken
          : old['googleRefreshToken'] ?? '',
      'googleAccessToken': account.accessToken,
      'googleExpiresAt':
          DateTime.now().millisecondsSinceEpoch + account.expiresIn * 1000,
    };
    // One encrypted write, only after Firebase rules and school-owned Drive verify.
    check();
    await WindowsSecureStorage.run(
      () => storage.write(key: key, value: jsonEncode(connection)),
    );
    return connection;
  }

  Future<String> ensureFolder(
    String token,
    String school,
    String? previous,
  ) async {
    if (previous != null && previous.isNotEmpty) {
      final folder = await send(
        'GET',
        Uri.https('www.googleapis.com', '/drive/v3/files/$previous', {
          'fields': 'id,trashed,appProperties,mimeType',
        }),
        token: token,
      );
      if (folder['trashed'] == true ||
          folder['appProperties']?['schoolId'] != school ||
          folder['mimeType'] != 'application/vnd.google-apps.folder')
        throw StateError(
          'Saved school Drive folder is unavailable. No replacement was created.',
        );
      return previous;
    }
    // Recover an interrupted setup by the server-assigned school marker, not name.
    final matches = <Map>[];
    String? page;
    do {
      final list = await send(
        'GET',
        Uri.https('www.googleapis.com', '/drive/v3/files', {
          'q':
              "trashed = false and mimeType = 'application/vnd.google-apps.folder' and appProperties has { key='schoolId' and value='$school' }",
          'fields': 'files(id),nextPageToken',
          if (page != null) 'pageToken': page,
        }),
        token: token,
      );
      matches.addAll((list['files'] as List? ?? []).whereType<Map>());
      final next = list['nextPageToken']?.toString();
      if (next != null && next == page)
        throw StateError('Repeated Drive page. Setup stopped safely.');
      page = next;
    } while (page != null && page.isNotEmpty);
    if (matches.length > 1)
      throw StateError(
        'Multiple school Drive folders found. Automatic replacement is blocked.',
      );
    if (matches.isNotEmpty) return matches.single['id'].toString();
    final folder = await send(
      'POST',
      Uri.https('www.googleapis.com', '/drive/v3/files', {'fields': 'id'}),
      token: token,
      body: {
        'name': 'Vidya Saarthi School',
        'mimeType': 'application/vnd.google-apps.folder',
        'appProperties': {'schoolId': school},
      },
    );
    final id = folder['id']?.toString() ?? '';
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,200}$').hasMatch(id))
      throw StateError('Drive folder creation did not return an identifier.');
    return id;
  }

  static Future<String> firebaseToken() async {
    final data = await saved();
    if (data.isEmpty) throw StateError('School cloud is not connected.');
    if (data['managed'] == true) {
      // Endpoint, tenant and account all bind the cache. Login/logout clear it.
      final identity = jsonEncode([
        data['endpoint'],
        data['projectId'],
        data['schoolId'],
        data['uid'],
      ]);
      return _firebaseTokens.get(identity, () => _refreshFirebaseToken(data));
    }
    return (await _refreshFirebaseToken(data)).token;
  }

  static Future<({String token, int expiresAt})> _refreshFirebaseToken(
    Map<String, dynamic> data,
  ) async {
    final cloud = CentralSchoolCloud(endpoint: data['endpoint']);
    try {
      final response = await cloud.send(
        'POST',
        Uri.https('securetoken.googleapis.com', '/v1/token', {
          'key': platformApiKey,
        }),
        body:
            'grant_type=refresh_token&refresh_token=${Uri.encodeQueryComponent(data['firebaseRefreshToken'])}',
        contentType: 'application/x-www-form-urlencoded',
      );
      if (response['user_id'] != data['uid'] || response['id_token'] is! String)
        throw StateError('Firebase school identity changed.');
      final session = await cloud.api({
        'action': data['managed'] == true ? 'managed/session' : 'status',
        'schoolId': data['schoolId'],
      }, token: response['id_token']);
      final configuration = data['managed'] == true
          ? managedSessionConfiguration(session, data['schoolId'], data['uid'])
          : <String, dynamic>{};
      await updateSession(
        data['schoolId'],
        {
          ...configuration,
          'firebaseRefreshToken':
              response['refresh_token'] ?? data['firebaseRefreshToken'],
        },
        expectedUid: data['uid'],
        expectedRefreshToken: data['firebaseRefreshToken'],
      );
      final seconds =
          int.tryParse(response['expires_in']?.toString() ?? '') ?? 0;
      return (
        token: response['id_token'] as String,
        expiresAt: DateTime.now().millisecondsSinceEpoch + seconds * 1000,
      );
    } finally {
      cloud.close();
    }
  }

  static final Map<String, Future<String>> _googleRefreshInFlight = {};

  Future<String> googleToken(Map<String, dynamic> data) async {
    if ((data['googleExpiresAt'] as num? ?? 0) >
        DateTime.now().millisecondsSinceEpoch + 60000)
      return data['googleAccessToken'];
    if ((data['googleRefreshToken']?.toString() ?? '').isEmpty ||
        !GoogleAuthorization.validBrokerUrl(GoogleAuthorization.brokerUrl))
      throw StateError(
        'Google permission expired. Reconnect the same school account.',
      );
    final schoolKey = (data['schoolId']?.toString() ?? '').trim();
    final existing = _googleRefreshInFlight[schoolKey];
    if (existing != null) {
      return existing;
    }
    final future = () async {
      final refreshed = await send(
        'POST',
        Uri.parse(GoogleAuthorization.brokerUrl).replace(path: '/oauth/refresh'),
        body: {'refresh_token': data['googleRefreshToken']},
      );
      if (refreshed['access_token'] is! String || refreshed['expires_in'] is! num)
        throw StateError('Google session refresh failed.');
      final token = refreshed['access_token'] as String;
      final expiresAt = DateTime.now().millisecondsSinceEpoch +
          (refreshed['expires_in'] as num).toInt() * 1000;
      data['googleAccessToken'] = token;
      data['googleExpiresAt'] = expiresAt;
      // Merge only Google session fields so a concurrent Firebase refresh is retained.
      final latest = await saved();
      if (latest['schoolId'] != data['schoolId'])
        throw StateError('School connection changed. Retry.');
      await updateSession(data['schoolId'], {
        'googleAccessToken': token,
        'googleExpiresAt': expiresAt,
      });
      return token;
    }();
    _googleRefreshInFlight[schoolKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_googleRefreshInFlight[schoolKey], future)) {
        _googleRefreshInFlight.remove(schoolKey);
      }
    }
  }

  Future<Map<String, dynamic>> upload(
    String name,
    String mime,
    String raw, {
    String? uploadKey,
  }) async {
    final data = await saved();
    if (data.isEmpty) throw StateError('School Drive is not connected.');
    if (expectedSchoolId != null && data['schoolId'] != expectedSchoolId)
      throw StateError('School changed before upload.');
    if (data['managed'] == true && uploadKey != null) {
      final encoded = raw.contains(',') ? raw.split(',').last : raw;
      // Small files and mixed-version deployments retain the verified full upload.
      if (encoded.length >= 700000) {
        final capability = await api({'action':'managed/storage/check',
          'schoolId':data['schoolId']}, token:await firebaseToken());
        if (capability['uploadResumableVersion'] == 1 &&
            capability['brokerUploadResumableVersion'] == 1) {
          return uploadManagedChunks(schoolId:data['schoolId'],uploadKey:uploadKey,
            name:name,mime:mime,bytes:base64Decode(encoded),request:(body) async {
              final current = await saved();
              if (current['schoolId'] != data['schoolId'] || current['uid'] != data['uid']) {
                throw StateError('School changed before upload.');
              }
              check();
              return api(body,token:await firebaseToken());
            });
        }
      }
    }
    if (data['managed'] == true)
      return api({
        'action': 'managed/file/upload',
        if (uploadKey != null) 'uploadKey': uploadKey,
        'schoolId': data['schoolId'],
        'name': name,
        'mime': mime,
        'base64': raw.contains(',') ? raw.split(',').last : raw,
      }, token: await firebaseToken());
    final token = await googleToken(data);
    final bytes = base64Decode(raw.contains(',') ? raw.split(',').last : raw);
    if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024)
      throw StateError('School file must be between 1 byte and 20 MB.');
    final boundary = 'vs_${secureSetupToken(18)}';
    final metadata = jsonEncode({
      'name': name,
      'parents': [data['folderId']],
      'appProperties': {'schoolId': data['schoolId']},
    });
    final request =
        http.Request(
            'POST',
            Uri.https('www.googleapis.com', '/upload/drive/v3/files', {
              'uploadType': 'multipart',
              'fields': 'id,webViewLink',
            }),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $token',
            'Content-Type': 'multipart/related; boundary=$boundary',
          })
          ..bodyBytes = [
            ...utf8.encode(
              '--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$metadata\r\n--$boundary\r\nContent-Type: ${RegExp(r"^[a-zA-Z0-9.+-]+/[a-zA-Z0-9.+-]+$").hasMatch(mime) ? mime : 'application/octet-stream'}\r\n\r\n',
            ),
            ...bytes,
            ...utf8.encode('\r\n--$boundary--\r\n'),
          ];
    final response = await http.Response.fromStream(
      await client.send(request).timeout(const Duration(seconds: 90)),
    );
    check();
    if (response.statusCode < 200 || response.statusCode >= 300)
      throw StateError(
        'School Drive upload failed (HTTP ${response.statusCode}). Existing files were retained.',
      );
    final file = jsonDecode(response.body) as Map;
    return {
      'fileId': file['id'],
      'fileUrl':
          file['webViewLink'] ??
          'https://drive.google.com/file/d/${file['id']}/view',
    };
  }

  Future<void> backup() async {
    final connection = await saved();
    if (connection.isEmpty) throw StateError('Connect school cloud first.');
    if (connection['managed'] == true) {
      await api({
        'action': 'managed/backup',
        'schoolId': connection['schoolId'],
      }, token: await firebaseToken());
      return;
    }
    final token = await firebaseToken();
    final records = <String, dynamic>{};
    for (final collection in [
      'students_directory',
      'teachers_directory',
      'attendance_records',
      'teacher_attendance',
      'school_config',
      'school_settings',
      'school_notices',
      'fee_payments',
      'fee_ledger',
      'fee_settings',
      'school_expenses',
      'school_calendar',
      'exam_results',
      'teacher_salary',
      'documents',
      'exams',
      'exam_center_results',
    ]) {
      final documents = <dynamic>[];
      String? page;
      do {
        final result = await send(
          'GET',
          Uri.parse(
            '$platformFirestoreUrl/${tenantCollectionPath(connection['schoolId'], collection)}',
          ).replace(
            queryParameters: {
              'pageSize': '500',
              if (page != null) 'pageToken': page,
            },
          ),
          token: token,
        );
        documents.addAll(result['documents'] as List? ?? []);
        final next = result['nextPageToken']?.toString();
        if (next != null && next == page)
          throw StateError('Repeated backup page.');
        page = next;
      } while (page != null && page.isNotEmpty);
      records[collection] = documents;
    }
    if ((await saved())['schoolId'] != connection['schoolId'])
      throw StateError('School changed during backup.');
    final at = DateTime.now().toUtc();
    final contents = jsonEncode({
      'schemaVersion': 2,
      'schoolId': connection['schoolId'],
      'createdAt': at.toIso8601String(),
      'firestoreDocuments': records,
    });
    final file = await upload(
      'School_Backup_${at.millisecondsSinceEpoch}.json',
      'application/json',
      base64Encode(utf8.encode(contents)),
    );
    await send(
      'PATCH',
      Uri.parse(
        '$platformFirestoreUrl/schools/${connection['schoolId']}/backups/${at.millisecondsSinceEpoch}',
      ),
      token: token,
      body: {
        'fields': {
          'schoolId': {'stringValue': connection['schoolId']},
          'fileId': {'stringValue': file['fileId']},
          'fileUrl': {'stringValue': file['fileUrl']},
          'createdAt': {'timestampValue': at.toIso8601String()},
        },
      },
    );
  }

  /// Deletes ONLY the Google Drive folders tagged with this school's schoolId
  /// (never touching unrelated personal Drive files) and clears cloud binding.
  static Future<void> eraseSchoolDriveAndCloudData({
    void Function(double progress, String label)? onProgress,
  }) async {
    final data = await saved();
    if (data.isEmpty) return;
    final school = data['schoolId']?.toString() ?? '';
    final endpoint = data['endpoint']?.toString() ?? '';
    final googleToken = data['googleAccessToken']?.toString() ?? '';
    if (school.isNotEmpty && googleToken.isNotEmpty) {
      onProgress?.call(0.35, 'Removing school folders from Google Drive…');
      final cloud = CentralSchoolCloud(endpoint: endpoint, expectedSchoolId: school);
      try {
        final list = await cloud.send(
          'GET',
          Uri.https('www.googleapis.com', '/drive/v3/files', {
            'q':
                "trashed = false and mimeType = 'application/vnd.google-apps.folder' and appProperties has { key='schoolId' and value='$school' }",
            'fields': 'files(id)',
          }),
          token: googleToken,
        );
        final files = (list['files'] as List? ?? []).whereType<Map>();
        for (final f in files) {
          final fid = f['id']?.toString() ?? '';
          if (fid.isEmpty) continue;
          try {
            await cloud.send(
              'PATCH',
              Uri.https('www.googleapis.com', '/drive/v3/files/$fid'),
              token: googleToken,
              body: {'trashed': true},
            );
          } catch (_) {}
        }
      } catch (_) {
      } finally {
        cloud.close();
      }
    }
    if (school.isNotEmpty && endpoint.isNotEmpty) {
      onProgress?.call(0.55, 'Erasing school data from Cloudflare…');
      try {
        final token = await firebaseToken();
        final cloud = CentralSchoolCloud(endpoint: endpoint, expectedSchoolId: school);
        try {
          await cloud.api({'action': 'managed/erase-school-data', 'schoolId': school}, token: token);
        } finally {
          cloud.close();
        }
      } catch (_) {}
    }
  }

  void close() {
    cancelled = true;
    if (closeClient) client.close();
  }
}

class CentralCloudException extends StateError {
  CentralCloudException(
    this.status,
    this.stage,
    String message, {
    this.invalidRefresh = false,
    this.diagnosticCode = '',
    this.retryAfterMs = 0,
  }) : super(message);
  final int status;
  final int retryAfterMs;
  final String stage;
  final bool invalidRefresh;
  final String diagnosticCode;
  bool get recordConflict => status == 409 &&
      ({'RECORD_REVISION_CONFLICT', 'OPERATION_ID_CONFLICT'}.contains(diagnosticCode) ||
       diagnosticCode.isEmpty && RegExp(r'record revision conflict|sync operation id conflict',caseSensitive:false).hasMatch(message));
  bool get authoritativeAccessDenial =>
      invalidRefresh ||
      stage == 'school_cloud' && (status == 401 || status == 403);
  @override
  String toString() => message;
}
