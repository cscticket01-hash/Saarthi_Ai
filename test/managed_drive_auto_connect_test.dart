import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saarthi_ai/main_dashboard_screen_windows.dart';
import 'package:saarthi_ai/platform/platform_config.dart';
import 'package:saarthi_ai/windows/windows_admin_security.dart';
import 'package:saarthi_ai/windows_connect/central_school_cloud.dart';
import 'package:saarthi_ai/windows_connect/google_authorization.dart';
import 'package:saarthi_ai/windows_connect/managed_drive_auto_connect.dart';
import 'package:saarthi_ai/windows_connect/school_provisioner.dart';
import 'package:saarthi_ai/windows_local_firestore.dart';
import 'package:saarthi_ai/windows/windows_local_settings.dart';
import 'package:saarthi_ai/windows_runtime_flags.dart';
import 'package:saarthi_ai/windows_sync_engine.dart';

class _MemoryCheckpoint implements SetupCheckpoint {
  Map<String, dynamic> state = {};

  @override
  Future<Map<String, dynamic>> read() async => Map<String, dynamic>.from(state);

  @override
  Future<void> write(Map<String, dynamic> value) async {
    state = Map<String, dynamic>.from(value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const schoolId = 'vs-1234567890abcdef1234567890abcdef';

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await WindowsExternalConnections.save(
      googleScriptUrl: '',
      googleEmail: '',
      firebaseLink: '',
    );
    await WindowsRuntimeFlags.setLocalStorageEnabled(false);
    await FirebaseFirestore.instance.switchProfile(
      'auto_drive_${DateTime.now().microsecondsSinceEpoch}',
    );
  });

  test('loads managed bundle asset and injects school setup placeholders', () async {
    final bundle = await ManagedDriveAutoConnector.loadManagedBundle();
    final files = ManagedDriveAutoConnector.prepareManagedFiles(bundle, schoolId);

    expect(files.first['name'], 'AutoSetup');
    expect(files.first['source'], contains('VS_prepareSchoolStorage()'));
    final codeFile = files.firstWhere((f) => f['name'] == 'Code');
    final source = codeFile['source'] as String;
    expect(source, contains('const VS_SETUP_SCHOOL_ID = "$schoolId";'));
    expect(source, contains('const VS_SETUP_CREATE_NEW_STORAGE = true;'));
    expect(source, contains('VS_prepareSchoolStorage();'));
    expect(source, isNot(contains("const VS_SETUP_SCHOOL_ID = '';")));
  });

  test('throws SetupActionRequired to enable Apps Script API on 403', () async {
    final checkpoint = _MemoryCheckpoint();
    final client = MockClient((req) async {
      if (req.url.path == '/v1/projects' && req.method == 'POST') {
        return http.Response(
          jsonEncode({
            'error': {'code': 403, 'message': 'User has not enabled the Apps Script API.'},
          }),
          403,
        );
      }
      return http.Response('{}', 200);
    });

    final connector = ManagedDriveAutoConnector(
      api: GoogleSetupApi('token-123', client: client),
      account: const GoogleSetupAccount('sub-1', 'school@gmail.com', 'token-123'),
      checkpoint: checkpoint,
      progress: (_) {},
      bundle: await ManagedDriveAutoConnector.loadManagedBundle(),
    );

    expect(
      () => connector.provision(scopeKey: schoolId, managedSchoolId: schoolId),
      throwsA(
        predicate<SetupActionRequired>(
          (e) => e.url.toString() == 'https://script.google.com/home/usersettings',
        ),
      ),
    );
  });

  test('provisions managed script, deploys web app, and reuses checkpoint cleanly', () async {
    final checkpoint = _MemoryCheckpoint();
    var createCalls = 0;
    final client = MockClient((req) async {
      if (req.method == 'POST' && req.url.path == '/v1/projects') {
        createCalls++;
        return http.Response(jsonEncode({'scriptId': 'script-abc-123'}), 200);
      }
      if (req.method == 'PUT' && req.url.path == '/v1/projects/script-abc-123/content') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final names = (body['files'] as List).map((f) => f['name']).toList();
        expect(names, ['AutoSetup', 'Code', 'appsscript']);
        return http.Response(jsonEncode({'scriptId': 'script-abc-123'}), 200);
      }
      if (req.method == 'GET' && req.url.path == '/v1/projects/script-abc-123/deployments') {
        return http.Response(jsonEncode({'deployments': []}), 200);
      }
      if (req.method == 'POST' && req.url.path == '/v1/projects/script-abc-123/versions') {
        return http.Response(jsonEncode({'versionNumber': 1}), 200);
      }
      if (req.method == 'POST' && req.url.path == '/v1/projects/script-abc-123/deployments') {
        return http.Response(
          jsonEncode({
            'deploymentId': 'dep-1',
            'entryPoints': [
              {
                'entryPointType': 'WEB_APP',
                'webApp': {
                  'url': 'https://script.google.com/macros/s/AKfycbTestDeploy123456/exec',
                  'entryPointConfig': {
                    'executeAs': 'USER_DEPLOYING',
                    'access': 'ANYONE_ANONYMOUS',
                  },
                },
              },
            ],
          }),
          200,
        );
      }
      return http.Response('Unexpected ${req.method} ${req.url}', 500);
    });

    final bundle = await ManagedDriveAutoConnector.loadManagedBundle();
    final connector = ManagedDriveAutoConnector(
      api: GoogleSetupApi('token-123', client: client),
      account: const GoogleSetupAccount('sub-1', 'school@gmail.com', 'token-123'),
      checkpoint: checkpoint,
      progress: (_) {},
      bundle: bundle,
    );

    final first = await connector.provision(
      scopeKey: schoolId,
      managedSchoolId: schoolId,
    );
    expect(first.scriptId, 'script-abc-123');
    expect(
      first.scriptUrl,
      'https://script.google.com/macros/s/AKfycbTestDeploy123456/exec',
    );
    expect(first.email, 'school@gmail.com');
    expect(
      first.accountEditUri().toString(),
      contains('AccountChooser?Email=school%40gmail.com'),
    );
    expect(createCalls, 1);

    // Retry with same checkpoint must not create a duplicate project.
    final second = await connector.provision(
      scopeKey: schoolId,
      managedSchoolId: schoolId,
    );
    expect(second.scriptUrl, first.scriptUrl);
    expect(createCalls, 1);
  });

  test('upgrades an already-deployed script in-place when bundle version advances', () async {
    final checkpoint = _MemoryCheckpoint();
    await checkpoint.write({
      'scopeKey': schoolId,
      'accountSub': 'sub-1',
      'email': 'school@gmail.com',
      'scriptId': 'script-old-1',
      'scriptUploaded': true,
      'scriptBundleVersion': '2026-10-01.1',
      'scriptVersion': 1,
      'scriptUrl': 'https://script.google.com/macros/s/AKfycbExistingExec/exec',
    });

    final calls = <String>[];
    final client = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.method == 'PUT' && req.url.path == '/v1/projects/script-old-1/content') {
        return http.Response(jsonEncode({'scriptId': 'script-old-1'}), 200);
      }
      if (req.method == 'POST' && req.url.path == '/v1/projects/script-old-1/versions') {
        return http.Response(jsonEncode({'versionNumber': 2}), 200);
      }
      if (req.method == 'GET' && req.url.path == '/v1/projects/script-old-1/deployments') {
        return http.Response(
          jsonEncode({
            'deployments': [
              {
                'deploymentId': 'dep-existing',
                'entryPoints': [
                  {
                    'entryPointType': 'WEB_APP',
                    'webApp': {
                      'url': 'https://script.google.com/macros/s/AKfycbExistingExec/exec',
                      'entryPointConfig': {
                        'executeAs': 'USER_DEPLOYING',
                        'access': 'ANYONE_ANONYMOUS',
                      },
                    },
                  },
                ],
              },
            ],
          }),
          200,
        );
      }
      if (req.method == 'PUT' && req.url.path == '/v1/projects/script-old-1/deployments/dep-existing') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['deploymentConfig']['versionNumber'], 2);
        return http.Response(jsonEncode({'deploymentId': 'dep-existing'}), 200);
      }
      return http.Response('Unexpected ${req.method} ${req.url}', 500);
    });

    final bundle = await ManagedDriveAutoConnector.loadManagedBundle();
    final expectedVersion = ManagedDriveAutoConnector.bundledScriptVersion(bundle);
    expect(expectedVersion, isNotNull);

    final connector = ManagedDriveAutoConnector(
      api: GoogleSetupApi('token-123', client: client),
      account: const GoogleSetupAccount('sub-1', 'school@gmail.com', 'token-123'),
      checkpoint: checkpoint,
      progress: (_) {},
      bundle: bundle,
    );

    final updated = await connector.provision(
      scopeKey: schoolId,
      managedSchoolId: schoolId,
    );
    expect(updated.scriptUrl, 'https://script.google.com/macros/s/AKfycbExistingExec/exec');
    expect(calls, [
      'PUT /v1/projects/script-old-1/content',
      'POST /v1/projects/script-old-1/versions',
      'GET /v1/projects/script-old-1/deployments',
      'PUT /v1/projects/script-old-1/deployments/dep-existing',
    ]);
    final saved = await checkpoint.read();
    expect(saved['scriptBundleVersion'], expectedVersion);
    expect(saved['scriptVersion'], 2);

    // Calling provision again on the same version skips re-upload.
    calls.clear();
    await connector.provision(
      scopeKey: schoolId,
      managedSchoolId: schoolId,
    );
    expect(calls, isEmpty);
  });

  test('probeWebAppReady distinguishes authorized vs unauthorized Google Apps Script', () async {
    final unauthClient = MockClient.streaming((req, _) async {
      return http.StreamedResponse(
        const Stream.empty(),
        302,
        headers: {'location': 'https://accounts.google.com/ServiceLogin?continue=https://script.google.com/'},
      );
    });
    expect(
      await ManagedDriveAutoConnector.probeWebAppReady(
        'https://script.google.com/macros/s/AKfycbTest123/exec',
        client: unauthClient,
      ),
      ScriptWebAppProbeState.needsAuthorization,
    );

    final readyClient = MockClient.streaming((req, _) async {
      return http.StreamedResponse(
        const Stream.empty(),
        302,
        headers: {'location': 'https://script.googleusercontent.com/macros/echo?user_content_key=abc'},
      );
    });
    expect(
      await ManagedDriveAutoConnector.probeWebAppReady(
        'https://script.google.com/macros/s/AKfycbTest123/exec',
        client: readyClient,
      ),
      ScriptWebAppProbeState.ready,
    );
  });

  test('findReadyDeploymentUrl discovers newest authorized /exec deployment and updates checkpoint', () async {
    final checkpoint = _MemoryCheckpoint()
      ..state = {
        'scriptId': 'script-1',
        'scriptUrl': 'https://script.google.com/macros/s/AKfycbOldUnauth/exec',
      };
    final apiClient = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/v1/projects/script-1/deployments') {
        return http.Response(
          jsonEncode({
            'deployments': [
              {
                'deploymentId': 'dep-1',
                'entryPoints': [
                  {
                    'entryPointType': 'WEB_APP',
                    'webApp': {
                      'url': 'https://script.google.com/macros/s/AKfycbOldUnauth/exec',
                      'entryPointConfig': {
                        'executeAs': 'USER_DEPLOYING',
                        'access': 'ANYONE_ANONYMOUS',
                      },
                    },
                  },
                ],
              },
              {
                'deploymentId': 'dep-2',
                'entryPoints': [
                  {
                    'entryPointType': 'WEB_APP',
                    'webApp': {
                      'url': 'https://script.google.com/macros/s/AKfycbNewAuthorized/exec',
                      'entryPointConfig': {
                        'executeAs': 'USER_DEPLOYING',
                        'access': 'ANYONE_ANONYMOUS',
                      },
                    },
                  },
                ],
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });
    final probeClient = MockClient.streaming((req, _) async {
      if (req.url.path.contains('AKfycbNewAuthorized')) {
        return http.StreamedResponse(
          const Stream.empty(),
          302,
          headers: {'location': 'https://script.googleusercontent.com/macros/echo?user_content_key=ok'},
        );
      }
      return http.StreamedResponse(
        const Stream.empty(),
        302,
        headers: {'location': 'https://accounts.google.com/ServiceLogin'},
      );
    });

    final connector = ManagedDriveAutoConnector(
      api: GoogleSetupApi('tok', client: apiClient),
      account: const GoogleSetupAccount('sub', 'school@gmail.com', 'tok'),
      checkpoint: checkpoint,
      progress: (_) {},
      bundle: await ManagedDriveAutoConnector.loadManagedBundle(),
    );

    final found = await connector.findReadyDeploymentUrl(
      'script-1',
      fallbackUrl: 'https://script.google.com/macros/s/AKfycbOldUnauth/exec',
      probeClient: probeClient,
    );
    expect(found, 'https://script.google.com/macros/s/AKfycbNewAuthorized/exec');
    expect(
      (await checkpoint.read())['scriptUrl'],
      'https://script.google.com/macros/s/AKfycbNewAuthorized/exec',
    );
  });

  test('GoogleAuthorization appsScriptOnly requests script scopes without cloud-platform', () async {
    late Uri authUri;
    final client = MockClient((req) async {
      if (req.url.host == 'oauth2.googleapis.com' && req.url.path == '/token') {
        return http.Response(
          jsonEncode({
            'access_token': 'acc-1',
            'scope':
                'openid email profile https://www.googleapis.com/auth/script.projects https://www.googleapis.com/auth/script.deployments',
            'token_type': 'Bearer',
            'expires_in': 3600,
          }),
          200,
        );
      }
      if (req.url.host == 'openidconnect.googleapis.com') {
        return http.Response(
          jsonEncode({
            'sub': 'sub-9',
            'email': 'principal@gmail.com',
            'email_verified': true,
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final auth = GoogleAuthorization(
      client: client,
      oauthClientId: 'test-client.apps.googleusercontent.com',
      openBrowser: (uri) async {
        authUri = uri;
        final redirect = Uri.parse(uri.queryParameters['redirect_uri']!);
        final state = uri.queryParameters['state']!;
        final cb = redirect.replace(queryParameters: {'state': state, 'code': 'auth-code-1'});
        final socket = await Socket.connect(cb.host, cb.port);
        socket.write('GET ${cb.path}?${cb.query} HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n');
        await socket.flush();
        await socket.drain<void>();
        await socket.close();
      },
    );

    final account = await auth.authorize(script: false, appsScriptOnly: true);
    expect(account.email, 'principal@gmail.com');
    final requestedScopes = authUri.queryParameters['scope']!.split(' ');
    expect(requestedScopes, contains('https://www.googleapis.com/auth/script.projects'));
    expect(requestedScopes, contains('https://www.googleapis.com/auth/script.deployments'));
    expect(requestedScopes, isNot(contains('https://www.googleapis.com/auth/cloud-platform')));
  });

  testWidgets('AdvancedSettingsScreen shows clean Connect Google Drive button without clutter', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        const MaterialApp(home: AdvancedSettingsScreen(connectionsOnly: true)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const ValueKey('win-auto-connect-drive')), findsOneWidget);
    expect(find.text('Connect Google Drive'), findsOneWidget);
    expect(find.text('Easy Auto Connect (3–4 Clicks)'), findsNothing);
    expect(find.text('Auto Connect with Google'), findsNothing);
    expect(find.text('Manual URL (Optional)'), findsOneWidget);
  });

  test('switching to another Gmail clears previous unfinished checkpoint cleanly', () async {
    final checkpoint = _MemoryCheckpoint()
      ..state = {
        'scopeKey': schoolId,
        'accountSub': 'old-sub-1',
        'email': 'oldschool@gmail.com',
        'scriptId': 'old-script-id',
      };
    final client = MockClient((req) async {
      if (req.method == 'POST' && req.url.path == '/v1/projects') {
        return http.Response(jsonEncode({'scriptId': 'new-script-999'}), 200);
      }
      if (req.method == 'PUT' && req.url.path == '/v1/projects/new-script-999/content') {
        return http.Response(jsonEncode({'files': []}), 200);
      }
      if (req.method == 'GET' && req.url.path == '/v1/projects/new-script-999/deployments') {
        return http.Response(jsonEncode({'deployments': []}), 200);
      }
      if (req.method == 'POST' && req.url.path == '/v1/projects/new-script-999/versions') {
        return http.Response(jsonEncode({'versionNumber': 1}), 200);
      }
      if (req.method == 'POST' && req.url.path == '/v1/projects/new-script-999/deployments') {
        return http.Response(
          jsonEncode({
            'deploymentId': 'dep-new',
            'entryPoints': [
              {
                'entryPointType': 'WEB_APP',
                'webApp': {
                  'url': 'https://script.google.com/macros/s/AKfycbNewGmail999/exec',
                  'entryPointConfig': {
                    'executeAs': 'USER_DEPLOYING',
                    'access': 'ANYONE_ANONYMOUS',
                  },
                },
              },
            ],
          }),
          200,
        );
      }
      return http.Response('Unexpected ${req.method} ${req.url}', 500);
    });

    final bundle = await ManagedDriveAutoConnector.loadManagedBundle();
    final connector = ManagedDriveAutoConnector(
      api: GoogleSetupApi('token-new', client: client),
      account: const GoogleSetupAccount('new-sub-2', 'anygmail@gmail.com', 'token-new'),
      checkpoint: checkpoint,
      progress: (_) {},
      bundle: bundle,
    );

    final res = await connector.provision(
      scopeKey: schoolId,
      managedSchoolId: schoolId,
    );
    expect(res.email, 'anygmail@gmail.com');
    expect(res.scriptId, 'new-script-999');
    expect(res.scriptUrl, 'https://script.google.com/macros/s/AKfycbNewGmail999/exec');
    expect(checkpoint.state['accountSub'], 'new-sub-2');
    expect(checkpoint.state['email'], 'anygmail@gmail.com');
  });

  test('localSchoolRecordCount and resetLocalForSeparateDrive isolate local cache safely', () async {
    final db = FirebaseFirestore.instance;
    await db.collection('students_directory').doc('s1').set({'name': 'Dilip', 'class': '1'});
    await db.collection('students_directory').doc('s2').set({'name': 'Old', '_syncDeleted': true});
    await db.collection('teachers_directory').doc('t1').set({'name': 'Teacher A'});
    await db.collection('school_config').doc('windows_sync_identity').set({'schoolSyncId': schoolId});

    expect(await WindowsSyncEngine.instance.localSchoolRecordCount(), 2);

    await WindowsSyncEngine.instance.resetLocalForSeparateDrive();

    expect(await WindowsSyncEngine.instance.localSchoolRecordCount(), 0);
    expect((await db.collection('students_directory').get()).docs, isEmpty);
    expect((await db.collection('teachers_directory').get()).docs, isEmpty);
    expect((await db.collection('school_config').doc('windows_sync_identity').get()).exists, isTrue);
  });

  test('mergeLocalWithLinkedDrive blocks unpaired sync and requeueLocalRecordsForMerge prepares clean upserts', () async {
    await WindowsRuntimeFlags.setLocalStorageEnabled(true);
    await WindowsSyncEngine.instance.activateCurrentConnections(allowPairing: false);
    final activeDb = FirebaseFirestore.instance;
    final manifestId = base64Url.encode(utf8.encode('managed\nstudents_directory')).replaceAll('=', '');
    await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() async {
      for (final d in (await activeDb.collection('students_directory').get()).docs) {
        await d.reference.delete();
      }
      for (final d in (await activeDb.collection('_windows_firebase_outbox').get()).docs) {
        await d.reference.delete();
      }
      await activeDb.collection('students_directory').doc('s_local').set({
        'name': 'Bilal',
        'class': '1',
        '_syncRevision': 'old-drive-rev-9',
        '_syncSource': 'managed',
      });
      await activeDb.collection('students_directory').doc('s_remote').set({
        'name': 'AlreadyOnNewDrive',
        'class': '1',
        '_syncRevision': 'new-rev-1',
      });
      await activeDb.collection('_windows_sync_manifest').doc(manifestId).set({
        'recordRevisions': {'s_remote': 'new-rev-1'},
        'deletedIds': ['s_deleted'],
      });
      await activeDb.collection('students_directory').doc('s_deleted').set({
        'name': 'DeletedOnDrive',
        'class': '1',
      });
    });

    await expectLater(
      () => WindowsSyncEngine.instance.mergeLocalWithLinkedDrive(),
      throwsStateError,
    );

    final result = await WindowsSyncEngine.instance.requeueLocalRecordsForMerge();
    expect(result['remoteRecords'], 1);
    expect(result['mergedLocalRecords'], greaterThanOrEqualTo(1));
    final outbox = await activeDb.collection('_windows_firebase_outbox').get();
    expect(
      outbox.docs.any((d) => d.data()['documentId'] == 's_local' && (d.data()['baseCloudRevision'] ?? '') == ''),
      isTrue,
    );
    expect(
      outbox.docs.any((d) => d.data()['documentId'] == 's_remote'),
      isFalse,
    );
    expect(
      outbox.docs.any((d) => d.data()['documentId'] == 's_deleted'),
      isFalse,
    );
  });

  testWidgets('AdvancedSettingsScreen shows Merge Data, Keep Separate, and Remove Gmail when linked', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await WindowsExternalConnections.save(
        googleScriptUrl: 'https://script.google.com/macros/s/AKfycbLinked1/exec',
        googleEmail: 'linked@gmail.com',
      );
      await tester.pumpWidget(
        const MaterialApp(home: AdvancedSettingsScreen(connectionsOnly: true)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('linked@gmail.com'), findsOneWidget);
    expect(find.byKey(const ValueKey('win-drive-merge-data')), findsOneWidget);
    expect(find.byKey(const ValueKey('win-drive-keep-separate')), findsOneWidget);
    expect(find.byKey(const ValueKey('win-drive-remove')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('win-drive-keep-separate')));
    await tester.tap(find.byKey(const ValueKey('win-drive-keep-separate')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Keep Separate Workspace?'), findsOneWidget);

    await tester.runAsync(() async {
      await WindowsExternalConnections.save(
        googleScriptUrl: '',
        googleEmail: '',
        firebaseLink: '',
      );
    });
  });

  test('managed Admin Password stays stored on device without server availability errors', () async {
    FlutterSecureStorage.setMockInitialValues({
      CentralSchoolCloud.key: jsonEncode({
        'managed': true,
        'schoolId': schoolId,
        'uid': 'uid-1',
        'projectId': platformProjectId,
        'endpoint': 'https://unreachable.example/school-cloud',
        'folderId': 'managed',
        'firebaseRefreshToken': 'tok-1',
        'email': 'school@example.com',
      }),
    });
    WindowsAdminSecurity.clearPanelSession();
    addTearDown(WindowsAdminSecurity.clearPanelSession);

    expect(await WindowsAdminSecurity.isManaged, isTrue);
    expect(await WindowsAdminSecurity.configured(), isFalse);

    await WindowsAdminSecurity.enroll(schoolPassword: '', newPassword: 'adm99');
    expect(await WindowsAdminSecurity.configured(), isTrue);
    await WindowsAdminSecurity.unlock('adm99');
    await WindowsAdminSecurity.grantPanelSession();
    expect(await WindowsAdminSecurity.hasPanelSession(), isTrue);

    await WindowsAdminSecurity.change(currentPassword: 'adm99', newPassword: 'adm88');
    await WindowsAdminSecurity.unlock('adm88');
  });

  testWidgets('WindowsAdminSecurityGate loads offline from device and keeps Forget Admin Password section intact', (
    tester,
  ) async {
    await tester.runAsync(() async {
      FlutterSecureStorage.setMockInitialValues({
        CentralSchoolCloud.key: jsonEncode({
          'managed': true,
          'schoolId': schoolId,
          'uid': 'uid-1',
          'projectId': platformProjectId,
          'endpoint': 'https://unreachable.example/school-cloud',
          'folderId': 'managed',
          'firebaseRefreshToken': 'tok-1',
          'email': 'school@example.com',
        }),
      });
      WindowsAdminSecurity.clearPanelSession();
      await WindowsAdminSecurity.enroll(schoolPassword: '', newPassword: 'adm77');
    });

    await tester.runAsync(() async {
      await tester.pumpWidget(
        const MaterialApp(
          home: WindowsAdminSecurityGate(child: Text('Admin Unlocked')),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('School Admin Security is unavailable. Reconnect and retry.'), findsNothing);
    expect(find.text('Unlock Admin Panel'), findsAtLeastNWidgets(1));
    expect(find.text('Forgot Admin Password?'), findsOneWidget);

    await tester.tap(find.text('Forgot Admin Password?'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Recover Admin Password'), findsOneWidget);
    expect(find.text('Current School Login Password'), findsOneWidget);
    expect(find.text('Back to Admin Password'), findsOneWidget);
  });

  test('managedSessionConfiguration accepts oauth_drive without Apps Script URL and retryOnRateLimit recovers from HTTP 429', () async {
    final cfg = managedSessionConfiguration({
      'success': true,
      'schoolId': schoolId,
      'uid': 'uid-1',
      'projectId': platformProjectId,
      'storageReady': true,
      'storageMode': 'oauth_drive',
      'scriptUrl': '',
    }, schoolId, 'uid-1');
    expect(cfg['storageReady'], isTrue);
    expect(cfg['storageMode'], 'oauth_drive');
    expect(cfg['scriptUrl'], '');

    var calls = 0;
    var retries = 0;
    final ok = await ManagedDriveAutoConnector.retryOnRateLimit<String>(
      () async {
        calls++;
        if (calls < 3) {
          throw CentralCloudException(429, 'school_cloud', 'Rate limited', retryAfterMs: 10);
        }
        return 'connected';
      },
      onRetry: (_, __) => retries++,
      waitFn: (_) async {},
    );
    expect(ok, 'connected');
    expect(calls, 3);
    expect(retries, 2);

    expect(
      ManagedDriveAutoConnector.isOAuthConnectUnsupported(
        CentralCloudException(400, 'school_cloud', 'Unknown managed action'),
      ),
      isTrue,
    );
    expect(
      ManagedDriveAutoConnector.isOAuthConnectUnsupported(
        CentralCloudException(429, 'school_cloud', 'Rate limit'),
      ),
      isFalse,
    );
  });

  testWidgets('AdvancedSettingsScreen shows 1-Click Direct Google Drive Sync when linked via oauth_drive', (
    tester,
  ) async {
    await tester.runAsync(() async {
      FlutterSecureStorage.setMockInitialValues({
        CentralSchoolCloud.key: jsonEncode({
          'managed': true,
          'schoolId': schoolId,
          'uid': 'uid-1',
          'projectId': platformProjectId,
          'endpoint': 'https://unreachable.example/school-cloud',
          'folderId': 'managed',
          'firebaseRefreshToken': 'tok-1',
          'email': 'school@example.com',
          'googleEmail': 'principal@gmail.com',
          'storageReady': true,
          'storageMode': 'oauth_drive',
          'scriptUrl': '',
        }),
      });
      await tester.pumpWidget(
        const MaterialApp(home: AdvancedSettingsScreen(connectionsOnly: true)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('principal@gmail.com'), findsOneWidget);
    expect(find.text('1-Click Direct Google Drive Sync'), findsOneWidget);
    expect(find.byKey(const ValueKey('win-drive-merge-data')), findsOneWidget);
    expect(find.byKey(const ValueKey('win-drive-remove')), findsOneWidget);
  });
}
