import 'windows_drive_delivery_queue.dart';
import 'cloudflare_save_notice.dart';
import 'windows_sync_flow.dart';
import 'windows_sync_system_health.dart';
import 'windows_connect/central_school_cloud.dart' show CentralCloudException, CentralSchoolCloud;
import 'windows_sync_evidence.dart';
import 'windows_ui_localization.dart';
import 'windows_repair_memory.dart';
import 'windows_sync_performance.dart';
import 'sync_pending_diagnostics.dart';
import 'cloud_transfer_status.dart';
import 'windows_appearance.dart';
import 'liquid_glass_theme.dart';
import 'sync_recovery_policy.dart' as failure_policy;

import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Text, InputDecoration;
import 'package:file_selector/file_selector.dart' as files;

import 'windows_sync_engine.dart';
import 'windows_student_sync_audit.dart';
import 'windows_sync_comparison.dart';
import 'windows_sync_recovery.dart';
import 'windows_sync_projection.dart';
import 'windows_recycle_bin.dart';
import 'windows_connect/managed_school_session.dart';
import 'windows_sync_conflict_review.dart';
import 'windows_local_firestore.dart' show FirebaseFirestore;
import 'windows_local_storage.dart';
import 'windows_disk_storage.dart';
import 'windows_drive_quota.dart';
import 'windows_backup_integrity.dart';
import 'windows_disaster_rehearsal.dart';
import 'windows_binary_downloads.dart';
import 'windows_clean_install_entry.dart';

/// The overview shows only the latest, recent same-school verified event.
/// History stays durable and is never deleted when the five-second notice hides.
class _RecentVerifiedSyncActivity extends StatefulWidget {
  const _RecentVerifiedSyncActivity({
    required this.event,
    required this.buildEvent,
  });

  final Map<String, dynamic>? event;
  final Widget Function(Map<String, dynamic>) buildEvent;

  @override
  State<_RecentVerifiedSyncActivity> createState() =>
      _RecentVerifiedSyncActivityState();
}

class _RecentVerifiedSyncActivityState
    extends State<_RecentVerifiedSyncActivity> {
  static const _visibility = Duration(seconds: 5);
  Timer? _expiry;
  String? _observedEventId;
  Map<String, dynamic>? _visibleEvent;

  String? _identity(Map<String, dynamic>? event) => event == null
      ? null
      : [
          event['schoolId'],
          event['at'],
          event['operationId'],
          event['collection'],
          event['documentId'],
        ].join('|');

  void _observe() {
    final event = widget.event;
    final identity = _identity(event);
    if (_observedEventId == identity) return;
    _observedEventId = identity;
    _expiry?.cancel();
    _expiry = null;
    _visibleEvent = null;
    final at = event?['at'];
    if (at is! int) return;

    // Do not replay historical results on reopening or refreshing the page.
    final elapsed = DateTime.now().millisecondsSinceEpoch - at;
    if (elapsed < 0 || elapsed >= _visibility.inMilliseconds) return;
    _visibleEvent = Map<String, dynamic>.from(event!);
    _expiry = Timer(
      Duration(milliseconds: _visibility.inMilliseconds - elapsed),
      () {
        if (mounted) setState(() => _visibleEvent = null);
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _observe();
  }

  @override
  void didUpdateWidget(covariant _RecentVerifiedSyncActivity oldWidget) {
    super.didUpdateWidget(oldWidget);
    _observe();
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visibleEvent;
    return visible == null
        ? const SizedBox.shrink()
        : KeyedSubtree(
            key: const ValueKey('recent-verified-sync'),
            child: widget.buildEvent(visible),
          );
  }
}

/// Evidence-driven own-school controls. No guessed health, ACKs or conflict repair.
class WindowsSyncControlCenter extends StatefulWidget {
  const WindowsSyncControlCenter({
    super.key,
    this.refreshOnOpen,
    this.healthProbe,
    this.storageProbe,
    this.diskProbe,
    this.quotaProbe,
    this.syncRequest,
    this.pauseRequest,
    this.backupRequest,
  });
  final Future<void> Function()? refreshOnOpen;
  final Future<void> Function()? syncRequest;
  final Future<void> Function(Duration)? pauseRequest;
  final Future<void> Function()? backupRequest;
  final Future<Map<String, dynamic>> Function(String school)? healthProbe;
  final Future<Map<String, dynamic>> Function(String school)? storageProbe;
  final Future<Map<String, dynamic>> Function(String path)? diskProbe;
  final Future<Map<String, dynamic>> Function(String school)? quotaProbe;
  static const categories = [
    'students_directory',
    'teachers_directory',
    'school_notices',
    'school_calendar',
    'attendance_records',
    'exam_results',
    'fee_payments',
    'fee_ledger',
    'teacher_salary',
    'school_expenses',
    'documents',
  ];
  @override
  State<WindowsSyncControlCenter> createState() =>
      _WindowsSyncControlCenterState();
}

class _WindowsSyncControlCenterState extends State<WindowsSyncControlCenter> {
  final engine = WindowsSyncEngine.instance;
  final db = FirebaseFirestore.instance;
  late final origin = db.activeProfileId;
  bool busy = false;
  bool syncCommandRunning = false;
  Timer? pauseDisplayTimer;
  bool showDiagnostics = false;
  bool showQueue = false;
  bool showHistory = false;
  String notice = '';
  String localHealth = 'Not checked in this session';
  Map<String, dynamic>? diagnostics;
  String cloudHealth = 'Not checked in this session';
  Map<String, dynamic>? cloudEvidence;
  Map<String, int>? categoryCounts;
  Map<String, dynamic>? studentAudit;
  Map<String, dynamic>? storageEvidence;
  final diskStorage = WindowsDiskStorage();
  Map<String, dynamic>? diskEvidence;
  String? localDataPath;
  String? localFilesPath;
  Map<String, dynamic>? quotaEvidence;
  int? localBytes;
  bool localBytesPartial = false;
  int? lastBackupAt;
  WindowsBinaryDownloads? binaryDownloads;
  Map<String, dynamic>? binaryEvidence;

  Future<void> _binaryAction(String action) async {
    final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
    if (db.activeProfileId != origin || school.isEmpty)
      throw StateError('Current school required');
    binaryDownloads ??= WindowsBinaryDownloads(
      schoolId: school,
      storageDirectory: Directory(
        '${(await WindowsLocalStorage.localFilesDirectory()).path}/Verified_Cloud_Cache',
      ),
      currentSchool: () => db.activeProfileId == origin
          ? db.activeProfileIdentity['schoolSyncId']?.toString() ?? ''
          : '',
      request: (body) => ManagedSchoolSession.callForSchool(
        school,
        body['action'] as String,
        {...body}..remove('action'),
      ),
    );
    final downloads = binaryDownloads!;
    try {
      if (action == 'inventory' || action == 'restart')
        await downloads.refreshInventory(restart: action == 'restart');
      else if (action == 'repair' || action == 'retry') {
        final repaired = await downloads.repairNext(
          administratorRetry: action == 'retry',
        );
        if (!repaired && mounted)
          setState(
            () => notice = 'No verified download completed. Check the retained item state and retry deadline.',
          );
      } else
        await downloads.inspectLocal();
    } finally {
      if (mounted &&
          db.activeProfileId == origin &&
          db.activeProfileIdentity['schoolSyncId'] == school) {
        final summary = downloads.summary;
        await db.collection('_windows_binary_status').doc('current').set({
          ...summary,
          'measuredAt': DateTime.now().millisecondsSinceEpoch,
        });
        if (mounted &&
            db.activeProfileId == origin &&
            db.activeProfileIdentity['schoolSyncId'] == school)
          setState(() => binaryEvidence = summary);
      }
    }
  }

  Future<void> _verifyStudentRecords() async {
    if (mounted) setState(() => studentAudit = null);
    final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
    void guard() {
      if (db.activeProfileId != origin ||
          db.activeProfileIdentity['schoolSyncId'] != school)
        throw StateError('School changed. Reopen Sync details.');
    }

    guard();
    final local = {
      for (final row in (await db.collection('students_directory').get()).docs)
        row.id: row.data(),
    };
    final before = syncPayloadHash(local);
    final pending = {
      for (final row
          in (await db.collection('_windows_firebase_outbox').get()).docs)
        if (row.data()['collection'] == 'students_directory' &&
            row.data()['schoolId'] == school)
          row.data()['documentId'].toString(),
    };
    final reply = await ManagedSchoolSession.callForSchool(
      school,
      'managed/records',
      {
        'operation': 'read',
        'collection': 'students_directory',
        'syncProtocol': 2,
      },
    ).timeout(const Duration(seconds: 60));
    guard();
    if (reply['schoolId'] != school ||
        reply['syncProtocol'] != 2 ||
        reply['records'] is! Map ||
        reply['unchanged'] == true)
      throw StateError('Full authenticated student snapshot required.');
    final after = {
      for (final row in (await db.collection('students_directory').get()).docs)
        row.id: row.data(),
    };
    guard();
    if (syncPayloadHash(after) != before)
      throw StateError('Students changed during verification. Run again.');
    final result = compareStudentSyncSnapshot(
      school: school,
      local: local,
      cloud: Map<String, dynamic>.from(reply['records'] as Map),
      pendingIds: pending,
    );
    if (mounted)
      setState(
        () => studentAudit = {
          ...result,
          'measuredAt': DateTime.now().toIso8601String(),
        },
      );
  }

  Future<void> _storageDetails() async {
    await _measureDisk();
    final counts = <String, int>{};
    for (final category in WindowsSyncControlCenter.categories) {
      final rows = await db.collection(category).get();
      if (db.activeProfileId != origin) throw StateError('School changed');
      counts[category] = rows.docs
          .where((row) => row.data()['_syncDeleted'] != true)
          .length;
    }
    final root = await WindowsLocalStorage.dataDirectory();
    var bytes = 0, entries = 0, partial = false;
    final budget = Stopwatch()..start();
    await for (final entry in root.list(recursive: true, followLinks: false)) {
      if (++entries > 10000 || budget.elapsed > const Duration(seconds: 5)) {
        partial = true;
        break;
      }
      if (entry is File) bytes += await entry.length();
    }
    final backup = await db
        .collection('_windows_sync_status')
        .doc('backup')
        .get();
    if (db.activeProfileId != origin) throw StateError('School changed');
    if (mounted)
      setState(() {
        categoryCounts = counts;
        localBytes = bytes;
        localBytesPartial = partial;
        lastBackupAt = backup.data()?['createdAt'] as int?;
      });
  }

  Future<void> _cloudStorageDetails() async {
    final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
    if (school.isEmpty) throw StateError('School identity required');
    final previous = storageEvidence;
    if (previous != null &&
        previous['schoolId'] == school &&
        DateTime.now().millisecondsSinceEpoch -
                (previous['measuredAt'] as int) >=
            0 &&
        DateTime.now().millisecondsSinceEpoch -
                (previous['measuredAt'] as int) <
            300000)
      return;
    if (mounted) setState(() => storageEvidence = null);
    final result =
        await (widget.storageProbe != null
                ? widget.storageProbe!(school)
                : ManagedSchoolSession.callForSchool(
                    school,
                    'managed/summary',
                    {},
                  ))
            .timeout(const Duration(seconds: 95));
    if (db.activeProfileId != origin ||
        result['success'] != true ||
        result['schoolId'] != school ||
        result['driveBytes'] is! int ||
        (result['driveBytes'] as int) < 0 ||
        result['partial'] is! bool ||
        result['measuredAt'] is! int ||
        (result['measuredAt'] as int) <= 0)
      throw StateError('Storage usage unverified');
    final quota = await WindowsDriveQuota.measure(
      authorizedRead: () async {
        final response = widget.quotaProbe != null
            ? await widget.quotaProbe!(school)
            : await ManagedSchoolSession.callForSchool(
                school,
                'managed/storage/quota',
                {},
              );
        if (response['success'] != true ||
            response['schoolId'] != school ||
            response['driveQuotaVersion'] != 1) {
          throw StateError('School quota response unverified');
        }
        return response;
      },
    );
    if (db.activeProfileId != origin ||
        db.activeProfileIdentity['schoolSyncId'] != school) {
      throw StateError('School changed during quota read');
    }
    if (mounted)
      setState(() {
        storageEvidence = result;
        quotaEvidence = quota;
      });
  }

  Future<void> _exportDiagnostics() async {
    final report = await engine.safeQueueDiagnostics();
    if (db.activeProfileId != origin) throw StateError('School changed');
    final destination = await files.getSaveLocation(
      suggestedName: 'vidya-sync-diagnostics.json',
      acceptedTypeGroups: const [
        files.XTypeGroup(label: 'JSON', extensions: ['json']),
      ],
    );
    if (destination == null || db.activeProfileId != origin) return;
    await File(destination.path).writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
      flush: true,
    );
    if (mounted)
      setState(() {
        diagnostics = report;
        notice = 'Sanitized diagnostic report exported.';
      });
  }

  Future<void> _administratorBinaryRetry() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) { WindowsAppearance.watch(context); return  AlertDialog(
        title: const Text('Review file recovery retry'),
        content: const Text(
          'Retry one retained file with a new bounded attempt budget? Original usable files and record operations remain unchanged.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Administrator: retry'),
          ),
        ],
      ); },
    );
    if (approved == true && mounted) await _run(() => _binaryAction('retry'));
  }

  Future<void> _exportVerifiedBinary(Map<String, dynamic> row) async {
    final downloads = binaryDownloads;
    if (downloads == null || db.activeProfileId != origin)
      throw StateError('Verified own-school cache required');
    final source = await downloads.verifiedPath(row['fileId'] as String);
    if (source == null)
      throw StateError(
        'Verified file bytes unavailable. Recover the file first.',
      );
    final raw = row['name'] as String? ?? 'verified-school-file';
    final name = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final target = await files.getSaveLocation(suggestedName: name);
    if (target == null || db.activeProfileId != origin) return;
    await files.XFile(source).saveTo(target.path);
    if (mounted && db.activeProfileId == origin)
      setState(
        () => notice = 'Verified copy saved. The retained original and cloud file are unchanged.',
      );
  }

  Future<void> _measureDisk() async {
    Map<String, dynamic> result;
    String? dataPath;
    String? filesPath;
    try {
      final directory = await WindowsLocalStorage.dataDirectory();
      dataPath = directory.absolute.path;
      filesPath =
          (await WindowsLocalStorage.localFilesDirectory()).absolute.path;
      result = await (widget.diskProbe != null
          ? widget.diskProbe!(dataPath)
          : diskStorage.measure(dataPath));
    } catch (_) {
      result = {'status': 'Unknown'};
    }
    if (mounted && db.activeProfileId == origin)
      setState(() {
        diskEvidence = result;
        localDataPath = dataPath;
        localFilesPath = filesPath;
      });
  }

  Future<void> _openLocalFolder() async {
    if (db.activeProfileId != origin) return;
    try {
      await WindowsLocalStorage.openFolder();
    } catch (_) {
      if (mounted && db.activeProfileId == origin) {
        setState(
          () => notice = 'Could not open the local data folder. Copy the path and open it in File Explorer.',
        );
      }
    }
  }

  String get diskLabel => diskEvidence?['status'] == 'Measured'
      ? 'Used: ${bytesLabel(diskEvidence!['usedBytes'] as int)} / Total: ${bytesLabel(diskEvidence!['totalBytes'] as int)}\nFree: ${bytesLabel(diskEvidence!['freeBytes'] as int)} • volume ${diskEvidence!['volume']}\nWhole volume; measured ${stamp(diskEvidence!['measuredAt'])}'
      : 'Unknown — local volume capacity not measured';

  String get quotaLabel => quotaEvidence?['status'] == 'Measured'
      ? 'Google account quota: ${bytesLabel(quotaEvidence!['usageBytes'] as int)} used / ${quotaEvidence!['limitBytes'] == null ? 'no reported limit' : bytesLabel(quotaEvidence!['limitBytes'] as int)}'
      : 'Google account quota: Unknown — ${quotaEvidence?['reason'] ?? 'Owner quota reporting has not been authorized or measured'}';
  String get driveLabel => storageEvidence == null
      ? 'School application files: Unknown\n$quotaLabel'
      : '${storageEvidence!['partial'] == true ? 'Partial — at least ' : ''}${bytesLabel(storageEvidence!['driveBytes'] as int)} in school application files\nVerified measurement: ${stamp(storageEvidence!['measuredAt'])}\n$quotaLabel';

  String bytesLabel(int bytes) => bytes >= 1099511627776
      ? '${(bytes / 1099511627776).toStringAsFixed(2)} TB'
      : bytes >= 1073741824
      ? '${(bytes / 1073741824).toStringAsFixed(2)} GB'
      : bytes >= 1048576
      ? '${(bytes / 1048576).toStringAsFixed(2)} MB'
      : '${(bytes / 1024).toStringAsFixed(2)} KB';

  @override
  void initState() {
    super.initState();
    unawaited(_measureDisk());
    pauseDisplayTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if(mounted && showHistory)unawaited(engine.refreshDetails());
      if (mounted &&
          (showHistory || engine.isPaused || engine.nextRetryAt != null ||
              (engine.details.value['pending'] as num? ?? 0) > 0 ||
              (engine.details.value['activity'] as List? ?? const []).any(
                (row) => row is Map && row['retryAt'] is int,
              )))
        setState(() {});
    });
    _run(
      () => (widget.refreshOnOpen ?? engine.refreshDetails)().timeout(
        const Duration(seconds: 30),
      ),
    );
  }

  @override
  void dispose() {
    pauseDisplayTimer?.cancel();
    super.dispose();
  }

  Future<void> _startManualSync() async {
    if (syncCommandRunning && !engine.isPaused) return;
    if (syncCommandRunning) {
      await _run(widget.syncRequest ?? engine.requestSync);
      return;
    }
    setState(() {
      syncCommandRunning = true;
      notice = '';
    });
    try {
      if (db.activeProfileId != origin)
        throw StateError('School changed. Reopen this page.');
      await (widget.syncRequest ?? engine.requestSync)();
    } catch (error) {
      if (mounted && db.activeProfileId == origin) {
        setState(() => notice = windowsSyncRecovery(error).message);
      }
    } finally {
      if (mounted) setState(() => syncCommandRunning = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      if (db.activeProfileId != origin)
        throw StateError('School changed. Reopen this page.');
      await action();
      if (db.activeProfileId != origin)
        throw StateError('School changed. Reopen this page.');
    } catch (error) {
      final decision = windowsSyncRecovery(error);
      if (mounted)
        setState(
          () => notice = error is TimeoutException
              ? 'Action timed out. Completion is unverified; local data is retained.'
              : decision.message,
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _runSystemDiagnosis() async {
    final school = db.activeProfileIdentity['schoolSyncId'];
    void guard() {
      if (db.activeProfileId != origin ||
          db.activeProfileIdentity['schoolSyncId'] != school)
        throw StateError('School changed. Reopen this page.');
    }
    guard();
    if (!mounted) return;
    setState(() {
      diagnostics = null;
      localHealth = 'Checking local database';
      cloudHealth = 'Not checked yet';
      cloudEvidence = null;
    });
    try {
      final ok = await WindowsLocalStorage.healthCheck()
          .timeout(const Duration(seconds: 15));
      guard();
      if (mounted) setState(() => localHealth = ok
          ? 'Integrity/read-write check passed'
          : 'Check failed — retained for diagnosis');
    } catch (_) {
      guard();
      if (mounted) setState(() => localHealth =
          'Local health unverified — check failed or timed out');
    }
    // Capture the durable queue even when the cloud is unreachable.
    try {
      final report = await engine.safeQueueDiagnostics();
      guard();
      if (mounted) setState(() => diagnostics = report);
    } catch (_) {
      guard();
      if (mounted) setState(() => diagnostics = {
        'cloudVerification': 'Not performed',
        'queueStatus': 'Unverified — local report unavailable',
      });
    }
    try {
      await _checkCloudHealth();
    } catch (_) {
      // The individual health check has already recorded the failed result.
      // Do not erase local evidence or present a failure as a successful repair.
    }
    guard();
    if (mounted) setState(() => notice =
        'Diagnosis finished. Review measured results; no queue item was acknowledged or repaired by this check.');
  }

  /// Use the existing synchronization/reconciliation owner. A troubleshooting
  /// action is never permission to clear a queue, bypass quota or resume pause.
  Future<void> _runSafeRepair() async {
    final school = db.activeProfileIdentity['schoolSyncId'];
    void guard() {
      if (db.activeProfileId != origin ||
          db.activeProfileIdentity['schoolSyncId'] != school)
        throw StateError('School changed. Reopen this page.');
    }
    guard();
    if (engine.isPaused || engine.isSyncing)
      throw StateError('Wait for current sync or explicitly resume the pause.');
    final before = await engine.safeQueueDiagnostics();
    guard();
    if (mounted) setState(() {
      diagnostics = before;
      notice = 'Repairing stuck items and checking school server sync...';
    });
    await engine.repairRecoverableItems();
    guard();
    await engine.syncNow();
    guard();
    final after = await engine.safeQueueDiagnostics();
    guard();
    if (mounted) {
      final beforeCount = (before['foregroundQueueCount'] as num?)?.toInt() ?? 0;
      final afterCount = (after['foregroundQueueCount'] as num?)?.toInt() ?? 0;
      final fixed = (beforeCount - afterCount).clamp(0, beforeCount);
      setState(() {
        diagnostics = after;
        notice = afterCount == 0
            ? 'All pending items synced cleanly.'
            : fixed > 0
                ? '$fixed item(s) repaired and synced. $afterCount item(s) still waiting.'
                : 'Repair check finished. $afterCount item(s) still need internet or review.';
      });
    }
  }

  Future<void> _checkCloudHealth() async {
    if (mounted)
      setState(() {
        cloudEvidence = null;
        cloudHealth = 'Checking authenticated school storage';
      });
    try {
      final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
      if (school.isEmpty || db.activeProfileId != origin)
        throw StateError('School identity required');
      final result =
          await (widget.healthProbe != null
                  ? widget.healthProbe!(school)
                  : ManagedSchoolSession.callForSchool(
                      school,
                      'managed/storage/check',
                      {},
                    ))
              .timeout(const Duration(seconds: 95));
      if (db.activeProfileId != origin)
        throw StateError('School changed during health check');
      ManagedSchoolSession.verifyStorageResponse(result, school);
      if (mounted)
        setState(() {
          cloudEvidence = result;
          cloudHealth =
              'Authenticated school storage handshake verified at ${DateTime.now().toLocal()}';
        });
    } catch (error) {
      if (mounted)
        setState(
          () => cloudHealth = error is TimeoutException
              ? 'Health check timed out — cloud readiness unverified'
              : 'Check failed — local data retained; cloud readiness unverified',
        );
      rethrow;
    }
  }

  Future<void> _cloudRecordBackup() async {
    const testSchool = 'vs-db8afb01a3be46a983c8284714d06e5d';
    final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
    if (school != testSchool)
      throw StateError('This backup verification is isolated TEST only');
    final result = await ManagedSchoolSession.callForSchool(
      school,
      'managed/backup',
      {},
    ).timeout(const Duration(seconds: 95));
    if (db.activeProfileId != origin ||
        result['success'] != true ||
        result['schoolId'] != school ||
        result['recordBackupVersion'] != 4 ||
        result['verified'] != true ||
        result['fileId'] is! String)
      throw StateError('Cloud backup remains unverified');
    await db.collection('_windows_sync_status').doc('cloudRecordBackup').set({
      'verifiedAt': DateTime.now().millisecondsSinceEpoch,
      'recordBackupVersion': 4,
      'documentBinariesIncluded': false,
    });
    if (mounted)
      setState(
        () => notice = 'TEST cloud record backup and tombstones verified by Drive readback. Document binaries and full disaster restore are not included.',
      );
  }

  Future<void> _restoreRehearsal() async {
    final backup = await files.getDirectoryPath(
      confirmButtonText: 'Select Backup',
    );
    if (backup == null || !mounted) return;
    final parent = await files.getDirectoryPath(
      confirmButtonText: 'Select Rehearsal Folder',
    );
    if (parent == null || !mounted || db.activeProfileId != origin) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) { WindowsAppearance.watch(context); return  AlertDialog(
        title: const Text('Verify backup restore?'),
        content: const Text(
          'Copy the backup into restore_rehearsal in the selected folder and verify every file hash. An interrupted copy of this same backup can resume. Pending operations and original files remain unchanged. This does not activate restored data, send cloud records, or replace the current school database.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Verify restore copy'),
          ),
        ],
      ); },
    );
    if (approved != true || db.activeProfileId != origin) return;
    final target = Directory(
      '$parent${Platform.pathSeparator}restore_rehearsal',
    );
    final count = await WindowsBackupIntegrity.resumeRestore(
      Directory(backup),
      target,
    );
    if (mounted && db.activeProfileId == origin)
      setState(
        () => notice =
            'Restore rehearsal verified: $count files at ${target.path}. Current school storage remains active. Cloud disaster restore has not been verified.',
      );
  }

  String stamp(dynamic value) => value is num && value > 0
      ? DateTime.fromMillisecondsSinceEpoch(value.toInt()).toLocal().toString()
      : 'Not yet verified';

  static const _cyan = Color(0xFF19DCE5);
  static const _panel = Color(0xFF10273E);
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _overviewKey = GlobalKey();
  final _queueKey = GlobalKey();
  final _backupKey = GlobalKey();
  final _activityKey = GlobalKey();
  final _settingsKey = GlobalKey();
  final _statusKey = GlobalKey();

  bool _darkDashboard(BuildContext context) => Theme.of(context).brightness == Brightness.dark;

  Widget _panelBox(Widget child) => LiquidGlassSurface(
    enabled: WindowsAppearance.presetId == 'midnight-glass',
    radius: 20,
    child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          // Keep the approved compact Sync 4 layout. Glass changes paint only.
          colors: WindowsAppearance.presetId == 'midnight-glass'
              ? const [Color(0x9C25405B), Color(0x78243A50)]
              : _darkDashboard(context)
                  ? const [Color(0xFF1B1C20), Color(0xFF111216)]
                  : [
                      WindowsAppearance.resolve(const Color(0xFF132D46)),
                      WindowsAppearance.resolve(const Color(0xFF0C1F34)),
                    ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: WindowsAppearance.presetId == 'midnight-glass'
              ? const Color(0x779BD4FF)
              : _darkDashboard(context)
                  ? const Color(0xFF77797E)
                  : WindowsAppearance.outline(const Color(0xFF21475D)),
        ),
      ),
      child: child,
    ),
  );

  Widget metric(String name, String value) => SizedBox(
    width: 248,
    child: Card(
      margin: EdgeInsets.zero,
      color: WindowsAppearance.background(Colors.transparent),
      child: _panelBox(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFF9AB4C9)), fontSize: 12),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(fontFamily: 'Segoe UI', fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    ),
  );

  void _jump(GlobalKey key) {
    setState(() {
      showHistory = key == _activityKey;
      showDiagnostics = key != _overviewKey && !showHistory;
      showQueue = key == _queueKey;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = key.currentContext;
      if (target != null)
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 350),
        );
    });
  }

  Widget _nav(IconData icon, String title, VoidCallback? action) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: OutlinedButton.icon(
      onPressed: action,
      icon: Icon(icon, size: 18),
      label: Text(title),
    ),
  );

  Widget _activityRow(Map<String, dynamic> event, bool active) {
    const labels = {
      'localSave': 'Durable local save',
      'cloudRequest': 'Cloud request',
      'waitingForAck': 'Waiting for authoritative ACK',
      'verified': 'Verified sync',
      'cloudflareAccepted': 'School Server ACK verified — device upload complete',
      'retry': 'Retry scheduled',
      'conflict': 'Conflict — administrator review',
      'duplicateReconciled': 'Duplicate reconciled — original cloud record retained',
      'unauthorized': 'Unauthorized — authentication required',
      'needsAttention': 'Administrator attention required',
      'waitingForResponse': 'Waiting for provider response',
      'requestCompleted': 'Request completed — authoritative ACK unverified',
      'repairDiagnosed': 'Repair diagnosis recorded — check outcome',
      'automaticRepair': 'Original operation safely reopened — ACK pending',
      'personCardJob': 'Person and ID-card dependency pass',
      'changeFeedUnavailable': 'Change feed unavailable — fallback retained',
      'networkRecoveryDeferred': 'Network recovery deferred',
      'changeDiscoveryFailed': 'Cloud change check failed',
    };
    final stage = event['stage']?.toString() ?? '';
    final retryAt = event['retryAt'];
    final remaining = retryAt is int
        ? retryAt - DateTime.now().millisecondsSinceEpoch
        : null;
    final eligible =
        stage == 'retry' &&
        event['isRetryable'] == true &&
        event['schoolId'] == db.activeProfileIdentity['schoolSyncId'] &&
        event['operationId'] is String &&
        (event['operationId'] as String).isNotEmpty &&
        event['queueId'] is String &&
        (event['queueId'] as String).isNotEmpty &&
        event['queueCollection'] == '_windows_firebase_outbox';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        {'verified','cloudflareAccepted'}.contains(stage)
            ? Icons.check_circle_outline : Icons.sync,
        color: {'verified','cloudflareAccepted'}.contains(stage)
            ? Colors.greenAccent : _cyan,
      ),
      title: Text(labels[stage] ?? 'Unrecognized diagnostic event (no verified result)'),
      subtitle: Text(
        'Observed: ${stamp(event['at'])}'
        '${remaining != null ? '\nRetry: ${remaining > 0 ? '${(remaining / 1000).ceil()} seconds remaining' : 'due when permitted'}' : ''}',
      ),
      trailing: eligible
          ? TextButton(
              onPressed: active || engine.isPaused
                  ? null
                  : () => _run(() async {
                      if (db.activeProfileId != origin)
                        throw StateError('School changed');
                      await engine.retryRecoverableOperation(
                        queueCollection: event['queueCollection'] as String,
                        queueId: event['queueId'] as String,
                        expectedOperationId: event['operationId'] as String,
                        expectedSchoolId: event['schoolId'] as String,
                      );
                    }),
              child: const Text('Smart Repair — Safe Retry'),
            )
          : null,
    );
  }

  Widget _alerts({required bool ownSchool}) {
    final current=engine.details.value;
    final idleTimeout=windowsIdleServerTimeoutWarning(
      retryableTimeout:engine.recoveryDecision?.kind==
          failure_policy.SyncFailureKind.timeout,
      displayState:current['displayState']?.toString(),
      pending:(current['pending'] as num? ?? 0).toInt(),
      needsAttention:(current['needsAttention'] as num? ?? 0).toInt());
    final messages = <String>{
      if (!ownSchool) 'School changed. Close and reopen this page.',
      if (ownSchool && notice.isNotEmpty) notice,
      if (ownSchool && idleTimeout)
        windowsIdleServerTimeoutMessage,
      if (ownSchool && !idleTimeout && engine.recoveryDecision != null)
        engine.recoveryDecision!.message,
      if (ownSchool && engine.lastError != null && engine.recoveryDecision == null)
        windowsSyncRecovery(engine.lastError!).message,
    };
    return CloudflareTransferStatus(
      messages: messages.toList(),
      showTransfers: false,
      panelBuilder: (messages, progress) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: _panelBox(
        Column(
          key: const ValueKey('sync-errors-alerts'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Sync Errors & Alerts',
              style: TextStyle(fontFamily: 'Segoe UI', fontSize: 16,
                fontWeight: FontWeight.w600)),
            for (final message in messages)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SelectableText(message,
                  style: TextStyle(fontFamily: 'Segoe UI',
                    color: WindowsAppearance.foreground(Colors.orangeAccent))),
              ),
          ],
        ),
      ),
    ),
    );
  }

  // Never label a school as stalled from a cloud health probe or spinner.
  // Only an aged, own-school durable pending write without an admitted retry
  // qualifies; the engine's existing watchdog still owns actual recovery.
  bool _syncStalledFor(Map<String, dynamic> details) {
    if (db.activeProfileId != origin || details['liveQueue'] is! List) {
      return false;
    }
    final rows = (details['liveQueue'] as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    return windowsSyncAdmissionStalled(
      rows,
      schoolId: db.activeProfileIdentity['schoolSyncId']?.toString() ?? '',
      nowMillis: DateTime.now().millisecondsSinceEpoch,
      syncing: engine.isSyncing,
      checkingCloud: engine.isCheckingCloud || busy,
      paused: engine.isPaused,
      automaticEnabled: engine.automaticSyncEnabled,
      blocked: details['displayState'] == 'needsAttention',
      offline: details['displayState'] == 'offline',
      nextRetryMillis: engine.nextRetryAt?.millisecondsSinceEpoch,
      quotaRetryMillis: engine.providerQuotaRetryAt?.millisecondsSinceEpoch,
    );
  }

  static Future<SyncHealth> _schoolServiceHealth(FirebaseFirestore db, String origin, String school, {required bool mobile}) async {
    if (school.isEmpty || db.activeProfileId != origin || !ManagedSchoolSession.enabled) {
      return SyncHealth.unknown;
    }
    if (mobile) {
      final saved = await CentralSchoolCloud.saved();
      if (saved['managed'] != true ||
          saved['schoolId'] != school ||
          saved['storageReady'] != true) {
        return SyncHealth.unknown;
      }
    }
    try {
      final result = await ManagedSchoolSession.callForSchool(
        school, mobile ? 'managed/mobile/health' : 'managed/cloudflare/status',
        const {}, backgroundHealthCheck: true,
      ).timeout(const Duration(seconds: 95));
      if (db.activeProfileId != origin || db.activeProfileIdentity['schoolSyncId'] != school ||
          result['schoolId'] != school || result['success'] != true) {
        return SyncHealth.unknown;
      }
      if (mobile) {
        return result['mobileHealthVersion'] == 1 && result['mobileProtocol'] == 3 &&
                result['mobileReady'] == true ? SyncHealth.healthy : SyncHealth.unknown;
      }
      if (result['enabled'] != true) return SyncHealth.unknown;
      return result['statusScope'] == 'records_notices_delivery' &&
              result['observedAt'] is int && result['notices'] is Map &&
              result['records'] is Map && result['delivery'] is Map
          ? SyncHealth.healthy : SyncHealth.unknown;
    } on CentralCloudException catch (error) {
      return error.status >= 500 && error.status < 600 && error.status != 504
          ? SyncHealth.failed : SyncHealth.unknown;
    } catch (_) {
      return SyncHealth.unknown;
    }
  }

  Widget _syncSummary(String title, String value, IconData icon, Color accent,
      {Widget? detail, double minHeight = 0}) {
    return Container(
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: _darkDashboard(context)
            ? Color.alphaBlend(accent.withValues(alpha: .075), const Color(0xFF141519))
            : accent.withValues(alpha: .07),
        border: Border.all(color: accent.withValues(alpha: .28)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
      crossAxisAlignment: detail == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          backgroundColor: accent.withValues(alpha: .15),
          foregroundColor: WindowsAppearance.foreground(accent),
          child: Icon(icon),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 4),
            if (detail != null) detail else
              Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        )),
      ],
    ));
  }

  Widget _syncSummaryStrip(List<Widget> cards, {bool equalHeight = false}) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = (constraints.maxWidth / 205).floor().clamp(1, cards.length);
      final width = (constraints.maxWidth - 12 * (columns - 1)) / columns;
      if (equalHeight && columns == cards.length) {
        return IntrinsicHeight(child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              Expanded(child: cards[i]),
            ],
          ],
        ));
      }
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [for (final card in cards) SizedBox(width: width, child: card)],
      );
    },
  );

  Widget _hero(Map<String, dynamic> details, List<dynamic> items, bool active) {
    final rows = details['liveQueue'] is List
        ? (details['liveQueue'] as List).whereType<Map>().map((r) => Map<String,dynamic>.from(r)).toList()
        : <Map<String,dynamic>>[];
    final uploadCount = (details['pending'] as num? ?? 0).toInt();
    final incomingCount = (details['incomingPending'] as num? ?? 0).toInt();
    final inbound = details['incomingBreakdown'] is Map
        ? Map<String,dynamic>.from(details['incomingBreakdown'] as Map)
        : <String,dynamic>{};
    final recordDownloads = (inbound['recordDownloads'] as num? ?? 0).toInt();
    final remoteChecks = (inbound['remoteChecks'] as num? ?? 0).toInt();
    final mediaFiles = (inbound['mediaFiles'] as num? ?? 0).toInt();
    final hasUploads = uploadCount > 0;
    final stalled = _syncStalledFor(details);
    // A remote change hint / inbound download is NEVER a device upload.
    // Only the exact original operation's durable queue settlement can
    // reduce uploadCount, so an unverified document stays pending.
    final transferActive = engine.isSyncing && !engine.isPaused &&
        hasUploads && ManagedSchoolSession.activeTransfers.value > 0;
    final phase = projectWindowsDevicePhase(
      durableState: details['displayState']?.toString(),
      uploadPending: uploadCount,
      syncing: engine.isSyncing,
      transferActive: transferActive,
      paused: engine.isPaused,
      stalled: stalled,
    );
    // Derive the ring and stage indicators from the SAME queue-owned phase.
    // Legacy Drive receipts or cloud-only status checks never re-open a PC
    // upload once its last durable original has reached Cloudflare.
    final deviceIdle = phase == 'idle';
    final checking = !engine.isPaused && !deviceIdle &&
        !hasUploads && engine.isCheckingCloud;
    final phaseLabels = {
      'checking': 'Checking cloud',
      'preparing': 'Preparing changed data',
      'syncing': engine.isCheckingCloud ? 'Checking cloud' : 'Syncing',
      'needsAttention': 'Needs Attention',
      'offline': 'Offline',
      'waiting': 'Waiting',
      'pending': 'Pending',
      'stalled': 'Sync stalled',
      'idle': 'Idle',
      'paused': 'Paused',
    };
    final phaseLabel = phaseLabels[phase] ?? 'Unknown';
    final phaseColor = phase == 'needsAttention' || phase == 'stalled'
        ? const Color(0xFFFFC153)
        : _cyan;
    final ack = details['lastCloudAckMillis'];
    // Exact locally retained School Server tickets are positive acceptance
    // evidence, not proof of a completed Google Drive backup.
    final staged = details['cloudflareOwnedPendingDrive'];
    final hasStaged = staged is int && staged > 0;
    final transfers = details['lastVerifiedTransferMicros'];
    final lastSync = details['lastVerifiedTransferAt'];
    final today = details['todayVerifiedReceipts'];
    final activeSchool = db.activeProfileIdentity['schoolSyncId'];
    final profile = origin;
    final database = db;
    final syncEngine = engine;
    final schoolId = activeSchool?.toString() ?? '';
    bool currentSchool() => database.activeProfileId == profile &&
        database.activeProfileIdentity['schoolSyncId'] == activeSchool;
    Future<SyncHealth> schoolServer() => _schoolServiceHealth(database, profile, schoolId, mobile: false);
    Future<SyncHealth> mobileServer() => _schoolServiceHealth(database, profile, schoolId, mobile: true);
    Future<SyncHealth> selfRepair() async => switch (syncEngine.repairHealthFor(profile, schoolId)) {
      true => SyncHealth.healthy,
      false => SyncHealth.failed,
      null => SyncHealth.unknown,
    };
    final healthMonitor = WindowsSyncHealthSessionScope.monitorFor(context,
      identity: '$profile|$activeSchool', isCurrentSchool: currentSchool,
      schoolServer: schoolServer, mobileServer: mobileServer, selfRepair: selfRepair,
    );
    final nowMillis = DateTime.now().millisecondsSinceEpoch;
    final lastDeviceAckAt = ack is num && ack > 0 ? ack.toInt() : 0;
    final lastProviderVerifiedAt =
        lastSync is num && lastSync > 0 ? lastSync.toInt() : 0;
    final newestDeviceAckAt = lastDeviceAckAt > lastProviderVerifiedAt
        ? lastDeviceAckAt : lastProviderVerifiedAt;
    final latestAckEvent = windowsLatestForegroundAck(
      (details['activity'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row)),
      school: activeSchool is String ? activeSchool : '',
      nowMillis: nowMillis,
    );
    final activityEvents = latestAckEvent == null
        ? <Map<String, dynamic>>[]
        : <Map<String, dynamic>>[latestAckEvent];
    final retryCount = rows.where((row) => row['syncState'] == 'retry' ||
        row['state'] == 'retry' || row['retryAtMillis'] is int &&
        (row['retryAtMillis'] as int) > DateTime.now().millisecondsSinceEpoch).length;
    final failedCount = rows.where((row) =>
        (row['syncState'] ?? row['state']) == 'failed').length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _syncSummaryStrip([
          _syncSummary('Current Upload',
            transferActive ? '$uploadCount pending uploads' : 'No active upload',
            Icons.upload_outlined, Colors.lightBlueAccent, minHeight: 164),
          _syncSummary('Last Synced',
            newestDeviceAckAt > 0
                ? '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(newestDeviceAckAt)))} · ${lastProviderVerifiedAt >= lastDeviceAckAt && transfers is num ? '${(transfers / 1000000).toStringAsFixed(2)} sec' : 'School Server ACK'}'
                : 'No verified ACK yet',
            Icons.cloud_done_outlined, Colors.greenAccent, minHeight: 164),
          _syncSummary('System Health', '',
            Icons.health_and_safety_outlined, Colors.tealAccent, minHeight: 164,
            detail: WindowsSyncSystemHealth(
              key: ValueKey((origin, activeSchool, healthMonitor)),
              monitor: healthMonitor,
              isCurrentSchool: currentSchool,
              schoolServer: schoolServer,
              mobileServer: mobileServer,
              selfRepair: selfRepair,
            )),
        ], equalHeight: true),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {WindowsAppearance.watch(context);
            final progress = _panelBox(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Live Sync Flow (School Server → Google Drive)',
                    style: TextStyle(fontFamily: 'Segoe UI', fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  WindowsSyncFlow(
                    phase:phase,label:phaseLabel,
                    local:diskEvidence?['status']=='Measured'
                      ? '${diskEvidence!['volume']}\n${bytesLabel(diskEvidence!['usedBytes'] as int)} / ${bytesLabel(diskEvidence!['totalBytes'] as int)}'
                      : localDataPath==null?'Unknown':RegExp(r'^[A-Za-z]:[\\/]').firstMatch(localDataPath!)?.group(0)??'Unknown',
                    cloud:checking?'Checking cloud changes':transferActive?'Uploading · verifying':'Primary sync',
                    serverAck:ack is num&&ack>0?'Last ACK: ${stamp(ack)}':'No verified ACK yet',
                    drive:hasStaged?'$staged staged · Google Drive pending':'Automatic server-side backup',
                    uploadProgress: engine.isPaused ? null : WindowsSyncEvidence.measuredUpload(
                      db.activeProfileIdentity['schoolSyncId']?.toString() ?? '',
                    ),
                    pending:uploadCount,
                    pendingText:uploadCount > 0
                        ? '$uploadCount uploads'
                        : '0 pending',
                    lastMicros:lastProviderVerifiedAt >= lastDeviceAckAt
                        ? details['lastVerifiedTransferMicros'] as int?
                        : null,
                    active:engine.isPaused || deviceIdle
                      ? const {}
                      : WindowsSyncEvidence.lanes(db.activeProfileIdentity['schoolSyncId']?.toString()??'')
                        .where((lane)=>lane=='local'||lane=='cloud'&&hasUploads).toSet(),
                  ),
                  if (incomingCount > 0) Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(inbound.isEmpty
                        ? 'Incoming cloud work awaits verification; not a queued upload.'
                        : 'Incoming: $recordDownloads record downloads · $remoteChecks cloud checks · $mediaFiles files awaiting verification',
                      style: TextStyle(fontFamily: 'Segoe UI', color:WindowsAppearance.foreground(const Color(0xFF9AB4C9)),fontSize:12)),
                  ),
                  const SizedBox(height: 12),
                   Text(
                    'Live state from the durable queue • No estimated percentages',
                    style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFF9AB4C9)), fontSize: 12),
                  ),
                ],
              ),
            );
            final activityHeader = const Row(
                    children: [
                      Icon(Icons.insights, color: _cyan),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Live Queue Activity',
                          style: TextStyle(fontFamily: 'Segoe UI', 
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  );
            final activityContents = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 12),
                  _RecentVerifiedSyncActivity(
                    event: activityEvents.isEmpty
                        ? null
                        : Map<String, dynamic>.from(activityEvents.first),
                    buildEvent: (event) => _activityRow(event, active),
                  ),
                  if ((details['liveQueue'] as List? ?? items).isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(incomingCount > 0
                          ? 'No pending upload operations. Incoming cloud work is listed below.'
                          : 'No pending operations in this school.'),
                    ),
                  if (remoteChecks > 0) Text(
                    'Cloud change signal queued for verified reconciliation (not an upload).',
                    style: TextStyle(color:WindowsAppearance.foreground(const Color(0xFF9AB4C9)))),
                  if (recordDownloads > 0) Text(
                    '$recordDownloads incoming school records await verified local apply.',
                    style: TextStyle(color:WindowsAppearance.foreground(const Color(0xFF9AB4C9)))),
                  if (mediaFiles > 0) Text(
                    '$mediaFiles pending/failed/interrupted file transfers need verification.',
                    style: TextStyle(color:WindowsAppearance.foreground(const Color(0xFF9AB4C9)))),
                  if (incomingCount > 0 && inbound.isEmpty) const Text(
                    'Incoming work is not detailed in this snapshot; refresh to check its source.'),
                  for (final raw
                      in (details['liveQueue'] as List? ?? items).take(3 - activityEvents.length))
                    if (raw is Map)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.sync, color: _cyan),
                        title: Text(
                          '${raw['collection'] ?? (raw['_queueCollection']=='_windows_document_outbox' ? raw['deleted']==true?'Document cleanup':'Document upload':'School record')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          "${raw['documentId'] ?? raw['id'] ?? ''}${pendingQueueBrief(raw, now: DateTime.now())}",
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: (raw['syncState'] ?? raw['state']) == 'conflict'
                          ? TextButton(onPressed: active ? null : () => _run(() async {
                              await showWindowsConflictReview(context, Map<String,dynamic>.from(raw));
                              await engine.refreshDetails();
                            }), child: const Text('Review conflict'))
                          : Text('${raw['syncState'] ?? raw['state'] ?? 'pending'}',
                              style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFFFFC153)))),
                      ),
                ],
              );
            final activityLinks = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: () => _jump(_queueKey),
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('View full queue'),
                  ),
                  TextButton.icon(
                    onPressed: () => _jump(_activityKey),
                    icon: const Icon(Icons.history),
                    label: const Text('View full sync history'),
                  ),
                ],
              );
            if (constraints.maxWidth < 960) {
              return Column(children: [progress, const SizedBox(height: 12),
                _panelBox(Column(mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [activityHeader, activityContents, activityLinks])),
              ]);
            }
            // The flow determines the row height. Excess queue content scrolls inside its card.
            return Table(
              columnWidths: {
                0: const FlexColumnWidth(),
                1: const FixedColumnWidth(12),
                2: FixedColumnWidth((constraints.maxWidth - 24) / 3),
              },
              children: [TableRow(children: [
                progress,
                const SizedBox.shrink(),
                TableCell(
                  verticalAlignment: TableCellVerticalAlignment.fill,
                  child: _panelBox(Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      activityHeader,
                      Expanded(child: SingleChildScrollView(
                        primary: false,
                        child: activityContents,
                      )),
                      activityLinks,
                    ],
                  )),
                ),
              ])],
            );
          },
        ),
        const SizedBox(height: 12),
        _syncSummaryStrip([
          _syncSummary('Upload Queue', '$uploadCount uploads waiting',
            Icons.cloud_upload_outlined, Colors.lightBlueAccent),
          _syncSummary('Successful Today', today is int ? '$today' : 'Unknown',
            Icons.check_circle_outline, Colors.greenAccent),
          _syncSummary('Retry', '$retryCount', Icons.replay, Colors.amberAccent),
          _syncSummary('Failed', '$failedCount', Icons.error_outline, Colors.redAccent),
          _syncSummary('Engine Status', phaseLabel, Icons.bolt, phaseColor),
        ]),

      ],
    );
  }

  Future<void> _tool(Future<void> Function() action) async {
    _scaffoldKey.currentState?.closeDrawer();
    setState(() {
      showHistory = false;
      showDiagnostics = true;
      showQueue = false;
    });
    await _run(action);
  }

  Widget _controls(bool active) => Wrap(
    spacing: 12,
    runSpacing: 12,
    children: [
      FilledButton.icon(
        onPressed: active || busy ? null : () => _tool(_runSystemDiagnosis),
        icon: const Icon(Icons.health_and_safety_outlined),
        label: const Text('Run System Diagnosis'),
      ),
      OutlinedButton.icon(
        onPressed: active || busy || engine.isPaused
            ? null : () => _tool(_runSafeRepair),
        icon: const Icon(Icons.build_circle_outlined),
        label: const Text('Run Safe Repair'),
      ),
      // Keep the approved three-entry ⋮ menu compact. Schedule preferences
      // live with other diagnostic/administrative controls, not next to Pause.
      MenuAnchor(
        menuChildren: [
          for (final minutes in WindowsSyncEngine.autoSyncIntervals)
            MenuItemButton(
              leadingIcon: Icon(minutes == engine.autoSyncIntervalMinutes
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked),
              onPressed: () =>
                  _run(() => engine.setAutoSyncInterval(minutes)),
              child: Text(switch (minutes) {
                0 => 'Off',
                60 => 'Every 1 Hour',
                _ => 'Every $minutes Minutes',
              }),
            ),
        ],
        builder: (menuContext, controller, child) => TextButton.icon(
          onPressed: busy || db.activeProfileId != origin
              ? null
              : () => controller.isOpen ? controller.close() : controller.open(),
          icon: const Icon(Icons.schedule),
          label: const Text('Auto Sync (Interval)'),
        ),
      ),
      OutlinedButton.icon(
        onPressed: busy ? null : () => _tool(_checkCloudHealth),
        icon: const Icon(Icons.cloud_done_outlined),
        label: const Text('Check Cloud Health'),
      ),
      OutlinedButton(
        onPressed: active ? null : () => _tool(_exportDiagnostics),
        child: const Text('Export Sanitized Report'),
      ),
      OutlinedButton(
        onPressed: active
            ? null
            : () => _tool(() => openCleanInstallRestore(context)),
        child: const Text('Restore Existing School — fresh install only'),
      ),
      MenuAnchor(
        menuChildren: [
          MenuItemButton(onPressed: () => _jump(_statusKey), child: const Text('Measured Status')),
          MenuItemButton(onPressed: active ? null : () => _tool(() => _binaryAction('inventory')), child: const Text('Check / continue file inventory')),
          MenuItemButton(onPressed: active ? null : () => _tool(() => _binaryAction('restart')), child: const Text('Restart file inventory check')),
          MenuItemButton(onPressed: active ? null : _administratorBinaryRetry, child: const Text('Review capped file retry')),
          MenuItemButton(onPressed: active ? null : () => _tool(() => _binaryAction('inspect')), child: const Text('Verify local file bytes')),
          MenuItemButton(onPressed: active ? null : () => _tool(() => _binaryAction('repair')), child: const Text('Recover next missing file')),
          MenuItemButton(onPressed: active ? null : () => _tool(engine.reportCurrentSyncMonitor), child: const Text('Report current measured sync status')),
          MenuItemButton(onPressed: active ? null : () => _tool(_verifyStudentRecords), child: const Text('Verify student cloud records')),
          MenuItemButton(onPressed: busy ? null : () => _tool(_storageDetails), child: const Text('Local Storage Details')),
          MenuItemButton(onPressed: busy ? null : () => _tool(_cloudStorageDetails), child: const Text('School Drive Usage')),
          MenuItemButton(onPressed: active ? null : () => _tool(_exportDiagnostics), child: const Text('Export Sanitized Report')),
          MenuItemButton(onPressed: active ? null : () => _tool(_restoreRehearsal), child: const Text('Verify Backup Restore')),
          MenuItemButton(
            onPressed: active
                ? null
                : () => _tool(() async {
                    final ok = await WindowsLocalStorage.healthCheck();
                    if (mounted)
                      setState(
                        () => localHealth = ok
                            ? 'Integrity/read-write check passed'
                            : 'Check failed — retained for diagnosis',
                      );
                  }),
            child: const Text('Local Data Health'),
          ),
          MenuItemButton(
            onPressed: active
                ? null
                : () => _tool(() async {
                    final report = await engine.safeQueueDiagnostics();
                    if (mounted && db.activeProfileId == origin)
                      setState(() => diagnostics = report);
                  }),
            child: const Text('Diagnostic Report'),
          ),
          if (db.activeProfileIdentity['schoolSyncId'] == 'vs-db8afb01a3be46a983c8284714d06e5d')
            MenuItemButton(onPressed: active ? null : () => _tool(_cloudRecordBackup), child: const Text('TEST Cloud Record Backup')),
          if (db.activeProfileIdentity['schoolSyncId'] == 'vs-db8afb01a3be46a983c8284714d06e5d')
            MenuItemButton(
              onPressed: active
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return const WindowsDisasterRehearsal(); },
                      ),
                    ),
              child: const Text('TEST Disaster Recovery'),
            ),
        ],
        builder: (menuContext, controller, child) => OutlinedButton.icon(
          onPressed: () => controller.isOpen ? controller.close() : controller.open(),
          icon: const Icon(Icons.tune),
          label: const Text('Advanced Tools'),
        ),
      ),
    ],
  );

  Widget _navigation(bool active) => Wrap(
    spacing: 10,
    runSpacing: 6,
    children: [
      _nav(Icons.dashboard_outlined, 'Overview', () => _jump(_overviewKey)),
      _nav(Icons.history, 'Smart Repair History', () => _jump(_activityKey)),
      _nav(
        Icons.delete_outline,
        'Recycle Bin',
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  const WindowsRecycleBin(); }),
        ),
      ),
      _nav(
        Icons.lock_outline,
        'Backup School Data',
        active
            ? null
            : () => _run(
                widget.backupRequest ??
                    () async {
                      throw StateError(
                        'Secure school backup export is unavailable in this build.',
                      );
                    },
              ),
      ),
    ],
  );

  Widget _connection(
    IconData icon,
    String title,
    String status,
    Color accent, {
    Widget? details,
  }) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: WindowsAppearance.resolve(_panel),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: WindowsAppearance.outline(const Color(0xFF21475D))),
    ),
    child: Row(
      children: [
        Icon(icon, color: accent, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontFamily: 'Segoe UI', fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(
                status,
                style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFF9AB4C9)), fontSize: 12),
              ),
              if (details != null) details,
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) { WindowsAppearance.watch(context); return  Theme(
    data: Theme.of(context).copyWith(
      colorScheme: _darkDashboard(context)
          ? Theme.of(context).colorScheme.copyWith(
              primary: const Color(0xFFC7ABEC),
              onPrimary: const Color(0xFF251B30),
              tertiary: const Color(0xFFAF93CE),
              surface: const Color(0xFF15151A),
              onSurface: const Color(0xFFF0ECF4),
              outlineVariant: const Color(0xFF57545F),
            )
          : Theme.of(context).colorScheme,
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10))),
      filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8))),
    ),
    child: Scaffold(
      key: _scaffoldKey,
      backgroundColor: _darkDashboard(context)
          ? const Color(0xFF0C0D10)
          : WindowsAppearance.background(const Color(0xFF071626)),

      appBar: AppBar(
        backgroundColor: _darkDashboard(context)
            ? const Color(0xFF141518)
            : WindowsAppearance.background(const Color(0xFF0A1D30)),
        automaticallyImplyLeading: false,
        leading: BackButton(onPressed: () => Navigator.of(context).maybePop()),
        title: Row(children: [
          const Flexible(child: Text('Sync Engine 4.0 — Live Sync',
            overflow: TextOverflow.ellipsis)),
          if (MediaQuery.sizeOf(context).width >= 900)
            if (db.activeProfileIdentity['schoolName'] case final String schoolName)
            if (schoolName.trim().isNotEmpty) ...[
              const SizedBox(width: 14),
              Flexible(child: Chip(
                avatar: const Icon(Icons.school_outlined, size: 16),
                label: Text(schoolName, overflow: TextOverflow.ellipsis),
              )),
            ],
        ]),
        actions: [
          AnimatedBuilder(
            animation: Listenable.merge([engine.state, engine.details,ManagedSchoolSession.activeTransfers,WindowsSyncEvidence.active,WindowsSyncEvidence.uploads]),
            builder: (context, _) { WindowsAppearance.watch(context); return  Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: FilledButton.icon(
                onPressed: busy || db.activeProfileId != origin
                    ? null
                    : () =>
                          (engine.isSyncing || syncCommandRunning) &&
                              ((engine.details.value['pending'] as num? ?? 0) > 0) &&
                              !engine.isPaused
                          ? _run(
                              () => (widget.pauseRequest ?? engine.pauseSync)(
                                const Duration(minutes: 5),
                              ),
                            )
                          : _startManualSync(),
                icon: Icon(
                  (engine.isSyncing || syncCommandRunning) &&
                          ((engine.details.value['pending'] as num? ?? 0) > 0) &&
                          !engine.isPaused
                      ? Icons.pause
                      : Icons.sync,
                ),
                label: Text(
                  (engine.isSyncing || syncCommandRunning) &&
                          ((engine.details.value['pending'] as num? ?? 0) > 0) &&
                          !engine.isPaused
                      ? 'Pause Sync'
                      : 'Sync Now',
                ),
              ),
            ); },
          ),
          PopupMenuButton<int>(
            tooltip: 'Sync options',
            offset: const Offset(0, 8),
            position: PopupMenuPosition.under,
            enabled: !busy && db.activeProfileId == origin,
            onSelected: (choice) {
              if (choice == -1) {
                setState(() { showDiagnostics = true; showHistory = false; showQueue = false; });
              } else if (choice == -2) {
                Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (appearanceContext) {
                    WindowsAppearance.watch(appearanceContext);
                    return const WindowsRecycleBin();
                  },
                ));
              } else if (choice == 0) {
                _run(engine.resumeAutomaticSync);
              } else {
                _run(() => (widget.pauseRequest ?? engine.pauseSync)(
                  const Duration(minutes: 5),
                ));
              }
            },
            itemBuilder: (menuContext) => [
              PopupMenuItem<int>(
                // A disabled PopupMenuItem prevents the entire pause row from
                // being selected. Make both the row and its Switch usable.
                value: engine.isPaused ? 0 : 1,
                child: Row(children: [
                  const Icon(Icons.pause),
                  const SizedBox(width: 10),
                  const Expanded(child: Text('Sync Pause')),
                  Switch(
                    value: engine.isPaused,
                    onChanged: (paused) => Navigator.pop(menuContext, paused ? 1 : 0),
                  ),
                ]),
              ),
              const PopupMenuItem(value: -1, child: Row(children: [
                Icon(Icons.build_outlined), SizedBox(width: 10), Text('Troubleshoot'),
              ])),
              const PopupMenuItem(value: -2, child: Row(children: [
                Icon(Icons.delete_outline), SizedBox(width: 10), Text('Recycle Bin'),
              ])),
            ],
          ),
          const SizedBox(width: 20),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) { WindowsAppearance.watch(context); return  Row(
          children: [
            Expanded(
              child: AnimatedBuilder(
                animation: Listenable.merge([engine.state, engine.details,ManagedSchoolSession.activeTransfers,WindowsSyncEvidence.active,WindowsSyncEvidence.uploads]),
                builder: (context, _) {WindowsAppearance.watch(context);
                  final details = engine.details.value;
                  final ownSchool = db.activeProfileId == origin;
                  final items = ownSchool
                      ? (details['items'] as List? ?? [])
                      : <dynamic>[];
                  final active = busy || engine.isSyncing || syncCommandRunning;
                  final overview = !showDiagnostics && !showHistory;
                  const inset = 16.0;
                  final pageChildren = <Widget>[
                      if (!showDiagnostics && !showHistory) ...[
                        Row(
                          children: [
                            const Icon(Icons.cloud_upload_outlined, color: _cyan, size: 36),
                            const SizedBox(width: 12),
                            Expanded(child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Live Sync',
                                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold)),
                                const SizedBox(height: 3),
                                const Text('School Server sync · Automatic Google Drive backup'),
                              ],
                            )),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                      _alerts(ownSchool: ownSchool),
                      if (ownSchool && _syncStalledFor(details))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'Sync stalled: a saved local upload has not entered the sync engine for over 2 minutes. The normal safe recovery is enabled; if it persists, use Sync Now. Your original pending record is retained.',
                            style: TextStyle(
                              fontFamily: 'Segoe UI',
                              fontWeight: FontWeight.w600,
                              color: WindowsAppearance.foreground(Colors.orangeAccent),
                            ),
                          ),
                        ),
                      if (ownSchool) ...[
                        if (showDiagnostics || showHistory) ...[
                          _navigation(active),
                          const SizedBox(height: 12),
                        ],
                        if (showHistory) ...[
                          const Text(
                            'Smart Repair History',
                            style: TextStyle(fontFamily: 'Segoe UI', 
                              fontSize: 22,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          for (final memory in engine.repairMemory.entries.reversed.where((e)=>recentRepairEvent(e,DateTime.now().millisecondsSinceEpoch)))
                            ListTile(
                              leading: Icon(memory['status'] == 'resolved'
                                ? Icons.check_circle_outline : Icons.history),
                              title: Text('${memory['collection']} • ${memory['category']} • ${repairMemoryStatusText(memory['status'])}'),
                              subtitle: Text('Record: ${memory['recordId']}\n'
                                '${memory['observations']} observations • ${memory['verifiedRepairs']} verified resolutions • '
                                '${memory['recurrences']} recurrences\n'
                                'First version: ${memory['firstAppVersion'] ?? 'Unknown'} • Latest: ${memory['lastAppVersion'] ?? 'Unknown'}\n'
                                '${memory['resolvedInVersion'] == null ? '' : 'Verified in: ${memory['resolvedInVersion']}\n'}'
                                'Safe response: ${repairMemoryActionText(memory['learnedAction'])}'),
                            ),
                          if (recentRepairHistory(engine.recoveryHistory,DateTime.now().millisecondsSinceEpoch).isEmpty && !engine.repairMemory.entries.any((e)=>recentRepairEvent(e,DateTime.now().millisecondsSinceEpoch)))
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 20),
                              child: Text(
                                'No recovery events recorded for this school.',
                              ),
                            ),
                          for (final event in recentRepairHistory(engine.recoveryHistory,DateTime.now().millisecondsSinceEpoch).reversed)
                            ListTile(
                              title: Text(
                                '${event['category']} • ${event['outcome']}',
                              ),
                              subtitle: Text(
                                '${event['atUtc']}${event['attempt'] is num ? ' • attempt ${event['attempt']}' : ''}'
                                '${event['collection'] == null ? '' : '\n${event['collection']} • ${event['documentId'] ?? 'record not identified'}'}',
                              ),
                            ),
                          for (final raw
                              in (details['activity'] as List? ?? const []).where(
                                (row) =>
                                    row is Map &&
                                    row['schoolId'] ==
                                        db.activeProfileIdentity['schoolSyncId'] && recentRepairEvent(row,DateTime.now().millisecondsSinceEpoch),
                              ))
                            _activityRow(
                              Map<String, dynamic>.from(raw as Map),
                              active,
                            ),
                        ],
                        if (!showDiagnostics && !showHistory) ...[
                          _hero(details, items, active),
                          const SizedBox(height: 8),
                          if (engine.isPaused)
                            Text(
                              'Paused on this PC: ${engine.pausedUntil?.difference(DateTime.now()).inMinutes ?? 0} minutes remaining (until ${engine.pausedUntil?.toLocal()})${engine.isSyncing ? ' — finishing the accepted operation' : ''}',
                            ),
                        ],
                        if (showDiagnostics) ...[
                          _controls(active),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              if (showQueue) ...[
                                metric('Local database health', localHealth),
                                metric('School cloud health', cloudHealth),
                              ],
                              if (diagnostics?['foregroundQueueCount'] is int)
                                metric('Device queue',
                                    '${diagnostics!['foregroundQueueCount']} outstanding'),
                              if (diagnostics?['cloudflareOwnedPendingDriveCount'] is int)
                                metric('School Server handoff',
                                    '${diagnostics!['cloudflareOwnedPendingDriveCount']} awaiting Drive verification'),
                              if (diagnostics?['unscopedQueueCount'] is int &&
                                  (diagnostics!['unscopedQueueCount'] as int) > 0)
                                metric('Unscoped entries',
                                    '${diagnostics!['unscopedQueueCount']} retained — review required'),
                              if (diagnostics?['queueStatus'] != null)
                                metric('Queue diagnosis', diagnostics!['queueStatus'].toString()),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (showQueue) ...[
                            SizedBox(key: _queueKey),
                            const Text(
                              'Pending Queue & Conflict Review',
                              style: TextStyle(fontFamily: 'Segoe UI', fontSize: 20),
                            ),
                            if (items.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(12),
                                child: Text(
                                  'No pending entries in this local profile. This alone does not prove cloud completeness.',
                                ),
                              ),
                            for (final raw in items)
                              Builder(
                                builder: (context) {WindowsAppearance.watch(context);
                                  final item = Map<String, dynamic>.from(
                                    raw as Map,
                                  );
                                  final decision = smartSyncDecision(
                                    item,
                                    school:
                                        db.activeProfileIdentity['schoolSyncId']
                                            ?.toString() ??
                                        '',
                                    nowMillis:
                                        DateTime.now().millisecondsSinceEpoch,
                                  );
                                  return Card(
                                    child: ListTile(
                                      title: Text(
                                        '${item['collection'] ?? item['_queueCollection'] ?? 'documents'} • ${item['documentId'] ?? item['id']}',
                                      ),
                                      subtitle: Text(
                                        'Status: ${item['syncState'] ?? item['state'] ?? 'pending'} • Attempts: ${item['retryCount'] ?? 0} • ${item['failureCategory'] ?? 'No classified failure'}${item['lastError'] == null ? '' : '\n${syncFailureReason(item)}'}${item['failureCode'] == null ? '' : '\nCode: ${item['failureCode']}'}\n${pendingSyncDiagnostic(item, now: DateTime.now(), providerRetry: engine.providerQuotaRetryAt, pausedUntil: engine.pausedUntil, automatic: engine.automaticSyncEnabled, syncing: engine.isSyncing)}\nNext step: ${decision['action']}\n${decision['reason']}',
                                      ),
                                      trailing:
                                          (item['syncState'] ??
                                                  item['state']) ==
                                              'conflict'
                                          ? TextButton(
                                              onPressed: active
                                                  ? null
                                                  : () => _run(() async {
                                                      if (item['_queueCollection'] ==
                                                          '_windows_recycle_requests') {
                                                        await Navigator.of(
                                                          context,
                                                        ).push(
                                                          MaterialPageRoute<
                                                            void
                                                          >(
                                                            builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return
                                                                const WindowsRecycleBin(); },
                                                          ),
                                                        );
                                                      } else {
                                                        await showWindowsConflictReview(
                                                          context,
                                                          item,
                                                        );
                                                      }
                                                      await engine
                                                          .refreshDetails();
                                                    }),
                                              child: const Text('Review'),
                                            )
                                          : item['_queueCollection']=='_windows_document_outbox' &&
                                              item['syncState']=='needsAttention' &&
                                              item['failureCategory']=='configuration' &&
                                              item['failureCode']=='SCRIPT_SIGNED_RESPONSE_UNVERIFIED' &&
                                              item['deleted']!=true
                                          ? TextButton(
                                              onPressed: active || engine.isPaused ? null : () => _run(() async {
                                                await engine.retryRecoverableOperation(
                                                  queueCollection:'_windows_document_outbox',
                                                  queueId:item['id'] as String,
                                                  expectedOperationId:item['documentRevision'] as String,
                                                  expectedSchoolId:item['schoolId'] as String);
                                              }),
                                              child:const Text('Verify storage & retry'))
                                          : item['_queueCollection'] == '_windows_firebase_outbox' &&
                                              item['syncState'] == 'needsAttention' &&
                                              (item['failureCategory'] == null || item['failureCategory'] == '')
                                          ? TextButton(
                                              onPressed: active ? null : () => _run(engine.requestSync),
                                              child: const Text('Diagnose saved request'),
                                            )
                                          : null,
                                    ),
                                  );
                                },
                              ),
                          ],
                          if (!showQueue) ...[
                            SizedBox(key: _statusKey),
                            const Text(
                              'Measured status & recovery',
                              style: TextStyle(fontFamily: 'Segoe UI', fontSize: 22),
                            ),
                            WindowsSyncPerformance(summary: engine.performanceSummary),
                            Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: [
                                metric(
                                  'Pending uploads',
                                  '${details['pending'] ?? 0}',
                                ),
                                metric(
                                  'Last verified cloud ACK',
                                  stamp(details['lastCloudAckMillis']),
                                ),
                                metric('Local database health', localHealth),
                                metric('School cloud health', cloudHealth),
                                metric(
                                  'Conflict count',
                                  details['items'] is! List
                                      ? '0'
                                      : '${items.where((item) => item['syncState'] == 'conflict').length}',
                                ),
                                metric(
                                  'Failed / needs review',
                                  details['items'] is! List
                                      ? '0'
                                      : '${items.where((item) => {'failed', 'needsAttention'}.contains(item['syncState'])).length}',
                                ),
                                metric('Local PC volume usage', diskLabel),
                                if (storageEvidence != null)
                                  metric(
                                    'School Drive storage',
                                    '${storageEvidence!['partial'] == true ? 'At least ' : ''}${bytesLabel(storageEvidence!['driveBytes'] as int)} — measured ${stamp(storageEvidence!['measuredAt'])}',
                                  ),
                                if (lastBackupAt != null)
                                  metric(
                                    'Last local backup',
                                    stamp(lastBackupAt),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: const Text(
                                'Detailed Sync Telemetry',
                                style: TextStyle(fontFamily: 'Segoe UI', fontSize: 15, fontWeight: FontWeight.w600),
                              ),
                              children: [
                                Wrap(
                                  spacing: 12,
                                  runSpacing: 12,
                                  children: [
                                    metric(
                                      'Retained verified cloud receipts',
                                      '${details['verifiedReceiptCount'] ?? 'Not measured'}',
                                    ),
                                metric(
                                  'Last verified cloud ACK',
                                  stamp(details['lastCloudAckMillis']),
                                ),
                                metric(
                                  'Last complete reconciliation',
                                  engine.lastVerifiedCheckpoint
                                          ?.toLocal()
                                          .toString() ??
                                      'Not yet verified',
                                ),
                                metric(
                                  'Internet connectivity',
                                  cloudEvidence == null
                                      ? 'Not independently verified'
                                      : 'Authenticated school API network path verified in this session',
                                ),
                                metric(
                                  'Next record batch window',
                                  details['batchTransport'] is Map
                                      ? '${details['batchTransport']['nextLimit']} records (max 10)'
                                      : 'Not measured',
                                ),
                                metric(
                                  'Last broker batch request',
                                  details['batchTransport'] is Map
                                      ? '${((details['batchTransport']['requestMicros'] as num) / 1000).toStringAsFixed(1)} ms · ${details['batchTransport']['successfulReceipts']}/${details['batchTransport']['submitted']} successful receipts'
                                      : 'Not measured',
                                ),
                                metric(
                                  'Batch measurement time',
                                  stamp(details['batchTransport'] is Map
                                      ? details['batchTransport']['observedAt'] : null),
                                ),
                                metric(
                                  'Last Sheet audit page',
                                  details['sheetIntegrity'] is Map
                                      ? '${details['sheetIntegrity']['collection']}: ${details['sheetIntegrity']['checked']} checked, ${(details['sheetIntegrity']['findings'] as List).length} findings · ${details['sheetIntegrity']['coverage']}'
                                      : 'Not measured / capability unavailable',
                                ),
                                metric('Local database health', localHealth),
                                metric('School cloud health', cloudHealth),
                                metric(
                                  'Current sync activity',
                                  engine.isSyncing
                                      ? 'Syncing'
                                      : busy
                                      ? 'Checking'
                                      : engine.isPaused
                                      ? 'Paused'
                                      : _syncStalledFor(details)
                                      ? 'Sync stalled — pending upload not admitted'
                                      : !engine.automaticSyncEnabled
                                      ? 'Automatic sync off'
                                      : switch (details['displayState']) {
                                          'pending' => 'Pending — awaiting sync admission',
                                          'waiting' => 'Waiting for retry or verification',
                                          'needsAttention' => 'Needs review',
                                          'offline' => 'Offline',
                                          'paused' => 'Paused',
                                          'syncing' => 'Preparing changed data',
                                          'idle' => 'Idle',
                                          _ => (details['pending'] is num &&
                                                  details['pending'] > 0)
                                              ? 'Pending — awaiting sync admission'
                                              : 'Not measured',
                                        },
                                ),
                                metric(
                                  'Pending downloads',
                                  'Partial — observed record inventories below; unmeasured categories are Unknown',
                                ),
                                metric(
                                  'Binary inventory',
                                  binaryEvidence?['inventory']?.toString() ??
                                      'UNKNOWN',
                                ),
                                metric(
                                  'Known files / verified locally',
                                  binaryEvidence == null
                                      ? 'Unknown'
                                      : '${binaryEvidence!['knownFiles']} / ${binaryEvidence!['verifiedFiles']}',
                                ),
                                metric(
                                  'Pending / failed / interrupted files',
                                  binaryEvidence == null
                                      ? 'Unknown'
                                      : '${binaryEvidence!['pending']} / ${binaryEvidence!['failed']} / ${binaryEvidence!['interrupted']}',
                                ),
                                metric(
                                  'Missing / damaged files',
                                  binaryEvidence == null
                                      ? 'Unknown'
                                      : '${binaryEvidence!['missing']} / ${binaryEvidence!['damaged']}',
                                ),
                                metric(
                                  'Verified local cloud-copy bytes',
                                  binaryEvidence == null
                                      ? 'Unknown'
                                      : bytesLabel(
                                          binaryEvidence!['verifiedBytes']
                                              as int,
                                        ),
                                ),
                                metric(
                                  'Last verified binary download',
                                  stamp(
                                    binaryEvidence?['lastVerifiedDownloadAt'],
                                  ),
                                ),
                                metric(
                                  'Next file retry / capped files',
                                  binaryEvidence == null
                                      ? 'Unknown'
                                      : '${stamp(binaryEvidence!['retryAt'])} / ${binaryEvidence!['retryBlocked']}',
                                ),
                                metric(
                                  'Media inventory scope',
                                  'Application media folders; archives/native documents excluded',
                                ),
                                metric(
                                  'Pending protected restores',
                                  '${details['pendingRestores'] ?? 'Unknown'}',
                                ),
                                metric(
                                  'Conflict count',
                                  details['items'] is! List
                                      ? 'Not measured'
                                      : '${items.where((item) => item['syncState'] == 'conflict').length}',
                                ),
                                metric(
                                  'Failed / needs review',
                                  details['items'] is! List
                                      ? 'Not measured'
                                      : '${items.where((item) => {'failed', 'needsAttention'}.contains(item['syncState'])).length}',
                                ),
                                metric(
                                  'Documents pending',
                                  details['items'] is! List
                                      ? 'Not measured'
                                      : '${items.where((item) => item['_queueCollection'] == '_windows_document_outbox' || item['collection'] == 'documents').length}',
                                ),
                                metric('Local PC volume usage', diskLabel),
                                metric(
                                  'Local application storage',
                                  localBytes == null
                                      ? 'Not measured'
                                      : '${localBytesPartial ? 'At least ' : ''}${bytesLabel(localBytes!)} — all local profiles and backups',
                                ),
                                metric(
                                  'School Drive storage',
                                  storageEvidence == null
                                      ? 'Not measured'
                                      : '${storageEvidence!['partial'] == true ? 'At least ' : ''}${bytesLabel(storageEvidence!['driveBytes'] as int)} — measured ${stamp(storageEvidence!['measuredAt'])}',
                                ),
                                metric(
                                  'Last local backup',
                                  stamp(lastBackupAt),
                                ),
                                metric(
                                  'Next hourly reconciliation',
                                  !engine.automaticSyncEnabled
                                      ? 'Automatic sync paused'
                                      : engine.lastVerifiedCheckpoint == null
                                      ? 'Due at next permitted sync'
                                      : engine.lastVerifiedCheckpoint!
                                            .add(const Duration(hours: 1))
                                            .toLocal()
                                            .toString(),
                                ),
                                if (cloudEvidence != null) ...[
                                  metric(
                                    'Firebase school authorization',
                                    'Authenticated school request accepted',
                                  ),
                                  metric(
                                    'Render API availability',
                                    'Authenticated response verified in this session',
                                  ),
                                  metric(
                                    'School Apps Script',
                                    'Signed storage response verified in this session',
                                  ),
                                  metric(
                                    'Drive school root',
                                    cloudEvidence!['driveRootVerified'] == true
                                        ? 'Verified by current owner response'
                                        : 'Not independently verified',
                                  ),
                                  metric(
                                    'Google Sheets access',
                                    cloudEvidence!['sheetsAccessVerified'] ==
                                            true
                                        ? 'Existing tab read verified'
                                        : 'Not independently verified',
                                  ),
                                  metric(
                                    'Cloud record backup',
                                    cloudEvidence!['recordBackupVersion'] ==
                                                4 &&
                                            cloudEvidence!['lastVerifiedRecordBackupAt']
                                                is num &&
                                            (cloudEvidence!['lastVerifiedRecordBackupAt']
                                                    as num) >
                                                0
                                        ? 'Verified at ${DateTime.fromMillisecondsSinceEpoch((cloudEvidence!['lastVerifiedRecordBackupAt'] as num).toInt()).toLocal()} — records and tombstones only'
                                        : 'No verified current-generation record backup',
                                  ),
                                ],
                                metric(
                                  'Next recovery retry',
                                  engine.nextRetryAt?.toLocal().toString() ??
                                      'No retry scheduled',
                                ),
                              ],
                            ),
                              ],
                            ),
                            const SizedBox(height: 20),
                            SizedBox(key: _backupKey),
                            SizedBox(key: _settingsKey),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Automatic sync'),
                              subtitle: const Text(
                                'Local edits remain durable when automatic sync is paused.',
                              ),
                              value: engine.automaticSyncEnabled,
                              onChanged: active
                                  ? null
                                  : (enabled) => _run(
                                      () => engine.setAutomaticSync(enabled),
                                    ),
                            ),
                            if (active)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Text(
                                  'Operation in progress. Cloud requests have bounded timeouts; local records stay accessible.',
                                ),
                              ),
                            const Divider(height: 32),
                            if (studentAudit != null) ...[
                              const Text(
                                'Student cloud snapshot — current school',
                                style: TextStyle(fontFamily: 'Segoe UI', fontSize: 20),
                              ),
                              Text(
                                'Local: ${studentAudit!['localCount']} • Cloud: ${studentAudit!['cloudCount']} • Matching: ${(studentAudit!['matched'] as List).length}',
                              ),
                              for (final key in [
                                'missingCloud',
                                'different',
                                'cloudOnly',
                                'pendingIds',
                              ])
                                SelectableText(
                                  '$key (${(studentAudit![key] as List).length}): ${(studentAudit![key] as List).take(100).join(', ')}',
                                ),
                              Text(
                                'Measured: ${studentAudit!['measuredAt']}. Metadata snapshot only; lists show up to 100 IDs. No records changed.',
                              ),
                              const Divider(height: 32),
                            ],
                            if (categoryCounts != null) ...[
                              const Text(
                                'Local records by category — current school',
                                style: TextStyle(fontFamily: 'Segoe UI', fontSize: 20),
                              ),
                              for (final entry in categoryCounts!.entries)
                                ListTile(
                                  title: Text(entry.key.replaceAll('_', ' ')),
                                  trailing: Text('${entry.value}'),
                                ),
                              const Text(
                                'These counts describe local active records. Cloud completeness requires verified reconciliation.',
                              ),
                              const Divider(height: 32),
                            ],
                            if (ownSchool && binaryDownloads != null) ...[
                              const Text(
                                'Verified cloud file copies — current school',
                                style: TextStyle(fontFamily: 'Segoe UI', fontSize: 20),
                              ),
                              const Text(
                                'Showing up to 50 known application files. Export requires actual hash-verified bytes; metadata alone is never an available file.',
                              ),
                              for (final row in binaryDownloads!.entries.take(
                                50,
                              ))
                                ListTile(
                                  title: Text('${row['name']}'),
                                  subtitle: Text(
                                    '${row['state']} • ${row['sizeBytes']} bytes',
                                  ),
                                  trailing: OutlinedButton(
                                    onPressed: active
                                        ? null
                                        : () => _run(
                                            () => _exportVerifiedBinary(row),
                                          ),
                                    child: const Text('Save verified copy'),
                                  ),
                                ),
                            ],
                            ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: const Text(
                                'Synced table details',
                                style: TextStyle(fontFamily: 'Segoe UI', fontSize: 16, fontWeight: FontWeight.w600),
                              ),
                              children: [
                                for (final raw
                                    in (details['downloads'] as List? ??
                                            <dynamic>[])
                                        .where(
                                          (row) =>
                                              row is Map &&
                                              row['schoolId'] ==
                                                  db.activeProfileIdentity['schoolSyncId'],
                                        ))
                                  Builder(
                                    builder: (context) {WindowsAppearance.watch(context);
                                      final row = Map<String, dynamic>.from(
                                        raw as Map,
                                      );
                                      return ListTile(
                                        dense: true,
                                        title: Text(
                                          '${row['collection']} • ${row['state'] == 'downloading' && !engine.isSyncing ? 'Interrupted / retry required' : row['state']}',
                                        ),
                                        subtitle: Text(
                                          'Verified records: ${row['verified']} • Observed: ${stamp(row['observedAt'])}',
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                            const Divider(height: 32),
                            const Divider(height: 32),
                            const Text(
                              'Recovery History — this school',
                              style: TextStyle(fontFamily: 'Segoe UI', fontSize: 20),
                            ),
                            if (engine.recoveryHistory.isEmpty)
                              const Text(
                                'No recovery events recorded for this school.',
                              ),
                            SizedBox(key: _activityKey),
                            for (final event in recentRepairHistory(engine.recoveryHistory,DateTime.now().millisecondsSinceEpoch).reversed)
                              ListTile(
                                title: Text(
                                  '${event['category']} • ${event['outcome']}',
                                ),
                                subtitle: Text(
                                  '${event['atUtc']}${event['attempt'] is num ? ' • attempt ${event['attempt']}' : ''}'
                                '${event['collection'] == null ? '' : '\n${event['collection']} • ${event['documentId'] ?? 'record not identified'}'}',
                                ),
                              ),
                            if (diagnostics != null) ...[
                              const Divider(height: 32),
                              const Text('Sanitized diagnostic evidence'),
                              SelectableText(
                                const JsonEncoder.withIndent('  ')
                                    .convert(diagnostics),
                              ),
                            ],
                          ],
                        ],
                      ],
                  ];
                  return ListView(
                    key: _overviewKey,
                    padding: const EdgeInsets.all(inset),
                    children: pageChildren,
                  );
                },
              ),
            ),
          ],
        ); },
      ),
    ),
  ); }
}

String syncFailureReason(Map item) {
  final specific = documentFailureExplanation(item);
  if (specific.isNotEmpty) return specific;
  final kind = failure_policy.SyncFailureKind.values.where(
    (kind) => kind.name == item['failureCategory'],
  );
  return failure_policy.SyncRecoveryDecision(
    kind.isEmpty ? failure_policy.SyncFailureKind.unknown : kind.first,
  ).message;
}

/// Cloudflare acceptance and final Google Drive delivery are separate receipts.
class CloudflareTransferStatus extends StatefulWidget {
  const CloudflareTransferStatus({super.key, this.messages = const [],
    this.showTransfers = true, this.panelBuilder});
  final List<String> messages;
  final bool showTransfers;
  final Widget Function(List<String>, Map<String, dynamic>?)? panelBuilder;
  @override State<CloudflareTransferStatus> createState() => _CloudflareTransferStatusState();
}
class _CloudflareTransferStatusState extends State<CloudflareTransferStatus> {
  Timer? _timer;
  Map<String, dynamic>? _status;
  String? _profile;
  bool _busy = false;
  @override void initState() { super.initState(); WindowsDriveDeliveryQueue.changed.addListener(_localReceiptChanged); if (widget.showTransfers && ManagedSchoolSession.enabled) { _refresh(); _timer = Timer.periodic(const Duration(seconds: 30), (_) => _refresh()); } }
  @override void dispose() { WindowsDriveDeliveryQueue.changed.removeListener(_localReceiptChanged); _timer?.cancel(); super.dispose(); }
  Future<void> _localReceiptChanged() async {
    if (!widget.showTransfers) return;
    final db = FirebaseFirestore.instance, origin = FirebaseFirestore.instance.activeProfileId;
    final school = db.activeProfileIdentity['schoolSyncId'];
    if (school is! String) return;
    try {
      final rows = await WindowsDriveDeliveryQueue.history(school);
      if (!mounted || db.activeProfileId != origin) return;
      final prior = _profile == origin ? _status : null;
      setState(() { _profile = origin; _status = {
        ...(prior ?? {'enabled':false}), 'driveSaveHistory':rows, 'driveHistoryLocal':true,
      }; });
    } catch (_) { /* Display notifications never acknowledge or remove work. */ }
  }
  Future<void> _refresh() async {
    if (_busy || !widget.showTransfers) return;
    _busy = true;
    final origin = FirebaseFirestore.instance.activeProfileId;
    try {
      final status = await WindowsSyncEngine.instance.refreshTransferStatus();
      if (status == null) return;
      if (!mounted || FirebaseFirestore.instance.activeProfileId != origin) return;
      if (status['enabled'] == false && status['unavailable'] != true) _timer?.cancel();
      setState(() { _status = status; _profile = origin; });
    } catch (_) { if (mounted && _status?['enabled'] == true) setState(() => _status = {..._status!, 'unavailable': true}); }
    finally { _busy = false; }
  }
  @override Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    final message = widget.showTransfers && _profile == FirebaseFirestore.instance.activeProfileId
      ? cloudTransferMessage(_status) : null;
    if (widget.panelBuilder != null) {
      final transferMessages = widget.showTransfers &&
          _profile == FirebaseFirestore.instance.activeProfileId
          ? driveSaveMessages(_status) : const <String>[];
      // Ordinary Cloudflare -> Drive delivery is backend work, not a PC sync
      // failure. Show one independent status line, never 25 persistent orange
      // "success"/"pending" alerts.
      final backgroundPending = message ==
              'Cloudflare background backup · Google Drive transfer pending.' ||
          transferMessages.any((text) => text.contains('Drive save pending'));
      final messages = <String>{
        ...widget.messages,
        if (message != null &&
            message != 'Cloudflare background backup · Google Drive transfer pending.')
          message,
        ...transferMessages.where((text) => text.startsWith('Drive save needs review')),
      }.toList();
      final progress = widget.showTransfers && _profile == FirebaseFirestore.instance.activeProfileId
          ? measuredDriveProgress(_status) : null;
      final acceptedHistory = widget.showTransfers &&
          _profile == FirebaseFirestore.instance.activeProfileId &&
          ((_status?['driveSaveHistory'] as List? ?? const []).any(
            (r) => r is Map && r['cloudflareAccepted'] == true));
      // Completed receipts belong to durable history, not the error panel.
      // The last Cloudflare ACK gets its own five-second, self-expiring notice.
      if (messages.isEmpty && !acceptedHistory && !backgroundPending)
        return const SizedBox.shrink();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (messages.isNotEmpty) widget.panelBuilder!(messages, progress),
              if (backgroundPending)
                const Padding(
                  padding: EdgeInsets.only(top:8),
                  child: Text('Google Drive backup pending · Cloudflare delivery is separate from device sync',
                    key: ValueKey('cloudflare-background-drive-pending')),
                ),
              if (acceptedHistory) CloudflareSaveNotice(key: ValueKey(_profile), rows:
                widget.showTransfers && _profile == FirebaseFirestore.instance.activeProfileId
                  ? [for (final row in (_status?['driveSaveHistory'] as List? ?? const []))
                      if (row is Map) Map<String,dynamic>.from(row)]
                  : const []),
            ]);
    }
    final history = widget.showTransfers && _profile == FirebaseFirestore.instance.activeProfileId
        ? driveSaveMessages(_status) : const <String>[];
    final lines = [if (message != null) message, ...history];
    final progress = widget.showTransfers && _profile == FirebaseFirestore.instance.activeProfileId
        ? measuredDriveProgress(_status) : null;
    if (lines.isEmpty && progress == null) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if (lines.isNotEmpty) Text(lines.join('\n'),
          style: TextStyle(fontFamily: 'Segoe UI', fontSize: 14,
            color: WindowsAppearance.foreground(Colors.orangeAccent))),
      ]));
  }
}
