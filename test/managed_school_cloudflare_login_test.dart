import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saarthi_ai/windows_connect/central_school_cloud.dart';
import 'package:saarthi_ai/windows_connect/managed_school_session.dart';

void main() {
  test('ManagedSchoolSession._tryCloudflareLogin authenticates against /auth/login', () async {
    Uri? capturedUri;
    final mockClient = MockClient((request) async {
      capturedUri = request.url;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['email'], 'school@example.com');
      expect(body['password'], 'StrongPassword@123');
      return http.Response(
        jsonEncode({
          'success': true,
          'authProvider': 'cloudflare_d1',
          'uid': 'cf-11111111111111111111111111111111',
          'schoolId': 'vs-11111111111111111111111111111111',
          'email': 'school@example.com',
        }),
        200,
      );
    });
    final cloud = CentralSchoolCloud(
      client: mockClient,
      endpoint: 'https://vidya-saarthi-school-cloud.vidya-saarthi-cscticket01.workers.dev/school-cloud',
    );
    final res = await ManagedSchoolSession.tryCloudflareLoginForTesting(
      cloud,
      'https://vidya-saarthi-school-cloud.vidya-saarthi-cscticket01.workers.dev/school-cloud',
      'school@example.com',
      'StrongPassword@123',
    );
    expect(capturedUri.toString(), 'https://vidya-saarthi-school-cloud.vidya-saarthi-cscticket01.workers.dev/auth/login');
    expect(res?['authProvider'], 'cloudflare_d1');
    expect(res?['schoolId'], 'vs-11111111111111111111111111111111');
  });
}
