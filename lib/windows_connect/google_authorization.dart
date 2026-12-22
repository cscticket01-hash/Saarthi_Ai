import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

String secureSetupToken([int bytes = 32]) => base64Url
    .encode(List<int>.generate(bytes, (_) => Random.secure().nextInt(256)))
    .replaceAll('=', '');

class GoogleSetupAccount {
  const GoogleSetupAccount(this.subject, this.email, this.accessToken, {this.refreshToken = '', this.expiresIn = 3600, this.photoUrl = '', this.displayName = ''});
  final String subject, email, accessToken, refreshToken, photoUrl, displayName;
  final int expiresIn;
}

class SetupCancelled implements Exception {
  @override
  String toString() => 'Connection cancelled. Existing school data is unchanged.';
}

class GoogleAuthorization {
  GoogleAuthorization({http.Client? client, this.openBrowser = openGooglePage,
      this.oauthClientId = clientId, this.oauthBrokerUrl = brokerUrl,
      this.requiresBroker = brokerRequired})
      : client = client ?? http.Client();
  final http.Client client;
  final String oauthClientId, oauthBrokerUrl;
  final bool requiresBroker;
  bool _cancelled = false;
  final Future<void> Function(Uri) openBrowser;
  static const clientId = String.fromEnvironment('SAARTHI_GOOGLE_DESKTOP_CLIENT_ID');
  // Installed public client: PKCE, never embed an OAuth secret.
  static const brokerUrl = String.fromEnvironment('SAARTHI_GOOGLE_OAUTH_BROKER_URL');
  static const brokerRequired = bool.fromEnvironment('SAARTHI_GOOGLE_REQUIRES_BROKER');
  static bool validBrokerUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty &&
        uri.userInfo.isEmpty && uri.path == '/oauth/token' &&
        !uri.hasQuery && !uri.hasFragment && (!uri.hasPort || uri.port == 443);
  }
  static bool get configured => clientId.endsWith('.apps.googleusercontent.com') &&
      (!brokerRequired || validBrokerUrl(brokerUrl));
  static String get configurationIssue => brokerRequired && !validBrokerUrl(brokerUrl)
      ? 'Google requires a secure server-side token exchange for this Desktop client. The developer must configure the OAuth token service before testing connection. No client secret is needed from the school.'
      : 'Developer setup is pending for Google Connect in this build. Existing connections remain available.';

  HttpServer? _server;
  Completer<String>? _pending;

  static String challenge(String verifier) =>
      base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');

  static bool validCallback(Uri uri, String state) =>
      uri.path == '/oauth2/callback' &&
      uri.queryParametersAll['state']?.length == 1 &&
      uri.queryParameters['state'] == state &&
      ((uri.queryParametersAll['code']?.length == 1 &&
          (uri.queryParameters['code']?.isNotEmpty ?? false) && !uri.queryParameters.containsKey('error')) ||
          (uri.queryParametersAll['error']?.length == 1 && !uri.queryParameters.containsKey('code')));

  Future<GoogleSetupAccount> authorize({
    required bool script,
    bool schoolCloud = false,
    bool profileOnly = false,
    bool appsScriptOnly = false,
  }) async {
    if (!oauthClientId.endsWith('.apps.googleusercontent.com')) throw StateError('Google Connect is not enabled in this build. Ask the developer to configure the Google Desktop OAuth client.');
    if ((requiresBroker || oauthBrokerUrl.isNotEmpty) && !validBrokerUrl(oauthBrokerUrl)) {
      throw StateError('The secure Google OAuth token service is not configured. Contact the developer; do not enter a client secret in the app.');
    }
    if (_pending != null) throw StateError('Google sign-in is already open.');
    _cancelled = false;
    final scopes = appsScriptOnly
        ? const <String>[
            'openid',
            'email',
            'profile',
            'https://www.googleapis.com/auth/script.projects',
            'https://www.googleapis.com/auth/script.deployments',
          ]
        : <String>[
            'openid',
            'email',
            'profile',
            if (!profileOnly && schoolCloud)
              'https://www.googleapis.com/auth/drive.file'
            else if (!profileOnly)
              'https://www.googleapis.com/auth/cloud-platform',
            if (script && !schoolCloud && !profileOnly) ...[
              'https://www.googleapis.com/auth/script.projects',
              'https://www.googleapis.com/auth/script.deployments',
            ],
          ];
    final verifier = secureSetupToken(48), state = secureSetupToken();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    final pending = Completer<String>();
    _pending = pending;
    final redirect = 'http://127.0.0.1:${server.port}/oauth2/callback';
    final subscription = server.listen((request) async {
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.headers.set(
        'Content-Security-Policy',
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'",
      );
      if (request.method != 'GET' || !validCallback(request.uri, state)) {
        request.response.statusCode = 400;
        request.response.write('Invalid sign-in response. Return to the app.');
      } else if (!pending.isCompleted) {
        if (request.uri.queryParameters.containsKey('error')) {
          pending.completeError(SetupCancelled());
          request.response.headers.contentType = ContentType.html;
          request.response.write(
            '<!doctype html><html><body style="font-family:Segoe UI,sans-serif;background:#0b141a;color:#fff;padding:32px">'
            '<h3>Permission was not granted.</h3><p>You can close this window and return to Vidya Saarthi.</p>'
            '<script>setTimeout(function(){window.close();},600);</script></body></html>',
          );
        } else {
          pending.complete(request.uri.queryParameters['code']!);
          request.response.headers.contentType = ContentType.html;
          request.response.write(
            '<!doctype html><html><head><title>Vidya Saarthi Sign-In Complete</title></head>'
            '<body style="font-family:Segoe UI,sans-serif;background:#0b141a;color:#00d9a5;padding:32px">'
            '<h3>Google sign-in complete!</h3><p style="color:#fff">Returning to Vidya Saarthi automatically...</p>'
            '<script>setTimeout(function(){window.close();},400);</script></body></html>',
          );
          if (Platform.isWindows) {
            unawaited(Future<void>.delayed(const Duration(milliseconds: 600), () async {
              await _closeEdgeSetupWindows();
            }));
          }
        }
      }
      await request.response.close();
    });
    try {
      // Attach the error handler before opening the browser, including Cancel.
      final codeFuture = pending.future.timeout(const Duration(minutes: 5));
      // Observe early cancellation/browser failures before awaiting the code.
      unawaited(codeFuture.then<void>((_) {}, onError: (Object _, StackTrace __) {}));
      // Wake a free staging instance before Google issues a short-lived code.
      if (oauthBrokerUrl.isNotEmpty) {
        final health = await _send(http.Request('GET',
            Uri.parse(oauthBrokerUrl).replace(path: '/healthz')),
            timeout: const Duration(seconds: 90));
        if (health.statusCode != 200) {
          throw StateError('Google connection service is starting or unavailable. Wait a moment and reconnect. No school setup was started.');
        }
        final info = _decode(health.body);
        if (info['service'] != 'saarthi-oauth-exchange' ||
            info['clientIdFingerprint'] != sha256.convert(utf8.encode(oauthClientId)).toString()) {
          throw StateError('Google connection service configuration does not match this app. Contact the developer.');
        }
      }
      await openBrowser(Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': oauthClientId, 'redirect_uri': redirect, 'response_type': 'code',
        'scope': scopes.join(' '), 'state': state,
        'code_challenge': challenge(verifier), 'code_challenge_method': 'S256',
        'access_type': schoolCloud ? 'offline' : 'online', 'prompt': 'select_account consent',
      }));
      final code = await codeFuture;
      if (_cancelled) throw SetupCancelled();
      final fields = {'code': code, 'code_verifier': verifier, 'redirect_uri': redirect};
      final request = oauthBrokerUrl.isEmpty
          ? (http.Request('POST', Uri.https('oauth2.googleapis.com', '/token'))
            ..bodyFields = {'client_id': oauthClientId, 'grant_type': 'authorization_code', ...fields})
          : (http.Request('POST', Uri.parse(oauthBrokerUrl))
            ..headers['Content-Type'] = 'application/json'
            ..body = jsonEncode(fields));
      final tokenResponse = await _send(request);
      if (_cancelled) throw SetupCancelled();
      if (tokenResponse.statusCode != 200) throw tokenError(tokenResponse);
      final token = _decode(tokenResponse.body);
      final granted = (token['scope'] as String? ?? '').split(' ').toSet();
      // Google may return the canonical userinfo.email scope instead of email.
      final needed = scopes.where((s) => s != 'email' && s != 'openid' && s != 'profile');
      if (profileOnly && !granted.contains('profile') && !granted.contains('https://www.googleapis.com/auth/userinfo.profile')) throw StateError('Google profile permission was not granted.');
      if (!needed.every(granted.contains)) throw StateError('Required permissions were not granted. No school setup was started.');
      final access = token['access_token']?.toString() ?? '';
      if (access.isEmpty) throw StateError('Google access token missing.');
      final user = await _send(http.Request('GET', Uri.https('openidconnect.googleapis.com', '/v1/userinfo'))
        ..headers['Authorization'] = 'Bearer $access');
      if (user.statusCode != 200) throw StateError('Google account could not be verified.');
      final info = _decode(user.body);
      if (info['email_verified'] != true || info['sub'] is! String || info['email'] is! String) {
        throw StateError('A verified school Google account is required.');
      }
      if (_cancelled) throw SetupCancelled();
      return GoogleSetupAccount(info['sub'], info['email'], access,
        photoUrl: info['picture']?.toString() ?? '', displayName: info['name']?.toString() ?? '',
        refreshToken: token['refresh_token']?.toString() ?? '', expiresIn: (token['expires_in'] as num? ?? 3600).toInt());
    } finally {
      if (!pending.isCompleted) pending.completeError(SetupCancelled());
      _pending = null;
      _server = null;
      await subscription.cancel();
      await server.close(force: true);
    }
  }

  Future<http.Response> _send(http.Request request,
      {Duration timeout = const Duration(seconds: 30)}) async {
    request.followRedirects = false;
    final response = await http.Response.fromStream(await client.send(request)
        .timeout(timeout)).timeout(timeout);
    if (_cancelled) throw SetupCancelled();
    return response;
  }

  static StateError tokenError(http.Response response) {
    var error = '';
    var missingSecret = false;
    try {
      final data = jsonDecode(response.body);
      if (data is Map) {
        error = data['error'] is String ? data['error'] : '';
        final description = data['error_description'];
        missingSecret = error == 'invalid_request' && description is String &&
            RegExp(r'client_secret.*missing', caseSensitive: false).hasMatch(description);
      }
    } catch (_) {}
    if (missingSecret || error == 'server_configuration_error' || error == 'invalid_client') {
      return StateError('Google requires a correctly configured secure OAuth token service for this client. Contact the developer; reconnecting alone will not fix this. No school setup was started.');
    }
    if (error == 'invalid_grant') {
      return StateError('Google sign-in code expired, was already used or could not be validated. Start a fresh sign-in with the same school account.');
    }
    if (response.statusCode == 429 || error == 'rate_limited') {
      return StateError('Google connection is busy. Wait a moment and start a fresh sign-in.');
    }
    return StateError('Google token exchange failed (HTTP ${response.statusCode}). Start a fresh sign-in; if it repeats, contact the developer.');
  }

  static Map<String, dynamic> _decode(String body) {
    try {
      final value = jsonDecode(body);
      if (value is Map) return Map<String, dynamic>.from(value);
    } catch (_) {}
    // Do not include raw OAuth responses, codes or tokens in UI exceptions.
    throw StateError('Google returned an invalid sign-in response. Please reconnect.');
  }

  void cancel() {
    _cancelled = true;
    final pending = _pending;
    if (pending != null && !pending.isCompleted) pending.completeError(SetupCancelled());
    _server?.close(force: true);
  }

  void close() { cancel(); client.close(); }
}

String? _findBuiltInWindowsEdge() {
  final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
  final candidates = [
    r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
    r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
    if (localAppData.isNotEmpty) '$localAppData\\Microsoft\\Edge\\Application\\msedge.exe',
  ];
  for (final path in candidates) {
    if (File(path).existsSync()) return path;
  }
  return null;
}

Future<({int x, int y, int w, int h})?> _centeredPopupBounds() async {
  if (!Platform.isWindows) return null;
  try {
    final res = await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      r'''
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
public static class WinRect {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
}
"@
Add-Type -AssemblyName System.Windows.Forms
$area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$r = New-Object RECT
$hwnd = [WinRect]::GetForegroundWindow()
if ($hwnd -ne [IntPtr]::Zero -and [WinRect]::GetWindowRect($hwnd, [ref]$r) -and ($r.Right - $r.Left) -gt 300 -and ($r.Bottom - $r.Top) -gt 300) {
  $aw = $r.Right - $r.Left
  $ah = $r.Bottom - $r.Top
  $ax = $r.Left
  $ay = $r.Top
} else {
  $aw = $area.Width
  $ah = $area.Height
  $ax = $area.Left
  $ay = $area.Top
}
$pw = [Math]::Max(380, [Math]::Min(520, [int]($aw * 0.78)))
$ph = [Math]::Max(440, [Math]::Min(620, [int]($ah * 0.84)))
$px = [Math]::Max($area.Left, $ax + [int](($aw - $pw) / 2))
$py = [Math]::Max($area.Top, $ay + [int](($ah - $ph) / 2))
"$px,$py,$pw,$ph"
''',
    ]);
    if (res.exitCode == 0) {
      final parts = res.stdout.toString().trim().split(',');
      if (parts.length == 4) {
        final x = int.tryParse(parts[0]);
        final y = int.tryParse(parts[1]);
        final w = int.tryParse(parts[2]);
        final h = int.tryParse(parts[3]);
        if (x != null && y != null && w != null && h != null) {
          return (x: x, y: y, w: w, h: h);
        }
      }
    }
  } catch (_) {}
  return null;
}

Future<void> _repositionEdgePopup(({int x, int y, int w, int h}) bounds) async {
  if (!Platform.isWindows) return;
  try {
    await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      '''
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WinMove {
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
"@
for (\$i = 0; \$i -lt 5; \$i++) {
  Start-Sleep -Milliseconds 250
  \$wins = Get-Process msedge -ErrorAction SilentlyContinue | Where-Object {
    \$_.MainWindowHandle -ne [IntPtr]::Zero -and (
      \$_.MainWindowTitle -like '*Google*' -or
      \$_.MainWindowTitle -like '*Sign in*' -or
      \$_.MainWindowTitle -like '*Accounts*'
    )
  }
  if (\$wins) {
    foreach (\$w in \$wins) {
      [WinMove]::ShowWindow(\$w.MainWindowHandle, 9) | Out-Null
      [WinMove]::MoveWindow(\$w.MainWindowHandle, ${bounds.x}, ${bounds.y}, ${bounds.w}, ${bounds.h}, \$true) | Out-Null
    }
    break
  }
}
''',
    ]);
  } catch (_) {}
}

Future<void> openGooglePage(Uri uri) async {
  if (uri.scheme != 'https' || !{'accounts.google.com', 'console.firebase.google.com',
    'console.cloud.google.com', 'script.google.com'}.contains(uri.host) || uri.userInfo.isNotEmpty) {
    throw StateError('Untrusted setup page blocked.');
  }
  if (!Platform.isWindows) throw StateError('This connection wizard is for Windows.');
  final edge = _findBuiltInWindowsEdge();
  if (edge != null) {
    try {
      final bounds = await _centeredPopupBounds();
      final w = bounds?.w ?? 520;
      final h = bounds?.h ?? 620;
      await Process.start(edge, [
        '--app=${uri.toString()}',
        '--window-size=$w,$h',
        if (bounds != null) '--window-position=${bounds.x},${bounds.y}',
        '--new-window',
      ]);
      if (bounds != null) {
        unawaited(_repositionEdgePopup(bounds));
      }
      return;
    } catch (_) {}
  }
  // Argument array, no cmd.exe or shell interpolation of URLs.
  final result = await Process.run('rundll32.exe', ['url.dll,FileProtocolHandler', uri.toString()]);
  if (result.exitCode != 0) throw StateError('Could not open the browser.');
}

Future<void> _closeEdgeSetupWindows({bool includeAppsScript = false}) async {
  if (!Platform.isWindows) return;
  try {
    final filter = includeAppsScript
        ? r"($_.MainWindowTitle -like '*Vidya Saarthi Sign-In Complete*') -or ($_.MainWindowTitle -like '*Vidya Saarthi*' -and $_.MainWindowTitle -like '*Apps Script*')"
        : r"$_.MainWindowTitle -like '*Vidya Saarthi Sign-In Complete*'";
    await Process.run('powershell.exe', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      "Get-Process msedge,chrome -ErrorAction SilentlyContinue | Where-Object { $filter } | ForEach-Object { \$_.CloseMainWindow() | Out-Null }",
    ]);
  } catch (_) {}
}

/// Closes auto-connect Google setup popup windows (OAuth completion + Apps Script editor).
Future<void> closeGoogleSetupPopups() =>
    _closeEdgeSetupWindows(includeAppsScript: true);
