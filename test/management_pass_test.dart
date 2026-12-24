import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saarthi_ai/mobile/management_pass_session.dart';

void main() {
  test('parses principal_pass with geofenceAttendance and noOtp', () {
    final raw = jsonEncode({
      'v': 1,
      'type': 'principal_pass',
      'schoolId': 'vs-1234567890abcdef1234567890abcdef',
      'memberId': 'm_principal_1',
      'name': 'Dr. Sharma',
      'designation': 'Principal',
      'token': 'tok_abc123',
      'noOtp': true,
      'deviceBind': true,
      'geofenceAttendance': true,
    });
    final pass = ManagementPass.tryParse(raw);
    expect(pass, isNotNull);
    expect(pass!.isPrincipal, isTrue);
    expect(pass.geofenceAttendance, isTrue);
    expect(pass.noOtp, isTrue);
    expect(pass.deviceBind, isTrue);
    expect(pass.designation, 'Principal');
  });

  test('parses committee_pass without geofenceAttendance', () {
    final raw = jsonEncode({
      'v': 1,
      'type': 'committee_pass',
      'schoolId': 'vs-1234567890abcdef1234567890abcdef',
      'memberId': 'm_comm_1',
      'name': 'R. Das',
      'designation': 'Secretary',
      'token': 'tok_xyz789',
      'noOtp': true,
      'deviceBind': true,
      'geofenceAttendance': false,
    });
    final pass = ManagementPass.tryParse(raw);
    expect(pass, isNotNull);
    expect(pass!.isPrincipal, isFalse);
    expect(pass.geofenceAttendance, isFalse);
    expect(pass.designation, 'Secretary');
  });

  test('returns null for regular student/teacher QRs', () {
    expect(ManagementPass.tryParse('VS3|abc|s|id|tok'), isNull);
    expect(
      ManagementPass.tryParse(jsonEncode({'app': 'VIDYA_SAARTHI', 'v': 2})),
      isNull,
    );
  });

  test('throws FormatException for incomplete management pass', () {
    final raw = jsonEncode({
      'v': 1,
      'type': 'committee_pass',
      'schoolId': 'vs-1',
      'memberId': '',
      'name': 'R. Das',
      'token': '',
    });
    expect(() => ManagementPass.tryParse(raw), throwsFormatException);
  });
}
