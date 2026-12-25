import 'windows_verified_update.dart';
import 'windows_release_selection.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

const String windowsAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '2.0.0',
);

class WindowsUpdateInfo {
  const WindowsUpdateInfo({
    required this.latestVersion,
    required this.downloadUrl,
    required this.fileName,
    required this.releaseNotes,
    this.sha256Digest = '',
    this.sizeBytes = 0,
    this.patchDownloadUrl = '',
    this.patchFileName = '',
    this.patchSha256Digest = '',
    this.patchSizeBytes = 0,
    this.patchManifestUrl = '',
  });

  final String latestVersion;
  final String downloadUrl;
  final String fileName;
  final String releaseNotes;
  final String sha256Digest;
  final int sizeBytes;
  final String patchDownloadUrl;
  final String patchFileName;
  final String patchSha256Digest;
  final int patchSizeBytes;
  final String patchManifestUrl;

  bool get hasPatch =>
      patchDownloadUrl.isNotEmpty &&
      patchFileName.isNotEmpty &&
      patchSha256Digest.isNotEmpty &&
      patchSizeBytes > 0 &&
      patchManifestUrl.isNotEmpty;

  bool get updateAvailable =>
      WindowsUpdateService.compareVersions(latestVersion, windowsAppVersion) >
      0;
}

enum WindowsUpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  paused,
  launchingInstaller,
  error,
}

class WindowsUpdateRuntimeState {
  const WindowsUpdateRuntimeState({
    required this.phase,
    this.update,
    this.progress,
    this.message = '',
  });

  final WindowsUpdatePhase phase;
  final WindowsUpdateInfo? update;
  final double? progress;
  final String message;

  bool get checking => phase == WindowsUpdatePhase.checking;
  bool get downloading => phase == WindowsUpdatePhase.downloading;
  bool get paused => phase == WindowsUpdatePhase.paused;
  bool get launching => phase == WindowsUpdatePhase.launchingInstaller;
  bool get busy => checking || downloading || paused || launching;
  bool get updateAvailable => update?.updateAvailable == true;

  WindowsUpdateRuntimeState copyWith({
    WindowsUpdatePhase? phase,
    WindowsUpdateInfo? update,
    bool clearUpdate = false,
    double? progress,
    bool clearProgress = false,
    String? message,
  }) {
    return WindowsUpdateRuntimeState(
      phase: phase ?? this.phase,
      update: clearUpdate ? null : (update ?? this.update),
      progress: clearProgress ? null : (progress ?? this.progress),
      message: message ?? this.message,
    );
  }
}

class WindowsUpdateService {
  WindowsUpdateService._();

  static const String _owner = 'cscticket01-hash';
  static const String _repo = 'Saarthi_Ai';

  /// Global update state. It belongs to the APP, not the Settings page.
  /// Therefore navigating away from Settings never cancels or resets a
  /// running download. Reopening Settings sees the same progress.
  static final ValueNotifier<WindowsUpdateRuntimeState> state =
      ValueNotifier<WindowsUpdateRuntimeState>(
        const WindowsUpdateRuntimeState(phase: WindowsUpdatePhase.idle),
      );

  static Future<void>? _activeInstallJob;
  static WindowsDownloadController? _downloadController;

  static void pauseDownload() {
    final current = state.value;
    if (current.phase != WindowsUpdatePhase.downloading) return;
    _downloadController?.pause();
    state.value = WindowsUpdateRuntimeState(
      phase: WindowsUpdatePhase.paused,
      update: current.update,
      progress: current.progress,
      message: 'Download paused',
    );
  }

  static Future<void> resumeDownload() {
    final current = state.value;
    if (current.phase != WindowsUpdatePhase.paused || current.update == null) {
      return Future<void>.value();
    }
    return startDownloadAndInstall(current.update);
  }

  static Future<void> cancelDownload() async {
    final current = state.value;
    _downloadController?.cancel();
    _downloadController = null;
    _activeInstallJob = null;
    final update = current.update;
    if (update != null) {
      final tempPath = Directory.systemTemp.path;
      for (final p in <String>[
        '$tempPath${Platform.pathSeparator}Vidya_Saarthi_Update_${update.latestVersion}.exe.part',
        if (update.patchFileName.isNotEmpty)
          '$tempPath${Platform.pathSeparator}${update.patchFileName}.part',
      ]) {
        try {
          final f = File(p);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    state.value = WindowsUpdateRuntimeState(
      phase: update?.updateAvailable == true
          ? WindowsUpdatePhase.available
          : WindowsUpdatePhase.upToDate,
      update: update,
      message: update?.updateAvailable == true
          ? 'Download cancelled.'
          : 'App is up to date.',
    );
  }

  static Future<WindowsUpdateInfo> check() async {
    final uri = Uri.parse(
      'https://api.github.com/repos/$_owner/$_repo/releases?per_page=15',
    );

    for (var attempt = 1; attempt <= 2; attempt++) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final request = await client.getUrl(uri);
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/vnd.github+json',
        );
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'Vidya-Saarthi-Windows/$windowsAppVersion',
        );
        final response = await request.close().timeout(
          const Duration(seconds: 20),
        );
        final body = await utf8.decoder
            .bind(response)
            .join()
            .timeout(const Duration(seconds: 20));

        if (response.statusCode != 200) {
          throw StateError(
            'Update server response ${response.statusCode}. GitHub release public/accessibile hona chahiye.',
          );
        }

        final decoded = jsonDecode(body);
        if (decoded is! List) {
          throw StateError('Update response invalid hai.');
        }

        final selected = latestPublishedWindowsInstaller(decoded);
        if (selected != null) {
          return WindowsUpdateInfo(
            latestVersion: selected.version,
            downloadUrl: selected.url,
            fileName: selected.fileName,
            releaseNotes: selected.notes,
            sha256Digest: selected.digest,
            sizeBytes: selected.sizeBytes,
            patchDownloadUrl: selected.patchUrl,
            patchFileName: selected.patchFileName,
            patchSha256Digest: selected.patchDigest,
            patchSizeBytes: selected.patchSizeBytes,
            patchManifestUrl: selected.patchManifestUrl,
          );
        }

        throw StateError('Windows installer release nahi mila.');
      } on SocketException {
        if (attempt < 2) {
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }
        throw StateError('Internet connection nahi mil raha.');
      } on TimeoutException {
        if (attempt < 2) {
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }
        rethrow;
      } finally {
        client.close(force: true);
      }
    }
    throw StateError('Internet connection nahi mil raha.');
  }

  static Future<WindowsUpdateInfo?> checkAndRemember() async {
    if (state.value.downloading || state.value.launching) {
      return state.value.update;
    }

    state.value = state.value.copyWith(
      phase: WindowsUpdatePhase.checking,
      clearProgress: true,
      message: 'Checking GitHub update...',
    );

    try {
      final update = await check();
      if (update.updateAvailable) {
        state.value = WindowsUpdateRuntimeState(
          phase: WindowsUpdatePhase.available,
          update: update,
          message: 'New version ${update.latestVersion} available.',
        );
      } else {
        state.value = WindowsUpdateRuntimeState(
          phase: WindowsUpdatePhase.upToDate,
          update: update,
          message: 'App is up to date.',
        );
      }
      return update;
    } catch (e) {
      state.value = WindowsUpdateRuntimeState(
        phase: WindowsUpdatePhase.error,
        update: state.value.update,
        message: e is TimeoutException
            ? 'Update check timed out. Internet check karke dubara try karein.'
            : e.toString().replaceFirst('Bad state: ', ''),
      );
      rethrow;
    }
  }

  static Future<File> download(
    WindowsUpdateInfo update, {
    void Function(double progress)? onProgress,
    WindowsDownloadController? controller,
  }) async {
    return downloadVerifiedWindowsInstaller(
      url: update.downloadUrl,
      digest: update.sha256Digest,
      sizeBytes: update.sizeBytes,
      destination: File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}Vidya_Saarthi_Update_${update.latestVersion}.exe',
      ),
      onProgress: onProgress,
      controller: controller,
    );
  }

  static Future<void> launchInstaller(File installer) async {
    if (!await installer.exists()) {
      throw StateError('Downloaded installer nahi mila.');
    }

    await Process.start(installer.path, const <String>[
      '/SILENT',
      '/CLOSEAPPLICATIONS',
      '/RESTARTAPPLICATIONS',
    ], mode: ProcessStartMode.detached);
  }

  /// Starts one app-wide download/install job. Calling this again from a new
  /// Settings page returns the same Future instead of starting/cancelling a
  /// second download.
  static Future<void> startDownloadAndInstall([WindowsUpdateInfo? update]) {
    final running = _activeInstallJob;
    if (running != null) return running;

    final selected = update ?? state.value.update;
    if (selected == null || !selected.updateAvailable) {
      return Future<void>.error(StateError('Pehle Check for Update karein.'));
    }

    final future = _runInstall(selected);
    _activeInstallJob = future;
    future.then<void>(
      (_) {
        if (identical(_activeInstallJob, future)) {
          _activeInstallJob = null;
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_activeInstallJob, future)) {
          _activeInstallJob = null;
        }
      },
    );
    return future;
  }

  /// Computes a deterministic SHA-256 fingerprint of root `.exe` and `.dll`
  /// files in [appDir] to verify native ABI compatibility before delta patching.
  static Future<String> computeLocalNativeAbiHash(Directory appDir) async {
    if (!await appDir.exists()) return '';
    final entries = <File>[];
    await for (final entity in appDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final lower = entity.path.split(Platform.pathSeparator).last.toLowerCase();
      if (lower.endsWith('.exe') || lower.endsWith('.dll')) {
        entries.add(entity);
      }
    }
    entries.sort((a, b) {
      final na = a.path.split(Platform.pathSeparator).last.toLowerCase();
      final nb = b.path.split(Platform.pathSeparator).last.toLowerCase();
      return na.compareTo(nb);
    });
    final buffer = StringBuffer();
    for (final file in entries) {
      final name = file.path.split(Platform.pathSeparator).last.toLowerCase();
      final digest = await sha256.bind(file.openRead()).first;
      buffer.write('$name:$digest\n');
    }
    return sha256.convert(utf8.encode(buffer.toString())).toString();
  }

  static Future<bool> _isDirectoryWritable(Directory dir) async {
    try {
      final probe = File(
        '${dir.path}${Platform.pathSeparator}.saarthi_write_probe_${pid}_${DateTime.now().microsecondsSinceEpoch}',
      );
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, dynamic>?> _fetchPatchManifest(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host != 'github.com') {
      return null;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'Vidya-Saarthi-Windows/$windowsAppVersion');
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final body = await utf8.decoder.bind(res).join().timeout(const Duration(seconds: 15));
      final decoded = jsonDecode(body);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> _tryApplyDeltaPatch(
    WindowsUpdateInfo update, {
    WindowsDownloadController? controller,
  }) async {
    if (!update.hasPatch) return false;
    final exeFile = File(Platform.resolvedExecutable);
    final appDir = exeFile.parent;
    if (!await _isDirectoryWritable(appDir)) return false;

    final manifest = await _fetchPatchManifest(update.patchManifestUrl);
    if (manifest == null) return false;
    final remoteAbi = manifest['nativeAbiHash']?.toString().trim().toLowerCase() ?? '';
    final manifestVersion = manifest['version']?.toString().trim() ?? '';
    if (remoteAbi.length != 64 || manifestVersion != update.latestVersion) {
      return false;
    }

    final localAbi = await computeLocalNativeAbiHash(appDir);
    if (localAbi != remoteAbi) return false;

    final tempPath = Directory.systemTemp.path;
    final zipFile = File('$tempPath${Platform.pathSeparator}${update.patchFileName}');
    final stageDir = Directory('$tempPath${Platform.pathSeparator}Vidya_Saarthi_Patch_${update.latestVersion}');
    try {
      await downloadVerifiedWindowsPatchZip(
        url: update.patchDownloadUrl,
        digest: update.patchSha256Digest,
        sizeBytes: update.patchSizeBytes,
        destination: zipFile,
        controller: controller,
        onProgress: (value) {
          state.value = WindowsUpdateRuntimeState(
            phase: WindowsUpdatePhase.downloading,
            update: update,
            progress: value.clamp(0.0, 1.0).toDouble(),
            message: 'Downloading update...',
          );
        },
      );

      if (await stageDir.exists()) {
        await stageDir.delete(recursive: true);
      }
      await stageDir.create(recursive: true);
      await extractFileToDisk(zipFile.path, stageDir.path);

      final stagedData = Directory('${stageDir.path}${Platform.pathSeparator}data');
      final stagedAppSo = File('${stagedData.path}${Platform.pathSeparator}app.so');
      if (!await stagedData.exists() || !await stagedAppSo.exists()) {
        return false;
      }

      state.value = WindowsUpdateRuntimeState(
        phase: WindowsUpdatePhase.launchingInstaller,
        update: update,
        progress: 1,
        message: 'Delta patch apply ho raha hai, app restart hoga...',
      );

      final appDataDir = '${appDir.path}${Platform.pathSeparator}data';
      final backupDir = '${appDir.path}${Platform.pathSeparator}data.bak';
      final scriptFile = File('$tempPath${Platform.pathSeparator}saarthi_apply_patch_$pid.ps1');
      final escapedStageData = stagedData.path.replaceAll("'", "''");
      final escapedAppData = appDataDir.replaceAll("'", "''");
      final escapedBackup = backupDir.replaceAll("'", "''");
      final escapedExe = exeFile.path.replaceAll("'", "''");
      final escapedZip = zipFile.path.replaceAll("'", "''");
      final escapedStageRoot = stageDir.path.replaceAll("'", "''");

      final script = '''
\$ErrorActionPreference = 'Stop'
try { Wait-Process -Id $pid -Timeout 15 -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 600
try {
  if (Test-Path -LiteralPath '$escapedBackup') { Remove-Item -LiteralPath '$escapedBackup' -Recurse -Force -ErrorAction SilentlyContinue }
  if (Test-Path -LiteralPath '$escapedAppData') { Rename-Item -LiteralPath '$escapedAppData' -NewName 'data.bak' -Force }
  Copy-Item -LiteralPath '$escapedStageData' -Destination '$escapedAppData' -Recurse -Force
  if (Test-Path -LiteralPath '$escapedBackup') { Remove-Item -LiteralPath '$escapedBackup' -Recurse -Force -ErrorAction SilentlyContinue }
} catch {
  if ((Test-Path -LiteralPath '$escapedBackup') -and (-not (Test-Path -LiteralPath '$escapedAppData'))) {
    Rename-Item -LiteralPath '$escapedBackup' -NewName 'data' -Force -ErrorAction SilentlyContinue
  }
}
Remove-Item -LiteralPath '$escapedZip' -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath '$escapedStageRoot' -Recurse -Force -ErrorAction SilentlyContinue
Start-Process -FilePath '$escapedExe'
Remove-Item -LiteralPath \$MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue
''';
      await scriptFile.writeAsString(script, flush: true);
      await Process.start(
        'powershell.exe',
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-File',
          scriptFile.path,
        ],
        mode: ProcessStartMode.detached,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _runInstall(WindowsUpdateInfo update) async {
    final controller = WindowsDownloadController();
    _downloadController = controller;
    final currentProgress = state.value.paused ? (state.value.progress ?? 0.0) : 0.0;
    state.value = WindowsUpdateRuntimeState(
      phase: WindowsUpdatePhase.downloading,
      update: update,
      progress: currentProgress,
      message: 'Downloading update...',
    );

    try {
      if (await _tryApplyDeltaPatch(update, controller: controller)) {
        state.value = WindowsUpdateRuntimeState(
          phase: WindowsUpdatePhase.upToDate,
          update: update,
          progress: 1,
          message: 'Installing update & restarting...',
        );
        await Future<void>.delayed(const Duration(milliseconds: 250));
        exit(0);
      }

      final installer = await download(
        update,
        controller: controller,
        onProgress: (value) {
          state.value = WindowsUpdateRuntimeState(
            phase: WindowsUpdatePhase.downloading,
            update: update,
            progress: value.clamp(0.0, 1.0).toDouble(),
            message: 'Downloading update...',
          );
        },
      );

      state.value = WindowsUpdateRuntimeState(
        phase: WindowsUpdatePhase.launchingInstaller,
        update: update,
        progress: 1,
        message: 'Installing update & restarting...',
      );

      await launchInstaller(installer);
      state.value = WindowsUpdateRuntimeState(
        phase: WindowsUpdatePhase.upToDate,
        update: update,
        progress: 1,
        message: 'Installing update & restarting...',
      );
      await Future<void>.delayed(const Duration(milliseconds: 250));
      exit(0);
    } on WindowsUpdatePausedException {
      return;
    } on WindowsUpdateCancelledException {
      return;
    } catch (e) {
      state.value = WindowsUpdateRuntimeState(
        phase: WindowsUpdatePhase.error,
        update: update,
        message: e is TimeoutException
            ? 'Update download timed out. Dubara try karein.'
            : e is SocketException
                ? 'Internet connection lost. Update dubara try karein.'
                : e.toString().replaceFirst('Bad state: ', ''),
      );
      rethrow;
    }
  }

  static int compareVersions(String a, String b) {
    List<int> parts(String value) => value
        .replaceAll(RegExp(r'[^0-9.]'), '')
        .split('.')
        .where((e) => e.isNotEmpty)
        .map((e) => int.tryParse(e) ?? 0)
        .toList();

    final av = parts(a);
    final bv = parts(b);
    final length = av.length > bv.length ? av.length : bv.length;
    for (var i = 0; i < length; i++) {
      final ai = i < av.length ? av[i] : 0;
      final bi = i < bv.length ? bv[i] : 0;
      if (ai != bi) return ai.compareTo(bi);
    }
    return 0;
  }
}
