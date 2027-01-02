import 'windows_appearance.dart';
import 'windows_runtime_diagnostics.dart';
import 'windows_verified_update.dart';
import 'windows_release_selection.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

const String windowsAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '1.0.0',
);

class WindowsUpdateInfo {
  const WindowsUpdateInfo({
    required this.latestVersion,
    required this.minimumVersion,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.forceUpdate,
    this.sha256Digest = '',
    this.sizeBytes = 0,
  });

  final String latestVersion;
  final String minimumVersion;
  final String downloadUrl;
  final String releaseNotes;
  final bool forceUpdate;
  final String sha256Digest;
  final int sizeBytes;
}

class WindowsUpdateCheckResult {
  const WindowsUpdateCheckResult({
    required this.message,
    this.info,
    this.configFound = true,
  });

  final String message;
  final WindowsUpdateInfo? info;
  final bool configFound;

  bool get updateAvailable => info != null;
}

class WindowsUpdateManager {
  WindowsUpdateManager._();

  static const String _githubOwner = 'cscticket01-hash';
  static const String _githubRepo = 'Saarthi_Ai';

  static const String _tempInstallerPrefix = 'Vidya_Saarthi_Update_';
  static const String _tempInstallerSuffix = '.exe';

  static Future<void> cleanupOldInstallers() async {
    try {
      final temp = Directory.systemTemp;
      if (!await temp.exists()) return;

      await for (final entity in temp.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(Platform.pathSeparator).last;

        if (!name.startsWith(_tempInstallerPrefix) ||
            !name.toLowerCase().endsWith(_tempInstallerSuffix)) {
          continue;
        }

        try {
          await entity.delete();
        } catch (_) {
          // A still-running installer can be locked. Next app start retries.
        }
      }
    } catch (_) {
      // Cleanup must never block Vidya Saarthi from opening.
    }
  }

  static Future<void> _scheduleInstallerCleanup({
    required int installerPid,
    required String installerPath,
  }) async {
    try {
      final escapedPath = installerPath.replaceAll("'", "''");
      final script =
          '''
\$ErrorActionPreference = 'SilentlyContinue'
try { Wait-Process -Id $installerPid -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 900
for (\$i = 0; \$i -lt 30; \$i++) {
  try {
    if (Test-Path -LiteralPath '$escapedPath') {
      Remove-Item -LiteralPath '$escapedPath' -Force -ErrorAction SilentlyContinue
    }
    if (-not (Test-Path -LiteralPath '$escapedPath')) { break }
  } catch {}
  Start-Sleep -Seconds 1
}
''';

      await Process.start('powershell.exe', <String>[
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        script,
      ], mode: ProcessStartMode.detached);
    } catch (_) {
      // Startup cleanup is the fallback if helper launch fails.
    }
  }

  static List<int> _versionParts(String value) {
    return value
        .trim()
        .split('.')
        .map(
          (part) => int.tryParse(RegExp(r'\d+').stringMatch(part) ?? '') ?? 0,
        )
        .toList();
  }

  static int compareVersions(String a, String b) {
    final av = _versionParts(a);
    final bv = _versionParts(b);
    final length = av.length > bv.length ? av.length : bv.length;

    for (var i = 0; i < length; i++) {
      final ai = i < av.length ? av[i] : 0;
      final bi = i < bv.length ? bv[i] : 0;
      if (ai != bi) return ai.compareTo(bi);
    }

    return 0;
  }

  static Future<PublishedWindowsInstaller> _fetchLatestWindowsGitHubRelease() async {
    HttpClient? client;

    try {
      client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 12);

      // IMPORTANT: repository also publishes Android releases.
      // /releases/latest can therefore point at android-v..., so fetch a page
      // of releases and pick the newest production tag that starts windows-v.
      final uri = Uri.https(
        'api.github.com',
        '/repos/$_githubOwner/$_githubRepo/releases',
        const <String, String>{'per_page': '50', 'page': '1'},
      );

      final request = await client.getUrl(uri);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Vidya-Saarthi-Windows/$windowsAppVersion',
      );
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set('X-GitHub-Api-Version', '2022-11-28');

      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );

      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 404) {
        throw const HttpException(
          'GitHub Windows releases nahi mile. '
          'Repository/releases public hone chahiye.',
        );
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'GitHub update check failed: HTTP ${response.statusCode}',
        );
      }

      final decoded = jsonDecode(body);
      if (decoded is! List) {
        throw const FormatException('GitHub releases response invalid hai.');
      }

      final selected = latestPublishedWindowsInstaller(decoded);
      if (selected != null) return selected;

      throw StateError('Koi production windows-v... GitHub Release nahi mila.');
    } finally {
      client?.close(force: true);
    }
  }

  static Future<WindowsUpdateCheckResult> checkForUpdate() async {
    final release = await _fetchLatestWindowsGitHubRelease();
    final latest = release.version;

    if (compareVersions(latest, windowsAppVersion) <= 0) {
      return WindowsUpdateCheckResult(
        message: 'App up to date hai. Installed version $windowsAppVersion.',
      );
    }

    return WindowsUpdateCheckResult(
      message: 'New Windows update available: $latest',
      info: WindowsUpdateInfo(
        latestVersion: latest,
        minimumVersion: '',
        downloadUrl: release.url,
        releaseNotes: release.notes,
        forceUpdate: false,
        sha256Digest: release.digest,
        sizeBytes: release.sizeBytes,
      ),
    );
  }

  static Future<void> downloadAndInstall(
    WindowsUpdateInfo update, {
    void Function(double? value)? onProgress,
  }) async {
    onProgress?.call(null);
    final file = await downloadVerifiedWindowsInstaller(
      url: update.downloadUrl,
      digest: update.sha256Digest,
      sizeBytes: update.sizeBytes,
      destination: File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}Vidya_Saarthi_Update_${update.latestVersion}.exe',
      ),
      onProgress: onProgress,
    );
    final installerProcess = await Process.start(file.path, const [
      '/SILENT',
      '/CLOSEAPPLICATIONS',
      '/RESTARTAPPLICATIONS',
    ], mode: ProcessStartMode.detached);
    await _scheduleInstallerCleanup(
      installerPid: installerProcess.pid,
      installerPath: file.path,
    );
    WindowsRuntimeDiagnostics.record('exit.requested_update');
    await Future<void>.delayed(const Duration(milliseconds: 800));
    exit(0);
  }

  static Future<void> promptIfAvailable(BuildContext context) async {
    try {
      final result = await checkForUpdate();

      if (!context.mounted || result.info == null) {
        return;
      }

      await showUpdateDialog(context, result.info!);
    } catch (e) {
      debugPrint('Windows update startup check skipped: $e');
    }
  }

  static Future<void> showUpdateDialog(
    BuildContext context,
    WindowsUpdateInfo update,
  ) async {
    bool downloading = false;
    double? progress;
    String? error;

    await showDialog<void>(
      context: context,
      barrierDismissible: !update.forceUpdate,
      builder: (dialogContext) {WindowsAppearance.watch(dialogContext);
        return StatefulBuilder(
          builder: (context, setDialogState) {WindowsAppearance.watch(context);
            Future<void> startInstall() async {
              if (downloading) return;

              setDialogState(() {
                downloading = true;
                progress = null;
                error = null;
              });

              try {
                await downloadAndInstall(
                  update,
                  onProgress: (value) {
                    if (!dialogContext.mounted) return;
                    setDialogState(() {
                      progress = value;
                    });
                  },
                );
              } catch (e) {
                if (!dialogContext.mounted) return;

                setDialogState(() {
                  downloading = false;
                  progress = null;
                  error = 'Update install error: $e';
                });
              }
            }

            return PopScope(
              canPop: !update.forceUpdate && !downloading,
              child: AlertDialog(
                backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                title:  Row(
                  children: [
                    Icon(
                      Icons.system_update_alt_rounded,
                      color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Windows Update Available',
                        style: TextStyle(fontFamily: 'Segoe UI', 
                          color: WindowsAppearance.foreground(Colors.white),
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
                content: SizedBox(
                  width: 500,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Installed: $windowsAppVersion   •   '
                        'New: ${update.latestVersion}',
                        style:  TextStyle(fontFamily: 'Segoe UI', 
                          color: WindowsAppearance.foreground(Colors.white70),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (update.releaseNotes.isNotEmpty) ...[
                        const SizedBox(height: 13),
                        const Text(
                          'What’s New',
                          style: TextStyle(fontFamily: 'Segoe UI', fontWeight: FontWeight.bold),
                        ),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: WindowsAppearance.background(const Color(0xFF0D171D)),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: WindowsAppearance.outline(Colors.white).withOpacity(0.06),
                            ),
                          ),
                          child: Text(
                            update.releaseNotes,
                            style:  TextStyle(fontFamily: 'Segoe UI', 
                              color: WindowsAppearance.foreground(Colors.white60),
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                      if (downloading) ...[
                        const SizedBox(height: 16),
                        LinearProgressIndicator(
                          value: progress,
                          minHeight: 8,
                          color: WindowsAppearance.foreground(const Color(0xFF00D9A5)),
                          backgroundColor: WindowsAppearance.background(Colors.white10),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          progress == null
                              ? 'Downloading update...'
                              : 'Downloading '
                                    '${(progress! * 100).toStringAsFixed(0)}%',
                          style:  TextStyle(fontFamily: 'Segoe UI', 
                            color: WindowsAppearance.foreground(Colors.white54),
                            fontSize: 11,
                          ),
                        ),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          error!,
                          style: TextStyle(fontFamily: 'Segoe UI', 
                            color: WindowsAppearance.foreground(Colors.redAccent),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  if (!update.forceUpdate)
                    TextButton(
                      onPressed: downloading
                          ? null
                          : () => Navigator.pop(dialogContext),
                      child: const Text('Later'),
                    ),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: WindowsAppearance.primary,
                      foregroundColor: WindowsAppearance.onPrimary,
                    ),
                    onPressed: downloading ? null : startInstall,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(downloading ? 'Downloading...' : 'Update Now'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class WindowsUpdateSettingsCard extends StatefulWidget {
  const WindowsUpdateSettingsCard({super.key});

  @override
  State<WindowsUpdateSettingsCard> createState() =>
      _WindowsUpdateSettingsCardState();
}

class _WindowsUpdateSettingsCardState extends State<WindowsUpdateSettingsCard> {
  bool _checking = false;
  WindowsUpdateCheckResult? _result;
  String? _error;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _check(showSnackBar: false);
    });
  }

  Future<void> _check({required bool showSnackBar}) async {
    if (_checking) return;

    setState(() {
      _checking = true;
      _error = null;
    });

    try {
      final result = await WindowsUpdateManager.checkForUpdate();

      if (!mounted) return;

      setState(() {
        _checking = false;
        _result = result;
      });

      if (showSnackBar && result.info == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
            content: Text(result.message),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _checking = false;
        _error = e.toString();
      });

      if (showSnackBar) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: WindowsAppearance.background(Colors.redAccent),
            content: Text('Windows update check error: $e'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    final info = _result?.info;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF172229)),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: WindowsAppearance.outline(const Color(0xFF38A8FF).withOpacity(0.18))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: WindowsAppearance.background(const Color(0xFF38A8FF).withOpacity(0.11)),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.system_update_alt_rounded,
                  color: WindowsAppearance.foreground(Color(0xFF69C2FF)),
                  size: 22,
                ),
              ),
              const SizedBox(width: 11),
               Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Windows App Update',
                      style: TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Colors.white),
                        fontSize: 14.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Check, download aur install new Admin software version.',
                      style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: WindowsAppearance.background(const Color(0xFF38A8FF).withOpacity(0.09)),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'v$windowsAppVersion',
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Color(0xFF69C2FF)),
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: WindowsAppearance.background(const Color(0xFF0F191F)),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: WindowsAppearance.outline(Colors.white).withOpacity(0.05)),
            ),
            child: Row(
              children: [
                Icon(
                  info != null
                      ? Icons.new_releases_rounded
                      : _error != null
                      ? Icons.error_outline_rounded
                      : Icons.verified_rounded,
                  color: info != null
                      ? Colors.orangeAccent
                      : _error != null
                      ? Colors.redAccent
                      : const Color(0xFF00D9A5),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _checking
                        ? 'Checking Windows update...'
                        : _error != null
                        ? 'Update check failed: $_error'
                        : _result?.message ?? 'Update status check karein.',
                    style: TextStyle(fontFamily: 'Segoe UI', 
                      color: _error != null ? Colors.redAccent : WindowsAppearance.resolve(Colors.white60),
                      fontSize: 11,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (info != null) ...[
            const SizedBox(height: 11),
            Text(
              'Latest version: ${info.latestVersion}',
              style:  TextStyle(fontFamily: 'Segoe UI', 
                color: WindowsAppearance.foreground(Colors.white),
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (info.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 4),
               Text(
                'What’s New',
                style: TextStyle(fontFamily: 'Segoe UI', 
                  color: WindowsAppearance.foreground(Colors.white70),
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                info.releaseNotes,
                style:  TextStyle(fontFamily: 'Segoe UI', 
                  color: WindowsAppearance.foreground(Colors.white38),
                  fontSize: 10.5,
                  height: 1.35,
                ),
              ),
            ],
          ],
          const SizedBox(height: 13),
          Wrap(
            spacing: 9,
            runSpacing: 9,
            children: [
              OutlinedButton.icon(
                onPressed: _checking ? null : () => _check(showSnackBar: true),
                icon: _checking
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
                label: Text(_checking ? 'Checking...' : 'Check for Update'),
              ),
              if (info != null)
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: WindowsAppearance.primary,
                    foregroundColor: WindowsAppearance.onPrimary,
                  ),
                  onPressed: () async {
                    await WindowsUpdateManager.showUpdateDialog(context, info);

                    if (mounted) {
                      await _check(showSnackBar: false);
                    }
                  },
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Download & Install'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Top-right push-notification-style update banner shared across both
/// the School Login page and the active Windows Dashboard.
class WindowsUpdateCornerNotification extends StatefulWidget {
  const WindowsUpdateCornerNotification({
    super.key,
    this.showCheckButtonWhenUpToDate = false,
  });

  final bool showCheckButtonWhenUpToDate;

  static final ValueNotifier<WindowsUpdateInfo?> availableUpdate =
      ValueNotifier<WindowsUpdateInfo?>(null);
  static String? _skippedVersion;
  static bool _checkDispatched = false;

  static Future<WindowsUpdateCheckResult?> checkNow({bool force = false}) async {
    if (!force && _checkDispatched) return null;
    if (Platform.environment['FLUTTER_TEST'] == 'true') return null;
    _checkDispatched = true;
    try {
      final result = await WindowsUpdateManager.checkForUpdate();
      final info = result.info;
      if (info != null && (force || info.latestVersion != _skippedVersion)) {
        availableUpdate.value = info;
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  static Future<void> checkOnce() => checkNow(force: false);

  static void skipCurrent() {
    _skippedVersion = availableUpdate.value?.latestVersion;
    availableUpdate.value = null;
  }

  @override
  State<WindowsUpdateCornerNotification> createState() =>
      _WindowsUpdateCornerNotificationState();
}

class _WindowsUpdateCornerNotificationState
    extends State<WindowsUpdateCornerNotification> {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    unawaited(WindowsUpdateCornerNotification.checkOnce());
  }

  Future<void> _manualCheck() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final res = await WindowsUpdateCornerNotification.checkNow(force: true);
      if (!mounted) return;
      if (res != null && res.info == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.message)),
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return ValueListenableBuilder<WindowsUpdateInfo?>(
      valueListenable: WindowsUpdateCornerNotification.availableUpdate,
      builder: (context, info, _) {
        if (info == null) {
          if (!widget.showCheckButtonWhenUpToDate) {
            return const SizedBox.shrink();
          }
          return OutlinedButton.icon(
            key: const ValueKey('login-check-update-btn'),
            onPressed: _checking ? null : _manualCheck,
            icon: _checking
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.system_update_alt_rounded, size: 16),
            label: Text(
              _checking
                  ? 'Checking update...'
                  : 'v$windowsAppVersion • Check Update',
            ),
          );
        }
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Material(
            elevation: 10,
            borderRadius: BorderRadius.circular(14),
            color: WindowsAppearance.background(const Color(0xFF13222B)),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: WindowsAppearance.foreground(const Color(0xFF00D9A5))
                      .withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.system_update_alt_rounded,
                        size: 20,
                        color: WindowsAppearance.foreground(
                          const Color(0xFF00D9A5),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'New Update Available',
                          style: TextStyle(
                            fontFamily: 'Segoe UI',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: WindowsAppearance.foreground(Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Version v${info.latestVersion} is ready to install.',
                    style: TextStyle(
                      fontFamily: 'Segoe UI',
                      fontSize: 12,
                      color: WindowsAppearance.foreground(
                        const Color(0xFFCBD5E1),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        key: const ValueKey('update-banner-skip'),
                        onPressed: WindowsUpdateCornerNotification.skipCurrent,
                        child: const Text('Skip'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        key: const ValueKey('update-banner-install'),
                        style: FilledButton.styleFrom(
                          backgroundColor: WindowsAppearance.primary,
                          foregroundColor: WindowsAppearance.onPrimary,
                        ),
                        onPressed: () => WindowsUpdateManager.showUpdateDialog(
                          context,
                          info,
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Install Now'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
