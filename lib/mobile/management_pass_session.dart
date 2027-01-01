import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

class ManagementPassRevokedException implements Exception {
  ManagementPassRevokedException([
    this.message = 'Access revoked or blocked by School Admin.',
  ]);
  final String message;

  @override
  String toString() => message;
}

class ManagementPass {
  const ManagementPass({
    required this.type,
    required this.schoolId,
    required this.memberId,
    required this.name,
    required this.designation,
    required this.token,
    required this.noOtp,
    required this.deviceBind,
    required this.geofenceAttendance,
    required this.rawQr,
  });

  final String type;
  final String schoolId;
  final String memberId;
  final String name;
  final String designation;
  final String token;
  final bool noOtp;
  final bool deviceBind;
  final bool geofenceAttendance;
  final String rawQr;

  bool get isPrincipal => type == 'principal_pass' || geofenceAttendance;

  Map<String, dynamic> toJson() => {
        'v': 1,
        'type': type,
        'schoolId': schoolId,
        'memberId': memberId,
        'name': name,
        'designation': designation,
        'token': token,
        'noOtp': noOtp,
        'deviceBind': deviceBind,
        'geofenceAttendance': geofenceAttendance,
      };

  static ManagementPass? tryParse(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{')) return null;
    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final type = decoded['type']?.toString().trim() ?? '';
    if (type != 'principal_pass' && type != 'committee_pass') {
      return null;
    }
    final schoolId = decoded['schoolId']?.toString().trim() ?? '';
    final memberId = decoded['memberId']?.toString().trim() ?? '';
    final name = decoded['name']?.toString().trim() ?? '';
    final token = decoded['token']?.toString().trim() ?? '';
    final designation = decoded['designation']?.toString().trim() ??
        (type == 'principal_pass' ? 'Principal' : 'Committee Member');
    if (schoolId.isEmpty || memberId.isEmpty || token.isEmpty || name.isEmpty) {
      throw const FormatException(
        'Incomplete Principal/Committee pass QR. Ask School Admin to regenerate.',
      );
    }
    final isPrincipal = type == 'principal_pass';
    return ManagementPass(
      type: type,
      schoolId: schoolId,
      memberId: memberId,
      name: name,
      designation: designation,
      token: token,
      noOtp: decoded['noOtp'] != false,
      deviceBind: decoded['deviceBind'] != false,
      geofenceAttendance: decoded['geofenceAttendance'] == true || isPrincipal,
      rawQr: trimmed,
    );
  }
}

class ManagementPassSession {
  ManagementPassSession._();
  static final ManagementPassSession instance = ManagementPassSession._();

  static const _storageKey = 'vs_management_pass_session';
  static const _deviceKey = 'vs_mobile_device';
  static const String _endpoint = String.fromEnvironment(
    'SAARTHI_SCHOOL_CLOUD_URL',
    defaultValue:
        'https://vidya-saarthi-school-cloud.vidya-saarthi-cscticket01.workers.dev/school-cloud',
  );

  final FlutterSecureStorage _secure = const FlutterSecureStorage();
  final http.Client _client = http.Client();

  ManagementPass? pass;
  String deviceId = '';
  String schoolName = '';
  Map<String, dynamic> monitorData = {};
  List<Map<String, dynamic>> attendanceLog = [];

  bool get loggedIn => pass != null;

  Future<String> _ensureDeviceId() async {
    if (deviceId.isNotEmpty) return deviceId;
    final existing = await _secure.read(key: _deviceKey);
    if (existing != null && existing.isNotEmpty) {
      deviceId = existing;
      return deviceId;
    }
    final rng = Random.secure();
    deviceId = base64UrlEncode(List<int>.generate(32, (_) => rng.nextInt(256)));
    await _secure.write(key: _deviceKey, value: deviceId);
    return deviceId;
  }

  Future<void> restore() async {
    await _ensureDeviceId();
    final raw = await _secure.read(key: _storageKey);
    if (raw == null || raw.isEmpty) {
      pass = null;
      return;
    }
    try {
      final map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final qr = map['qr']?.toString() ?? '';
      final parsed = ManagementPass.tryParse(qr);
      if (parsed == null) {
        await logout();
        return;
      }
      final boundDevice = map['deviceId']?.toString() ?? '';
      if (parsed.deviceBind &&
          boundDevice.isNotEmpty &&
          boundDevice != deviceId) {
        await logout();
        return;
      }
      pass = parsed;
      schoolName = map['schoolName']?.toString() ?? '';
      if (map['monitorData'] is Map) {
        monitorData = Map<String, dynamic>.from(map['monitorData'] as Map);
      }
      if (map['attendanceLog'] is List) {
        attendanceLog = (map['attendanceLog'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {
      await logout();
    }
  }

  Future<void> _persist() async {
    final current = pass;
    if (current == null) return;
    await _secure.write(
      key: _storageKey,
      value: jsonEncode({
        'qr': current.rawQr,
        'deviceId': deviceId,
        'schoolName': schoolName,
        'monitorData': monitorData,
        'attendanceLog': attendanceLog,
      }),
    );
  }

  Future<void> activate(ManagementPass newPass) async {
    await _ensureDeviceId();
    pass = newPass;
    schoolName = await _fetchSchoolName(newPass) ?? newPass.schoolId;
    monitorData = {};
    attendanceLog = [];
    await _persist();
  }

  Future<String?> _fetchSchoolName(ManagementPass target) async {
    try {
      final r = await _client
          .post(
            Uri.parse(_endpoint),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'action': 'managed/mobile',
              'schoolId': target.schoolId,
              'request': {
                'action': 'mobile_school_info',
                'linkToken': target.token,
              },
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body);
        if (d is Map && d['success'] == true) {
          final name = (d['schoolName'] ?? '').toString().trim();
          if (name.isNotEmpty) return name;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>> fetchMonitorData() async {
    final current = pass;
    if (current == null) {
      throw StateError('Management pass is not active.');
    }
    await _ensureDeviceId();
    try {
      final r = await _client
          .post(
            Uri.parse(_endpoint),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'action': 'managed/mobile',
              'schoolId': current.schoolId,
              'request': {
                'action': 'mobile_management_monitor',
                'schoolId': current.schoolId,
                'memberId': current.memberId,
                'token': current.token,
                'deviceId': deviceId,
                'role': current.isPrincipal ? 'principal' : 'committee',
              },
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (r.statusCode == 401 || r.statusCode == 403) {
        await logout();
        throw ManagementPassRevokedException();
      }
      if (r.statusCode == 200) {
        final decoded = jsonDecode(r.body);
        if (decoded is Map) {
          final d = Map<String, dynamic>.from(decoded);
          if (d['revoked'] == true ||
              d['blocked'] == true ||
              d['active'] == false) {
            await logout();
            throw ManagementPassRevokedException();
          }
          if (d['success'] == true) {
            if (d['schoolName'] is String &&
                (d['schoolName'] as String).trim().isNotEmpty) {
              schoolName = (d['schoolName'] as String).trim();
            }
            monitorData = {
              ...d,
              'cloudSynced': true,
              'syncedAt': DateTime.now().toIso8601String(),
            };
            await _persist();
            return monitorData;
          }
        }
      }
      final freshName = await _fetchSchoolName(current);
      if (freshName != null && freshName.isNotEmpty) {
        schoolName = freshName;
      }
      monitorData = {
        ...monitorData,
        'cloudSynced': false,
        'lastCheckedAt': DateTime.now().toIso8601String(),
      };
      await _persist();
      return monitorData;
    } on ManagementPassRevokedException {
      rethrow;
    } catch (_) {
      return {
        ...monitorData,
        'cloudSynced': false,
        'lastCheckedAt': DateTime.now().toIso8601String(),
      };
    }
  }

  Future<Map<String, dynamic>> submitPrincipalAttendance({
    required String mode,
    required double latitude,
    required double longitude,
    required double accuracy,
  }) async {
    final current = pass;
    if (current == null || !current.geofenceAttendance) {
      throw StateError(
        'Only Principal passes are authorized for school-radius attendance.',
      );
    }
    await _ensureDeviceId();

    final schoolLat = (monitorData['schoolLat'] as num?)?.toDouble();
    final schoolLng = (monitorData['schoolLng'] as num?)?.toDouble();
    final radiusMeters =
        (monitorData['radiusMeters'] as num?)?.toDouble() ?? 150.0;
    double? distanceMeters;
    if (schoolLat != null && schoolLng != null) {
      distanceMeters = Geolocator.distanceBetween(
        schoolLat,
        schoolLng,
        latitude,
        longitude,
      );
      if (distanceMeters > radiusMeters) {
        throw StateError(
          'Outside school radius (${distanceMeters.round()}m away, allowed ${radiusMeters.round()}m).',
        );
      }
    }

    final capturedAt = DateTime.now().millisecondsSinceEpoch;
    var syncedToCloud = false;

    try {
      final r = await _client
          .post(
            Uri.parse(_endpoint),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'action': 'managed/mobile',
              'schoolId': current.schoolId,
              'request': {
                'action': 'mobile_management_attendance',
                'schoolId': current.schoolId,
                'memberId': current.memberId,
                'name': current.name,
                'designation': current.designation,
                'token': current.token,
                'deviceId': deviceId,
                'mode': mode,
                'latitude': latitude,
                'longitude': longitude,
                'accuracy': accuracy,
                'capturedAt': capturedAt,
              },
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (r.statusCode == 401 || r.statusCode == 403) {
        await logout();
        throw ManagementPassRevokedException();
      }
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body);
        if (d is Map && d['revoked'] == true) {
          await logout();
          throw ManagementPassRevokedException();
        }
        if (d is Map && d['success'] == true) {
          syncedToCloud = true;
        }
      }
    } on ManagementPassRevokedException {
      rethrow;
    } catch (_) {}

    final entry = <String, dynamic>{
      'mode': mode,
      'capturedAt': capturedAt,
      'latitude': latitude,
      'longitude': longitude,
      'accuracy': accuracy,
      if (distanceMeters != null) 'distanceMeters': distanceMeters.round(),
      'synced': syncedToCloud,
    };
    attendanceLog = [entry, ...attendanceLog.take(19)];
    await _persist();
    return entry;
  }

  Future<void> logout() async {
    pass = null;
    schoolName = '';
    monitorData = {};
    attendanceLog = [];
    await _secure.delete(key: _storageKey);
  }
}
