import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'platform_config.dart';

class LicenseVerificationRejected extends StateError {
  LicenseVerificationRejected(super.message);
}

/// Independently verifies the developer-controlled status. A school owns its
/// script, so a script's claimed expiry is never sufficient for Windows access.
class SparkLicenseClient {
  SparkLicenseClient({http.Client? client}) : _client=client ?? http.Client();
  final http.Client _client;
  Future<Map<String,dynamic>> schoolStatus(String project, {String? licenseHash}) async {
    if(!RegExp(r'^[a-z][a-z0-9-]{4,61}[a-z0-9]$').hasMatch(project)) throw ArgumentError('Invalid school project');
    final licensed=licenseHash!=null && licenseHash.isNotEmpty;
    if(licensed && !RegExp(r'^[a-f0-9]{64}$').hasMatch(licenseHash)) throw StateError('Invalid licence verification');
    const centralEndpoint = String.fromEnvironment('SAARTHI_SCHOOL_CLOUD_URL');
    if (centralEndpoint.startsWith('https://')) {
      try {
        Future<Map<String, dynamic>> queryCentral(String kind, String id) async {
          final resp = await _client.post(
            Uri.parse(centralEndpoint),
            headers: const {'Content-Type': 'application/json', 'Cache-Control': 'no-cache'},
            body: jsonEncode({'action': 'managed/platform/status', 'kind': kind, 'id': id}),
          ).timeout(const Duration(seconds: 15));
          final date = resp.headers['date'];
          final serverTime = date != null ? HttpDate.parse(date).millisecondsSinceEpoch : DateTime.now().millisecondsSinceEpoch;
          if (resp.statusCode == 400 || resp.statusCode == 404) {
            throw const FormatException('UNSUPPORTED_CENTRAL_STATUS');
          }
          if (resp.statusCode != 200) throw StateError('Developer licence verification unavailable');
          final body = jsonDecode(resp.body);
          if (body is! Map || body['success'] != true) throw StateError('Developer licence verification unavailable');
          return {...Map<String, dynamic>.from(body), '_serverTime': serverTime};
        }
        final blk = await queryCentral('block', project);
        if (blk['blocked'] == true) {
          return {
            'schoolId': project,
            if (licensed) 'licenseHash': licenseHash,
            'serverTime': blk['_serverTime'],
            'expiresAt': 0,
            'allowed': false,
            'status': 'blocked',
          };
        }
        final st = await queryCentral(licensed ? 'license' : 'trial', licensed ? licenseHash : project);
        final serverNow = st['_serverTime'] as int;
        if (licensed && st['exists'] != true) {
          return {'schoolId': project, 'licenseHash': licenseHash, 'expiresAt': 0, 'allowed': false, 'status': 'blocked'};
        }
        if (st['exists'] == true && st['data'] is Map) {
          final d = st['data'] as Map;
          if (licensed && d['schoolId'] != project) throw LicenseVerificationRejected('Licence belongs to a different school');
          final rawTs = d[licensed ? 'expiresAt' : 'createdAt'];
          final expiryMs = rawTs is num ? rawTs.toInt() : DateTime.tryParse(rawTs?.toString() ?? '')?.millisecondsSinceEpoch;
          if (expiryMs == null) throw LicenseVerificationRejected('Invalid developer licence expiry');
          final end = expiryMs + (licensed ? 0 : 5 * 86400000);
          final revoked = licensed && d['revoked'] == true;
          final status = revoked ? 'blocked' : end <= serverNow ? 'expired' : licensed ? 'licensed' : 'trial';
          return {'schoolId': project, if (licensed) 'licenseHash': licenseHash, 'serverTime': serverNow, 'expiresAt': end, 'allowed': !revoked && end > serverNow, 'status': status};
        }
        throw StateError('Developer licence verification unavailable');
      } on FormatException catch (e) {
        if (e.message != 'UNSUPPORTED_CENTRAL_STATUS') rethrow;
      }
    }
    final block = await _client.get(
      Uri.parse('$platformFirestoreUrl/platform_school_blocks/$project'),
      headers: {'Cache-Control': 'no-cache'},
    ).timeout(const Duration(seconds: 15));
    if (block.statusCode == 200) {
      final date = block.headers['date'];
      if (date == null) throw StateError('Licence server time unavailable');
      dynamic decoded;
      try {
        decoded = jsonDecode(block.body);
      } on FormatException {
        throw LicenseVerificationRejected('Invalid developer block response');
      }
      final fields = decoded is Map ? decoded['fields'] : null;
      final flag = fields is Map ? fields['blocked'] : null;
      final blocked = flag is Map ? flag['booleanValue'] : null;
      if (blocked is! bool) {
        throw LicenseVerificationRejected('Invalid developer block response');
      }
      if (blocked) {
        return {
          'schoolId': project,
          if (licensed) 'licenseHash': licenseHash,
          'serverTime': HttpDate.parse(date).millisecondsSinceEpoch,
          'expiresAt': 0,
          'allowed': false,
          'status': 'blocked',
        };
      }
    } else if (block.statusCode != 404) {
      throw StateError('Developer licence verification unavailable');
    }
    final path=licensed?'platform_license_status/$licenseHash':'platform_school_trials/$project';
    final r=await _client.get(Uri.parse('$platformFirestoreUrl/$path'),
      headers: {'Cache-Control':'no-cache'}).timeout(const Duration(seconds:15));
    if (licensed && r.statusCode == 404) {
      return {'schoolId':project,'licenseHash':licenseHash,'expiresAt':0,'allowed':false,'status':'blocked'};
    }
    if(r.statusCode!=200) throw StateError('Developer licence verification unavailable');
    final date=r.headers['date'];
    if(date==null) throw StateError('Licence server time unavailable');
    final now=HttpDate.parse(date).millisecondsSinceEpoch;
    dynamic decoded;
    try { decoded = jsonDecode(r.body); }
    on FormatException { throw LicenseVerificationRejected('Invalid developer licence response'); }
    final fields=decoded is Map ? decoded['fields'] : null;
    if (fields is! Map) throw LicenseVerificationRejected('Invalid developer licence response');
    if(licensed && fields['schoolId']?['stringValue']!=project) throw LicenseVerificationRejected('Licence belongs to a different school');
    if (licensed && fields['revoked']?['booleanValue'] is! bool) throw LicenseVerificationRejected('Incomplete developer licence response');
    final timestamp = fields[licensed ? 'expiresAt' : 'createdAt'];
    final expiry = timestamp is Map ? DateTime.tryParse(timestamp['timestampValue']?.toString() ?? '') : null;
    if (expiry == null) throw LicenseVerificationRejected('Invalid developer licence expiry');
    final end=expiry.millisecondsSinceEpoch+(licensed?0:5*86400000);
    final revoked=licensed && fields['revoked']?['booleanValue']==true;
    final status=revoked?'blocked':end<=now?'expired':licensed?'licensed':'trial';
    return {'schoolId':project,if(licensed) 'licenseHash':licenseHash,'serverTime':now,'expiresAt':end,'allowed':!revoked&&end>now,'status':status};
  }
  void close()=>_client.close();
}

/// Immutable server trial. School records and administrator tokens stay local.
class SparkTrialClient {
  static Future<DateTime> deviceTrial(String fingerprint) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(fingerprint)) {
      throw ArgumentError('Invalid installation fingerprint');
    }
    final path = 'platform_device_trials/$fingerprint';
    var r = await http.get(Uri.parse('$platformFirestoreUrl/$path'))
        .timeout(const Duration(seconds: 15));
    if (r.statusCode == 404) {
      final auth = await http.post(
        Uri.parse('https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=$platformApiKey'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'returnSecureToken': true}),
      ).timeout(const Duration(seconds: 15));
      final token = jsonDecode(auth.body)['idToken'];
      if (auth.statusCode != 200 || token == null) {
        throw StateError('Enable Anonymous authentication in the developer Firebase for online trial verification.');
      }
      final name = 'projects/$platformProjectId/databases/(default)/documents/$path';
      final commit = await http.post(Uri.parse('$platformFirestoreUrl:commit'),
        headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
        body: jsonEncode({'writes': [{
          'update': {'name': name, 'fields': {}},
          'currentDocument': {'exists': false},
          'updateTransforms': [{'fieldPath': 'createdAt', 'setToServerValue': 'REQUEST_TIME'}],
        },{
          'update': {'name':'projects/$platformProjectId/databases/(default)/documents/platform_trial_claims/${jsonDecode(auth.body)['localId']}',
            'fields':{'target':{'stringValue':path}}},
          'currentDocument':{'exists':false},
          'updateTransforms':[{'fieldPath':'createdAt','setToServerValue':'REQUEST_TIME'}],
        }]}),
      ).timeout(const Duration(seconds: 15));
      if (commit.statusCode != 200 && commit.statusCode != 409) {
        throw StateError('Online trial verification unavailable');
      }
      r = await http.get(Uri.parse('$platformFirestoreUrl/$path'))
          .timeout(const Duration(seconds: 15));
      try {
        await http.post(Uri.parse('https://identitytoolkit.googleapis.com/v1/accounts:delete?key=$platformApiKey'),
          headers: {'Content-Type': 'application/json'}, body: jsonEncode({'idToken': token}))
            .timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    if (r.statusCode != 200) throw StateError('Online trial verification unavailable');
    return DateTime.parse(jsonDecode(r.body)['fields']['createdAt']['timestampValue']).toUtc();
  }
}
