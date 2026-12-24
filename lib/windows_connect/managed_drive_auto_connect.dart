import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import '../sync/school_backend_transport.dart';
import '../windows_secure_storage.dart';
import 'central_school_cloud.dart';
import 'google_authorization.dart';
import 'school_provisioner.dart';

class ManagedDriveProvisionResult {
  const ManagedDriveProvisionResult({
    required this.scriptId,
    required this.scriptUrl,
    required this.email,
    required this.editUri,
  });

  final String scriptId;
  final String scriptUrl;
  final String email;
  final Uri editUri;

  Uri accountEditUri() => Uri.https('accounts.google.com', '/AccountChooser', {
    'Email': email,
    'continue': editUri.toString(),
  });
}

enum ScriptWebAppProbeState {
  ready,
  needsAuthorization,
  unavailable,
}

class ManagedDriveCheckpointStore {
  static const storageKey = 'vidya_saarthi_managed_drive_autoconnect_v1';
  final WindowsSecureStorage _storage = const WindowsSecureStorage();

  Future<Map<String, dynamic>> readScope(String scopeKey) async {
    final raw = await _storage.read(key: storageKey);
    if (raw == null || raw.trim().isEmpty) return {};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return {};
    final schools = decoded['schools'];
    if (schools is! Map || schools[scopeKey] is! Map) return {};
    return Map<String, dynamic>.from(schools[scopeKey] as Map);
  }

  Future<void> writeScope(String scopeKey, Map<String, dynamic> data) async {
    final raw = await _storage.read(key: storageKey);
    final root = raw != null && raw.trim().isNotEmpty
        ? Map<String, dynamic>.from(jsonDecode(raw) as Map)
        : <String, dynamic>{};
    final schools = root['schools'] is Map
        ? Map<String, dynamic>.from(root['schools'] as Map)
        : <String, dynamic>{};
    if (data.isEmpty) {
      schools.remove(scopeKey);
    } else {
      schools[scopeKey] = data;
    }
    root['schools'] = schools;
    await _storage.write(key: storageKey, value: jsonEncode(root));
  }
}

class ScopedSetupCheckpoint implements SetupCheckpoint {
  ScopedSetupCheckpoint(this.scopeKey, {ManagedDriveCheckpointStore? store})
    : _store = store ?? ManagedDriveCheckpointStore();

  final String scopeKey;
  final ManagedDriveCheckpointStore _store;

  @override
  Future<Map<String, dynamic>> read() => _store.readScope(scopeKey);

  @override
  Future<void> write(Map<String, dynamic> value) =>
      _store.writeScope(scopeKey, value);
}

class ManagedDriveAutoConnector {
  ManagedDriveAutoConnector({
    required this.api,
    required this.account,
    required this.checkpoint,
    required this.progress,
    required this.bundle,
  });

  final GoogleSetupApi api;
  final GoogleSetupAccount account;
  final SetupCheckpoint checkpoint;
  final void Function(String message) progress;
  final Map<String, dynamic> bundle;

  static Future<Map<String, dynamic>> loadManagedBundle() async {
    final raw = await rootBundle.loadString('assets/managed_setup_bundle.json');
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  /// Checks locally whether Google Apps Script `/exec` is already authorized
  /// for anonymous server calls instead of hitting Render for a doomed 502.
  static Future<ScriptWebAppProbeState> probeWebAppReady(
    String scriptUrl, {
    http.Client? client,
  }) async {
    final uri = Uri.tryParse(scriptUrl.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'script.google.com' ||
        !uri.path.endsWith('/exec')) {
      return ScriptWebAppProbeState.unavailable;
    }
    final ownClient = client == null;
    final c = client ?? http.Client();
    try {
      final req = http.Request('GET', uri)..followRedirects = false;
      final streamed = await c.send(req).timeout(const Duration(seconds: 12));
      final status = streamed.statusCode;
      final location = streamed.headers['location'] ?? '';
      await streamed.stream.drain<void>();
      if (status >= 300 && status < 400) {
        final target = Uri.tryParse(location);
        if (target != null && target.host == 'script.googleusercontent.com') {
          return ScriptWebAppProbeState.ready;
        }
        return ScriptWebAppProbeState.needsAuthorization;
      }
      if (status == 200) return ScriptWebAppProbeState.ready;
      if (status == 401 || status == 403) {
        return ScriptWebAppProbeState.needsAuthorization;
      }
      return ScriptWebAppProbeState.unavailable;
    } catch (_) {
      return ScriptWebAppProbeState.unavailable;
    } finally {
      if (ownClient) c.close();
    }
  }

  static List<Map<String, dynamic>> prepareManagedFiles(
    Map<String, dynamic> bundle,
    String schoolId,
  ) {
    if (!RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(schoolId)) {
      throw StateError('Valid managed School ID is required for Drive setup.');
    }
    final files = (bundle['files'] as List)
        .map((f) => Map<String, dynamic>.from(f as Map))
        .toList();
    var replacedSchoolId = false;
    for (final file in files) {
      if (file['name'] == 'Code' && file['source'] is String) {
        var source = file['source'] as String;
        const idNeedle = "const VS_SETUP_SCHOOL_ID = '';";
        const newStorageNeedle = 'const VS_SETUP_CREATE_NEW_STORAGE = false;';
        if (source.contains(idNeedle)) {
          source = source.replaceFirst(
            idNeedle,
            'const VS_SETUP_SCHOOL_ID = ${jsonEncode(schoolId)};',
          );
          replacedSchoolId = true;
        }
        if (source.contains(newStorageNeedle)) {
          source = source.replaceFirst(
            newStorageNeedle,
            'const VS_SETUP_CREATE_NEW_STORAGE = true;',
          );
        }
        const connectNeedle = 'function VS_managedConnect(b) {';
        if (source.contains(connectNeedle)) {
          source = source.replaceFirst(
            connectNeedle,
            'function VS_managedConnect(b) {\n'
            '  const _autoProps = PropertiesService.getScriptProperties();\n'
            '  if (!_autoProps.getProperty(\'VS_MANAGED_SCHOOL_ID\') && VS_SETUP_SCHOOL_ID === b.schoolId && VS_SETUP_CREATE_NEW_STORAGE === true) {\n'
            '    VS_prepareSchoolStorage();\n'
            '  }',
          );
        }
        file['source'] = source;
      }
    }
    if (!replacedSchoolId) {
      throw StateError('Managed Apps Script template is missing School ID placeholder.');
    }
    return [
      {
        'name': 'AutoSetup',
        'type': 'SERVER_JS',
        'source':
            '/** Vidya Saarthi One-Click Storage Initializer */\n'
            'function Run_Vidya_Saarthi_Setup() {\n'
            '  return VS_prepareSchoolStorage();\n'
            '}\n',
      },
      ...files,
    ];
  }

  static List<Map<String, dynamic>> prepareLegacyFiles(
    Map<String, dynamic> bundle, {
    String? projectId,
    String? apiKey,
  }) {
    final files = (bundle['files'] as List)
        .map((f) => Map<String, dynamic>.from(f as Map))
        .toList();
    if (projectId != null &&
        projectId.trim().isNotEmpty &&
        apiKey != null &&
        apiKey.trim().isNotEmpty) {
      files.insert(0, {
        'name': 'AutoSetup',
        'type': 'SERVER_JS',
        'source':
            'function Run_Vidya_Saarthi_Setup() {\n'
            '  VS_setupSchool(${jsonEncode(projectId.trim())}, ${jsonEncode(apiKey.trim())});\n'
            '  VS_prepareSchoolStorage({startEmpty: true});\n'
            '  return {projectId: VS_project(), ready: true};\n'
            '}\n',
      });
    }
    return files;
  }

  Future<List<Map<String, dynamic>>> _pages(String url, String key) async {
    final items = <Map<String, dynamic>>[];
    String? token;
    for (var i = 0; i < 20; i++) {
      final pageUrl = token == null
          ? url
          : Uri.parse(url).replace(queryParameters: {'pageToken': token}).toString();
      final page = (await api.request('GET', pageUrl)) ?? {};
      final rows = page[key] as List? ?? [];
      for (final row in rows) {
        if (row is Map) items.add(Map<String, dynamic>.from(row));
      }
      token = page['nextPageToken']?.toString();
      if (token == null || token.isEmpty) return items;
    }
    throw StateError('Google returned too many deployments.');
  }

  /// Extracts `scriptBundleVersion` from a bundled Apps Script payload (e.g.
  /// `'2026-11-04.4'`), returning null if the bundle has no version tag.
  static String? bundledScriptVersion(Map<String, dynamic> bundle) {
    final files = bundle['files'];
    if (files is! List) return null;
    final pattern = RegExp(r"scriptBundleVersion\s*:\s*'([^']+)'");
    for (final file in files) {
      if (file is! Map) continue;
      final source = file['source']?.toString() ?? '';
      final match = pattern.firstMatch(source);
      if (match != null && match.group(1)!.isNotEmpty) {
        return match.group(1);
      }
    }
    return null;
  }

  Future<ManagedDriveProvisionResult> provision({
    required String scopeKey,
    String? managedSchoolId,
    String? legacyProjectId,
    String? legacyApiKey,
    bool reset = false,
  }) async {
    var data = reset ? <String, dynamic>{} : await checkpoint.read();
    if (data.isNotEmpty &&
        data['accountSub'] != null &&
        data['accountSub'] != account.subject) {
      // Allow switching to any Gmail account automatically when an incomplete
      // setup exists for a previous account instead of blocking the user.
      progress('Naya Gmail (${account.email}) select hua — naya Drive setup shuru ho raha hai…');
      data = <String, dynamic>{};
    }
    if (data.isEmpty) {
      data = {
        'scopeKey': scopeKey,
        'accountSub': account.subject,
        'email': account.email,
      };
      api.check();
      await checkpoint.write(data);
    }

    if (data['scriptId'] == null) {
      if (data['scriptCreatePending'] == true) {
        throw SetupActionRequired(
          'Google me script create ho chuka ho sakta hai. Duplicate avoid karne ke liye script.google.com check karein ya Reset dabayein.',
          Uri.parse('https://script.google.com/home'),
        );
      }
      progress('Google Apps Script project banaya ja raha hai…');
      data['scriptCreatePending'] = true;
      api.check();
      await checkpoint.write(data);
      try {
        final shortLabel = managedSchoolId ?? scopeKey;
        final created = await api.request(
          'POST',
          'https://script.googleapis.com/v1/projects',
          body: {'title': 'Vidya Saarthi ($shortLabel)'},
        );
        data['scriptId'] = created!['scriptId'];
        data.remove('scriptCreatePending');
        api.check();
        await checkpoint.write(data);
      } on SetupApiError catch (e) {
        if (e.status == 403) {
          data.remove('scriptCreatePending');
          await checkpoint.write(data);
          throw SetupActionRequired(
            'Google Apps Script API OFF hai. Khule page par "Google Apps Script API" ON karein, phir app me wapas aakar Auto Connect dubara dabayein.',
            Uri.parse('https://script.google.com/home/usersettings'),
          );
        }
        rethrow;
      }
    }

    final scriptId = data['scriptId'].toString();
    final encodedId = Uri.encodeComponent(scriptId);
    final editUri = Uri.parse(
      'https://script.google.com/home/projects/$encodedId/edit',
    );

    final bundledVersion = bundledScriptVersion(bundle);
    final storedVersion = data['scriptBundleVersion']?.toString();
    final needsInPlaceUpgrade = data['scriptUploaded'] == true &&
        bundledVersion != null &&
        storedVersion != bundledVersion;

    if (data['scriptUploaded'] != true) {
      progress('School backend code Google account me upload ho raha hai…');
      final files = managedSchoolId != null
          ? prepareManagedFiles(bundle, managedSchoolId)
          : prepareLegacyFiles(
              bundle,
              projectId: legacyProjectId,
              apiKey: legacyApiKey,
            );
      await api.request(
        'PUT',
        'https://script.googleapis.com/v1/projects/$encodedId/content',
        body: {'files': files},
      );
      data['scriptUploaded'] = true;
      if (bundledVersion != null) data['scriptBundleVersion'] = bundledVersion;
      api.check();
      await checkpoint.write(data);
    } else if (needsInPlaceUpgrade) {
      progress('School backend script auto-update ho raha hai ($bundledVersion)…');
      final files = managedSchoolId != null
          ? prepareManagedFiles(bundle, managedSchoolId)
          : prepareLegacyFiles(
              bundle,
              projectId: legacyProjectId,
              apiKey: legacyApiKey,
            );
      await api.request(
        'PUT',
        'https://script.googleapis.com/v1/projects/$encodedId/content',
        body: {'files': files},
      );
      final version = await api.request(
        'POST',
        'https://script.googleapis.com/v1/projects/$encodedId/versions',
        body: {'description': 'Vidya Saarthi School Drive ($bundledVersion)'},
      );
      final versionNumber = version?['versionNumber'];
      if (versionNumber != null) {
        data['scriptVersion'] = versionNumber;
        final existingUrl = data['scriptUrl']?.toString() ?? '';
        final deployments = await _pages(
          'https://script.googleapis.com/v1/projects/$encodedId/deployments',
          'deployments',
        );
        Map<String, dynamic>? target;
        for (final d in deployments.reversed) {
          final depId = d['deploymentId']?.toString() ?? '';
          if (depId.isEmpty || depId == '@HEAD') continue;
          final entries = d['entryPoints'] as List? ?? const [];
          final matchesWebApp = entries.any(
            (e) =>
                e is Map &&
                e['entryPointType'] == 'WEB_APP' &&
                e['webApp']?['entryPointConfig']?['executeAs'] ==
                    'USER_DEPLOYING' &&
                e['webApp']?['entryPointConfig']?['access'] ==
                    'ANYONE_ANONYMOUS',
          );
          if (!matchesWebApp) continue;
          final matchesUrl = existingUrl.isNotEmpty &&
              entries.any((e) => e is Map && e['webApp']?['url']?.toString() == existingUrl);
          if (matchesUrl) {
            target = d;
            break;
          }
          target ??= d;
        }
        final targetId = target?['deploymentId']?.toString();
        if (targetId != null && targetId.isNotEmpty) {
          final encodedDepId = Uri.encodeComponent(targetId);
          await api.request(
            'PUT',
            'https://script.googleapis.com/v1/projects/$encodedId/deployments/$encodedDepId',
            body: {
              'deploymentConfig': {
                'scriptId': scriptId,
                'versionNumber': versionNumber,
                'manifestFileName': 'appsscript',
                'description': 'Vidya Saarthi Drive Setup ($bundledVersion)',
              },
            },
          );
        }
      }
      data['scriptBundleVersion'] = bundledVersion;
      api.check();
      await checkpoint.write(data);
    }

    String? scriptUrl = data['scriptUrl']?.toString();
    if (scriptUrl == null || scriptUrl.isEmpty) {
      progress('Web App /exec link deploy ho raha hai…');
      final deployments = await _pages(
        'https://script.googleapis.com/v1/projects/$encodedId/deployments',
        'deployments',
      );
      final existing = deployments.where(
        (d) => (d['entryPoints'] as List? ?? []).any(
          (e) =>
              e is Map &&
              e['entryPointType'] == 'WEB_APP' &&
              e['webApp']?['entryPointConfig']?['executeAs'] ==
                  'USER_DEPLOYING' &&
              e['webApp']?['entryPointConfig']?['access'] ==
                  'ANYONE_ANONYMOUS',
        ),
      );
      Map<String, dynamic> deployed;
      if (existing.isNotEmpty) {
        deployed = Map<String, dynamic>.from(existing.first);
      } else {
        if (data['scriptVersion'] == null) {
          final version = await api.request(
            'POST',
            'https://script.googleapis.com/v1/projects/$encodedId/versions',
            body: {'description': 'Vidya Saarthi School Drive'},
          );
          data['scriptVersion'] = version!['versionNumber'];
          api.check();
          await checkpoint.write(data);
        }
        deployed = (await api.request(
          'POST',
          'https://script.googleapis.com/v1/projects/$encodedId/deployments',
          body: {
            'versionNumber': data['scriptVersion'],
            'manifestFileName': 'appsscript',
            'description': 'Vidya Saarthi Drive Setup',
          },
        ))!;
      }
      for (final entry in deployed['entryPoints'] as List? ?? const []) {
        if (entry is Map &&
            entry['entryPointType'] == 'WEB_APP' &&
            entry['webApp']?['entryPointConfig']?['executeAs'] ==
                'USER_DEPLOYING' &&
            entry['webApp']?['entryPointConfig']?['access'] ==
                'ANYONE_ANONYMOUS') {
          final url = entry['webApp']?['url']?.toString() ?? '';
          if (url.endsWith('/exec')) {
            requireSchoolBackendUri(Uri.parse(url));
            scriptUrl = url;
            break;
          }
        }
      }
      if (scriptUrl == null || scriptUrl.isEmpty) {
        throw SetupActionRequired(
          'Google ne abhi /exec URL return nahi kiya. Script kholkar "Run" -> Authorize karein ya Web App (Anyone) deploy karke dubara Auto Connect dabayein.',
          editUri,
        );
      }
      data['scriptUrl'] = scriptUrl;
      data['editUrl'] = editUri.toString();
      api.check();
      await checkpoint.write(data);
    }

    return ManagedDriveProvisionResult(
      scriptId: scriptId,
      scriptUrl: scriptUrl,
      email: account.email,
      editUri: editUri,
    );
  }

  /// Scans all Web App deployments on [scriptId] (newest first) so if the
  /// user clicked Deploy -> New deployment in Apps Script UI, the new working
  /// `/exec` URL is discovered and updated automatically without copy-paste.
  Future<String?> findReadyDeploymentUrl(
    String scriptId, {
    String? fallbackUrl,
    http.Client? probeClient,
  }) async {
    final candidates = <String>[];
    final seen = <String>{};
    try {
      final encodedId = Uri.encodeComponent(scriptId);
      final deployments = await _pages(
        'https://script.googleapis.com/v1/projects/$encodedId/deployments',
        'deployments',
      );
      for (final d in deployments.reversed) {
        for (final entry in d['entryPoints'] as List? ?? const []) {
          if (entry is Map &&
              entry['entryPointType'] == 'WEB_APP' &&
              entry['webApp']?['entryPointConfig']?['executeAs'] ==
                  'USER_DEPLOYING' &&
              entry['webApp']?['entryPointConfig']?['access'] ==
                  'ANYONE_ANONYMOUS') {
            final url = entry['webApp']?['url']?.toString() ?? '';
            if (url.endsWith('/exec') && seen.add(url)) {
              try {
                requireSchoolBackendUri(Uri.parse(url));
                candidates.add(url);
              } catch (_) {}
            }
          }
        }
      }
    } catch (_) {}
    if (fallbackUrl != null &&
        fallbackUrl.isNotEmpty &&
        seen.add(fallbackUrl)) {
      candidates.add(fallbackUrl);
    }
    for (final url in candidates) {
      final probe = await probeWebAppReady(url, client: probeClient);
      if (probe == ScriptWebAppProbeState.ready) {
        final data = await checkpoint.read();
        if (data.isNotEmpty) {
          data['scriptUrl'] = url;
          await checkpoint.write(data);
        }
        return url;
      }
    }
    return null;
  }

  /// Retries transient HTTP 429 rate-limit failures during Drive connection.
  static Future<T> retryOnRateLimit<T>(
    Future<T> Function() run, {
    void Function(int attempt, Duration wait)? onRetry,
    int maxRetries = 3,
    Future<void> Function(Duration)? waitFn,
  }) async {
    final sleep = waitFn ?? Future<void>.delayed;
    var attempt = 0;
    while (true) {
      try {
        return await run();
      } on CentralCloudException catch (e) {
        if (e.status != 429 || attempt >= maxRetries) rethrow;
        attempt++;
        final suggestedMs = e.retryAfterMs > 0 ? e.retryAfterMs : attempt * 3000;
        final clampedMs = suggestedMs.clamp(1500, 12000).toInt();
        final wait = Duration(milliseconds: clampedMs);
        onRetry?.call(attempt, wait);
        await sleep(wait);
      }
    }
  }

  /// True when the school-cloud backend does not yet implement 1-click OAuth storage pairing.
  static bool isOAuthConnectUnsupported(Object error) {
    if (error is! CentralCloudException) return false;
    if (!{400, 404, 405, 501}.contains(error.status)) return false;
    final msg = error.toString().toLowerCase();
    return msg.contains('unknown') || msg.contains('not found') || msg.contains('action') || error.status == 404 || error.status == 405 || error.status == 501;
  }
}
