import 'windows/windows_template_reconciliation.dart';
import 'windows/windows_drive_delivery_queue.dart';
import 'windows/windows_runtime_diagnostics.dart';
import 'sync/cloudflare_record_handoff.dart';
import 'windows/windows_live_sync_runtime.dart';
import 'sync/live_sync_protocol.dart';
import 'windows/windows_sync_evidence.dart';
import 'windows/windows_learned_sync_rules.dart';
import 'windows/windows_daily_access_guard.dart';
import 'windows/windows_shared_repair_knowledge.dart';
import 'windows/windows_repair_memory.dart';
import 'windows/windows_school_identity.dart';
import 'windows/windows_person_card_sync.dart';
import 'windows_connect/atomic_bundle_pilot.dart';
import 'windows/windows_atomic_person_card_coordinator.dart';
import 'windows/windows_atomic_financial_coordinator.dart';
import 'windows/windows_payroll_recovery_pilot.dart';
import 'windows/windows_id_card_reviews.dart';
import 'windows/windows_sync_inbox.dart';
import 'sync/sync_latency_statistics.dart';
import 'windows/windows_remote_change_feed.dart';
import 'windows/windows_sync_dependencies.dart';
import 'shared/student_lifecycle_policy.dart';
import 'windows/windows_sheet_recovery.dart';
import 'windows/windows_document_templates.dart';
import 'windows/windows_pdf_generation_policy.dart';
import 'windows_connect/managed_school_session.dart';
import 'shared/school_cloud_engine.dart';
import 'windows/windows_pending_school_sync.dart';
import 'windows/windows_sync_parallel_admission.dart';
import 'platform/platform_config.dart';
import 'windows_connect/central_school_cloud.dart';

import 'dart:async';

import 'windows/windows_sync_schedule.dart';
import 'windows/windows_sync_projection.dart';
import 'windows/windows_sync_pause.dart';
import 'windows_secure_storage.dart';
import 'windows/windows_local_restore_sync.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'shared/school_cloud_state.dart';

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'sync/school_backend_transport.dart';

import 'dart:math';

import 'package:http/http.dart' as http;

import 'windows/windows_backend_bridge.dart';
import 'windows/windows_firebase_sync.dart';
import 'windows/windows_html_shim.dart' as windows_html;
import 'windows_local_firestore.dart';
import 'windows/windows_local_settings.dart';
import 'windows_runtime_flags.dart';
import 'windows/windows_sync_recovery.dart';
import 'windows/windows_sheet_integrity.dart';
import 'windows/windows_sync_comparison.dart';
import 'sync/sync_recovery_policy.dart';
import 'windows/windows_platform_client.dart';

class WindowsSyncEngine with WidgetsBindingObserver {
  WindowsSyncEngine._();

  static final WindowsSyncEngine instance = WindowsSyncEngine._();

  // Read-only transfer diagnostics share the owner's school and quota admission.
  // These responses never acknowledge queued records or Drive delivery.
  String? _transferProfile;
  Map<String, dynamic>? _transferStatus;
  DateTime? _transferReadAfter;
  bool _transferReadBusy = false;
  Timer? _driveDeliveryTimer;
  Future<void> _refreshDriveDeliveries({bool force = false}) async {
    if (!_initialized || isPaused || _resetPaused || !ManagedSchoolSession.enabled ||
        !validSchoolId(_activeSchoolSyncId)) return;
    final school = _activeSchoolSyncId, profile = FirebaseFirestore.instance.activeProfileId;
    try {
      await WindowsDriveDeliveryQueue.poll(school,
        force: force,
        canAdmit: () => _initialized && !isPaused && !_resetPaused &&
            FirebaseFirestore.instance.activeProfileId == profile && _activeSchoolSyncId == school,
        call: (action, body) => ManagedSchoolSession.callForSchool(school, action, body),
        onLocalSettlement: () {
          // Provider settlement can unblock a newer durable same-record edit.
          // Re-enter the existing scheduler, never start a second queue owner.
          if (FirebaseFirestore.instance.activeProfileId != profile ||
              _activeSchoolSyncId != school) return;
          unawaited(refreshDetails().then<void>((_) {
            if (FirebaseFirestore.instance.activeProfileId==profile &&
                _activeSchoolSyncId==school &&
                windowsHasDueForegroundUpload(
                  (details.value['liveQueue'] as List? ?? const [])
                      .whereType<Map>()
                      .map((row) => Map<String, dynamic>.from(row)),
                  school: school,
                  nowMillis: DateTime.now().millisecondsSinceEpoch,
                )) {
              // A newly unblocked original may upload. A historical Drive
              // receipt, Cloudflare-owned ticket or remote status poll cannot
              // resurrect the already completed PC transfer.
              scheduleSoon(localMutation:true,delay:Duration.zero);
            }
          },onError:(Object _,StackTrace __) {}));
        });
      if (FirebaseFirestore.instance.activeProfileId == profile && _activeSchoolSyncId == school) {
        _transferReadAfter = null;
      }
    } catch (_) { /* Receipt work stays durable; no record queue is cleared. */ }
  }
  Future<Map<String, dynamic>> _withDriveHistory(Map<String, dynamic> status, String profile) async {
    final school = FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'];
    if (school is! String || !validSchoolId(school)) return status;
    final history = await WindowsDriveDeliveryQueue.history(school);
    if (FirebaseFirestore.instance.activeProfileId != profile) return status;
    final combined = {for (final row in history) row['id']: row};
    if (_liveRuntime != null && !isPaused && !_resetPaused) {
      try {
        final response = await ManagedSchoolSession.callForSchool(school, 'managed/live/backupHistory', {'liveProtocol':1});
        if (FirebaseFirestore.instance.activeProfileId != profile) return status;
        for (final row in WindowsDriveDeliveryQueue.serverHistory(response, school)) combined[row['id']] = row;
      } catch (_) { /* The durable local receipt list survives a provider outage. */ }
    }
    final rows = combined.values.toList()..sort((a,b)=>(b['acceptedAt'] as num? ?? 0).compareTo(a['acceptedAt'] as num? ?? 0));
    return {...status, 'driveSaveHistory': rows.take(25).toList(), 'driveHistoryLocal': true};
  }
  Future<Map<String, dynamic>?> refreshTransferStatus() async {
    final origin = FirebaseFirestore.instance.activeProfileId;
    if (_transferProfile != origin) {
      _transferProfile = origin;
      _transferStatus = null;
      _transferReadAfter = null;
    }
    if (!ManagedSchoolSession.enabled) return null;
    if (_transferReadBusy || (_transferReadAfter?.isAfter(DateTime.now()) ?? false)) {
      return _transferStatus;
    }
    _transferReadBusy = true;
    _transferReadAfter = DateTime.now().add(const Duration(seconds: 30));
    try {
      final value = await ManagedSchoolSession.call('managed/cloudflare/status', {});
      if (FirebaseFirestore.instance.activeProfileId != origin || _transferProfile != origin) return null;
      _transferStatus = await _withDriveHistory(value, origin);
    } catch (error) {
      if (FirebaseFirestore.instance.activeProfileId != origin || _transferProfile != origin) return null;
      final recovery = windowsSyncRecovery(error);
      if (recovery.kind == SyncFailureKind.quota) {
        _transferReadAfter = DateTime.now().add(recovery.delay(1));
      }
      _transferStatus = await _withDriveHistory({...?_transferStatus, 'unavailable': true}, origin);
    } finally {
      _transferReadBusy = false;
    }
    return _transferStatus;
  }


  static const List<String> _firebaseCollections = <String>[
    'students_directory',
    'school_notices',
    'teachers_directory',
    'school_config',
    'fee_payments',
    'fee_ledger',
    'fee_settings',
    'school_settings',
    'school_calendar',
    'attendance_records',
    'exam_results',
    'teacher_salary',
    'school_expenses',
    'attendance_logs',
    'teacher_attendance',
    'teacher_schedules',
    'student_scan_index',
    'scanner_devices',
    'documents',
    'backups',
    'exams',
    'exam_center_results',
  ];

  static const reconciliationInterval = Duration(hours: 1);
  late final _schedule = WindowsSyncSchedule(
    (delay) => scheduleSoon(delay: delay),
  );
  late final _dispatch = WindowsSyncDispatch(() => unawaited(_automaticSync()));
  DateTime? _lastIntegrityAttempt;
  bool _automaticMutationPending = false;
  bool _stalledDownloadRepairDue = false;
  bool get _hasAutomaticWork =>
      (details.value['liveQueue'] as List? ?? const []).any((raw) {
        if (raw is! Map || raw['schoolId'] != _activeSchoolSyncId) return false;
        if (_activeProfileId.startsWith('central_') &&
            raw['_queueCollection'] == '_windows_google_outbox')
          return false;
        if (raw['_queueCollection'] == '_windows_recycle_requests')
          return raw['state'] == 'pending' || raw['state'] == 'retry';
        if (raw['_queueCollection'] == '_windows_document_outbox' &&
            raw['syncState']=='Pending') return true;
        return {'pending', 'retry'}.contains(raw['syncState'] ?? 'pending');
      });
  bool get _hasDueAutomaticWork {
    final now = DateTime.now();
    return (details.value['liveQueue'] as List? ?? const []).any((raw) {
      if (raw is! Map || raw['schoolId'] != _activeSchoolSyncId) return false;
      if (_activeProfileId.startsWith('central_') &&
          raw['_queueCollection'] == '_windows_google_outbox') {
        return false;
      }
      final row = Map<String, dynamic>.from(raw);
      if (row['_queueCollection'] == '_windows_recycle_requests') {
        return row['state'] == 'pending' ||
            (row['state'] == 'retry' && pendingRecordBackoffDue(row, now));
      }
      if (row['_queueCollection'] == '_windows_document_outbox' &&
          row['syncState'] == 'Pending') {
        return true;
      }
      final state = row['syncState'] ?? 'pending';
      if (state == 'pending') return true;
      if (state == 'retry') return pendingRecordBackoffDue(row, now);
      return false;
    });
  }
  bool get _automaticDue => automaticWindowsSyncDue(
    now: DateTime.now(),
    lastAttempt: _lastIntegrityAttempt,
    localMutation: _automaticMutationPending,
    pendingWork:
        _hasAutomaticWork ||
        _remoteCollections.isNotEmpty ||
        _remoteRecordIds.isNotEmpty ||
        _remoteResetPending ||
        (_liveRuntime?.pendingWork??false) ||
        _pendingIdInputs.isNotEmpty ||
        _stalledDownloadRepairDue ||
        (lastError != null &&
            recoveryDecision?.retry == true &&
            _failures <= 5),
  );
  Future<void> _automaticSync() async {
    if (_automaticDue) await syncNow();
  }

  final _layoutChecks = <String,DateTime>{};
  bool _checkingLayouts = false;

  // Reuse the authenticated point read already made by the Templates page.
  // Never claim delivery until a later read sees the selected layout.
  Future<bool> recoverObservedLayouts(String schoolId, String profileId,
      Map<String,dynamic> proof) async {
    if (schoolId!=_activeSchoolSyncId || profileId!=_activeProfileId ||
        _syncing || _checkingLayouts) return false;
    return _recoverMissingLayouts(observed:proof);
  }

  Future<bool> _recoverMissingLayouts({Map<String,dynamic>? observed}) async {
    final school = _activeSchoolSyncId, profile = _activeProfileId;
    bool allowed() => automaticScheduleExpected && _activating == 0 &&
        profile.startsWith('central_') && _activeProfileId == profile &&
        _activeSchoolSyncId == school && !WindowsDailyAccessGuard.blockedFor(school) &&
        !(_quotaRetryAt?.isAfter(DateTime.now()) ?? false) &&
        !(_nextRetry?.isAfter(DateTime.now()) ?? false);
    if (_checkingLayouts || !allowed() ||
        observed==null && (_layoutChecks[school]?.isAfter(DateTime.now()) ?? false)) return false;
    _checkingLayouts = true;
    _layoutChecks[school] = DateTime.now().add(const Duration(minutes: 5));
    try {
      final queued = await reconcileMissingLayouts(
        school: school, profile: profile, allowed: allowed,
        read: () async => observed ?? await ManagedSchoolSession.callForSchool(school,'managed/records',{
          'operation':'read','collection':'school_settings','id':'document_templates',
          'syncProtocol':2,'liveProtocol':1,
        }),
      );
      if (queued && allowed()) scheduleSoon(localMutation:true);
      return queued;
    } catch (_) {
      // No ACK from a failed probe. Preserve local state and retry on the watchdog.
      _layoutChecks[school] = DateTime.now().add(const Duration(minutes: 1));
      return false;
    } finally {
      _checkingLayouts = false;
    }
  }

  bool _recoveringPendingDispatch = false;
  // A dispatch can be consumed while profile activation owns the serial lane.
  // Re-observe durable local work on the existing watchdog; never reset retries,
  // user pause, quota limits, operation IDs or cloud acknowledgement state.
  Future<void> _recoverPendingDispatch() async {
    if (!automaticScheduleExpected || _syncing || _activating > 0 ||
        _recoveringPendingDispatch || _dispatch.running) return;
    _recoveringPendingDispatch = true;
    final profile = _activeProfileId, school = _activeSchoolSyncId;
    try {
      await refreshDetails();
      if (!automaticScheduleExpected || _syncing || _activating > 0 ||
          _activeProfileId != profile || _activeSchoolSyncId != school ||
          FirebaseFirestore.instance.activeProfileId != profile) return;
      unawaited(_recoverMissingLayouts());
      if (profile.startsWith('central_') &&
          (details.value['liveQueue'] as List? ?? const []).any((row) =>
            row is Map && row['_queueCollection']=='_windows_document_outbox' &&
            row['schoolId']==school && row['id'] is String &&
            WindowsBackendBridge.documentSelfRepairDue(profile,row['id'],row))) {
        _remoteCollections.add('documents');
        scheduleSoon();
      } else if (_hasAutomaticWork) scheduleSoon();
      else if(await WindowsPayrollRecoveryPilot.hasDue(school))scheduleSoon(localMutation:true);
    } catch (_) {
      // A local storage transition is retried on the next existing tick.
    } finally {
      _recoveringPendingDispatch = false;
    }
  }

  // The automatic owner checks local durable evidence. It cannot ACK or
  // discard anything; only a subsequent cloud read + local readback can heal.
  DateTime? _repairHealthAt;
  bool? _repairHealthOk;
  String? _repairHealthProfile, _repairHealthSchool;

  /// Health of the actual local repair owner, not proof of every remote lane.
  bool? repairHealthFor(String profile, String school) {
    if (school.isEmpty || profile != _activeProfileId || school != _activeSchoolSyncId ||
        FirebaseFirestore.instance.activeProfileId != profile) return null;
    if (!_initialized || _resetPaused) return false;
    if (isPaused || !automaticScheduleExpected) return null;
    if (_changeTimer?.isActive != true || !automaticScheduleRunning) return false;
    final checked = _repairHealthAt;
    if (checked == null || _repairHealthProfile != profile || _repairHealthSchool != school) return null;
    final age = DateTime.now().difference(checked);
    if (age.isNegative || age > const Duration(seconds: 95)) return null;
    return _repairHealthOk;
  }

  void _recordRepairHealth(String profile, String school, bool ok) {
    if (!automaticScheduleExpected || _activeProfileId != profile || _activeSchoolSyncId != school ||
        FirebaseFirestore.instance.activeProfileId != profile) return;
    _repairHealthAt = DateTime.now();
    _repairHealthProfile = profile;
    _repairHealthSchool = school;
    _repairHealthOk = ok;
  }

  Future<void> _scheduleStalledDownloadRepair() async {
    if (!automaticScheduleExpected || _syncing || _activating > 0) return;
    final db = FirebaseFirestore.instance;
    final profile = _activeProfileId, school = _activeSchoolSyncId;
    try {
      final rows = await db.collection('_windows_sync_downloads').get();
      if (!automaticScheduleExpected ||
          _activeProfileId != profile || _activeSchoolSyncId != school ||
          db.activeProfileId != profile) return;
      final due = windowsStalledDownloadRepairTargets(
        schoolId: school,
        downloads: [for (final row in rows.docs) row.data()],
        allowedCollections: _firebaseCollections.toSet(),
        nowMillis: DateTime.now().millisecondsSinceEpoch,
      );
      _stalledDownloadRepairDue = due.isNotEmpty;
      if (due.isNotEmpty) {
        scheduleSoon(delay: const Duration(milliseconds: 350));
      }
      _recordRepairHealth(profile, school, true);
    } catch (_) {
      _recordRepairHealth(profile, school, false);
      // Read-only diagnosis can fail during a local storage transition.
      // Never clear or manufacture a download checkpoint on diagnostic failure.
    }
  }

  bool _initialized = false;
  final _pause = WindowsSyncPause();
  String? _pauseDeviceId;
  Future<String> _localPauseDeviceId() async {
    if (_pauseDeviceId != null) return _pauseDeviceId!;
    const store = WindowsSecureStorage();
    const key = 'vidya_saarthi_sync_pause_device_v1';
    var id = await store.read(key: key);
    if (id == null || id.isEmpty) {
      final random = Random.secure();
      id = base64Url.encode(List<int>.generate(24, (_) => random.nextInt(256)));
      await store.write(key: key, value: id);
    }
    return _pauseDeviceId = id;
  }

  Timer? _pauseTimer;
  Future<void> _pauseWrite = Future<void>.value();
  int _pauseGeneration = 0;
  bool get isPaused => _pause.isPaused;
  DateTime? get pausedUntil => _pause.pausedUntil;

  void _armPauseExpiry() {
    _pauseTimer?.cancel();
    final expiry = pausedUntil;
    if (expiry == null) return;
    _pauseTimer = Timer(expiry.difference(DateTime.now()), () {
      if (isPaused) {
        _armPauseExpiry();
        return;
      }
      unawaited(WindowsRuntimeDiagnostics.background('sync.details_refresh',refreshDetails));
      scheduleSoon();
    });
  }

  Future<void> pauseSync(Duration duration) async {
    final ref = FirebaseFirestore.instance
        .collection('_windows_sync_status')
        .doc('pause');
    final saved = _pause.pause(duration);
    state.value = SchoolCloudState.syncPending;
    details.value = {
      ...details.value,
      'isPaused': true,
      'displayState': 'paused',
    };
    _remoteFeed.stop();
    _closeLiveRuntime();
    _protocolVerifiedAt=null;
    _pauseGeneration++;
    _dispatch.cancel();
    _rerunRequested = false;
    _armPauseExpiry();
    // Gate admission synchronously before awaiting durable persistence.
    final write = _pauseWrite.catchError((Object _) {}).then((_) async {
      saved['deviceId'] = await _localPauseDeviceId();
      await ref.set(saved);
    });
    _pauseWrite = write;
    await write;
    await refreshDetails();
  }

  void _admitBatch() {
    // Check on every batch boundary too: a 24-hour proof can expire while a
    // background cycle is running. Never admit the next financial/file write
    // after the deadline. Original pending operations stay untouched.
    if (isPaused || WindowsDailyAccessGuard.blockedFor(_activeSchoolSyncId))
      throw const _SyncAdmissionPaused();
  }

  bool _syncing = false;
  bool _checkingCloud = false;
  bool get isCheckingCloud => _syncing && _checkingCloud;
  void _setCheckingCloud(bool value) {
    _checkingCloud = value;
    // Read-only Cloudflare/Google status checks must not overwrite the
    // durable foreground queue projection (especially after edge ACK).
    details.value = windowsCloudCheckSnapshot(
      details.value, checkingCloud: isCheckingCloud,
    );
  }

  bool _resetPaused = false;
  int _activating = 0;
  bool _syncBlocked = false;
  DateTime? _lastMonitorReport;
  String? _lastMonitorProfile;

  DateTime? lastSuccessfulSync;
  DateTime? lastVerifiedCheckpoint;
  SyncRecoveryDecision? recoveryDecision;
  bool automaticSyncEnabled = true;
  int autoSyncIntervalMinutes = 0;
  static const autoSyncIntervals = [0, 5, 30, 60];
  final recoveryHistory = <Map<String, dynamic>>[];
  final repairMemory = WindowsRepairMemory();
  final learnedSyncRules = WindowsLearnedSyncRules();
  final verifiedTransferTiming = VerifiedSyncTiming();
  Timer? _historyExpiryTimer;
  void _pruneRepairHistory(){
    final now=DateTime.now().millisecondsSinceEpoch;
    final count=repairMemory.entries.length;
    repairMemory.pruneResolved(now);
    _activity.removeWhere((e)=>!recentRepairEvent(e,now));
    final recent=recentRepairHistory(recoveryHistory,now);
    final changed=recent.length!=recoveryHistory.length||count!=repairMemory.entries.length;
    recoveryHistory..clear()..addAll(recent);
    if(changed)unawaited(_persistRepairHistory(FirebaseFirestore.instance.activeProfileId));
  }
  Future<void> _repairPersistTail = Future<void>.value();
  DateTime? get nextRetryAt => _nextRetry;
  DateTime? get providerQuotaRetryAt => _quotaRetryAt;
  bool get isSyncing => _syncing;
  String? _protocolIdentity;
  DateTime? _protocolVerifiedAt;
  bool _recordDeltasSupported = false;
  bool _sheetAuditSupported = false;
  bool _deltaBatchSupported = false;
  bool _monitorHandoffSupported = false;
  bool _changeHeadsSupported = false, _checkingHeads = false;
  final _remoteCollections = <String>{};
  final _remoteRecordIds = <String, Set<String>>{};
  bool _lastManagedApplyVerified = true;
  final _changeWatch = WindowsCloudChangeWatch();
  Timer? _changeTimer;
  bool _changeFeedSupported = false;
  WindowsLiveSyncRuntime? _liveRuntime;
  String? _liveRuntimeScope;
  void _closeLiveRuntime() {
    _liveRuntime?.close(); _liveRuntime=null; _liveRuntimeScope=null;
  }
  Future<void> _configureLiveRuntime(Map<String,dynamic> health, Map<String,dynamic> central) async {
    final collections=health['liveSyncCollections'];
    if(health['brokerLiveSyncVersion']!=1 || collections is! List ||
        collections.isEmpty || collections.any((c)=>!liveSyncCollections.contains(c))) {
      _closeLiveRuntime();return;
    }
    final profile=_activeProfileId,school=_activeSchoolSyncId;
    final scope=jsonEncode([profile,school]);
    if(_liveRuntimeScope==scope && _liveRuntime!=null)return;
    _closeLiveRuntime();
    final device=await ManagedDeviceCredentials.identity(
      accountUid:central['uid'].toString(),endpoint:central['endpoint'].toString());
    if(_activeProfileId!=profile || _activeSchoolSyncId!=school || isPaused)return;
    _liveRuntimeScope=scope;
    _liveRuntime=WindowsLiveSyncRuntime(school:school,profile:profile,deviceId:device,
      store:WindowsLiveRuntimeLocalStore(FirebaseFirestore.instance,school,profile),
      currentSchool:()=>_activeSchoolSyncId,currentProfile:()=>_activeProfileId,
      canRun:()=>!isPaused&&!_resetPaused,
      call:(action,body)=>ManagedSchoolSession.callForSchool(school,action,body),
      onWork:(){if(automaticScheduleExpected){if(_syncing)_rerunRequested=true;scheduleSoon();}},
      reconcileBundle:(entries) async {
        final active=_liveRuntime;
        if(active==null || _activeProfileId!=profile ||
            _activeSchoolSyncId!=school || isPaused)return false;
        final store=active.store;
        if(store is! WindowsLiveRuntimeLocalStore)return false;
        return store.reconcileBundle(entries,
          (action,body)=>ManagedSchoolSession.callForSchool(school,action,body));
      },
      reconcile:(targets)async {
        final generation=_remoteChangeGeneration;
        await _pullManagedChanges(schoolOverride:school,verifyInventory:false,
          selectedCollections:targets.keys.toSet(),targetRecordIds:targets,
          // Point reads remain exact when a verified baseline is available.
          // A fallback collection read must fetch actual records, rather than
          // treating an unchanged manifest as proof of local business apply.
          batchReader:(group)=>WindowsFirebaseRemote.readManagedBatch(
            school,{for(final name in group.keys)name:''}));
        // The same verified point download also satisfies an older ordinary
        // feed hint. Preserve hints that arrived during the read.
        if(_lastManagedApplyVerified && generation==_remoteChangeGeneration) {
          for(final entry in targets.entries) {
            _remoteRecordIds[entry.key]?.removeAll(entry.value);
            if(_remoteRecordIds[entry.key]?.isEmpty??false)_remoteRecordIds.remove(entry.key);
          }
        }
        return _lastManagedApplyVerified;
      },recoverSnapshot:(selected)async {
        await _pullManagedChanges(schoolOverride:school,verifyInventory:false,
          selectedCollections:selected,batchReader:(group)=>WindowsFirebaseRemote.readManagedBatch(
            school,{for(final name in group.keys)name:''}));
        return _lastManagedApplyVerified;
      });
  }
  int _remoteChangeGeneration = 0;
  bool _remoteResetPending = false;
  final _pendingIdInputs = <String, Set<String>>{};

  void _noteIdInput(String collection, String id) {
    if (WindowsSyncDependencies.relevant(collection, id)) {
      (_pendingIdInputs[collection] ??= <String>{}).add(id);
    }
  }

  late final _remoteFeed = WindowsRemoteChangeFeed(
    allowedCollections: _firebaseCollections
        .where((c) => c != 'backups')
        .toSet(),
    read: (school, cursor) => ManagedSchoolSession.callForSchool(
      school,
      'managed/events',
      {'changeFeedReplayVersion': 1, if (cursor != null) 'cursor': cursor},
    ),
    loadCursor: (school) => WindowsSyncInbox.cursor(_activeProfileId, school),
    persistEvent: (school, event) =>
        WindowsSyncInbox.receive(_activeProfileId, school, event),
    onRecords: (records) {
      if (!automaticScheduleExpected) return;
      if(records.keys.any(liveSyncCollections.contains))_liveRuntime?.hint();
      _remoteChangeGeneration++;
      for (final entry in records.entries) {
        if (!_remoteCollections.contains(entry.key))
          (_remoteRecordIds[entry.key] ??= <String>{}).addAll(entry.value);
      }
      if (_syncing) _rerunRequested = true;
      scheduleSoon();
    },
    onReset: () {
      if (!automaticScheduleExpected) return;
      _liveRuntime?.reconnect();
      _remoteChangeGeneration++;
      _remoteResetPending = true;
      // Heads may be cached for five seconds on another broker. One bounded
      // catch-up after that window prevents a reset from hiding recent writes.
      _changeWatch.reset(
        notBefore: DateTime.now().add(const Duration(seconds: 6)),
      );
      final resetProfile = _activeProfileId;
      Timer(const Duration(seconds: 6), () {
        if (_activeProfileId == resetProfile)
          unawaited(_discoverManagedChanges());
      });
      if (_syncing) _rerunRequested = true;
      scheduleSoon();
    },
    onHint: (collections) {
      if (!automaticScheduleExpected) return;
      if(collections.any(liveSyncCollections.contains))_liveRuntime?.hint();
      _remoteChangeGeneration++;
      _remoteCollections.addAll(collections);
      for (final collection in collections) _remoteRecordIds.remove(collection);
      if (_syncing) _rerunRequested = true;
      scheduleSoon();
    },
    onVerified: () {
      if(_networkUnavailableSchool==_activeSchoolSyncId)_liveRuntime?.reconnect();
      unawaited(_resumeNetworkPending());
    },
    onError: (error) {
      if ({
        SyncFailureKind.networkPath,
        SyncFailureKind.timeout,
      }.contains(windowsSyncRecovery(error).kind))
        _networkUnavailableSchool = _activeSchoolSyncId;
      _recordActivity({
        'stage': 'changeFeedUnavailable',
        'schoolId': _activeSchoolSyncId,
        'at': DateTime.now().millisecondsSinceEpoch,
        'failureCategory': windowsSyncRecovery(error).kind.name,
      });
    },
  );

  String? _networkUnavailableSchool;
  String? _lastNetworkResumeSchool;
  DateTime? _lastNetworkResumeAt;
  bool _resumingNetwork = false;
  Future<void> _resumeNetworkPending() async {
    if (!verifiedReconnectRecoveryDue(
          activeSchool: _activeSchoolSyncId,
          failedSchool: _networkUnavailableSchool,
          now: DateTime.now(),
          lastRecoveredAt: _lastNetworkResumeAt,
          lastRecoveredSchool: _lastNetworkResumeSchool,
        ) ||
        _resumingNetwork ||
        !automaticScheduleExpected ||
        _syncing ||
        _activating > 0 ||
        (_quotaRetryAt?.isAfter(DateTime.now()) ?? false))
      return;
    _resumingNetwork = true;
    final db = FirebaseFirestore.instance,
        profile = _activeProfileId,
        school = _activeSchoolSyncId;
    try {
      var count = 0;
      final rows = await db.collection('_windows_firebase_outbox').get();
      for (final row in rows.docs) {
        if (!automaticScheduleExpected ||
            _activeProfileId != profile ||
            db.activeProfileId != profile)
          return;
        final item = row.data();
        if (item['schoolId'] != school || !networkRecoveryCandidate(item))
          continue;
        if (await db.recordOutboxFailure(
          row.reference,
          item,
          state: 'retry',
          failureCategory: item['failureCategory'] as String,
          retryCount: 0,
          retryAtMillis: DateTime.now().millisecondsSinceEpoch,
          error:
              'Verified school connection restored; original request retained.',
        ))
          count++;
      }
      count += await WindowsBackendBridge.resumeNetworkDocuments(
        profile,
        school,
      );
      if (_activeProfileId != profile || db.activeProfileId != profile) return;
      _networkUnavailableSchool = null;
      if (count == 0) return;
      _lastNetworkResumeAt = DateTime.now();
      _lastNetworkResumeSchool = school;
      _nextRetry = null;
      _failures = 0;
      if (recoveryDecision?.kind == SyncFailureKind.networkPath ||
          recoveryDecision?.kind == SyncFailureKind.timeout ||
          recoveryDecision?.kind == SyncFailureKind.server) {
        recoveryDecision = null;
        lastError = null; // Verified reconnect cleared the transport error, not the outbox.
      }
      await refreshDetails();
      scheduleSoon(localMutation: true);
    } catch (error) {
      _recordActivity({
        'stage': 'networkRecoveryDeferred',
        'schoolId': school,
        'at': DateTime.now().millisecondsSinceEpoch,
        'failureCategory': windowsSyncRecovery(error).kind.name,
      });
    } finally {
      _resumingNetwork = false;
    }
  }

  Future<void> repairRecoverableItems() async {
    await _autoRepairRecoverableAttention(_activeProfileId, _activeSchoolSyncId, force: true);
  }

  /// Automatically reopens `needsAttention` items caused by transient server 5xx,
  /// timeout, or network failures once protocol health (`2/2`) is verified again.
  Future<void> _autoRepairRecoverableAttention(
    String origin,
    String school, {
    bool force = false,
  }) async {
    if (school.isEmpty || _activeProfileId != origin) return;
    if (!force &&
        !verifiedReconnectRecoveryDue(
          activeSchool: school,
          failedSchool: school,
          now: DateTime.now(),
          lastRecoveredAt: _lastNetworkResumeAt,
          lastRecoveredSchool: _lastNetworkResumeSchool,
        )) {
      return;
    }
    final db = FirebaseFirestore.instance;
    if (db.activeProfileId != origin) return;
    final rows = await db.collection('_windows_firebase_outbox').get();
    var reopened = 0;
    final nowMillis = DateTime.now().millisecondsSinceEpoch;
    for (final row in rows.docs) {
      if (_activeProfileId != origin || db.activeProfileId != origin) return;
      final item = row.data();
      final isStaleMediaValidation =
          item['syncState'] == 'needsAttention' &&
          item['failureCode'] == 'validation' &&
          jsonEncode(item['wireData'] ?? item['fieldPatch'] ?? const {})
              .toLowerCase()
              .contains('base64');
      if (item['schoolId'] != school ||
          (!serverRecoveryCandidate(item) && !isStaleMediaValidation)) {
        continue;
      }
      if (item['failureCode'] == 'FIELD_DELTA_UNAVAILABLE' &&
          !WindowsFirebaseRemote.recordFieldPatchSupported) {
        continue;
      }
      if (await db.recordOutboxFailure(
        row.reference,
        item,
        state: 'retry',
        failureCategory: (item['failureCategory'] as String?) ?? 'server',
        retryCount: 0,
        retryAtMillis: nowMillis,
        error: 'Self-Repair verified school server recovery; retrying original operation.',
      )) {
        reopened++;
      }
    }
    if (reopened == 0) return;
    _lastNetworkResumeAt = DateTime.now();
    _lastNetworkResumeSchool = school;
    _networkUnavailableSchool = null;
    _nextRetry = null;
    _failures = 0;
    if (recoveryDecision?.kind == SyncFailureKind.networkPath ||
        recoveryDecision?.kind == SyncFailureKind.timeout ||
        recoveryDecision?.kind == SyncFailureKind.server) {
      recoveryDecision = null;
      lastError = null;
    }
    _recordActivity({
      'stage': 'selfRepairReopened',
      'schoolId': school,
      'count': reopened,
      'at': nowMillis,
    });
    await refreshDetails();
  }

  // Read-only discovery stays out of the queue/retry owner. Hints never ACK
  // uploads or advance local manifests; only verified record apply does that.
  Future<void> _discoverManagedChanges() async {
    if (!automaticScheduleExpected) {
      _remoteFeed.stop();
      return;
    }
    if (_changeFeedSupported) {
      _remoteFeed.start(
        jsonEncode([_activeProfileId, _activeSchoolSyncId]),
        _activeSchoolSyncId,
      );
      // Healthy server notifications already report remote changes. Keep heads
      // polling only as a fallback; normal reconciliation remains hourly.
      if (autoSyncIntervalMinutes == 0 &&
          _remoteFeed.isHealthy && _changeWatch.hasVerifiedDiscovery) return;
    }
    if (!automaticScheduleExpected ||
        _syncing ||
        _activating > 0 ||
        !_changeHeadsSupported ||
        _checkingHeads ||
        !_changeWatch.due(DateTime.now()) ||
        (_quotaRetryAt?.isAfter(DateTime.now()) ?? false) ||
        (recoveryDecision != null &&
            !recoveryDecision!.retry &&
            !recoveryDecision!.independentRecords))
      return;
    _checkingHeads = true;
    final db = FirebaseFirestore.instance,
        origin = _activeProfileId,
        school = _activeSchoolSyncId;
    final watch = Stopwatch()..start();
    final discoveryGeneration = _remoteChangeGeneration;
    try {
      final revisions = <String, String>{};
      for (final col in _firebaseCollections.where((c) => c != 'backups')) {
        final manifest =
            (await db
                    .collection('_windows_sync_manifest')
                    .doc(_manifestId('managed', col))
                    .get())
                .data();
        revisions[col] = manifest?['revision']?.toString() ?? '';
      }
      final heads = await WindowsFirebaseRemote.readManagedHeads(
        school,
        revisions,
      );
      if (origin != _activeProfileId ||
          db.activeProfileId != origin ||
          school != _activeSchoolSyncId)
        return;
      // A listener reset/change during this request may post-date a cached
      // head response. Keep one catch-up pending instead of trusting that read.
      if (discoveryGeneration == _remoteChangeGeneration) {
        _changeWatch.succeeded(
          DateTime.now(),
          interval: Duration(minutes: autoSyncIntervalMinutes == 0 ? 60 : autoSyncIntervalMinutes),
        );
      } else {
        _changeWatch.reset(
          notBefore: DateTime.now().add(const Duration(seconds: 6)),
        );
      }
      metrics['changeHeadRequests'] = (metrics['changeHeadRequests'] ?? 0) + 1;
      _sample('changeDiscoveryMicros', watch.elapsedMicroseconds);
      if (_networkUnavailableSchool == school && !isPaused) {
        unawaited(_resumeNetworkPending());
      }
      _remoteCollections.addAll(changedWindowsCollections(revisions, heads));
      if (_remoteCollections.isNotEmpty) scheduleSoon();
    } catch (error) {
      if (origin != _activeProfileId || school != _activeSchoolSyncId) return;
      _changeWatch.failed(DateTime.now());
      // A failed hint is Unknown, never a successful checkpoint. Expose a
      // bounded diagnostic without altering upload attempts or operation IDs.
      _recordActivity({
        'stage': 'changeDiscoveryFailed',
        'schoolId': school,
        'at': DateTime.now().millisecondsSinceEpoch,
        'failureCategory': windowsSyncRecovery(error).kind.name,
        'retryAt': _changeWatch.nextCheck!.millisecondsSinceEpoch,
      });
    } finally {
      _checkingHeads = false;
    }
  }

  final metrics = <String, int>{
    'recordReadRequests': 0,
    'recordWriteRequests': 0,
    'storageChecks': 0,
    'reconciliationMicros': 0,
  };
  final details = ValueNotifier<Map<String, dynamic>>({});
  final _activity = <Map<String, dynamic>>[];
  void _recordActivity(Map<String, dynamic> event) {
    final school =
        FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'];
    if (event['schoolId'] != school) return;
    event = {...event, 'appVersion': WindowsPlatformClient.version, if (event['at'] is! int) 'at': DateTime.now().millisecondsSinceEpoch};
    final learnedChanged = school is String && learnedSyncRules.observe(event,school);
    if(event['stage']=='verified'||event['stage']=='downloadVerified')verifiedTransferTiming.verified();
    final remembered = school is String && repairMemory.observe(event, school, DateTime.now().millisecondsSinceEpoch);
    var historyChanged = false;
    if (event['stage'] == 'verified' &&
        event['queueCollection'] == '_windows_firebase_outbox' &&
        event['collection'] is String &&
        event['documentId'] is String) {
      _noteIdInput(
        event['collection'] as String,
        event['documentId'] as String,
      );
    }
    if (event['stage'] == 'retry' && event['retryAt'] is int) {
      _nextRetry = DateTime.fromMillisecondsSinceEpoch(event['retryAt'] as int);
      if (event['failureCategory'] == 'quota') _quotaRetryAt = _nextRetry;
    }
    if (event['stage'] == 'repairDiagnosed' ||
        event['stage'] == 'duplicateReconciled' ||
        event['stage'] == 'automaticRepair' ||
        (event['stage'] == 'verified' &&
            _activity.any(
              (previous) =>
                  previous['stage'] == 'automaticRepair' &&
                  previous['operationId'] == event['operationId'],
            ))) {
      if (recoveryHistory.length >= 100) recoveryHistory.removeAt(0);
      recoveryHistory.add({
        'atUtc': DateTime.now().toUtc().toIso8601String(),
        'category': event['failureCategory'] ?? 'recoverable',
        'outcome': event['stage'] == 'repairDiagnosed'
            ? event['outcome']
            : event['stage'] == 'duplicateReconciled'
            ? 'duplicate_reconciled'
            : event['stage'] == 'verified'
            ? 'repaired_and_verified'
            : 'safe_retry_reopened',
        if (event['stage'] == 'duplicateReconciled') 'attempt': 1,
        for (final key in ['collection','documentId','operationId'])
          if (event[key] is String) key: event[key],
      });
      historyChanged = true;
    }
    if (remembered || historyChanged || learnedChanged) unawaited(
      _persistRepairHistory(FirebaseFirestore.instance.activeProfileId));
    if (_activity.length >= 100) _activity.removeAt(0);
    _activity.add(Map<String, dynamic>.from(event));
    if(event['stage']=='cloudflareAccepted') {
      final elapsed=event['elapsedMicros'];
      if(elapsed is int && elapsed>=0) {
        metrics['lastCloudflareHandoffMicros']=elapsed;
        _sample('cloudflareHandoffMicros',elapsed);
      }
      // Recompute device queue after each committed handoff, not after the
      // unrelated end of a reconciliation or Drive backup cycle.
      unawaited(refreshDetails().catchError((Object _) {}));
    }
    details.value = {
      ...details.value,
      'activity': [for (final row in _activity) Map<String, dynamic>.from(row)],
      'repairMemory': repairMemory.entries,
      'permanentRepairPatternCount': repairMemory.patterns.length,
      'learnedRuleCount':learnedSyncRules.rules.length,
    };
  }

  Future<void> _persistRepairHistory(String origin) {
    final school = FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'];
    _repairPersistTail = _repairPersistTail.then((_) async {
      try {
        if (school is! String || FirebaseFirestore.instance.activeProfileId != origin ||
            FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] != school) return;
        await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
          () => FirebaseFirestore.instance.collection('_windows_sync_status').doc('recovery').set({
            'events': recentRepairHistory(recoveryHistory,DateTime.now().millisecondsSinceEpoch),
            'learnedRules':learnedSyncRules.snapshot(school),
            'repairMemory': repairMemory.snapshot(school),
          }),
        );
      } catch (_) { /* Evidence failure never removes or ACKs queued data. */ }
    });
    return _repairPersistTail;
  }

  static Duration retryDelayForFailure(
    int failures, {
    bool quotaLimited = false,
  }) {
    final exponent = (failures - 1).clamp(0, 6).toInt();
    return Duration(
      seconds: ((quotaLimited ? 60 : 5) * (1 << exponent))
          .clamp(5, quotaLimited ? 900 : 300)
          .toInt(),
    );
  }

  int _failures = 0;
  DateTime? _nextRetry, _lastPull, _quotaRetryAt;
  final _samples = <String, List<int>>{};
  Future<T> _measure<T>(String stage, Future<T> Function() work) async {
    final timer = Stopwatch()..start();
    var completed = false;
    try { final result = await work(); completed = true; return result; }
    finally { _sample('$stage${completed ? 'Micros' : 'FailureMicros'}', timer.elapsedMicroseconds); }
  }
  void _sample(String name, int value) {
    final values = _samples.putIfAbsent(name, () => <int>[]);
    if (values.length >= 256) values.removeAt(0);
    values.add(value);
  }

  Map<String, dynamic> get performanceSummary => {
    for (final entry in _samples.entries)
      entry.key: syncLatencyQuantiles(entry.value),
  };
  void recordLocalSave(String entity, int micros) {
    metrics['${entity}SaveMicros'] = micros;
    _sample('${entity}SaveMicros', micros);
    _recordActivity({
      'stage': 'localSave',
      'at': DateTime.now().millisecondsSinceEpoch,
      'schoolId':
          FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'],
      'entity': entity,
      'elapsedMicros': micros,
      'isRetryable': false,
    });
  }

  bool _hasExactCloudflareHandoff(Map<String,dynamic> row, String school) =>
        row['syncState']=='cloudAccepted' &&
        row['schoolId']==school &&
        row['operationId'] is String &&
        RegExp(r'^[A-Za-z0-9_-]{16,100}$').hasMatch(row['operationId']) &&
        row['cloudTicketId'] is String &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(row['cloudTicketId']) &&
        (row['cloudTicketLane']=='records' &&
         (eligibleForRecordHandoff(row,school,edgeDeliverySupported:true) ||
          eligibleForStagedDelete(row,school,edgeDeliverySupported:true)) &&
         exactStagedRecordTicket(row,school)==row['cloudTicketId'] ||
         // Original photo identity was revalidated by the serialized SQLite
         // owner before the original record outbox became cloudAccepted.
         row['cloudTicketLane']=='file-${row['cloudTicketId']}' &&
         {'students_directory','teachers_directory'}.contains(row['collection']) &&
         row['cloudMediaSourceHash'] is String &&
         RegExp(r'^[a-f0-9]{64}$').hasMatch(row['cloudMediaSourceHash']) &&
         row['cloudMediaFileSha256'] is String &&
         RegExp(r'^[a-f0-9]{64}$').hasMatch(row['cloudMediaFileSha256']) &&
         row['cloudTicketId']==sha256.convert(utf8.encode(jsonEncode([
           school,sha256.convert(utf8.encode(jsonEncode([
             school,row['collection'],row['documentId'],row['operationId'],
             row['cloudMediaFileSha256'],
           ]))).toString(),
         ]))).toString());

  bool _hasExactCloudflareDocumentHandoff(
    Map<String,dynamic> row, String school, {required String queueId}) {
    // The document queue normally omits collection/documentId: its durable
    // reference ID is the immutable file ticket owner. Compare the complete
    // original ticket, not merely a 64-character hash-shaped string.
    return acceptedCloudflareTicketBinding(row,school,queueId:queueId)!=null;
  }

  Future<void> refreshDetails() async {
    _pruneRepairHistory();
    final db = FirebaseFirestore.instance,
        origin = FirebaseFirestore.instance.activeProfileId;
    final school = db.activeProfileIdentity['schoolSyncId'];
    final general = await db.collection('_windows_firebase_outbox').get();
    final documents = await db.collection('_windows_document_outbox').get();
    final legacy = await db.collection('_windows_google_outbox').get();
    final receipts = await db.collection('_windows_sync_receipts').get();
    final backup = await db
        .collection('_windows_sync_status')
        .doc('backup')
        .get();
    final downloads = await db.collection('_windows_sync_downloads').get();
    final providerPressure = (await db.collection('_windows_sync_status').doc('provider-pressure').get()).data();
    final downloadCheckpoint =
        (await db
                .collection('_windows_sync_status')
                .doc('record-download')
                .get())
            .data();
    final binary =
        (await db.collection('_windows_binary_status').doc('current').get())
            .data();
    final batchHealth = (await db.collection('_windows_sync_status')
        .doc('managed-batch-window').get()).data();
    final sheetIntegrity = (await db.collection('_windows_sync_status')
        .doc('sheet-integrity').get()).data();
    final restoreInventory = await db
        .collection('_windows_recycle_requests')
        .get();
    final restores = restoreInventory.docs
        .where(
          (d) =>
              d.data()['localRestore'] == true &&
              d.data()['schoolId'] ==
                  db.activeProfileIdentity['schoolSyncId'] &&
              d.data()['state'] != 'verified',
        )
        .toList();
    if (db.activeProfileId != origin ||
        db.activeProfileIdentity['schoolSyncId'] != school) return;
    // A stage-owned operation remains physically in its exact local outbox
    // until the broker returns a canonical Drive revision. It is no longer
    // an outgoing device upload; show it in the separate Drive delivery
    // journal, never as a second upload or fake foreground spinner.
    final cloudOwned=general.docs.where(
      (d)=>_hasExactCloudflareHandoff(d.data(), _activeSchoolSyncId)).toList();
    final foregroundRecords=general.docs.where(
      (d)=>!_hasExactCloudflareHandoff(d.data(), _activeSchoolSyncId)).toList();
    // R2 file bytes and the immutable original document generation have a
    // separate Cloudflare owner. A school-scoped, exact staged ticket means
    // no more OUTGOING device upload; it does not mean Drive was verified.
    final cloudOwnedDocuments=documents.docs.where(
      (d)=>_hasExactCloudflareDocumentHandoff(d.data(), _activeSchoolSyncId,queueId:d.id)).toList();
    final foregroundDocuments=documents.docs.where(
      (d)=>!_hasExactCloudflareDocumentHandoff(d.data(), _activeSchoolSyncId,queueId:d.id)).toList();
    final items = [
      ...foregroundRecords,
      ...foregroundDocuments,
      ...legacy.docs,
      ...restores,
    ];
    final outbound = [...foregroundRecords, ...foregroundDocuments, ...legacy.docs]
        .map((row) => row.data())
        .where(
          (row) =>
              row['syncState'] != 'conflict' &&
              row['syncState'] != 'needsAttention',
        )
        .toList();
    final nowMillis = DateTime.now().millisecondsSinceEpoch;
    final quotaDeadlines =
        outbound
            .where(
              (row) =>
                  row['syncState'] == 'retry' &&
                  row['failureCategory'] == 'quota' &&
                  row['retryAtMillis'] is int &&
                  (row['retryAtMillis'] as int) > nowMillis,
            )
            .map((row) => row['retryAtMillis'] as int)
            .toList()
          ..sort();
    if (_quotaRetryAt != null && _quotaRetryAt!.millisecondsSinceEpoch <= nowMillis) _quotaRetryAt = null;
    final savedQuota = restoredProviderDeadline(providerPressure, db.activeProfileIdentity['schoolSyncId']?.toString() ?? '', DateTime.now());
    if (savedQuota != null && (_quotaRetryAt == null || savedQuota.isAfter(_quotaRetryAt!))) _quotaRetryAt = savedQuota;
    if (quotaDeadlines.isNotEmpty) {
      final rowDeadline = DateTime.fromMillisecondsSinceEpoch(quotaDeadlines.last);
      if (_quotaRetryAt == null || rowDeadline.isAfter(_quotaRetryAt!)) _quotaRetryAt = rowDeadline;
    }
    if (_nextRetry != null &&
        !_nextRetry!.isAfter(DateTime.now()) &&
        (_quotaRetryAt == null || !_quotaRetryAt!.isAfter(DateTime.now()))) {
      _nextRetry = null;
    }
    if (outbound.isNotEmpty &&
        outbound.every(
          (row) => !pendingRecordBackoffDue(row, DateTime.now()),
        )) {
      final deadlines =
          outbound.map((row) => row['retryAtMillis'] as int).toList()..sort();
      _nextRetry = DateTime.fromMillisecondsSinceEpoch(deadlines.first);
    }
    if (_quotaRetryAt != null && (_nextRetry == null || _quotaRetryAt!.isAfter(_nextRetry!))) _nextRetry = _quotaRetryAt;
    final liveQueue = <Map<String, dynamic>>[
      for (final d in foregroundRecords)
        {
          'id': d.id,
          ...d.data(),
          '_queueCollection': '_windows_firebase_outbox',
        },
      for (final d in foregroundDocuments)
        {
          'id': d.id,
          ...d.data(),
          '_queueCollection': '_windows_document_outbox',
        },
      for (final d in legacy.docs)
        {'id': d.id, ...d.data(), '_queueCollection': '_windows_google_outbox'},
      for (final d in restores)
        {
          'id': d.id,
          ...d.data(),
          '_queueCollection': '_windows_recycle_requests',
        },
    ];
    // Keep upload counts and incoming work distinct. A remote head/FCM hint
    // means one cloud check is queued, NOT one unsent school record. Do not
    // silently discard hints or incomplete downloads to make the UI idle.
    final incomingBreakdown = windowsIncomingPendingBreakdown(
      schoolId: db.activeProfileIdentity['schoolSyncId']?.toString() ?? '',
      downloads: [for (final row in downloads.docs) row.data()],
      remoteChangeQueued: _remoteCollections.isNotEmpty ||
          _remoteRecordIds.isNotEmpty || _remoteResetPending,
      binaryStatus: binary,
    );
    final incomingPending = incomingBreakdown['total']!;
    details.value = {
      'attendanceMonitorSchoolId': school,
      'attendanceMonitorProfileId': db.activeProfileId,
      'incomingPending':incomingPending,
      'incomingBreakdown': incomingBreakdown,
      'lanes': windowsSyncLanes(liveQueue, nowMillis),
      'lastVerifiedTransferMicros':verifiedTransferTiming.lastMicros,
      'lastVerifiedTransferAt':verifiedTransferTiming.completedAt,
      'lastRecordCheckMillis': downloadCheckpoint?['verifiedAt'],
      'lastRecordAckMillis': receipts.docs
          .where(
            (d) =>
                school is String && validSchoolId(school) && d.data()['schoolId'] == school &&
                d.data()['collection'] is String &&
                d.data()['collection'] != 'documents',
          )
          .fold<int>(0, (latest, d) {
            final at = d.data()['acknowledgedAt'];
            return at is num && at > latest ? at.toInt() : latest;
          }),
      'lastDocumentAckMillis': receipts.docs
          .where((d) => school is String && validSchoolId(school) &&
              d.data()['schoolId'] == school && d.data()['collection'] == 'documents')
          .fold<int>(0, (latest, d) {
            final at = d.data()['acknowledgedAt'];
            return at is num && at > latest ? at.toInt() : latest;
          }),
      'liveQueue': liveQueue,
      'checkingCloud': isCheckingCloud,
      'displayState': projectWindowsSyncState(
        liveQueue,
        nowMillis: nowMillis,
        syncing: _syncing,
        incomingPending: incomingPending,
        paused: isPaused,
        blocked: _syncBlocked,
        offline:
            state.value == SchoolCloudState.offline ||
            recoveryDecision?.kind == SyncFailureKind.networkPath,
        failed: lastError != null,
        reviewRequired: recoveryDecision?.review == true,
      ),
      'activity': [for (final row in _activity) Map<String, dynamic>.from(row)],
      'remotePollIntervalMillis': reconciliationInterval.inMilliseconds,
      'idleReconciliationIntervalMillis': const Duration(hours: 1)
          .inMilliseconds,
      'nextIdleReconciliationMillis': _lastIntegrityAttempt
          ?.add(const Duration(hours: 1))
          .millisecondsSinceEpoch,
      'isPaused': isPaused,
      'pauseBoundaryPending': isPaused && _syncing,
      'pausedUntilMillis': pausedUntil?.millisecondsSinceEpoch,
      'pending': items.length,
      'cloudflareOwnedPendingDrive': cloudOwned.length + cloudOwnedDocuments.length,
      'conflictCount': items
          .where(
            (d) =>
                d.data()['syncState'] == 'conflict' ||
                d.data()['state'] == 'conflict',
          )
          .length,
      'pendingRestores': restores.length,
      if (sheetIntegrity?['schoolId'] == db.activeProfileIdentity['schoolSyncId'])
        'sheetIntegrity': sheetIntegrity,
      if (batchHealth?['schoolId'] == db.activeProfileIdentity['schoolSyncId'])
        'batchTransport': batchHealth,
      'mediaInventoryState':
          (binary != null &&
              binary['schoolId'] == db.activeProfileIdentity['schoolSyncId'])
          ? binary['inventory']
          : 'UNKNOWN',
      if (binary?['schoolId'] == db.activeProfileIdentity['schoolSyncId'] &&
          binary?['inventory'] != 'UNKNOWN')
        'mediaPending':
            (binary?['pending'] as int? ?? 0) +
            (binary?['failed'] as int? ?? 0) +
            (binary?['interrupted'] as int? ?? 0) +
            (binary?['missing'] as int? ?? 0) +
            (binary?['damaged'] as int? ?? 0) +
            (binary?['unavailable'] as int? ?? 0),
      'documentPending':
          foregroundDocuments.length +
          foregroundRecords
              .where((d) => d.data()['collection'] == 'documents')
              .length,
      'lastLocalBackupMillis': backup.data()?['createdAt'] is int
          ? backup.data()!['createdAt']
          : 0,
      'todayVerifiedReceipts': receipts.docs.where((row) {
        final receipt = row.data();
        final acknowledged = receipt['acknowledgedAt'];
        final now = DateTime.fromMillisecondsSinceEpoch(nowMillis);
        return school is String && validSchoolId(school) &&
            receipt['schoolId'] == school && acknowledged is int &&
            acknowledged >= DateTime(now.year, now.month, now.day).millisecondsSinceEpoch &&
            acknowledged <= nowMillis;
      }).length,
      'verifiedReceiptCount': receipts.docs.where((row) =>
          school is String && validSchoolId(school) && row.data()['schoolId'] == school).length,
      // Device ACK time includes the exact durable staged receipt even before
      // Drive completes. Never mix it with another school's retained history.
      'lastCloudAckMillis': [
        ...receipts.docs.where((row) => school is String && validSchoolId(school) && row.data()['schoolId'] == school)
            .map((row) => row.data()['acknowledgedAt']),
        ...cloudOwned.map((row) => row.data()['cloudAcceptedAt']),
        ...cloudOwnedDocuments.map((row) => row.data()['cloudAcceptedAt']),
      ].fold<int>(0, (latest, stamp) =>
          stamp is num && stamp.isFinite && stamp > latest && stamp <= nowMillis
              ? stamp.toInt() : latest),
      'needsAttention': items
          .where(
            (d) =>
                {
                  'conflict',
                  'needsAttention',
                }.contains(d.data()['syncState']) ||
                {
                  'conflict',
                  'needsReview',
                  'rejected',
                }.contains(d.data()['state']),
          )
          .length,
      'items': [
        for (final d in foregroundRecords)
          {
            'id': d.id,
            ...d.data(),
            '_queueCollection': '_windows_firebase_outbox',
          },
        for (final d in foregroundDocuments)
          {
            'id': d.id,
            ...d.data(),
            '_queueCollection': '_windows_document_outbox',
          },
        for (final d in legacy.docs)
          {
            'id': d.id,
            'syncState': d.data()['syncState'] ?? 'pending',
            'retryCount': d.data()['retryCount'],
            'failureCategory': d.data()['failureCategory'],
            '_queueCollection': '_windows_google_outbox',
          },
        for (final d in restores)
          {
            'id': d.id,
            ...d.data(),
            '_queueCollection': '_windows_recycle_requests',
          },
      ],
      'metrics': Map<String, int>.from(metrics),
      'performance': performanceSummary,
      'downloads': [
        for (final row in downloads.docs)
          if (row.data()['schoolId'] ==
              db.activeProfileIdentity['schoolSyncId'])
            row.data(),
      ],
    };
    if (_initialized)
      unawaited(
        _reportSyncMonitor(origin, Map<String, dynamic>.from(details.value)),
      );
  }

  Future<void> reportCurrentSyncMonitor() async {
    final origin = FirebaseFirestore.instance.activeProfileId;
    await refreshDetails();
    await _reportSyncMonitor(
      origin,
      Map<String, dynamic>.from(details.value),
      force: true,
    );
  }

  Future<void> _reportSyncMonitor(
    String origin,
    Map<String, dynamic> observed, {
    bool force = false,
  }) async {
    if (!force &&
        _lastMonitorProfile == origin &&
        _lastMonitorReport != null &&
        DateTime.now().difference(_lastMonitorReport!) <
            const Duration(minutes: 5))
      return;
    _lastMonitorProfile = origin;
    _lastMonitorReport = DateTime.now();
    try {
      final central = await CentralSchoolCloud.saved();
      if (FirebaseFirestore.instance.activeProfileId != origin ||
          central['managed'] != true ||
          central['schoolId'] !=
              FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'])
        return;
      await ManagedSchoolSession.callForSchool(
        central['schoolId'] as String,
        'managed/sync/status',
        {
          'report': {
            'pending': observed['pending'],
            'needsAttention': observed['needsAttention'],
            'mediaInventoryState': observed['mediaInventoryState'],
            if (observed['mediaPending'] is int)
              'mediaPending': observed['mediaPending'],
            'lastClientSyncMillis':
                lastSuccessfulSync?.millisecondsSinceEpoch ?? 0,
            'appVersion': WindowsPlatformClient.version,
            'conflictCount': observed['conflictCount'],
            'documentPending': observed['documentPending'],
            'lastReconciliationMillis':
                lastVerifiedCheckpoint?.millisecondsSinceEpoch ?? 0,
            'lastLocalBackupMillis': observed['lastLocalBackupMillis'],
            'verifiedReceiptCount': observed['verifiedReceiptCount'],
            'lastCloudAckMillis': observed['lastCloudAckMillis'],
            if (_monitorHandoffSupported && _activeProfileId==origin) ...{
              if(observed['cloudflareOwnedPendingDrive'] is int)
                'cloudflareOwnedPendingDrive':observed['cloudflareOwnedPendingDrive'],
              if(observed['metrics'] is Map &&
                 observed['metrics']['lastCloudflareHandoffMicros'] is int)
                'lastCloudflareHandoffMicros':observed['metrics']['lastCloudflareHandoffMicros'],
            },
          },
        },
      ).timeout(const Duration(seconds: 25));
    } catch (_) {
      /* Aggregate monitoring cannot clear queues or change sync success. */
    }
  }

  String? lastError;

  /// Read-only evidence for support. Never exports record bodies or raw errors.
  Future<Map<String, dynamic>> safeQueueDiagnostics() async {
    final db = FirebaseFirestore.instance,
        origin = FirebaseFirestore.instance.activeProfileId;
    final school = db.activeProfileIdentity['schoolSyncId'];
    final general = await db.collection('_windows_firebase_outbox').get();
    final documents = await db.collection('_windows_document_outbox').get();
    final receipts = await db.collection('_windows_sync_receipts').get();
    if (db.activeProfileId != origin ||
        db.activeProfileIdentity['schoolSyncId'] != school)
      throw StateError('School changed. Reopen Sync details.');
    final verifiedSchool = school is String && validSchoolId(school) ? school : '';
    String? token(dynamic value) =>
        value is String && RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(value)
        ? value
        : null;
    Map<String, dynamic> errorMetadata(dynamic value) {
      final text = value is String ? value : '';
      final candidate = RegExp(r'\[([A-Z_]+)\]').firstMatch(text)?.group(1);
      final code =
          {
            'RECORD_REVISION_CONFLICT',
            'OPERATION_ID_CONFLICT',
            'SCHOOL_STORAGE_NOT_CONNECTED',
            'TEST_ENVIRONMENT_MISMATCH',
            'SCRIPT_HTTP_ERROR',
            'SCRIPT_INVALID_RESPONSE',
            'SCRIPT_IDENTITY_MISMATCH',
            'SCRIPT_OPERATION_FAILED',
            'SCRIPT_TRANSPORT_ERROR',
            'SCRIPT_RESPONSE_READ_FAILED',
            'SCRIPT_MIGRATION_PENDING',
            'SCRIPT_MIGRATION_CONFLICT',
            'SCRIPT_MISSING_MIGRATED_TAB',
            'SCRIPT_RECORD_VERIFY_FAILED',
            'SCRIPT_STORAGE_NOT_PREPARED',
            'SCRIPT_PERMISSION_DENIED',
            'SCRIPT_QUOTA_EXCEEDED',
            'SCRIPT_TIMEOUT',
            'SCRIPT_TYPE_ERROR',
            'SCRIPT_PARSE_ERROR',
          }.contains(candidate)
          ? candidate
          : null;
      final reference = RegExp(
        r'Ref: ([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})\.',
      ).firstMatch(text)?.group(1);
      final status = RegExp(r'HTTP (400|401|403|409|429|502|503|504)')
          .firstMatch(text)
          ?.group(1);
      return {
        if (code != null) 'code': code,
        if (reference != null) 'referenceId': reference,
        if (status != null) 'httpStatus': int.parse(status),
      };
    }

    final rows = <Map<String, dynamic>>[];
    var unscopedCount = 0;
    var cloudOwnedCount = 0;
    for (final queue in ['records', 'documents']) {
      for (final entry in queue == 'records' ? general.docs : documents.docs) {
        final item = entry.data(), state = item['syncState'];
        if (verifiedSchool.isEmpty || item['schoolId'] != verifiedSchool) {
          unscopedCount++;
          continue;
        }
        final cloudOwned = queue == 'records'
            ? _hasExactCloudflareHandoff(item, verifiedSchool)
            : _hasExactCloudflareDocumentHandoff(item, verifiedSchool,queueId:entry.id);
        if (cloudOwned) cloudOwnedCount++;
        final collection = item['collection'];
        final queuedAt = item['queuedAt'];
        rows.add({
          'queue': queue,
          'collection':
              collection is String && _firebaseCollections.contains(collection)
              ? collection
              : queue == 'documents'
              ? 'documents'
              : 'unknown',
          'recordFingerprint': sha256
              .convert(
                utf8.encode(
                  '${collection ?? 'documents'}/${item['documentId'] ?? entry.id}',
                ),
              )
              .toString(),
          if (token(item['operationId']) != null)
            'operationId': token(item['operationId']),
          if (token(item['baseCloudRevision']) != null)
            'baseCloudRevision': token(item['baseCloudRevision']),
          'state': cloudOwned
              ? 'cloudAccepted'
              : state == 'cloudAccepted'
              ? 'unverifiedHandoff'
              : state == null
              ? 'pending'
              : {
                  'pending',
                  'leased',
                  'retry',
                  'failed',
                  'accepted',
                  'acknowledged',
                  'conflict',
                  'needsAttention',
                  'needsReview',
                  'rejected',
                }.contains(state)
              ? state
              : 'unknown',
          if (queuedAt is Timestamp)
            'queuedAtMillis': queuedAt.millisecondsSinceEpoch,
          if (queuedAt is num && queuedAt.isFinite)
            'queuedAtMillis': queuedAt.toInt(),
          ...errorMetadata(item['lastError']),
        });
      }
    }
    return {
      'schemaVersion': 1,
      'capturedAtUtc': DateTime.now().toUtc().toIso8601String(),
      if (school is String && RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(school))
        'schoolId': school,
      'pendingCount': rows.length,
      'foregroundQueueCount': rows.length - cloudOwnedCount,
      'cloudflareOwnedPendingDriveCount': cloudOwnedCount,
      'unscopedQueueCount': unscopedCount,
      'items': rows,
      'retainedVerifiedReceiptCount': receipts.docs.where((row) =>
          verifiedSchool.isNotEmpty && row.data()['schoolId'] == verifiedSchool).length,
      'historicalCountChange': 'Cannot infer ACK for missing historical items without their operation receipts',
      'latestError': verifiedSchool.isNotEmpty && _activeProfileId == origin &&
          _activeSchoolSyncId == verifiedSchool ? errorMetadata(lastError) : <String, dynamic>{},
      'cloudVerification': 'Not performed by this read-only report',
    };
  }

  String _activeProfileId = 'unbound';
  String _activeSchoolSyncId = '';
  String _activeFirebaseProject = '';
  String _activeGoogleUrl = '';

  final state = ValueNotifier<SchoolCloudState>(SchoolCloudState.localReady);
  String get activeProfileId => _activeProfileId;
  String get activeSchoolSyncId => _activeSchoolSyncId;
  bool get syncBlocked => _syncBlocked;

  Future<void> initialize() async {
    if (_initialized) return;
    _resetPaused = false;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    CentralSchoolCloud.edgeDeliveryProfile = () => FirebaseFirestore.instance.activeProfileId;
    CentralSchoolCloud.onEdgeDelivery = (notice) async {
      // Durable local retention is the ACK boundary. A provider status read
      // starts immediately afterward but runs independently of the Save flow.
      // The existing 15-second timer remains a fallback for missed callbacks.
      await WindowsDriveDeliveryQueue.retainEdge(notice);
      _transferReadAfter = null;
      unawaited(_refreshDriveDeliveries());
    };

    WindowsLocalFirestoreSyncControl.onTrackedMutation = () async {
      _recordActivity({
        'stage': 'localSave',
        'at': DateTime.now().millisecondsSinceEpoch,
        'schoolId':
            FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'],
        'scope': 'durable_record_mutation',
        'isRetryable': false,
      });
      scheduleSoon(localMutation: true);
      unawaited(WindowsRuntimeDiagnostics.background('sync.details_refresh',refreshDetails));
    };

    WindowsFirebaseRemote.onConnectionChanged = () async {
      await _handleFirebaseConnectionChanged();
    };

    WindowsBackendBridge.onLocalDocumentCommitted = () {
      _recordActivity({
        'stage': 'localSave',
        'at': DateTime.now().millisecondsSinceEpoch,
        'schoolId':
            FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'],
        'scope': 'durable_document_commit',
        'isRetryable': false,
      });
      scheduleSoon(localMutation: true);
      unawaited(WindowsRuntimeDiagnostics.background('sync.details_refresh',refreshDetails));
    };
    WindowsBackendBridge.onRemoteAvailable = () async {
      _schedule.reconnected();
      if (_networkUnavailableSchool == _activeSchoolSyncId && !isPaused) {
        unawaited(_resumeNetworkPending());
      }
    };

    try {
      await activateCurrentConnections(allowPairing: false);
    } catch (_) {
      _initialized = false;
      rethrow;
    }

    if (_resetPaused) return;

    _driveDeliveryTimer?.cancel();
    _driveDeliveryTimer=Timer.periodic(const Duration(minutes:15), (_) => unawaited(_refreshDriveDeliveries()));
    unawaited(_refreshDriveDeliveries());
    _historyExpiryTimer?.cancel();
    _historyExpiryTimer=Timer.periodic(const Duration(minutes:1),(_)=>_pruneRepairHistory());
    _schedule.start(reconciliationInterval);
    _changeTimer?.cancel();
    _changeTimer = Timer.periodic(const Duration(minutes: 15), (_) {
      unawaited(_discoverManagedChanges());
      unawaited(_scheduleStalledDownloadRepair());
      unawaited(_recoverPendingDispatch());
    });
    _schedule.armCheckpoint(_lastIntegrityAttempt ?? DateTime.now());

    scheduleSoon(delay: const Duration(milliseconds: 800));
    unawaited(_scheduleStalledDownloadRepair());
  }

  Future<void> _handleFirebaseConnectionChanged() async {
    final status = await WindowsFirebaseRemote.status();
    final nextProject = status.authenticated ? status.projectId.trim() : '';

    final previousProject = _activeFirebaseProject.trim();
    final selectedDrive = await WindowsExternalConnections.googleScriptUrl();

    // Switching an already-active School A Firebase to School B must never
    // silently keep School A Drive. First-time Firebase connection is
    // different: if the user already entered a Drive link, both explicit
    // settings may be paired now.
    if (previousProject.isNotEmpty &&
        nextProject.isNotEmpty &&
        nextProject != previousProject &&
        selectedDrive.isNotEmpty) {
      await WindowsExternalConnections.save(
        googleScriptUrl: '',
        googleEmail: '',
      );
    }

    final mayPairFirstFirebase =
        previousProject.isEmpty &&
        nextProject.isNotEmpty &&
        selectedDrive.isNotEmpty;

    await activateCurrentConnections(allowPairing: mayPairFirstFirebase);
  }

  Future<void> localStorageModeChanged() async {
    final enabled = await WindowsRuntimeFlags.localStorageEnabled();
    if (!enabled) {
      // Forget only the OFF-mode in-memory mirror. Existing disk data stays
      // untouched and will be available again when Local Data is turned ON.
      await FirebaseFirestore.instance.resetVolatileSession();
    }
    try {
      await activateCurrentConnections(allowPairing: false);
    } catch (_) {
      _initialized = false;
      rethrow;
    }
    if (!_syncBlocked) {
      await syncNow();
    }
  }

  void scheduleSoon({
    Duration delay = const Duration(milliseconds: 250),
    bool localMutation = false,
  }) {
    if (!_initialized ||
        WindowsDailyAccessGuard.blockedFor(_activeSchoolSyncId) ||
        _syncBlocked ||
        _resetPaused ||
        isPaused ||
        !automaticSyncEnabled ||
        FirebaseFirestore.instance.activeProfileId != _activeProfileId ||
        FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] != _activeSchoolSyncId)
      return;
    if (localMutation) {
      _automaticMutationPending = true;
      _liveRuntime?.markPending();
    }
    // Profile activation owns the admission boundary; its finally block re-arms pending work.
    if (_activating > 0) return;
    if (!_automaticDue) return;
    if (recoveryDecision != null && !recoveryDecision!.retry) {
      if (!canScheduleAfterSyncFailure(
        recovery: recoveryDecision,
        localMutation: localMutation,
        remoteWork: _remoteCollections.isNotEmpty || _remoteRecordIds.isNotEmpty,
        integrityDue: windowsIntegrityAuditDue(
          now: DateTime.now(),
          lastAttempt: _lastIntegrityAttempt,
        ),
        dueWork: _hasDueAutomaticWork,
      ))
        return;
      recoveryDecision = null;
      _failures = 0;
    }
    // A fresh durable change may dispatch while an older transient row waits;
    // the row-level deadline still prevents retrying that older operation early.
    if (localMutation &&
        recoveryDecision?.kind != SyncFailureKind.quota &&
        (_quotaRetryAt == null || !_quotaRetryAt!.isAfter(DateTime.now())))
      _nextRetry = null;
    if (_syncing) {
      if (localMutation) _rerunRequested = true;
      return;
    }

    if (lastError == null && (localMutation || _hasAutomaticWork)) {
      state.value = SchoolCloudState.syncPending;
    }
    // Remote hints and Google receipt polls are background observations,
    // never a fresh PC upload after its Cloudflare handoff.
    // Durable local mutations start immediately; provider admission still wins.
    if (localMutation) delay = Duration.zero;
    if (_nextRetry != null && _nextRetry!.isAfter(DateTime.now()))
      delay = _nextRetry!.difference(DateTime.now());
    // Fresh data can advance an already armed long retry timer. The durable
    // row-level backoff still protects the older failed operation.
    _dispatch.request(delay, localMutation: localMutation);
  }

  Future<void> changeGoogleConnection({
    required String email,
    required String scriptUrl,
  }) async {
    final cleanEmail = email.trim();
    final cleanUrl = scriptUrl.trim();

    if (cleanEmail.isEmpty ||
        !cleanEmail.toLowerCase().endsWith('@gmail.com')) {
      throw const FormatException('Valid School Gmail ID daalein.');
    }

    WindowsExternalConnections.validateGoogleScriptUrl(cleanUrl);

    final healthy = await WindowsBackendBridge.testRemote(Uri.parse(cleanUrl));
    if (!healthy) {
      throw StateError(
        'Google Drive / Apps Script actual health check fail hua.',
      );
    }

    final firebaseStatus = await WindowsFirebaseRemote.status();
    final firebaseReady =
        firebaseStatus.authenticated &&
        firebaseStatus.projectId.trim().isNotEmpty;

    // User may enter Google first. Save it as a pending connection, but do
    // not expose/sync any school data until Firebase is also verified.
    if (!firebaseReady) {
      await WindowsExternalConnections.save(
        googleScriptUrl: cleanUrl,
        googleEmail: cleanEmail,
      );
      try {
      await activateCurrentConnections(allowPairing: false);
    } catch (_) {
      _initialized = false;
      rethrow;
    }
      return;
    }

    // Explicit Drive Save is the pairing event. This is important: changing
    // Firebase alone while an old school's Drive is still saved can NEVER
    // pair the two sources or move data between them.
    final profile = await _resolveProfile(
      googleUrlOverride: cleanUrl,
      allowPairing: true,
    );

    if (profile.blocked) {
      throw StateError(profile.message);
    }

    await WindowsExternalConnections.save(
      googleScriptUrl: cleanUrl,
      googleEmail: cleanEmail,
    );

    await _applyProfile(
      profile.copyWith(googleEmail: cleanEmail),
      seedGoogleConfig: false,
    );

    // Save the currently selected Drive link inside THIS isolated profile.
    // Normal tracking is intentional so the same school's website can learn
    // the current Apps Script URL through Firestore.
    await FirebaseFirestore.instance
        .collection('school_config')
        .doc('google_drive_account')
        .set(<String, dynamic>{
          'email': cleanEmail,
          'scriptUrl': cleanUrl,
          'status': 'connected',
          'linkedAt': FieldValue.serverTimestamp(),
        }, const SetOptions(merge: true));

    scheduleSoon(delay: const Duration(milliseconds: 250));
  }

  Future<void> disconnectGoogle() async {
    await WindowsExternalConnections.save(googleScriptUrl: '', googleEmail: '');

    try {
      await activateCurrentConnections(allowPairing: false);
    } catch (_) {
      _initialized = false;
      rethrow;
    }

    // Delete only in the newly active Firebase-only/unbound profile. The old
    // Drive profile remains preserved so reconnecting its link restores its
    // own cache, never another school's cache.
    final ref = FirebaseFirestore.instance
        .collection('school_config')
        .doc('google_drive_account');
    final existing = await ref.get();
    if (existing.exists) {
      await ref.delete();
    }

    scheduleSoon(delay: const Duration(milliseconds: 250));
  }

  static const List<String> _schoolDataCountCollections = <String>[
    'students_directory',
    'teachers_directory',
    'fee_payments',
    'fee_ledger',
    'school_expenses',
    'school_notices',
    'exams',
    'exam_results',
    'exam_center_results',
    'attendance_records',
    'teacher_attendance',
    'teacher_salary',
    'documents',
  ];

  static String _outboxBaselineKey(String collection, String documentId) {
    return base64Url
        .encode(utf8.encode('$collection\\n$documentId'))
        .replaceAll('=', '');
  }

  Future<void> _waitUntilIdle({Duration timeout = const Duration(seconds: 30)}) async {
    final until = DateTime.now().add(timeout);
    while (_syncing || _activating > 0) {
      if (DateTime.now().isAfter(until)) {
        throw StateError('Sync is currently busy. Please retry in a moment.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> _clearLocalCollection(
    FirebaseFirestore db,
    String collectionName,
  ) async {
    final snap = await db.collection(collectionName).get();
    for (final doc in snap.docs) {
      await doc.reference.delete();
    }
  }

  /// Counts active non-deleted school operational records stored locally.
  Future<int> localSchoolRecordCount() async {
    final db = FirebaseFirestore.instance;
    var count = 0;
    for (final col in _schoolDataCountCollections) {
      final snap = await db.collection(col).get();
      for (final doc in snap.docs) {
        if (doc.data()['_syncDeleted'] != true) {
          count++;
        }
      }
    }
    return count;
  }

  /// Merges current local school records with the linked Gmail Drive:
  /// 1) Pulls any existing records from the linked Gmail Drive without deleting local data.
  /// 2) Re-queues local records missing on that Drive with clean sync metadata so they upload safely.
  /// 3) Pushes them to the linked Drive via syncNow().
  Future<Map<String, int>> mergeLocalWithLinkedDrive() async {
    await _waitUntilIdle();
    final db = FirebaseFirestore.instance;
    final origin = db.activeProfileId;
    if (origin != _activeProfileId) {
      throw StateError('School profile changed; retry Drive merge.');
    }
    if (_syncBlocked) {
      throw StateError(lastError ?? 'School sync is blocked.');
    }

    await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() async {
      for (final col in _firebaseCollections) {
        await db
            .collection('_windows_sync_manifest')
            .doc(_manifestId('managed', col))
            .delete();
      }
      await db.collection('_windows_sync_status').doc('last-reconciliation').delete();
    });

    _lastPull = null;
    _protocolVerifiedAt = null;
    await syncNow(verifyInventory: true);
    if (lastError != null && lastError!.trim().isNotEmpty) {
      throw StateError(lastError!);
    }

    await _waitUntilIdle();
    if (db.activeProfileId != origin) {
      throw StateError('School profile changed during Drive merge.');
    }

    final counts = await requeueLocalRecordsForMerge();
    if ((counts['mergedLocalRecords'] ?? 0) > 0) {
      await syncNow(verifyInventory: false);
    }

    return counts;
  }

  /// Finds active local school records not present (or tombstoned) on the linked Drive's
  /// latest manifest, clears stale revision baselines, and re-queues them for safe upload.
  @visibleForTesting
  Future<Map<String, int>> requeueLocalRecordsForMerge() async {
    final db = FirebaseFirestore.instance;
    var remotePulled = 0;
    var queuedLocal = 0;

    for (final col in _firebaseCollections) {
      if (col == 'backups') continue;
      final manifestDoc = await db
          .collection('_windows_sync_manifest')
          .doc(_manifestId('managed', col))
          .get();
      final manifest = manifestDoc.data() ?? const <String, dynamic>{};
      final remoteRevs = (manifest['recordRevisions'] as Map?)
              ?.keys
              .map((k) => k.toString())
              .toSet() ??
          <String>{};
      final remoteDeleted = ((manifest['deletedIds'] as List?) ?? const [])
          .map((e) => e.toString())
          .toSet();
      remotePulled += remoteRevs.length;

      final localSnap = await db.collection(col).get();
      for (final doc in localSnap.docs) {
        if (col == 'school_config' &&
            (doc.id == 'windows_sync_identity' ||
                doc.id == 'google_drive_account')) {
          continue;
        }
        final raw = Map<String, dynamic>.from(doc.data());
        if (raw['_syncDeleted'] == true) continue;
        if (remoteRevs.contains(doc.id) || remoteDeleted.contains(doc.id)) {
          continue;
        }

        raw.remove('_syncRevision');
        raw.remove('_syncUpdatedAt');
        raw.remove('_syncDeleted');
        raw.remove('_syncOperationId');
        raw.remove('_syncSource');
        raw.remove('_syncRecreatesDeletedRevision');
        if (_activeSchoolSyncId.isNotEmpty) {
          raw['schoolId'] = _activeSchoolSyncId;
        }

        final key = _outboxBaselineKey(col, doc.id);
        await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() async {
          await db.collection('_windows_sync_baselines').doc(key).delete();
          await db.collection('_windows_firebase_outbox').doc(key).delete();
          await doc.reference.delete();
        });
        await doc.reference.set(raw);
        queuedLocal++;
      }
    }

    return <String, int>{
      'remoteRecords': remotePulled,
      'mergedLocalRecords': queuedLocal,
    };
  }

  /// Clears local cached school records without deleting anything from any Google Drive,
  /// then pulls a clean baseline exclusively from the newly linked Gmail Drive.
  Future<void> resetLocalForSeparateDrive() async {
    await _waitUntilIdle();
    final db = FirebaseFirestore.instance;
    final origin = db.activeProfileId;

    await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() async {
      for (final col in _firebaseCollections) {
        if (col == 'school_config') {
          final snap = await db.collection(col).get();
          for (final doc in snap.docs) {
            if (doc.id == 'windows_sync_identity' ||
                doc.id == 'google_drive_account') {
              continue;
            }
            await doc.reference.delete();
          }
          continue;
        }
        await _clearLocalCollection(db, col);
      }
      for (final internalCol in const <String>[
        '_local_student_documents',
        '_windows_firebase_outbox',
        '_windows_document_outbox',
        '_windows_drive_delivery_queue',
        '_windows_sync_manifest',
        '_windows_sync_baselines',
        '_windows_sync_receipts',
        '_windows_sync_downloads',
      ]) {
        await _clearLocalCollection(db, internalCol);
      }
      await db.collection('_windows_sync_status').doc('last-reconciliation').delete();
    });

    if (db.activeProfileId != origin) {
      throw StateError('School profile changed during separate Drive setup.');
    }

    _lastPull = null;
    _protocolVerifiedAt = null;
    await syncNow(verifyInventory: true);
    scheduleSoon(delay: const Duration(milliseconds: 250));
  }

  /// Disconnects the current Google Drive from this managed school while retaining local
  /// records on this PC so the user can reconnect another Gmail and merge or stay separate.
  Future<void> disconnectManagedGoogleDrive({
    required String adminApprovalToken,
  }) async {
    await _waitUntilIdle();
    await ManagedSchoolSession.call(
      'managed/storage/disconnect',
      <String, dynamic>{'adminApprovalToken': adminApprovalToken},
    );
    try {
      await ManagedSchoolSession.call('managed/session');
    } catch (_) {}
    await WindowsExternalConnections.save(googleScriptUrl: '', googleEmail: '');
    _lastPull = null;
    _protocolVerifiedAt = null;
    await refreshDetails();
  }

  Future<void> _activationTail = Future<void>.value();
  Future<void> activateCurrentConnections({required bool allowPairing}) {
    if (_resetPaused) return Future<void>.value();
    _activating++;
    final work = _activationTail.then((_) async {
    try {
      while (_syncing) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final profile = await _resolveProfile(allowPairing: allowPairing);
      if (_resetPaused) return;

      await _applyProfile(profile, seedGoogleConfig: !profile.blocked);

    } finally {
      _activating--;
      if (_activating == 0 && automaticScheduleExpected) {
        unawaited(_recoverMissingLayouts());
        scheduleSoon(delay: Duration.zero);
      }
    }
    });
    _activationTail = work.catchError((Object _) {});
    return work;
  }

  Future<void> pauseForAppReset() async {
    _resetPaused = true;
    _closeLiveRuntime();
    _schedule.stop();
    _changeTimer?.cancel();
    _historyExpiryTimer?.cancel();
    _driveDeliveryTimer?.cancel();
    _remoteFeed.stop();
    _pauseTimer?.cancel();
    _dispatch.cancel();
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (_syncing || _activating > 0) {
      if (DateTime.now().isAfter(deadline)) {
        _resetPaused = false;
        throw StateError(
          'School sync is still finishing. Retry reset shortly.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    WindowsLocalFirestoreSyncControl.onTrackedMutation = null;
    WindowsFirebaseRemote.onConnectionChanged = null;
    WindowsBackendBridge.onRemoteAvailable = null;
    WindowsBackendBridge.onLocalDocumentCommitted = null;
    WidgetsBinding.instance.removeObserver(this);
    _initialized = false;
    _activeFirebaseProject = '';
    _activeGoogleUrl = '';
    _activeSchoolSyncId = '';
    _syncBlocked = true;
  }

  Future<_ResolvedSyncProfile> _resolveProfile({
    String? googleUrlOverride,
    bool allowPairing = false,
  }) async {
    final central = await CentralSchoolCloud.saved();
    if (central.isNotEmpty) {
      return _ResolvedSyncProfile(
        profileId: 'central_${central['schoolId']}',
        schoolSyncId: central['schoolId'],
        firebaseProjectId: central['projectId'],
        googleUrl: await WindowsExternalConnections.googleScriptUrl(),
        googleEmail: central['email'],
        googleBackendId: central['folderId'],
        blocked: false,
        message: '',
      );
    }
    final firebaseStatus = await WindowsFirebaseRemote.status();
    final projectId = firebaseStatus.authenticated
        ? firebaseStatus.projectId.trim()
        : '';

    final savedConnections = await WindowsExternalConnections.load();
    final googleUrl =
        (googleUrlOverride ??
                savedConnections['googleScriptUrl']?.toString() ??
                '')
            .trim();
    final googleEmail =
        savedConnections['googleEmail']?.toString().trim() ?? '';

    // REMOTE SCHOOL GATE:
    // Firebase + Google are one pair. A single connection is never allowed
    // to populate the Windows school UI. If Local Storage is ON, only the
    // independent local_device profile is visible; if OFF, the app uses an
    // empty volatile profile and writes nothing to disk.
    if (projectId.isEmpty || googleUrl.isEmpty) {
      final localEnabled = await WindowsRuntimeFlags.localStorageEnabled();
      return _ResolvedSyncProfile(
        profileId: localEnabled ? 'local_device' : 'remote_gate_empty',
        schoolSyncId: '',
        firebaseProjectId: '',
        googleUrl: '',
        googleEmail: '',
        googleBackendId: '',
        blocked: true,
        message: localEnabled
            ? 'Remote school data hidden: School Cloud (Cloudflare) + Google Drive dono connect karein. Local Data ON hai.'
            : 'Remote school data hidden: School Cloud (Cloudflare) + Google Drive dono connect karein. Local Data OFF hai.',
      );
    }

    String idToken = '';
    String firebaseSyncId = '';

    if (projectId.isNotEmpty) {
      idToken = await WindowsFirebaseRemote.freshIdToken();
      firebaseSyncId = await _firebaseSyncId(
        projectId: projectId,
        idToken: idToken,
      );
    }

    _GoogleIdentity? googleIdentity;
    if (googleUrl.isNotEmpty) {
      googleIdentity = await _googleIdentity(googleUrl);
    }

    var schoolSyncId = '';

    if (projectId.isNotEmpty && googleUrl.isNotEmpty) {
      var driveSyncId = googleIdentity?.schoolSyncId ?? '';

      if (firebaseSyncId.isNotEmpty &&
          driveSyncId.isNotEmpty &&
          firebaseSyncId != driveSyncId) {
        return _blockedProfile(
          projectId: projectId,
          googleUrl: googleUrl,
          googleEmail: googleEmail,
          message: 'School isolation BLOCKED: Firebase aur Google Drive alag school identity ke hain. Koi data sync nahi hua.',
        );
      }

      if (!allowPairing && (firebaseSyncId.isEmpty || driveSyncId.isEmpty)) {
        return _blockedProfile(
          projectId: projectId,
          googleUrl: googleUrl,
          googleEmail: googleEmail,
          message: 'School isolation pending: current Firebase + Drive pair verify/claim nahi hua. Advanced Settings me correct Drive link Save karein.',
        );
      }

      if (allowPairing) {
        if (firebaseSyncId.isEmpty && driveSyncId.isEmpty) {
          schoolSyncId = _newSchoolSyncId();
          await _claimFirebaseSyncId(
            projectId: projectId,
            idToken: idToken,
            schoolSyncId: schoolSyncId,
          );
          googleIdentity = await _claimGoogleSyncId(googleUrl, schoolSyncId);
          firebaseSyncId = schoolSyncId;
          driveSyncId = schoolSyncId;
        } else if (firebaseSyncId.isNotEmpty && driveSyncId.isEmpty) {
          schoolSyncId = firebaseSyncId;
          googleIdentity = await _claimGoogleSyncId(googleUrl, schoolSyncId);
          driveSyncId = schoolSyncId;
        } else if (firebaseSyncId.isEmpty && driveSyncId.isNotEmpty) {
          schoolSyncId = driveSyncId;
          await _claimFirebaseSyncId(
            projectId: projectId,
            idToken: idToken,
            schoolSyncId: schoolSyncId,
          );
          firebaseSyncId = schoolSyncId;
        } else {
          schoolSyncId = firebaseSyncId;
        }
      } else {
        schoolSyncId = firebaseSyncId;
      }

      if (firebaseSyncId != driveSyncId || schoolSyncId.isEmpty) {
        return _blockedProfile(
          projectId: projectId,
          googleUrl: googleUrl,
          googleEmail: googleEmail,
          message: 'School isolation verify nahi hua. Koi cross-source sync nahi hua.',
        );
      }
    } else if (projectId.isNotEmpty) {
      // Firebase-only mode is safe because there is no second source to mix.
      schoolSyncId = firebaseSyncId;
    } else if (googleUrl.isNotEmpty) {
      // Drive-only mode is also safe. URL/backend identity becomes its own
      // isolated monitor profile.
      schoolSyncId = googleIdentity?.schoolSyncId ?? '';
    }

    final backendId = googleIdentity?.backendInstanceId ?? '';
    final profileId = _profileId(
      schoolSyncId: schoolSyncId,
      projectId: projectId,
      googleIdentity: backendId.isNotEmpty ? backendId : googleUrl,
    );

    return _ResolvedSyncProfile(
      profileId: profileId,
      schoolSyncId: schoolSyncId,
      firebaseProjectId: projectId,
      googleUrl: googleUrl,
      googleEmail: googleEmail,
      googleBackendId: backendId,
      blocked: false,
      message: '',
    );
  }

  _ResolvedSyncProfile _blockedProfile({
    required String projectId,
    required String googleUrl,
    required String googleEmail,
    required String message,
  }) {
    return _ResolvedSyncProfile(
      profileId: _profileId(
        schoolSyncId: 'BLOCKED',
        projectId: projectId,
        googleIdentity: googleUrl,
      ),
      schoolSyncId: '',
      firebaseProjectId: projectId,
      googleUrl: googleUrl,
      googleEmail: googleEmail,
      googleBackendId: '',
      blocked: true,
      message: message,
    );
  }

  Future<void> _applyProfile(
    _ResolvedSyncProfile profile, {
    required bool seedGoogleConfig,
  }) async {
    if (_activeProfileId != profile.profileId || _activeSchoolSyncId != profile.schoolSyncId) {
      _dispatch.cancel();
      _pauseTimer?.cancel();
      _transferProfile = null;
      _transferStatus = null;
      _transferReadAfter = null;
      details.value = <String,dynamic>{'displayState':'checking'};
      _closeLiveRuntime();
      _lastPull = null;
      _remoteResetPending = false;
      _remoteCollections.clear();
      _remoteRecordIds.clear();
      _pendingIdInputs.clear();
      _changeWatch.reset();
      _changeHeadsSupported = false;
      _monitorHandoffSupported = false;
      WindowsFirebaseRemote.edgeDeliverySupported = false;
      WindowsFirebaseRemote.personDeleteHandoffSupported = false;
      WindowsFirebaseRemote.documentStageSupported = false;
      WindowsFirebaseRemote.documentReplacementStageSupported = false;
      WindowsFirebaseRemote.photoRecordStageSupported = false;
      WindowsFirebaseRemote.photoReceiptSupported = false;
      _changeFeedSupported = false;
      _remoteFeed.stop();
      _lastIntegrityAttempt = null;
      _automaticMutationPending = false;
      _stalledDownloadRepairDue = false;
      _repairHealthAt = null;
      _repairHealthOk = null;
      _repairHealthProfile = null;
      _repairHealthSchool = null;
      _failures = 0;
      _nextRetry = null;
      _quotaRetryAt = null;
      recoveryDecision = null;
      recoveryHistory.clear();
      repairMemory.clear();
      learnedSyncRules.clear();
      verifiedTransferTiming.clear();
      lastSuccessfulSync = null;
      lastVerifiedCheckpoint = null;
      metrics.clear();
      _samples.clear();
      _activity.clear();
      metrics.addAll({
        'recordReadRequests': 0,
        'recordWriteRequests': 0,
        'storageChecks': 0,
        'reconciliationMicros': 0,
      });
    }
    _syncBlocked = profile.blocked;
    _activeProfileId = profile.profileId;
    _activeSchoolSyncId = profile.schoolSyncId;
    _activeFirebaseProject = profile.firebaseProjectId;
    _activeGoogleUrl = profile.googleUrl;
    lastError = profile.blocked ? profile.message : null;

    await FirebaseFirestore.instance.switchProfile(
      profile.profileId,
      identity: <String, dynamic>{
        'schoolSyncId': profile.schoolSyncId,
        'firebaseProjectId': profile.firebaseProjectId,
        if (profile.profileId.startsWith('central_'))
          'schoolId': profile.schoolSyncId,
        'googleScriptUrl': profile.googleUrl,
        'googleBackendId': profile.googleBackendId,
        'blocked': profile.blocked,
      },
    );

    if (profile.profileId.startsWith('central_') && !profile.blocked) {
      for (final row in await WindowsSyncDependencies.read(
        profile.schoolSyncId,
      )) {
        final input = row.data();
        _noteIdInput(
          input['collection'] as String,
          input['documentId'] as String,
        );
      }
    }

    windows_html.setSchoolStorageNamespace(profile.profileId);
    final preferences =
        (await FirebaseFirestore.instance
                .collection('_windows_sync_status')
                .doc('settings')
                .get())
            .data();
    automaticSyncEnabled = preferences?['automaticSync'] != false;
    final configuredInterval = preferences?['autoSyncIntervalMinutes'];
    autoSyncIntervalMinutes = autoSyncIntervals.contains(configuredInterval)
        ? configuredInterval as int
        : 0;
    final storedPause =
        (await FirebaseFirestore.instance
                .collection('_windows_sync_status')
                .doc('pause')
                .get())
            .data();
    final device = await _localPauseDeviceId();
    _pause.restore(storedPause?['deviceId'] == device ? storedPause : null);
    _armPauseExpiry();
    final storedRecovery =
        (await FirebaseFirestore.instance
                .collection('_windows_sync_status')
                .doc('recovery')
                .get())
            .data();
    final storedHistory = storedRecovery?['events'];
    repairMemory.restore(storedRecovery?['repairMemory'], _activeSchoolSyncId);
    learnedSyncRules.restore(storedRecovery?['learnedRules'],_activeSchoolSyncId);
    learnedSyncRules.seedVerified([
      ...repairMemory.entries,
      for(final p in repairMemory.patterns)
        {...p,'schoolId':_activeSchoolSyncId},
    ],_activeSchoolSyncId);
    final savedTransfer=(await FirebaseFirestore.instance.collection('_windows_sync_status').doc('last-transfer').get()).data();
    if(FirebaseFirestore.instance.activeProfileId!=profile.profileId)return;
    verifiedTransferTiming.restore(savedTransfer,_activeSchoolSyncId);
    recoveryHistory.clear();
    if (storedHistory is List) {
      for (final event in storedHistory.take(100)) {
        if (event is Map &&
            (SyncFailureKind.values.any((kind) => kind.name == event['category']) ||
              {'recoverable','idCardInputs','verifiedDuplicate'}.contains(event['category'])) &&
            {
              'retained_for_retry',
              'retained_for_review','duplicate_reconciled','repaired_and_verified',
              'safe_retry_reopened','review_required','retry_admitted',
              'verified_cloud_reconciled','verified_published_card_retained',
              'probe_budget_exhausted','probe_deferred','external_sheet_review_required',
            }.contains(event['outcome']) &&
            event['atUtc'] is String &&
            DateTime.tryParse(event['atUtc'] as String) != null &&
            (event['attempt'] == null || event['attempt'] is num)) {
          if(!recentRepairEvent(Map<String,dynamic>.from(event),DateTime.now().millisecondsSinceEpoch))continue;
          recoveryHistory.add({
            'atUtc': event['atUtc'],
            'category': event['category'],
            'outcome': event['outcome'],
            if (event['attempt'] is num) 'attempt': (event['attempt'] as num).toInt(),
            for (final key in ['collection','documentId','operationId'])
              if (event[key] is String) key: event[key],
          });
        }
      }
    }
    unawaited(_persistRepairHistory(profile.profileId));
    final savedStatus =
        (await FirebaseFirestore.instance
                .collection('_windows_sync_status')
                .doc('last')
                .get())
            .data();
    if (savedStatus?['successfulAt'] is num)
      lastSuccessfulSync = DateTime.fromMillisecondsSinceEpoch(
        (savedStatus!['successfulAt'] as num).toInt(),
      );
    if (savedStatus?['checkpointAt'] is num)
      lastVerifiedCheckpoint = DateTime.fromMillisecondsSinceEpoch(
        (savedStatus!['checkpointAt'] as num).toInt(),
      );
    if (_initialized && !_resetPaused)
      _schedule.armCheckpoint(_lastIntegrityAttempt ?? DateTime.now());
    await refreshDetails();

    if (seedGoogleConfig && profile.googleUrl.isNotEmpty) {
      await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
        () => FirebaseFirestore.instance
            .collection('school_config')
            .doc('google_drive_account')
            .set(<String, dynamic>{
              'email': profile.googleEmail,
              'scriptUrl': profile.googleUrl,
              'status': 'connected',
            }, const SetOptions(merge: true)),
      );
    }
  }

  Future<String> _firebaseSyncId({
    required String projectId,
    required String idToken,
  }) async {
    final schoolConfig = await WindowsFirebaseRemote.readCollection(
      projectId: projectId,
      idToken: idToken,
      collection: 'school_config',
    );

    return schoolConfig['windows_sync_identity']?['schoolSyncId']
            ?.toString()
            .trim() ??
        '';
  }

  Future<void> _claimFirebaseSyncId({
    required String projectId,
    required String idToken,
    required String schoolSyncId,
  }) async {
    final current = await _firebaseSyncId(
      projectId: projectId,
      idToken: idToken,
    );

    if (current.isNotEmpty && current != schoolSyncId) {
      throw StateError('Firebase already dusre School Sync ID se locked hai.');
    }

    if (current == schoolSyncId) return;

    await WindowsFirebaseRemote.writeDocument(
      projectId: projectId,
      idToken: idToken,
      collection: 'school_config',
      documentId: 'windows_sync_identity',
      data: <String, dynamic>{
        'schoolSyncId': schoolSyncId,
        'source': 'windows-master-sync',
        'updatedAtMs': DateTime.now().toUtc().millisecondsSinceEpoch,
      },
    );
  }

  Future<_GoogleIdentity> _googleIdentity(String scriptUrl) async {
    final result = await _googleDirectPost(scriptUrl, const <String, dynamic>{
      'action': 'sync_identity_get',
    });

    return _GoogleIdentity(
      schoolSyncId: result['schoolSyncId']?.toString().trim() ?? '',
      backendInstanceId: result['backendInstanceId']?.toString().trim() ?? '',
    );
  }

  Future<_GoogleIdentity> _claimGoogleSyncId(
    String scriptUrl,
    String schoolSyncId,
  ) async {
    final result = await _googleDirectPost(scriptUrl, <String, dynamic>{
      'action': 'sync_identity_claim',
      'schoolSyncId': schoolSyncId,
    });

    final claimed = result['schoolSyncId']?.toString().trim() ?? '';
    if (claimed != schoolSyncId) {
      throw StateError('Google Drive School Sync ID claim verify nahi hua.');
    }

    return _GoogleIdentity(
      schoolSyncId: claimed,
      backendInstanceId: result['backendInstanceId']?.toString().trim() ?? '',
    );
  }

  Future<Map<String, dynamic>> _googleDirectPost(
    String scriptUrl,
    Map<String, dynamic> body,
  ) async {
    final status = await WindowsFirebaseRemote.status();
    if (!status.authenticated || status.projectId.isEmpty) {
      throw StateError('Connect this school Firebase administrator first.');
    }
    final proof = <String, dynamic>{
      ...body,
      'schoolProjectId': status.projectId,
      'schoolAdminIdToken': await WindowsFirebaseRemote.freshIdToken(),
    };
    final client = http.Client();
    try {
      Future<http.Response> sendPost(Uri target) async {
        requireSchoolBackendUri(target);
        final request = http.Request('POST', target)
          ..headers.addAll(const <String, String>{
            'Content-Type': 'text/plain;charset=utf-8',
            'Cache-Control': 'no-cache',
          })
          ..body = jsonEncode(proof)
          ..followRedirects = false;
        final streamed = await client.send(request);
        return http.Response.fromStream(streamed);
      }

      Future<http.Response> sendGet(Uri target) async {
        requireSchoolBackendUri(target);
        final request = http.Request('GET', target)
          ..headers.addAll(const <String, String>{
            'Accept': 'application/json,text/plain,*/*',
            'Cache-Control': 'no-cache',
          })
          ..followRedirects = false;
        final streamed = await client.send(request);
        return http.Response.fromStream(streamed);
      }

      var current = Uri.parse(scriptUrl);
      var response = await sendPost(current)
          .timeout(const Duration(seconds: 30));

      for (var redirectCount = 0; redirectCount < 8; redirectCount++) {
        final code = response.statusCode;
        final isRedirect =
            code == 301 ||
            code == 302 ||
            code == 303 ||
            code == 307 ||
            code == 308;
        if (!isRedirect) break;

        final location = response.headers['location']?.trim() ?? '';
        if (location.isEmpty) break;

        current = current.resolve(location);
        response = (code == 301 || code == 302 || code == 303)
            ? await sendGet(current).timeout(const Duration(seconds: 30))
            : await sendPost(current).timeout(const Duration(seconds: 30));
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Google sync identity HTTP ${response.statusCode}.');
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw StateError('Google sync identity JSON invalid hai.');
      }

      final result = Map<String, dynamic>.from(decoded);
      if (result['success'] != true) {
        throw StateError(
          result['message']?.toString() ??
              result['error']?.toString() ??
              'Google sync identity request fail hua.',
        );
      }

      if (result['projectId'] != status.projectId) {
        throw StateError(
          'Google backend belongs to another school or needs the secure backend update.',
        );
      }
      return result;
    } finally {
      client.close();
    }
  }

  String _newSchoolSyncId() {
    final random = Random.secure();
    final bytes = List<int>.generate(12, (_) => random.nextInt(256));
    final token = base64Url.encode(bytes).replaceAll('=', '');
    return 'VS-${DateTime.now().toUtc().millisecondsSinceEpoch}-$token';
  }

  String _profileId({
    required String schoolSyncId,
    required String projectId,
    required String googleIdentity,
  }) {
    final raw = '$schoolSyncId\n$projectId\n$googleIdentity';
    final a = _fnv32(raw, 0x811C9DC5);
    final b = _fnv32(
      String.fromCharCodes(raw.runes.toList().reversed),
      0x9E3779B9,
    );
    return 'p_${a.toRadixString(16).padLeft(8, '0')}'
        '${b.toRadixString(16).padLeft(8, '0')}';
  }

  int _fnv32(String value, int seed) {
    var hash = seed & 0xFFFFFFFF;
    for (final byte in utf8.encode(value)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  Future<void> prepareDriveBackup() async {
    final profile = FirebaseFirestore.instance.activeProfileId;
    final until = DateTime.now().add(const Duration(seconds: 90));
    while (_syncing || _activating > 0) {
      if (DateTime.now().isAfter(until))
        throw StateError('School sync is busy; retry Drive backup.');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (_syncBlocked ||
        _resetPaused ||
        FirebaseFirestore.instance.activeProfileId != profile)
      throw StateError('Resolve school sync before creating a Drive backup.');
    await syncNow();
    if (lastError != null ||
        FirebaseFirestore.instance.activeProfileId != profile)
      throw StateError('School sync did not complete; retry Drive backup.');
  }

  Future<void> syncNow({bool verifyInventory = false}) async {
    if (WindowsDailyAccessGuard.blockedFor(_activeSchoolSyncId)) {
      // A verified but expired school must reconnect; retain the entire
      // original durable queue and never send through a cached session.
      state.value = SchoolCloudState.offline;
      return;
    }
    if (_syncing || _activating > 0 || _syncBlocked || _resetPaused || isPaused ||
        FirebaseFirestore.instance.activeProfileId != _activeProfileId ||
        FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] != _activeSchoolSyncId)
      return;

    if (_quotaRetryAt?.isAfter(DateTime.now()) ?? false) {
      _nextRetry = _quotaRetryAt;
      state.value = SchoolCloudState.syncPending;
      return;
    }
    _syncing = true;
    // Share only sanitized, recently observed pattern metadata. Signed and
    // independently approved remote policies remain the sole action authority.
    final recentPatterns=repairMemory.patterns.where((p){
      final at=p['lastAt'];
      final now=DateTime.now().millisecondsSinceEpoch;
      return at is int && at<=now && now-at<=const Duration(hours:1).inMilliseconds;
    }).toList()..sort((a,b)=>(b['lastAt'] as int).compareTo(a['lastAt'] as int));
    unawaited(WindowsSharedRepairKnowledge.refresh(_activeSchoolSyncId,recentPatterns));
    final now = DateTime.now();
    final scheduledCheck = windowsIntegrityAuditDue(
      now: now,
      lastAttempt: _lastIntegrityAttempt,
      manual: _manualSync,
    );
    // Even the normal manual Sync Now button transfers changes only.
    // Broad verification requires a separate explicit caller opt-in.
    final integrityAudit = verifyInventory;
    // Hourly/manual normal checks never imply full card preparation. Durable
    // dependency work survives restart; only explicit repair requests audit all.
    final auditCards = integrityAudit;
    if (scheduledCheck) {
      _lastIntegrityAttempt = now;
      _schedule.armCheckpoint(_lastIntegrityAttempt);
    }
    final foregroundUploadDue = _automaticMutationPending || _hasAutomaticWork;
    _automaticMutationPending = false;
    // The sync lane may reconcile remote changes for an already Idle device.
    // Only genuine unsent local work may make the device show Syncing.
    state.value = foregroundUploadDue
        ? SchoolCloudState.syncing
        : SchoolCloudState.synced;
    final syncOrigin = _activeProfileId;
    final watch = Stopwatch()..start();
    final transferSequenceAtStart=verifiedTransferTiming.sequence;
    bool completedReconciliation = false;
    lastError = null;
    recoveryDecision = null;
    _setCheckingCloud(true);

    try {
      final central = await CentralSchoolCloud.saved();
      if (central.isNotEmpty && central['schoolId'] != _activeSchoolSyncId) {
        unawaited(activateCurrentConnections(allowPairing: false));
        return;
      }
      if (central['managed'] == true) {
        // Sync activity verifies the school session on the broker, not a
        // fabricated local online flag. Reuse the mounted dashboard's state.
        await SchoolCloudEngine.current.refreshAfterNetworkUse();
        ManagedSchoolSession.verifyBuildEndpoint(
          central['endpoint']?.toString() ?? '',
        );
        if (SchoolCloudEngine.current.identity != null &&
            !SchoolCloudEngine.current.canOpen)
          throw StateError('School access requires verification.');
        if (central['storageReady'] != true) {
          throw StateError('Google Drive not linked');
        }
        final protocolIdentity = jsonEncode([
          _activeProfileId,
          _activeSchoolSyncId,
          _activeGoogleUrl,
          central['scriptUrl'],
        ]);
        if (integrityAudit ||
            _failures > 0 ||
            (_manualSync && (details.value['needsAttention'] as num? ?? 0) > 0) ||
            _protocolIdentity != protocolIdentity ||
            _protocolVerifiedAt == null ||
            DateTime.now().difference(_protocolVerifiedAt!) >=
                const Duration(minutes: 5)) {
          // One PC's verified school-owned GS /exec link is stored centrally.
          // Every other authenticated PC adopts that SAME school's latest
          // broker-authoritative link during its existing bounded health check.
          // Never copy secrets/URLs through ordinary school records or overwrite
          // pending local operations with another device's configuration.
          await ManagedSchoolSession.callForSchool(
            _activeSchoolSyncId,
            'managed/session',
            {},
          );
          final verifiedConfig = await CentralSchoolCloud.saved();
          if (verifiedConfig['managed'] != true ||
              verifiedConfig['schoolId'] != _activeSchoolSyncId ||
              verifiedConfig['uid'] != central['uid']) {
            throw StateError('School connection changed during GS refresh.');
          }
          if (verifiedConfig['scriptUrl'] != central['scriptUrl']) {
            // Rebind first; do not send existing records to an obsolete URL.
            unawaited(activateCurrentConnections(allowPairing: false));
            return;
          }
          final forceFreshCheck = _failures > 0 ||
              (_manualSync &&
                  ((details.value['needsAttention'] as num? ?? 0) > 0 ||
                      (details.value['pending'] as num? ?? 0) > 0));
          final health = await ManagedSchoolSession.callForSchool(
            _activeSchoolSyncId,
            'managed/storage/check',
            forceFreshCheck ? const {'fresh': true} : const <String, dynamic>{},
          );
          metrics['storageChecks'] = metrics['storageChecks']! + 1;
          if (health['recordSyncVersion'] != 2 ||
              health['brokerRecordSyncVersion'] != 2)
            throw StateError(
              'School sync protocol mismatch: broker ${health['brokerRecordSyncVersion'] ?? 'unknown'}, school Script ${health['recordSyncVersion'] ?? 'unknown'}; required 2/2. Update the existing school Script deployment to the supplied bundle version; keep School ID/root/secret and /exec URL. Pending data retained.',
            );
          _sheetAuditSupported = WindowsSheetIntegrity.supported(health);
          _deltaBatchSupported = health['recordDeltaBatchVersion'] == 1;
          _monitorHandoffSupported = health['brokerSyncHandoffMonitorVersion']==1;
          WindowsFirebaseRemote.edgeDeliverySupported =
              health['brokerEdgeDeliveryVersion'] == 1;
          WindowsFirebaseRemote.personDeleteHandoffSupported =
              health['brokerPersonDeleteHandoffVersion'] == 1 &&
              health['deleteEverywhereVersion'] == 1;
          WindowsFirebaseRemote.documentStageSupported =
              health['brokerDocumentStageVersion'] == 1 &&
              health['documentVersions'] == 1 &&
              health['uploadResumableVersion'] == 1;
          WindowsFirebaseRemote.documentReplacementStageSupported =
              WindowsFirebaseRemote.documentStageSupported &&
              health['brokerDocumentReplacementStageVersion'] == 1;
          WindowsFirebaseRemote.photoRecordStageSupported =
              health['brokerPhotoRecordStageVersion'] == 1 &&
              health['recordSyncVersion'] == 2 &&
              health['uploadResumableVersion'] == 1;
          WindowsFirebaseRemote.photoReceiptSupported =
              health['brokerPhotoReceiptVersion'] == 1 &&
              health['photoReceiptVersion'] == 1;
          WindowsFirebaseRemote.recordWriteBatchSupported =
              health['recordWriteBatchVersion'] == 1 &&
              health['brokerRecordWriteBatchVersion'] == 1;
          WindowsFirebaseRemote.recordFieldPatchSupported =
              health['recordFieldPatchVersion'] == 1;
          WindowsFirebaseRemote.recordPointReadSupported =
              health['recordPointReadVersion'] == 1;
          if (!WindowsFirebaseRemote.recordFieldPatchSupported) {
            WindowsRuntimeDiagnostics.record('sync.field_patch_unsupported');
          }
          _recordDeltasSupported =
              health['recordDeltaRecordsVersion'] == 1 &&
              health['brokerRecordDeltaRecordsVersion'] == 1;
          _changeFeedSupported = health['brokerChangeFeedVersion'] == 1;
          if (_changeFeedSupported && automaticScheduleExpected)
            _remoteFeed.start(
              jsonEncode([_activeProfileId, _activeSchoolSyncId]),
              _activeSchoolSyncId,
            );
          else
            _remoteFeed.stop();
          _changeHeadsSupported =
              health['recordChangeHeadsVersion'] == 1 &&
              health['brokerChangeHeadsVersion'] == 1;
          await _configureLiveRuntime(Map<String,dynamic>.from(health),Map<String,dynamic>.from(central));
          _protocolIdentity = protocolIdentity;
          _protocolVerifiedAt = DateTime.now();
          await _autoRepairRecoverableAttention(
            syncOrigin,
            _activeSchoolSyncId,
            force: _manualSync,
          );
        }
        try {
          _admitBatch();
          _setCheckingCloud(false);
          if(AtomicBundlePilot.buildEnabled) {
            // Isolated TEST builds only: prepare the same QR/ID card generator
            // before any legacy Person outbox row is independently submitted.
            // Production and unpaired records retain the existing path.
            await SchoolPersonIdentity.preparePendingCreates(
              _activeSchoolSyncId,canAdmit:()=>!isPaused);
            final pendingParents=(await FirebaseFirestore.instance
                .collection('_windows_firebase_outbox').get()).docs;
            final targets=<String,Set<String>>{
              'studentId':<String>{},'teacherId':<String>{}};
            for(final row in pendingParents){
              final item=row.data(),collection=item['collection'],
                    id=item['documentId'];
              if(item['schoolId']==_activeSchoolSyncId &&
                 item['operation']=='set' && item['baseCloudRevision']=='' &&
                 id is String && id.isNotEmpty &&
                 !{'conflict','needsAttention'}.contains(item['syncState'])) {
                if(collection=='students_directory')targets['studentId']!.add(id);
                if(collection=='teachers_directory')targets['teacherId']!.add(id);
              }
            }
            if(WindowsPdfGenerationPolicy.generateOnRecordSave && targets.values.any((set)=>set.isNotEmpty)){
              await WindowsDocumentTemplates.publishChangedIdCards(
                affectedPeople:targets,onCardRepair:_recordActivity);
            }
            _admitBatch();
            await _measure('atomicPersonCardStage',()=>
              WindowsAtomicPersonCardCoordinator.run(
                _activeSchoolSyncId,canAdmit:()=>!isPaused));
            // Reuse the same saved fee/ledger/receipt outboxes; only the
            // isolated TEST owner can reserve or retire a complete triple.
            _admitBatch();
            await _measure('atomicFinancialStage',()=>
              WindowsAtomicFinancialCoordinator.run(
                _activeSchoolSyncId,canAdmit:()=>!isPaused));
            // Actual Windows Exam Center Save uses exam_center_results.
            // Pair that original row with its existing immutable PDF outbox.
            _admitBatch();
            await _measure('atomicPayrollRecoveryStage',()=>WindowsPayrollRecoveryPilot.run(_activeSchoolSyncId,canAdmit:()=>!isPaused));
            _admitBatch();
            await _measure('atomicExamMarksheetStage',()=>
              WindowsAtomicFinancialCoordinator.runExam(
                _activeSchoolSyncId,canAdmit:()=>!isPaused));
          }
          await _measure('recordUploadStage', () => _pushManagedOutbox());
          // Publish the durable queue/ACK state as soon as upload returns;
          // incoming reconciliation and read-only Drive receipt polling are
          // independent, so they must not prolong the outgoing sync display.
          await refreshDetails();
          if (details.value['displayState'] == 'idle' &&
              _activeProfileId == syncOrigin && !isPaused) {
            // Device responsibility ended at the durable Cloudflare ACK.
            // Subsequent Google Drive delivery belongs to the server.
            state.value = SchoolCloudState.synced;
          }
          unawaited(_refreshDriveDeliveries());
        } catch (e) {
          if (!windowsSyncRecovery(e).independentRecords &&
              !isRecordSyncConflict(e))
            rethrow;
          // A rejected write can concern an unchanged cloud head already in
          // our manifest. Admit one bounded record delta for these conflicts;
          // otherwise the normal unchanged-head shortcut would hide readback.
          final pending = await FirebaseFirestore.instance
              .collection('_windows_firebase_outbox')
              .get();
          if (FirebaseFirestore.instance.activeProfileId != syncOrigin)
            throw StateError('School changed before duplicate readback.');
          for (final row in pending.docs) {
            final item = row.data();
            if (item['syncState'] == 'conflict' &&
                item['schoolId'] == _activeSchoolSyncId &&
                _firebaseCollections.contains(item['collection'])) {
              _remoteCollections.add(item['collection'] as String);
            }
          }
        }
        // Admit outgoing durable work before optional integrity audits and
        // inbound recovery. These remain in the same school-scoped cycle but
        // no longer sit in front of the first record request.
        if (_sheetAuditSupported && (scheduledCheck || integrityAudit) && !isPaused) {
          final audit = await WindowsSheetIntegrity.audit(
            profile: syncOrigin,
            school: _activeSchoolSyncId,
            collections: _firebaseCollections.where((name) => name != 'backups').toList(),
            read: (collection, row) => ManagedSchoolSession.callForSchool(
              _activeSchoolSyncId, 'managed/integrity/audit',
              {'collection': collection, 'afterRow': row},
            ),
          );
          if ((audit['findings'] as List).isNotEmpty) {
            _recordActivity({
              'schoolId': _activeSchoolSyncId,
              'stage': 'repairDiagnosed', 'outcome': 'external_sheet_review_required',
              'failureCategory': 'configuration',
            });
          }
        }
        final inbox = await WindowsSyncInbox.pending(
          syncOrigin,
          _activeSchoolSyncId,
        );
        for (final row in inbox) {
          final event = row.data(), targets = event['records'] as Map? ?? {};
          if (event['reset'] == true) _remoteResetPending = true;
          for (final collection
              in (event['collections'] as List).cast<String>()) {
            if (event['reset'] == true || !targets.containsKey(collection)) {
              _remoteCollections.add(collection);
              _remoteRecordIds.remove(collection);
            } else if (!_remoteCollections.contains(collection)) {
              (_remoteRecordIds[collection] ??= <String>{}).addAll(
                (targets[collection] as List).cast<String>(),
              );
            }
          }
        }
        // At most one old own-school record download is admitted per cycle.
        // This is a recovery read, NOT a new full school/device sync.
        // Persist bounded retry evidence before any network call. A stalled
        // read remains visible if the broker fails or local edits block apply.
        final repairDb = FirebaseFirestore.instance;
        final observedRepairs = await repairDb.collection('_windows_sync_downloads').get();
        if (repairDb.activeProfileId != syncOrigin) {
          throw StateError('School changed before automatic download repair.');
        }
        final repairTargets = windowsStalledDownloadRepairTargets(
          schoolId: _activeSchoolSyncId,
          downloads: [for (final row in observedRepairs.docs) row.data()],
          allowedCollections: _firebaseCollections.toSet(),
          nowMillis: DateTime.now().millisecondsSinceEpoch,
        ).toSet();
        _stalledDownloadRepairDue = false;
        for (final row in observedRepairs.docs) {
          if (!repairTargets.contains(row.id) ||
              row.data()['schoolId'] != _activeSchoolSyncId) continue;
          _admitBatch();
          await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
            () => row.reference.set({
              'repairAttempts': (row.data()['repairAttempts'] as num? ?? 0).toInt() + 1,
              'repairLastAttemptAt': DateTime.now().millisecondsSinceEpoch,
            }, const SetOptions(merge: true)),
          );
          _recordActivity({
            'schoolId': _activeSchoolSyncId,
            'collection': row.id,
            'stage': 'repairDiagnosed',
            'outcome': 'stalled_record_download_verified_read_requested',
            'at': DateTime.now().millisecondsSinceEpoch,
          });
        }
        if (_manualSync) {
          final pending = await FirebaseFirestore.instance
              .collection('_windows_firebase_outbox')
              .get();
          if (FirebaseFirestore.instance.activeProfileId != syncOrigin)
            throw StateError(
              'School changed before manual conflict diagnosis.',
            );
          _remoteCollections.addAll(
            manualConflictReadCollections(
              pending.docs.map((row) => row.data()),
              school: _activeSchoolSyncId,
              allowed: _firebaseCollections.toSet(),
            ),
          );
        }
        await WindowsBackendBridge.repairIdenticalDocumentConflicts(
          _activeSchoolSyncId,canAdmit:()=>!isPaused);
        // Cloud reads/rendering for a derived repair must not block other data.
        if (WindowsPdfGenerationPolicy.generateOnRecordSave) {
          unawaited(WindowsDocumentTemplates.repairQueuedIdCards(
            _activeSchoolSyncId,canAdmit:()=>!isPaused).then<void>((_) {},
              onError:(Object _,StackTrace __) {}));
        }
        // Keep locally acknowledged people and their cards in the same priority
        // dependency job, ahead of unrelated cloud pulls and audits.
        final priorityCardFailure = await _measure('priorityCardStage', () => WindowsPersonCardSync.priorityPass(() async {
        await WindowsPersonCardSync.run(
          _activeSchoolSyncId,
          canAdmit: () => !isPaused,
          prepare: (targets) => WindowsPdfGenerationPolicy.generateOnRecordSave
            ? WindowsDocumentTemplates.publishChangedIdCards(
                affectedPeople: targets, onCardRepair: _recordActivity)
            : Future<void>.value(),
          pushParents: () => _pushManagedOutbox(),
          cardId: (collection, id, person) => WindowsBackendBridge.publishedIdCardOwnerIdForPerson(
            collection == 'students_directory' ? 'student' : 'teacher', id, person),
          sendCards: (ids) => WindowsBackendBridge.flushDocumentPending(
            canAdmit: () => !isPaused, respectBackoff: true,
            admitRow: (id, row) => ids.contains(id) &&
              (row['retryAtMillis'] as num? ?? 0) <= DateTime.now().millisecondsSinceEpoch,
            onActivity: _recordActivity),
          onActivity: _recordActivity,
        );
        }));
        if (FirebaseFirestore.instance.activeProfileId != syncOrigin)
          throw StateError('School changed during priority card sync.');
        if (WindowsFirebaseRemote.recordPointReadSupported) {
          await _measure('recordRepairStage', () => WindowsPendingSchoolSync.repair(
            explicitRetry: _manualSync,
            learnedAction:(module,category)=>learnedSyncRules.recommend(_activeSchoolSyncId,module,category),
            profileId: syncOrigin,
            school: _activeSchoolSyncId,
            canAdmit: () =>
                !isPaused &&
                (_quotaRetryAt == null ||
                    !_quotaRetryAt!.isAfter(DateTime.now())),
            onActivity: _recordActivity,
            read: (collection, id) => ManagedSchoolSession.callForSchool(
              _activeSchoolSyncId,
              'managed/records',
              {
                'operation': 'read',
                'collection': collection,
                'id': id,
                'syncProtocol': 2,
              },
            ),
          ));
        }
        _admitBatch();
        final restoreSchool=_activeSchoolSyncId;
        await syncLocalRestoreRequests(
          FirebaseFirestore.instance,
          restoreSchool,
          (body) => ManagedSchoolSession.callForSchool(
            restoreSchool,
            'managed/recycle',
            body,
          ),
          canAdmit: () => !isPaused && !_resetPaused && !_syncBlocked &&
              _activeProfileId==syncOrigin && _activeSchoolSyncId==restoreSchool &&
              FirebaseFirestore.instance.activeProfileId==syncOrigin &&
              FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']==restoreSchool &&
              !WindowsDailyAccessGuard.blockedFor(restoreSchool) &&
              !(_quotaRetryAt?.isAfter(DateTime.now())??false),
        );
        // Live delivery is consumed inside this same serial sync lane. Hints
        // never call the business writer or acknowledge a local upload.
        if(scheduledCheck||integrityAudit||_manualSync)_liveRuntime?.markPending();
        if(_liveRuntime?.pendingWork??false) {
          _admitBatch();
          await _measure('liveRecordDownloadStage',()=>_liveRuntime!.run());
        }
        // Publication must use the same verified school inputs on every PC.
        // Merge cloud records first; applySyncedDocument retains pending edits.
        if (_lastPull == null ||
            DateTime.now().difference(_lastPull!) >= reconciliationInterval ||
            scheduledCheck ||
            integrityAudit ||
            _remoteCollections.isNotEmpty ||
            _remoteRecordIds.isNotEmpty ||
            _remoteResetPending ||
            repairTargets.isNotEmpty) {
          _admitBatch();
          final inventoryAudit = integrityAudit;
          final fullPull =
              inventoryAudit ||
              _lastPull == null ||
              DateTime.now().difference(_lastPull!) >= reconciliationInterval;
          Set<String>? selected = fullPull
              ? null
              : <String>{..._remoteCollections, ..._remoteRecordIds.keys};
          // The durable manifest remains valid across restarts. Process-local
          // _lastPull must not force one delta request per collection at launch.
          if (!integrityAudit &&
              _changeHeadsSupported &&
              (fullPull || _remoteResetPending || _remoteRecordIds.isEmpty)) {
            _setCheckingCloud(true);
            final changed = await _managedChangedCollections(
              _activeSchoolSyncId,
              (known) => WindowsFirebaseRemote.readManagedHeads(
                _activeSchoolSyncId,
                known,
              ),
              recordDeltas: _recordDeltasSupported,
            );
            _admitBatch();
            selected = {..._remoteCollections, ...changed, ...repairTargets};
          }
          selected = selected == null ? null : {...selected, ...repairTargets};
          final remoteGenerationAtRead = _remoteChangeGeneration;
          if (selected == null || selected.isNotEmpty) {
            _setCheckingCloud(false);
            await _measure('recordDownloadStage', () => _pullManagedChanges(
              verifyInventory: inventoryAudit,
              selectedCollections: selected,
              repairCollections: repairTargets,
              targetRecordIds: fullPull || inventoryAudit || _remoteResetPending
                  ? null
                  : {
                      for (final entry in _remoteRecordIds.entries)
                        if (!_remoteCollections.contains(entry.key))
                          entry.key: {...entry.value},
                    },
            ));
          }
          if (remoteGenerationAtRead == _remoteChangeGeneration) {
            _remoteResetPending = false;
            if (_lastManagedApplyVerified)
              await WindowsSyncInbox.applied(
                syncOrigin,
                _activeSchoolSyncId,
                inbox,
              );
            if (selected == null) {
              _remoteCollections.clear();
              _remoteRecordIds.clear();
            } else {
              _remoteCollections.removeAll(selected);
              for (final collection in selected)
                _remoteRecordIds.remove(collection);
            }
          }
          if (FirebaseFirestore.instance.activeProfileId != syncOrigin)
            throw StateError('School changed after record download.');
          await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
            () => FirebaseFirestore.instance
                .collection('_windows_sync_status')
                .doc('record-download')
                .set({'verifiedAt': DateTime.now().millisecondsSinceEpoch}),
          );
          _lastPull = DateTime.now();
          // If fresh cloud revisions landed while local outbox items remain in
          // conflict/needsAttention, run a fast bounded self-repair follow-up.
          if (_lastManagedApplyVerified &&
              (details.value['needsAttention'] as num? ?? 0) > 0) {
            await _autoRepairRecoverableAttention(_activeProfileId, _activeSchoolSyncId);
            _rerunRequested = true;
          }
          // Only admitted work reaches this pull; idle polling is hourly.
          completedReconciliation = scheduledCheck;
        }
        _admitBatch();
        _setCheckingCloud(false);
        await _measure('cardRepairStage', () => WindowsIdCardReviews.repairPending(_activeSchoolSyncId, explicitRetry: _manualSync, onRepair: _recordActivity));
        final bootstrapRef = FirebaseFirestore.instance
            .collection('_windows_sync_status')
            .doc('id-card-publication-bootstrap-v2');
        final bootstrap = (await bootstrapRef.get()).data();
        final needsIdBootstrap =
            bootstrap?['schoolId'] != _activeSchoolSyncId ||
            bootstrap?['version'] != 2;
        if (needsIdBootstrap && WindowsPdfGenerationPolicy.generateOnRecordSave) {
          final missing = await WindowsDocumentTemplates.missingIdCardTargets();
          for (final kind in missing.entries) {
            for (final id in kind.value) {
              _noteIdInput(
                kind.key == 'studentId'
                    ? 'students_directory'
                    : 'teachers_directory',
                id,
              );
            }
          }
        }
        // A one-time renderer upgrade only schedules teacher cards; it does
        // not request a full school download or reset any existing operation.
        final teacherLayoutRef = FirebaseFirestore.instance.collection('_windows_sync_status').doc('teacher-personal-card-layout-v2');
        final teacherLayout = (await teacherLayoutRef.get()).data();
        final needsTeacherLayout = teacherLayout?['schoolId'] != _activeSchoolSyncId;
        if (needsTeacherLayout && WindowsPdfGenerationPolicy.generateOnRecordSave) {
          final teachers = await FirebaseFirestore.instance.collection('teachers_directory').get();
          if (FirebaseFirestore.instance.activeProfileId != syncOrigin) throw StateError('School changed during teacher card upgrade.');
          for (final teacher in teachers.docs) {
            if (teacher.data()['_syncDeleted'] != true && teacher.data()['deleted'] != true &&
                (teacher.data()['schoolId'] == null || teacher.data()['schoolId'] == _activeSchoolSyncId)) {
              _noteIdInput('teachers_directory', teacher.id);
            }
          }
        }
        final dependencyRows = await WindowsSyncDependencies.read(
          _activeSchoolSyncId,
        );
        for (final row in dependencyRows) {
          final input = row.data();
          _noteIdInput(
            input['collection'] as String,
            input['documentId'] as String,
          );
        }
        final idInputs = {
          for (final entry in _pendingIdInputs.entries)
            entry.key: {...entry.value},
        };
        _pendingIdInputs.clear();
        final targets = windowsIdPublicationTargets(
          idInputs,
          audit: auditCards,
        );
        final publishIds = targets == null || targets.isNotEmpty;
        try {
          Object? preparationFailure;
          StackTrace? preparationStack;
          if (publishIds && WindowsPdfGenerationPolicy.generateOnRecordSave) {
            try {
              await WindowsDocumentTemplates.publishChangedIdCards(
                affectedPeople: targets,
                onCardRepair: _recordActivity,
              );
            } catch (error, stack) {
              if (FirebaseFirestore.instance.activeProfileId != syncOrigin ||
                  error is! IdCardPreparationFailure)
                rethrow;
              preparationFailure = error;
              preparationStack = stack;
            }
          }
          // Reconciliation can reopen a lost-ACK operation even without cards.
          {
            try {
              _admitBatch();
              await _pushManagedOutbox();
            } catch (e) {
              if (!windowsSyncRecovery(e).independentRecords &&
                  !isRecordSyncConflict(e))
                rethrow;
            }
          }
          final documentQueue = await FirebaseFirestore.instance
              .collection('_windows_document_outbox')
              .get();
          final ownerChanges =
              idInputs.containsKey('students_directory') ||
              idInputs.containsKey('teachers_directory');
          if (auditCards || ownerChanges || documentQueue.docs.isNotEmpty) {
            await runDocumentAndDownloadStages(
              documents: () async {
                _admitBatch();
                await WindowsBackendBridge.flushDocumentPending(
                  canAdmit: () => !isPaused,
                  respectBackoff: true,
                  onActivity: _recordActivity,
                );
              },
              download: () async {},
            );
          }
          // Drain verified packages even when a different owner's preparation
          // failed. Never mark bootstrap/dependencies complete for that failure.
          if (preparationFailure != null) {
            Error.throwWithStackTrace(preparationFailure, preparationStack!);
          }
          priorityCardFailure?.rethrowFailure();
          await WindowsSyncDependencies.complete(
            _activeSchoolSyncId,
            dependencyRows,
          );
          if (needsTeacherLayout && WindowsPdfGenerationPolicy.generateOnRecordSave) {
            if (FirebaseFirestore.instance.activeProfileId != syncOrigin) throw StateError('School changed during teacher card upgrade.');
            await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() => teacherLayoutRef.set({
              'schoolId': _activeSchoolSyncId, 'completedAt': DateTime.now().millisecondsSinceEpoch,
            }));
          }
          if (needsIdBootstrap && WindowsPdfGenerationPolicy.generateOnRecordSave) {
            if (FirebaseFirestore.instance.activeProfileId != syncOrigin)
              throw StateError(
                'School changed during ID publication bootstrap.',
              );
            await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
              () => bootstrapRef.set({
                'schoolId': _activeSchoolSyncId,
                'version': 2,
                'completedAt': DateTime.now().millisecondsSinceEpoch,
              }),
            );
          }
        } catch (_) {
          if (_activeProfileId == syncOrigin) {
            for (final entry in idInputs.entries) {
              (_pendingIdInputs[entry.key] ??= <String>{}).addAll(entry.value);
            }
          }
          rethrow;
        }
        _admitBatch();
        await refreshDetails();
        if ((details.value['needsAttention'] as num? ?? 0) > 0)
          throw PendingSyncAttention(
            (details.value['needsAttention'] as num).toInt(),
            (details.value['conflictCount'] as num? ?? 0).toInt(),
          );
        final deviceUploadPending = (details.value['pending'] as num? ?? 0) > 0;
        final inboundReconciliationPending =
            (details.value['incomingPending'] as num? ?? 0) > 0;
        if (deviceUploadPending || inboundReconciliationPending) {
          // Incoming cloud changes/Drive receipts are NOT outgoing PC writes.
          // Preserve their reconciliation evidence without reactivating an
          // already ACKed device's foreground Syncing/Pending state.
          // Legacy Drive requests are visible for review but are not serviced
          // by the managed protocol. Their presence must not spin this engine.
          // Queue presence is not a new mutation. Re-dispatching unchanged
          // blocked/legacy rows every 250 ms creates an infinite upload loop.
          // Only the durable commit callback requests an immediate rerun.
          final deadline = nextWindowsQueueRetry(
            (details.value['liveQueue'] as List).cast<Map<String, dynamic>>(),
            DateTime.now().millisecondsSinceEpoch,
          );
          if (deadline != null) {
            _nextRetry = DateTime.fromMillisecondsSinceEpoch(deadline);
            _dispatch.request(_nextRetry!.difference(DateTime.now()));
          }
          if(verifiedTransferTiming.sequence>transferSequenceAtStart &&
              (details.value['liveQueue'] as List).any((r)=>r is Map&&r['_queueCollection']=='_windows_firebase_outbox'&&
                {'pending','retry',null}.contains(r['syncState'])&&(r['retryAtMillis'] as num? ?? 0)<=DateTime.now().millisecondsSinceEpoch))_rerunRequested=true;
          state.value = deviceUploadPending
              ? SchoolCloudState.syncPending
              : SchoolCloudState.synced;
          return;
        }
        await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
          () => FirebaseFirestore.instance
              .collection('_windows_sync_status')
              .doc('last')
              .set({
                'successfulAt': DateTime.now().millisecondsSinceEpoch,
                if (completedReconciliation)
                  'checkpointAt': DateTime.now().millisecondsSinceEpoch,
                if (!completedReconciliation && lastVerifiedCheckpoint != null)
                  'checkpointAt':
                      lastVerifiedCheckpoint!.millisecondsSinceEpoch,
              }),
        );
        lastSuccessfulSync = DateTime.now();
        if (completedReconciliation) {
          lastVerifiedCheckpoint = lastSuccessfulSync;
          _schedule.armCheckpoint(_lastIntegrityAttempt ?? DateTime.now());
        }
        _failures = 0;
        _nextRetry = null;
        state.value = SchoolCloudState.synced;
        return;
      }
      final firebaseStatus = await WindowsFirebaseRemote.status();

      String? projectId;
      String? idToken;

      if (firebaseStatus.authenticated &&
          firebaseStatus.projectId.trim().isNotEmpty) {
        projectId = firebaseStatus.projectId.trim();
        idToken = await WindowsFirebaseRemote.freshIdToken();

        // Never sync into a profile that no longer matches the live Firebase
        // connection. This protects against a connection switch racing a timer.
        if (_activeFirebaseProject.isNotEmpty &&
            projectId != _activeFirebaseProject) {
          unawaited(activateCurrentConnections(allowPairing: false));
          return;
        }

        _admitBatch();
        await _pushFirebaseOutbox(projectId: projectId, idToken: idToken);
        _admitBatch();
        await _pullFirebase(projectId: projectId, idToken: idToken);
      }

      final scriptUrl = await _googleScriptUrl();
      if (_activeGoogleUrl.isNotEmpty && scriptUrl != _activeGoogleUrl) {
        unawaited(activateCurrentConnections(allowPairing: false));
        return;
      }

      if (scriptUrl.isNotEmpty && central.isEmpty) {
        _admitBatch();
        await _pullGoogleSnapshot(scriptUrl);
      }

      if (scriptUrl.isNotEmpty && central.isEmpty) {
        _admitBatch();
        await WindowsBackendBridge.flushPending(
          canAdmit: () => !isPaused,
          respectBackoff: true,
          onActivity: _recordActivity,
        );
      }

      if (central['managed'] == true) {
        _admitBatch();
        await WindowsBackendBridge.flushDocumentPending(
          canAdmit: () => !isPaused,
          respectBackoff: true,
          onActivity: _recordActivity,
        );
      }

      _admitBatch();
      lastSuccessfulSync = DateTime.now();
      if (_activeProfileId == syncOrigin) state.value = SchoolCloudState.synced;
    } on _SyncAdmissionPaused {
      // A safe boundary was reached. Pending operations and ACKs remain intact.
    } catch (e) {
      if (_activeProfileId != syncOrigin) return;
      recoveryDecision = windowsSyncRecovery(e);
      if (e.toString().contains('Google Drive not linked')) {
        lastError = 'Google Drive not linked';
        state.value = SchoolCloudState.driveDisconnected;
      } else {
        lastError = '${recoveryDecision!.message}\n($e)';
      }
      if (recoveryDecision!.kind == SyncFailureKind.configuration ||
          recoveryDecision!.kind == SyncFailureKind.server ||
          recoveryDecision!.kind == SyncFailureKind.authorization ||
          recoveryDecision!.kind == SyncFailureKind.unknown) {
        // Force fresh protocol/session verification on the next self-repair cycle.
        _protocolVerifiedAt = null;
        _protocolIdentity = null;
      }
      if (recoveryDecision!.kind == SyncFailureKind.networkPath ||
          recoveryDecision!.kind == SyncFailureKind.timeout ||
          recoveryDecision!.kind == SyncFailureKind.server) {
        // Normal record-upload failures must arm the same recovery owner as
        // change-feed failures. A verified later connection may reopen the
        // original CAS operation, without touching quota or other schools.
        _networkUnavailableSchool = _activeSchoolSyncId;
      }
      _failures++;
      final learnedFloor=WindowsSharedRepairKnowledge.value('retry_floor',_activeSchoolSyncId,
        category:recoveryDecision!.kind.name);
      final originalDelay=recoveryDecision!.delay(_failures);
      final retryDelay=learnedFloor!=null && originalDelay<Duration(seconds:learnedFloor)
        ? Duration(seconds:learnedFloor) : originalDelay;
      _nextRetry = recoveryDecision!.retry
          ? syncRetryDeadline(now: DateTime.now(), previous: _nextRetry,
              delay: retryDelay)
          : null;
      if (recoveryDecision!.kind == SyncFailureKind.quota) {
        _quotaRetryAt = _nextRetry;
        try {
          await FirebaseFirestore.instance.collection('_windows_sync_status').doc('provider-pressure').set({
            'version': 1, 'schoolId': _activeSchoolSyncId,
            'observedAtMillis': DateTime.now().millisecondsSinceEpoch,
            'retryAtMillis': _nextRetry!.millisecondsSinceEpoch,
          });
        } catch (_) { /* In-memory admission stays closed if diagnostic persistence fails. */ }
      }
      if (_activeProfileId != syncOrigin) return;
      if (recoveryHistory.length >= 100) recoveryHistory.removeAt(0);
      recoveryHistory.add({
        'atUtc': DateTime.now().toUtc().toIso8601String(),
        'category': recoveryDecision!.kind.name,
        'attempt': _failures,
        'outcome': recoveryDecision!.retry
            ? 'retained_for_retry'
            : 'retained_for_review',
      });
      try {
        await _persistRepairHistory(syncOrigin);
      } catch (_) {
        /* A failed diagnostic write never removes the durable queue. */
      }
      if (_activeProfileId == syncOrigin)
        state.value = SchoolCloudState.syncError;
    } finally {
      watch.stop();
      metrics['reconciliationMicros'] = watch.elapsedMicroseconds;
      _sample(lastError == null ? 'syncCycleMicros' : 'syncCycleFailureMicros', watch.elapsedMicroseconds);
      _checkingCloud = false;
      _syncing = false;
      if (isPaused && _activeProfileId == syncOrigin)
        state.value = SchoolCloudState.syncPending;
      await refreshDetails();
      if (_activeProfileId==syncOrigin && verifiedTransferTiming.complete(
          startSequence:transferSequenceAtStart,micros:watch.elapsedMicroseconds,
          now:DateTime.now().millisecondsSinceEpoch,idle:lastError==null&&details.value['displayState']=='idle')) {
        final timingSchool=_activeSchoolSyncId, snapshot=verifiedTransferTiming.snapshot(_activeSchoolSyncId);
        try {
          await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(() async {
            if(FirebaseFirestore.instance.activeProfileId!=syncOrigin||_activeSchoolSyncId!=timingSchool)return;
            await FirebaseFirestore.instance.collection('_windows_sync_status').doc('last-transfer').set(snapshot);
          });
        } catch (_) { /* Optional timing evidence never changes queue completion. */ }
        if(_activeProfileId==syncOrigin)await refreshDetails();
      }
      if (_activeProfileId == syncOrigin &&
          FirebaseFirestore.instance.activeProfileId == syncOrigin &&
          ((lastError != null &&
              recoveryDecision?.retry == true &&
              _failures <= 5) ||
          _rerunRequested ||
          (lastError == null &&
              (_remoteCollections.isNotEmpty ||
                  _remoteRecordIds.isNotEmpty ||
                  _remoteResetPending ||
                  _pendingIdInputs.isNotEmpty)))) {
        // A durable mutation arriving during this pass is not an ordinary
        // reconciliation poll. Re-admit it immediately when the prior pass
        // succeeded or the existing recovery policy permits independent work.
        // scheduleSoon still enforces school identity, pause, quota and retry.
        final immediateMutation = _rerunRequested &&
            (lastError == null ||
                recoveryDecision?.independentRecords == true);
        _rerunRequested = false;
        scheduleSoon(
          localMutation: immediateMutation,
          delay: immediateMutation
              ? Duration.zero
              : lastError == null
                  ? const Duration(milliseconds: 250)
                  : schoolRetryDelay(_failures),
        );
      }
    }
  }

  bool _manualSync = false;

  /// Guardian may repair the owner's local timer, never its queue or ACKs.
  bool get automaticScheduleExpected =>
      _initialized &&
      automaticSyncEnabled &&
      !_syncBlocked &&
      !_resetPaused &&
      !isPaused &&
      _activeSchoolSyncId.isNotEmpty &&
      FirebaseFirestore.instance.activeProfileId == _activeProfileId;
  bool get automaticScheduleRunning =>
      _schedule.reconciliation?.isActive == true;
  bool get retryDispatchExpected =>
      automaticScheduleExpected &&
      !_syncing &&
      _activating == 0 &&
      canRestoreOwnerDispatch(
        retryAllowed: recoveryDecision?.retry != false,
        admittedAt: _dispatch.scheduledAt,
        nextRetry: _nextRetry,
        quotaRetry: _quotaRetryAt,
      );
  bool get retryDispatchRunning => _dispatch.running;
  bool get checkpointTimerExpected =>
      automaticScheduleExpected && !_syncing && _schedule.checkpointExpected;
  bool get checkpointTimerRunning => _schedule.checkpointRunning;
  void repairRetryDispatch({required String school, required String profile}) {
    if (!retryDispatchExpected ||
        school != _activeSchoolSyncId ||
        profile != _activeProfileId) {
      throw StateError('Owner dispatch repair is not admitted.');
    }
    // Restores the captured deadline only. It does not call syncNow, reset
    // backoff, select a queue item or authorize a business retry.
    _dispatch.repair();
  }

  void repairCheckpointTimer({
    required String school,
    required String profile,
  }) {
    if (!checkpointTimerExpected ||
        school != _activeSchoolSyncId ||
        profile != _activeProfileId) {
      throw StateError('Owner checkpoint timer repair is not admitted.');
    }
    _schedule.repairCheckpoint();
  }

  void repairAutomaticSchedule({
    required String school,
    required String profile,
  }) {
    if (!automaticScheduleExpected ||
        school != _activeSchoolSyncId ||
        profile != _activeProfileId) {
      throw StateError('Automatic scheduling is paused or the school changed.');
    }
    if (automaticScheduleRunning) return;
    // No immediate sync, backoff reset, pause override or business submission.
    // Subsequent timer ticks still enter scheduleSoon's owner admission policy.
    _schedule.repairReconciliationTimer(reconciliationInterval);
  }

  Future<void> setAutoSyncInterval(int minutes) async {
    if (!autoSyncIntervals.contains(minutes)) {
      throw ArgumentError.value(minutes, 'minutes');
    }
    final origin = _activeProfileId;
    final db = FirebaseFirestore.instance;
    if (db.activeProfileId != origin) return;
    await db.collection('_windows_sync_status').doc('settings').set(
      {'autoSyncIntervalMinutes': minutes}, const SetOptions(merge: true),
    );
    if (_activeProfileId != origin || db.activeProfileId != origin) return;
    autoSyncIntervalMinutes = minutes;
    _changeWatch.updateInterval(Duration(minutes: minutes == 0 ? 60 : minutes));
    await refreshDetails();
  }

  Future<void> setAutomaticSync(bool enabled) async {
    final origin = _activeProfileId;
    await FirebaseFirestore.instance
        .collection('_windows_sync_status')
        .doc('settings')
        .set({'automaticSync': enabled}, const SetOptions(merge: true));
    if (_activeProfileId != origin) return;
    automaticSyncEnabled = enabled;
    if (!enabled) {
      _dispatch.cancel();
      _remoteFeed.stop();
      _rerunRequested = false;
    } else
      scheduleSoon();
    await refreshDetails();
  }

  bool _rerunRequested = false;
  /// Turn off the temporary pause without resetting provider backoff or forcing a full audit.
  Future<void> resumeAutomaticSync() async {
    final origin = _activeProfileId;
    final generation = ++_pauseGeneration;
    final ref = FirebaseFirestore.instance.collection('_windows_sync_status').doc('pause');
    final write = _pauseWrite.catchError((Object _) {}).then((_) =>
      ref.set({'pausedUntilMillis':0,'startedAtMillis':0}));
    _pauseWrite = write;
    await write;
    if (_activeProfileId != origin || generation != _pauseGeneration) return;
    _pause.resume();
    _pauseTimer?.cancel();
    await refreshDetails();
    scheduleSoon(delay:Duration.zero);
  }

  Future<void> requestSync() async {
    final generation = ++_pauseGeneration;
    final origin = _activeProfileId;
    final ref = FirebaseFirestore.instance
        .collection('_windows_sync_status')
        .doc('pause');
    // Persist cancellation before admitting resumed work.
    final write = _pauseWrite
        .catchError((Object _) {})
        .then((_) => ref.set({'pausedUntilMillis': 0, 'startedAtMillis': 0}));
    _pauseWrite = write;
    await write;
    if (_activeProfileId != origin || generation != _pauseGeneration) return;
    _pause.resume();
    _pauseTimer?.cancel();
    if (_syncing) _rerunRequested = true;
    _dispatch.cancel();
    _nextRetry = null;
    recoveryDecision = null;
    _failures = 0;
    _manualSync = true;
    try {
      await SchoolCloudEngine.current.verify();
      await syncNow();
      await _refreshDriveDeliveries(force: true);
      await refreshDetails();
    } finally {
      _manualSync = false;
    }
  }

  /// One reviewed transient record/document retry through the same serial admission lane.
  /// It never clears a queue, replaces operation IDs, or resumes a user pause.
  Future<void> retryRecoverableOperation({
    required String queueCollection,
    required String queueId,
    required String expectedOperationId,
    required String expectedSchoolId,
  }) async {
    final documentRetry = queueCollection == '_windows_document_outbox';
    final operationField = documentRetry ? 'documentRevision' : 'operationId';
    if (!documentRetry && queueCollection != '_windows_firebase_outbox') {
      throw StateError('This queue requires its own verified recovery action.');
    }
    if (_syncing ||
        _activating > 0 ||
        _syncBlocked ||
        _resetPaused ||
        isPaused) {
      throw StateError(
        'Sync is busy, paused, or unavailable. Pending data retained.',
      );
    }
    _syncing = true;
    final db = FirebaseFirestore.instance, origin = _activeProfileId;
    bool reviewedSignature(Map<String,dynamic>? row) => documentRetry && row!=null &&
      row['syncState']=='needsAttention' && row['failureCategory']=='configuration' &&
      row['failureCode']=='SCRIPT_SIGNED_RESPONSE_UNVERIFIED' && row['deleted']!=true;
    bool valid(Map<String, dynamic>? row) =>
        row != null &&
        row[operationField] == expectedOperationId &&
        expectedOperationId.isNotEmpty &&
        row['schoolId'] == expectedSchoolId &&
        expectedSchoolId == _activeSchoolSyncId &&
        db.activeProfileId == origin &&
        _activeProfileId == origin &&
        (reviewedSignature(row) ||
            {'retry', 'needsAttention'}.contains(row['syncState']) &&
            {'networkPath', 'timeout', 'server'}.contains(row['failureCategory']));
    try {
      final ref = db.collection(queueCollection).doc(queueId);
      final row = (await ref.get()).data();
      if (!valid(row))
        throw StateError('Retry is stale or requires administrator review.');
      final central = await CentralSchoolCloud.saved();
      if (central['managed'] != true ||
          central['schoolId'] != expectedSchoolId ||
          central['storageReady'] != true)
        throw StateError('Verified managed school storage required.');
      ManagedSchoolSession.verifyBuildEndpoint(
        central['endpoint']?.toString() ?? '',
      );
      await SchoolCloudEngine.current.verify();
      if (SchoolCloudEngine.current.identity != null &&
          !SchoolCloudEngine.current.canOpen) {
        throw StateError('School authorization needs verification.');
      }
      _admitBatch();
      final health = await ManagedSchoolSession.callForSchool(
        expectedSchoolId,
        'managed/storage/check',
        {},
      );
      if (health['success'] != true || health['schoolId'] != expectedSchoolId ||
          health['storageReady'] != true || health['recordSyncVersion'] != 2 ||
          health['brokerRecordSyncVersion'] != 2) {
        throw StateError('School sync protocol verification required.');
      }
      if (!valid((await ref.get()).data()))
        throw StateError('Operation changed during retry preparation.');
      if (reviewedSignature(row)) {
        final reopened = await db.resumeDocumentOutboxAfterReconnect(
          ref,
          row!,
          schoolId: expectedSchoolId,
          retryAtMillis: DateTime.now().millisecondsSinceEpoch,
          reviewedSignedResponse: true,
        );
        if (!reopened) throw StateError('Document changed; original work retained.');
      } else if (row!['syncState'] == 'needsAttention') {
        final nowMillis = DateTime.now().millisecondsSinceEpoch;
        final reopened = documentRetry
            ? await db.resumeDocumentOutboxAfterReconnect(
                ref,
                row,
                schoolId: expectedSchoolId,
                retryAtMillis: nowMillis,
                reviewedServerRetry: row['failureCategory'] == 'server',
              )
            : await db.recordOutboxFailure(
                ref,
                row,
                state: 'retry',
                failureCategory: row['failureCategory'] as String,
                retryCount: 0,
                retryAtMillis: nowMillis,
                error: 'Explicit administrator retry admitted; original operation retained.',
              );
        if (!reopened) throw StateError('Pending operation changed; original work retained.');
      }
      _admitBatch();
      bool admit() =>
          db.activeProfileId == origin &&
          _activeProfileId == origin &&
          !isPaused;
      if (documentRetry) {
        await WindowsBackendBridge.flushDocumentPending(
          canAdmit: admit,
          admitRow: (id, record) => id == queueId && valid(record),
          onActivity: _recordActivity,
        );
      } else {
        await _pushManagedOutbox(
          onlyQueueId: queueId,
          onlyOperationId: expectedOperationId,
          canAdmit: admit,
        );
      }
      final remaining = (await ref.get()).data();
      if (remaining?[operationField] == expectedOperationId) {
        throw StateError(
          'Operation remains pending; completion is unverified.',
        );
      }
    } finally {
      _checkingCloud = false;
      _syncing = false;
      await refreshDetails();
      if (_rerunRequested) {
        _rerunRequested = false;
        scheduleSoon();
      }
    }
  }

  Future<void> _pushManagedOutbox({
    String? onlyQueueId,
    String? onlyOperationId,
    bool excludeNotices = false,
    bool Function()? canAdmit,
  }) async {
    final profile = _activeProfileId, school = _activeSchoolSyncId;
    bool admit() => !isPaused && !_resetPaused && !_syncBlocked &&
        _activeProfileId == profile && _activeSchoolSyncId == school &&
        FirebaseFirestore.instance.activeProfileId == profile &&
        FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] == school &&
        !WindowsDailyAccessGuard.blockedFor(school) &&
        !(_quotaRetryAt?.isAfter(DateTime.now()) ?? false) &&
        (canAdmit?.call() ?? true);
    bool independent(Map<String, dynamic> item) =>
        onlyOperationId == null && onlyQueueId == null &&
        !{'fee_payments', 'fee_ledger'}.contains(item['collection']) &&
        (!independentExistingPersonPatch(item) || WindowsFirebaseRemote.recordFieldPatchSupported) &&
        canParallelStageRecord(item, school,
          edgeDeliverySupported: WindowsFirebaseRemote.edgeDeliverySupported);
    if (!admit()) return;
    // Cloudflare can independently accept a standalone school notice while
    // preparing a student/teacher original. The exact existing dependency
    // policy selects only safe, same-school messages; no Google ACK is inferred.
    if (onlyQueueId == null && !excludeNotices &&
        WindowsFirebaseRemote.edgeDeliverySupported) {
      final db = FirebaseFirestore.instance;
      final snapshot = await db.collection('_windows_firebase_outbox').get();
      if (!admit() || db.activeProfileId != profile ||
          db.activeProfileIdentity['schoolSyncId'] != school)
        throw StateError('School changed before parallel Cloudflare admission.');
      final rows = <Map<String, dynamic>>[];
      for (final row in snapshot.docs) {
        final item = row.data();
        final queued = item['queuedAt'];
        rows.add({...item, 'queueId': row.id,
          'queuedAtMillis': queued is Timestamp
              ? queued.millisecondsSinceEpoch
              : queued is num ? queued.toInt() : 0});
      }
      final notice = oldestIndependentNotice(rows,
          schoolId: school, nowMillis: DateTime.now().millisecondsSinceEpoch);
      if (notice != null) {
        // Both original local CAS attempts are joined, even on errors.
        await runIndependentCloudAdmissions(
          () => _pushManagedOutbox(
              excludeNotices: true, canAdmit: canAdmit),
          () => _pushManagedOutbox(
              onlyQueueId: notice['queueId'] as String,
              onlyOperationId: notice['operationId'] as String,
              canAdmit: canAdmit),
        );
        return;
      }
    }
    if (onlyOperationId == null) {
      await SchoolPersonIdentity.preparePendingCreates(_activeSchoolSyncId,
        canAdmit: admit);
    }
    // A preflight batch may contain notices: never pre-send them from the
    // people lane while the dedicated notice attempt is in flight.
    final batchReplies = onlyOperationId == null && !excludeNotices
        ? await WindowsFirebaseRemote.prepareManagedBatch(
            _activeSchoolSyncId,
            canAdmit: admit,
          )
        : <String, Object>{};
    if (batchReplies.isNotEmpty)
      metrics['recordWriteRequests'] = metrics['recordWriteRequests']! + 1;
    final canonical = <String, Map<String, dynamic>>{};
    await WindowsPendingSchoolSync.flush(
      profileId: _activeProfileId,
      onlyQueueId: onlyQueueId,
      onlyOperationId: onlyOperationId,
      excludeCollection: excludeNotices ? 'school_notices' : null,
      respectBackoff: onlyOperationId == null,
      diagnoseUnclassified: _manualSync,
      parallelAdmission: independent,
      onActivity: _recordActivity,
      canAdmit: admit,
      send: (c, id, op, data) async {},
      prepareVersioned: (ref, item) =>
          WindowsFirebaseRemote.prepareQueuedRecord(
            ref,
            item,
            _activeSchoolSyncId,
          ),
      canonicalForAck: (item) => canonical[item['operationId']],
      sendVersioned: (item) async {
        // Refill only after this bounded batch has been consumed. Dedicated
        // parent/file/delete paths retain the original serial admission rules.
        if (onlyOperationId == null && !excludeNotices &&
            !independent(item) &&
            batchReplies.isEmpty &&
            WindowsFirebaseRemote.recordWriteBatchSupported &&
            item['operation'] == 'set' &&
            !{
              'students_directory',
              'teachers_directory',
              'documents',
              'backups',
              'school_config',
              'fee_payments',
              'fee_ledger',
            }.contains(item['collection'])) {
          final next = await WindowsFirebaseRemote.prepareManagedBatch(
            _activeSchoolSyncId,
            canAdmit: admit,
          );
          if (next.isNotEmpty) {
            batchReplies.addAll(next);
            metrics['recordWriteRequests'] =
                metrics['recordWriteRequests']! + 1;
          }
        }
        if (!batchReplies.containsKey(item['operationId']))
          metrics['recordWriteRequests'] = metrics['recordWriteRequests']! + 1;
        final queuedAt = item['queuedAt'];
        final queuedMillis = queuedAt is Timestamp
            ? queuedAt.millisecondsSinceEpoch
            : queuedAt is num
            ? queuedAt.toInt()
            : null;
        final queueWait = queuedMillis == null ? null :
            (DateTime.now().millisecondsSinceEpoch - queuedMillis)
                .clamp(0, 1 << 53).toInt();
        if (queueWait != null) metrics['lastQueueWaitMillis'] = queueWait;
        final origin = FirebaseFirestore.instance.activeProfileId;
        final school = _activeSchoolSyncId;
        final watch = Stopwatch()..start();
        final batched = batchReplies.remove(item['operationId']);
        if (batched is CentralCloudException) throw batched;
        final reply = await WindowsFirebaseRemote.syncManagedRecord(
          item,
          _activeSchoolSyncId,
          batchReply: batched is Map<String, dynamic> ? batched : null,
        );
        watch.stop();
        metrics['lastRecordAckMicros'] =
            batched is Map && batched['batchRequestMicros'] is int
            ? batched['batchRequestMicros'] as int
            : watch.elapsedMicroseconds;
        // Consuming an already-verified batch receipt is not another cloud RTT.
        if (batched == null)
          _sample('cloudAckMicros', watch.elapsedMicroseconds);
        if (queueWait != null) _sample('queueWaitMillis', queueWait);
        final clientTiming = reply['clientSyncTiming'];
        if (clientTiming is Map && clientTiming['version'] == 1) {
          for (final phase in ['preparationMicros', 'requestMicros', 'receiptProcessingMicros']) {
            final value = clientTiming[phase];
            if (value is int && value >= 0) {
              final name = 'client${phase[0].toUpperCase()}${phase.substring(1)}';
              metrics[name] = value;
              _sample(name, value);
            }
          }
        }
        final timing = reply['syncTiming'];
        final edgeTiming = reply['deliveryTiming'];
        if (edgeTiming is Map && edgeTiming['version'] == 1) {
          for (final name in ['queueWaitMillis', 'deliveryMillis']) {
            final value = edgeTiming[name];
            if (value is int && value >= 0) _sample('edge${name[0].toUpperCase()}${name.substring(1)}', value);
          }
        }
        if (timing is Map && timing['scriptRoundTripMillis'] is num) {
          metrics['lastScriptRoundTripMillis'] =
              (timing['scriptRoundTripMillis'] as num).toInt();
          _sample(
            'scriptRoundTripMillis',
            metrics['lastScriptRoundTripMillis']!,
          );
        }
        if (FirebaseFirestore.instance.activeProfileId != origin ||
            _activeSchoolSyncId != school) {
          throw StateError(
            'School changed before retaining verified dependencies.',
          );
        }
        final revision = reply['recordRevision'] as String;
        if (item['operation'] != 'delete' && reply['record'] is Map)
          canonical[item['operationId'] as String] = Map<String, dynamic>.from(
            reply['record'],
          );
        // Persist before the outbox ACK can remove its only recovery source.
        Map<String,dynamic>? priorPerson;
        if({'students_directory','teachers_directory'}.contains(item['collection'])) {
          final key=base64Url.encode(utf8.encode([item['collection'],item['documentId']].join(r'\n'))).replaceAll('=','');
          final baseline=(await FirebaseFirestore.instance.collection('_windows_sync_baselines').doc(key).get()).data();
          final candidate=baseline?['record']??item['fieldPatchBase'];
          if(candidate is Map&&candidate['schoolId']==school&&candidate['_syncRevision']==item['baseCloudRevision'])
            priorPerson=Map<String,dynamic>.from(candidate);
        }
        await WindowsSyncDependencies.retain(
          school,item['collection'] as String,item['documentId'] as String,revision,previousRecord:priorPerson,
        );
        return revision;
      },
    );
  }

  Future<Set<String>> _managedChangedCollections(
    String school,
    Future<Map<String, String>> Function(Map<String, String>) read, {
    required bool recordDeltas,
  }) async {
    final db = FirebaseFirestore.instance,
        origin = FirebaseFirestore.instance.activeProfileId;
    if (db.activeProfileIdentity['schoolSyncId'] != school) {
      throw StateError('School identity changed before change check.');
    }
    final known = <String, String>{};
    for (final col in _firebaseCollections.where((c) => c != 'backups')) {
      final prior =
          (await db
                  .collection('_windows_sync_manifest')
                  .doc(_manifestId('managed', col))
                  .get())
              .data();
      known[col] = windowsManagedCheckpointRevision(
        prior,
        recordDeltas: recordDeltas,
      );
    }
    if (db.activeProfileId != origin)
      throw StateError('School changed before change check.');
    final heads = await read(known);
    if (db.activeProfileId != origin ||
        db.activeProfileIdentity['schoolSyncId'] != school) {
      throw StateError('School changed during change check.');
    }
    return changedWindowsCollections(known, heads);
  }

  @visibleForTesting
  Future<Set<String>> changedManagedCollectionsForTesting(
    String school,
    Future<Map<String, String>> Function(Map<String, String>) read,
  ) => _managedChangedCollections(school, read, recordDeltas: true);

  @visibleForTesting
  Future<void> reconcileManagedCacheForTesting(
    String school,
    Future<Map<String, dynamic>> Function(Map<String, String>) read, {
    Set<String>? selectedCollections,
    bool verifyInventory = true,
  }) => _pullManagedChanges(
    schoolOverride: school,
    batchReader: read,
    verifyInventory: verifyInventory,
    selectedCollections: selectedCollections,
  );

  @visibleForTesting
  Future<void> reconcileManagedRecordDeltaForTesting(
    String school,
    Future<Map<String, dynamic>> Function(
      Map<String, String>,
      Map<String, Map<String, String>>,
    )
    read, {
    Set<String>? selectedCollections,
  }) => _pullManagedChanges(
    schoolOverride: school,
    recordBatchReader: read,
    verifyInventory: false,
    selectedCollections: selectedCollections,
  );

  @visibleForTesting
  Future<void> reconcileStalledDownloadForTesting(
    String school,
    String collection,
    Future<Map<String, dynamic>> Function(Map<String, String>) read,
  ) => _pullManagedChanges(
    schoolOverride: school,
    batchReader: read,
    selectedCollections: {collection},
    repairCollections: {collection},
    verifyInventory: false,
  );

  @visibleForTesting
  Future<void> reconcileManagedPointTargetsForTesting(
    String school,
    Map<String, Set<String>> targets,
    Future<Map<String, dynamic>> Function(String, Set<String>) read,
  ) => _pullManagedChanges(
    schoolOverride: school,
    selectedCollections: targets.keys.toSet(),
    targetRecordIds: targets,
    pointReader: read,
    recordBatchReader: (a, b) async =>
        throw StateError('Verified baseline required for point read'),
  );

  Future<void> _pullManagedChanges({
    String? schoolOverride,
    Future<Map<String, dynamic>> Function(Map<String, String>)? batchReader,
    Future<Map<String, dynamic>> Function(
      Map<String, String>,
      Map<String, Map<String, String>>,
    )?
    recordBatchReader,
    bool? verifyInventory,
    Set<String>? selectedCollections,
    Set<String> repairCollections = const <String>{},
    Map<String, Set<String>>? targetRecordIds,
    Future<Map<String, dynamic>> Function(String, Set<String>)? pointReader,
  }) async {
    _lastManagedApplyVerified = true;
    final db = FirebaseFirestore.instance,
        origin = db.activeProfileId,
        school = schoolOverride ?? _activeSchoolSyncId;
    if (db.activeProfileIdentity['schoolSyncId'] != school)
      throw StateError('School identity changed before recovery.');
    final audit = verifyInventory ?? false;
    if (!audit &&
        !_recordDeltasSupported &&
        batchReader == null &&
        recordBatchReader == null) {
      throw StateError(
        'Record-only sync requires the matching updated school Script and central backend. Pending data retained.',
      );
    }
    final collections = _firebaseCollections
        .where(
          (c) =>
              c != 'backups' &&
              (selectedCollections == null || selectedCollections.contains(c)),
        )
        .toList();
    final pendingAtRead =
        (await db.collection('_windows_firebase_outbox').get()).docs;
    final revisions = <String, String>{};
    final recordCheckpoints = <String, Map<String, String>>{};
    for (final collection in collections) {
      final prior =
          (await db
                  .collection('_windows_sync_manifest')
                  .doc(_manifestId('managed', collection))
                  .get())
              .data();
      if ((_recordDeltasSupported || recordBatchReader != null) &&
          !audit &&
          prior?['recordRevisions'] is Map) {
        recordCheckpoints[collection] = Map<String, String>.from(
          prior!['recordRevisions'] as Map,
        );
        for (final row in pendingAtRead) {
          final item = row.data();
          if (item['collection'] == collection &&
              item['syncState'] == 'conflict') {
            recordCheckpoints[collection]!.remove(item['documentId']);
          }
        }
      }
      final needsBaseline =
          !audit &&
          (_recordDeltasSupported || recordBatchReader != null) &&
          prior?['recordRevisions'] is! Map;
      if (needsBaseline && prior?['recordDeltaBaselineAttempted'] == true)
        throw StateError(
          'Verified record revision baseline unavailable; explicit inventory repair required.',
        );
      revisions[collection] = repairCollections.contains(collection)
          ? ''
          : needsBaseline
          ? ''
          : audit
          ? managedRecoveryRevision(
              prior,
              (await db.collection(collection).get()).docs
                  .map((d) => d.id)
                  .toSet(),
              {
                ...pendingAtRead
                    .where((d) => d.data()['collection'] == collection)
                    .map((d) => d.data()['documentId'])
                    .whereType<String>(),
                if (collection == 'school_config') 'google_drive_account',
              },
            )
          : prior?['revision']?.toString() ?? '';
      if (repairCollections.contains(collection)) {
        // The existing manifest can have the same head even after a prior
        // incomplete apply. Never use the stale per-record baseline to turn
        // this verified recovery into a no-op "unchanged" response.
        recordCheckpoints.remove(collection);
      }
      if (recordCheckpoints.containsKey(collection) &&
          pendingAtRead.any(
            (row) =>
                row.data()['collection'] == collection &&
                row.data()['syncState'] == 'conflict',
          )) {
        // Keep every other record revision: only conflicted IDs are fetched.
        revisions[collection] = '';
      }
    }
    if (db.activeProfileId != origin)
      throw StateError('School changed during recovery inventory.');
    // A full-school Apps Script read holds one lock while opening every
    // category and checking its retained heads. Bound each request instead:
    // verified earlier categories survive a later timeout, and local mutations
    // can drain between groups without waiting for the whole school census.
    Map<String, dynamic>? batch;
    final exactCollections = <String>{
      for (final entry in (targetRecordIds ?? <String, Set<String>>{}).entries)
        if (entry.value.isNotEmpty &&
            entry.value.length <= 64 &&
            recordCheckpoints.containsKey(entry.key) &&
            (WindowsFirebaseRemote.recordPointReadSupported ||
                pointReader != null))
          entry.key,
    };
    final remainingCollections = revisions.keys
        .where((c) => !exactCollections.contains(c))
        .toList();
    for (final collection in collections) {
      // A new durable notice must not wait for every startup collection read.
      if (_rerunRequested) {
        _rerunRequested = false;
        _admitBatch();
        await _pushManagedOutbox();
      }
      _admitBatch();
      final manifest = db
          .collection('_windows_sync_manifest')
          .doc(_manifestId('managed', collection));
      if (!exactCollections.contains(collection) &&
          (_deltaBatchSupported ||
              batchReader != null ||
              recordBatchReader != null)) {
        if (batch == null || !batch.containsKey(collection)) {
          final group = <String, String>{
            for (final name in remainingCollections.take(2))
              name: revisions[name]!,
          };
          metrics['recordReadRequests'] = metrics['recordReadRequests']! + 1;
          batch = await (recordBatchReader != null
              ? recordBatchReader(group, {
                  for (final name in group.keys)
                    if (recordCheckpoints.containsKey(name))
                      name: recordCheckpoints[name]!,
                })
              : batchReader != null
              ? batchReader(group)
              : WindowsFirebaseRemote.readManagedBatch(
                  school,
                  group,
                  knownRecordRevisions: {
                    for (final name in group.keys)
                      if (recordCheckpoints.containsKey(name))
                        name: recordCheckpoints[name]!,
                  },
                ));
          if (db.activeProfileId != origin)
            throw StateError('School changed during reconciliation.');
          if (batch.length != group.length ||
              group.keys.any((name) => batch![name] is! Map))
            throw StateError('Incomplete school delta; checkpoint retained.');
          remainingCollections.removeRange(0, group.length);
        }
      } else {
        metrics['recordReadRequests'] = metrics['recordReadRequests']! + 1;
      }
      Map<String, dynamic> result;
      if (exactCollections.contains(collection)) {
        try {
          result = <String, dynamic>{
            'syncProtocol': 2,
            'partialRecords': true,
            'collectionRevision': revisions[collection]!,
            'records': await (pointReader != null
                ? pointReader(collection, targetRecordIds![collection]!)
                : WindowsFirebaseRemote.readManagedPoints(
                    school,
                    collection,
                    targetRecordIds![collection]!,
                  )),
          };
        } on StateError catch (e) {
          if (pointReader == null &&
              (e.message == 'Notified record requires authoritative recovery.' ||
                  e.message == 'Unverified point read; notification retained.')) {
            result = await WindowsFirebaseRemote.readManagedChanges(
              school,
              collection,
              revisions[collection] ?? '',
            );
          } else {
            rethrow;
          }
        }
      } else {
        result = batch != null && batch.containsKey(collection)
            ? Map<String, dynamic>.from(batch[collection] as Map)
            : await WindowsFirebaseRemote.readManagedChanges(
                school,
                collection,
                revisions[collection] ?? '',
              );
      }
      if (db.activeProfileId != origin)
        throw StateError('School changed during reconciliation.');
      if (result['syncProtocol'] != 2 ||
          result['collectionRevision'] is! String ||
          result['records'] is! Map)
        throw StateError('Invalid authoritative recovery response.');
      if (result['partialRecords'] == true &&
          !recordCheckpoints.containsKey(collection))
        throw StateError('Incremental baseline missing.');
      if (result['unchanged'] == true) continue;
      final records = Map<String, dynamic>.from(result['records'] as Map);
      if (repairCollections.contains(collection)) {
        // This is exceptional recovery of an interrupted VERIFIED download,
        // not a routine full sync. A partial/empty response cannot prove that
        // the older unverified record reached this device.
        if (result['partialRecords'] == true || records.isEmpty) {
          throw StateError('Incomplete authoritative download repair; original pending evidence retained.');
        }
        final prior = (await manifest.get()).data();
        final alreadyDeleted = ((prior?['deletedIds'] as List?) ?? [])
            .whereType<String>().toSet();
        final expectedIds = ((prior?['ids'] as List?) ?? [])
            .whereType<String>().where((id) => !alreadyDeleted.contains(id));
        if (expectedIds.any((id) => !records.containsKey(id))) {
          throw StateError('Authoritative repair omitted previously known records; pending download retained.');
        }
      }
      if (result['missingRecords'] is List &&
          batchReader == null &&
          recordBatchReader == null) {
        final restored = await recoverMissingSheetRecords(
          school,
          collection,
          result['missingRecords'] as List,
        );
        if (restored > 0) {
          _rerunRequested = true;
          scheduleSoon(localMutation: true);
        }
      }
      if (result['partialRecords'] == true &&
          result['missingRecords'] is List &&
          (result['missingRecords'] as List).isNotEmpty)
        throw StateError(
          'Missing Sheet records require verified recovery; checkpoint retained.',
        );
      // Validate the whole response before recording any inventory or applying it.
      if (records.values.any(
        (value) => value is! Map || value['schoolId'] != school,
      ))
        throw StateError('Foreign or invalid school inventory rejected.');
      final downloadable = records.entries
          .where(
            (entry) =>
                collection != 'school_config' ||
                entry.key != 'google_drive_account',
          )
          .length;
      final progress = db.collection('_windows_sync_downloads').doc(collection);
      var remaining = downloadable, verifiedDownloads = 0, blockedDownloads = 0;
      final previousProgress = (await progress.get()).data();
      final sameRevision = previousProgress?['schoolId'] == school &&
          previousProgress?['collectionRevision'] == result['collectionRevision'];
      await progress.set({
        'schoolId': school,
        'collection': collection,
        'collectionRevision': result['collectionRevision'],
        'observedAt': DateTime.now().millisecondsSinceEpoch,
        'inventoryScope': 'records_only',
        'state': 'downloading',
        'remaining': remaining,
        'verified': 0,
        'blocked': 0,
        'repairAttempts': sameRevision
            ? (previousProgress?['repairAttempts'] as num? ?? 0).toInt() : 0,
        'repairLastAttemptAt': sameRevision
            ? (previousProgress?['repairLastAttemptAt'] as num? ?? 0).toInt() : 0,
      });
      final pending =
          (await db.collection('_windows_firebase_outbox').get()).docs;
      if (db.activeProfileId != origin)
        throw StateError('School changed during reconciliation.');
      final pendingById = {
        for (final row in pending.where(
          (row) => row.data()['collection'] == collection,
        ))
          row.data()['documentId']: row,
      };
      var processed = 0;
      final applyWatch = Stopwatch()..start();
      final entries = records.entries
          .where(
            (entry) =>
                collection != 'school_config' ||
                entry.key != 'google_drive_account',
          )
          .toList();
      for (var offset = 0; offset < entries.length; offset += 100) {
        final chunk = entries.skip(offset).take(100).toList();
        final incoming = <String, Map<String, dynamic>>{};
        for (final entry in chunk) {
          if (db.activeProfileId != origin)
            throw StateError('School changed during reconciliation.');
          final data = Map<String, dynamic>.from(entry.value as Map);
          if (data['schoolId'] != school)
            throw StateError('Foreign school manifest rejected.');
          if (data['id'] != null && data['id'] != entry.key)
            throw StateError('Cloud record identity mismatch.');
          data['id'] = entry.key;
          if (collection == 'students_directory' &&
              data['_syncRevision'] is String) {
            for (final generation in verifiedDeletedStudentGenerations(data)) {
              await db.applyVerifiedStudentDeletion(
                school,
                entry.key,
                generation,
                data['_syncRevision'],
              );
            }
          }
          final queued = pendingById[entry.key];
          if (queued != null &&
              ((data['_syncRevision'] ?? '') !=
                      (queued.data()['baseCloudRevision'] ?? '') ||
                  queued.data()['syncState'] == 'conflict')) {
            // Still compare the live operation inside the existing durable writer.
            await db.recordOutboxConflict(
              queued.reference,
              queued.data(),
              data,
            );
            if (automaticDuplicateReadback(queued.data(), data)) {
              final history =
                  (await db
                          .collection('_windows_sync_conflict_history')
                          .doc(queued.data()['operationId'] as String)
                          .get())
                      .data();
              if (db.activeProfileId != origin)
                throw StateError(
                  'School changed after duplicate reconciliation.',
                );
              if (history?['resolution'] ==
                      'automatic identical authenticated readback' &&
                  history?['verifiedCloud'] is Map &&
                  history!['verifiedCloud']['_syncRevision'] ==
                      data['_syncRevision']) {
                _recordActivity({
                  'schoolId': school,
                  'queueCollection': '_windows_firebase_outbox',
                  'queueId': queued.id,
                  'operationId': queued.data()['operationId'],
                  'collection': collection,
                  'documentId': entry.key,
                  'stage': 'duplicateReconciled',
                  'failureCategory': 'verifiedDuplicate',
                  'at': DateTime.now().millisecondsSinceEpoch,
                });
              }
            }
          }
          incoming[entry.key] = data;
        }
        await cacheVerifiedSheetRecords(school, collection, {
          for (final entry in incoming.entries)
            if (entry.value['_syncRevision'] is String) entry.key: entry.value,
        });
        if (db.activeProfileId != origin)
          throw StateError('School changed during reconciliation.');
        WindowsSyncEvidence.enter(school,'local');
        try{await db.applySyncedCollectionBatch(collection, incoming);}
        finally{WindowsSyncEvidence.leave(school,'local');}
        // Read back after commit. A newer local edit is retained by the same
        // live queue guard and must not be counted as a verified download.
        for (final entry in incoming.entries) {
          final data = entry.value;
          if (await db.syncedDocumentMatches(
            db.collection(collection).doc(entry.key),
            data['_syncDeleted'] == true ? null : data,
          )) {
            verifiedDownloads++;
            remaining--;
          } else {
            blockedDownloads++;
          }
          processed++;
          if (processed % 50 == 0 || processed == downloadable) {
            await progress.set({
              'remaining': remaining,
              'verified': verifiedDownloads,
              'blocked': blockedDownloads,
              if (verifiedDownloads > 0)
                'lastVerifiedLocalReadbackAt':
                    DateTime.now().millisecondsSinceEpoch,
            }, const SetOptions(merge: true));
          }
        }
      }
      _sample('collectionApplyMicros', applyWatch.elapsedMicroseconds);
      if(verifiedDownloads>0)_recordActivity({'schoolId':school,'stage':'downloadVerified',
        'collection':collection,'at':DateTime.now().millisecondsSinceEpoch});
      // Missing IDs are not deletions: only explicit server tombstones delete.
      if (db.activeProfileId != origin)
        throw StateError('School changed during reconciliation.');
      final partial = result['partialRecords'] == true;
      if (partial && !recordCheckpoints.containsKey(collection))
        throw StateError('Incremental baseline missing.');
      final nextRecordRevisions = <String, String>{
        if (partial) ...recordCheckpoints[collection]!,
        for (final entry in records.entries)
          if ((entry.value as Map)['_syncRevision'] is String)
            entry.key: (entry.value as Map)['_syncRevision'] as String,
      };
      final priorManifest = partial ? (await manifest.get()).data() : null;
      final deletedIds = <String>{
        if (partial)
          ...((priorManifest?['deletedIds'] as List?) ?? [])
              .whereType<String>(),
      };
      for (final entry in records.entries) {
        if ((entry.value as Map)['_syncDeleted'] == true) {
          deletedIds.add(entry.key);
        } else {
          deletedIds.remove(entry.key);
        }
      }
      // Persist dependent work before advancing the record checkpoint. A crash
      // before this write leaves the old checkpoint and the delta is replayed.
      await WindowsSyncDependencies.retainMany(school, collection, {
        for (final entry in records.entries)
          if (WindowsSyncDependencies.relevant(collection, entry.key))
            entry.key:
                ((entry.value as Map)['_syncRevision'] as String?) ??
                result['collectionRevision'] as String,
      });
      await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
        () => manifest.set({
          'revision': result['collectionRevision'],
          'collection': collection,
          'ids': <String>{
            if (partial)
              ...((priorManifest?['ids'] as List?) ?? []).whereType<String>(),
            ...records.keys,
          }.toList(),
          'recordRevisions':
              records.values.every(
                (row) =>
                    row is Map &&
                    row['_syncRevision'] is String &&
                    (row['_syncRevision'] as String).isNotEmpty,
              )
              ? nextRecordRevisions
              : null,
          'recordDeltaBaselineAttempted': true,
          'deletedIds': deletedIds.toList(),
        }),
      );
      for (final id in records.keys) {
        _noteIdInput(collection, id);
      }
      if (remaining != 0) _lastManagedApplyVerified = false;
      await progress.set({
        'state': remaining == 0 ? 'verified' : 'needsReview',
        'finishedAt': DateTime.now().millisecondsSinceEpoch,
      }, const SetOptions(merge: true));
    }
  }

  Future<void> _pullFirebase({
    required String projectId,
    required String idToken,
  }) async {
    final pullProfile = FirebaseFirestore.instance.activeProfileId;
    final pending = await _firebasePendingKeys();

    for (final collection in _firebaseCollections) {
      _admitBatch();
      if (projectId != platformProjectId &&
          _firebaseCollections.indexOf(collection) >= 12)
        continue;
      if (FirebaseFirestore.instance.activeProfileId != pullProfile)
        throw StateError('School profile changed during sync.');
      final remote = await WindowsFirebaseRemote.readCollection(
        projectId: projectId,
        idToken: idToken,
        collection: collection,
      );

      if (FirebaseFirestore.instance.activeProfileId != pullProfile)
        throw StateError('School profile changed during sync.');
      final localSnapshot = await FirebaseFirestore.instance
          .collection(collection)
          .get();

      final local = <String, Map<String, dynamic>>{
        for (final doc in localSnapshot.docs)
          doc.id: Map<String, dynamic>.from(doc.data()),
      };

      final manifestRef = FirebaseFirestore.instance
          .collection('_windows_sync_manifest')
          .doc(_manifestId('firebase', collection));

      final manifest = await manifestRef.get();

      final oldIds = _stringSet(manifest.data()?['ids']);

      final remoteIds = remote.keys.toSet();

      for (final entry in remote.entries) {
        if (FirebaseFirestore.instance.activeProfileId != pullProfile)
          throw StateError('School profile changed during sync.');
        // Windows connection selector is authoritative for its own Drive URL.
        // A stale Firestore copy must never switch the active backend behind
        // the user's back or revive another school's Drive link.
        if (collection == 'school_config' &&
            entry.key == 'google_drive_account') {
          continue;
        }

        final key = _pendingKey(collection, entry.key);

        final localData = local[entry.key];

        if (pending.contains(key)) {
          // Local unsynced change wins until its
          // outbox has been pushed.
          continue;
        }

        if (localData == null) {
          await _remoteSetLocal(collection, entry.key, entry.value);
          continue;
        }

        final localMs = _modifiedMillis(localData);
        final remoteMs = _modifiedMillis(entry.value);

        if (localMs > 0 && remoteMs > 0 && localMs > remoteMs) {
          // Local is clearly newer. Re-writing the
          // same document records it in the outbox.
          await FirebaseFirestore.instance
              .collection(collection)
              .doc(entry.key)
              .set(localData);
          pending.add(key);
          continue;
        }

        final merged = <String, dynamic>{...localData, ...entry.value};

        await _remoteSetLocal(collection, entry.key, merged);
      }

      // A document that existed on Firebase in an
      // earlier successful snapshot but is absent now
      // is a confirmed remote deletion.
      final deletedRemote = oldIds.difference(remoteIds);

      for (final id in deletedRemote) {
        if (collection == 'school_config' && id == 'google_drive_account') {
          continue;
        }

        final key = _pendingKey(collection, id);

        if (pending.contains(key)) {
          continue;
        }

        await _remoteDeleteLocal(collection, id);
      }

      // Existing local-only documents on the first
      // sync must not be lost. Queue them to Firebase.
      for (final entry in local.entries) {
        if (remoteIds.contains(entry.key) || oldIds.contains(entry.key)) {
          continue;
        }

        final key = _pendingKey(collection, entry.key);

        if (pending.contains(key)) {
          continue;
        }

        await FirebaseFirestore.instance
            .collection(collection)
            .doc(entry.key)
            .set(entry.value);

        pending.add(key);
      }

      await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
        () => manifestRef.set(<String, dynamic>{
          'source': 'firebase',
          'collection': collection,
          'ids': remoteIds.toList()..sort(),
          'updatedAt': FieldValue.serverTimestamp(),
        }),
      );
    }
  }

  Future<Set<String>> _firebasePendingKeys() async {
    final snapshot = await FirebaseFirestore.instance
        .collection('_windows_firebase_outbox')
        .get();

    return snapshot.docs
        .map((doc) {
          final data = doc.data();
          return _pendingKey(
            data['collection']?.toString() ?? '',
            data['documentId']?.toString() ?? '',
          );
        })
        .where((value) {
          return !value.startsWith('\u0000');
        })
        .toSet();
  }

  Future<void> _pushFirebaseOutbox({
    required String projectId,
    required String idToken,
  }) => WindowsPendingSchoolSync.flush(
    profileId: FirebaseFirestore.instance.activeProfileId,
    respectBackoff: true,
    onActivity: _recordActivity,
    canAdmit: () => !isPaused,
    send: (collection, id, operation, data) async {
      if (operation == 'delete') {
        await WindowsFirebaseRemote.deleteDocument(
          projectId: projectId,
          idToken: idToken,
          collection: collection,
          documentId: id,
        );
      } else {
        await WindowsFirebaseRemote.writeDocument(
          projectId: projectId,
          idToken: idToken,
          collection: collection,
          documentId: id,
          data: data!,
        );
      }
    },
  );

  Future<String> _googleScriptUrl() {
    return WindowsExternalConnections.googleScriptUrl();
  }

  Future<void> _pullGoogleSnapshot(String scriptUrl) async {
    final response = await WindowsBackendBridge.post(
      Uri.parse(scriptUrl),
      headers: const <String, String>{
        'Content-Type': 'text/plain;charset=utf-8',
      },
      body: jsonEncode(const <String, dynamic>{
        'action': 'windows_sync_snapshot',
      }),
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      return;
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map) {
      return;
    }

    final result = Map<String, dynamic>.from(decoded);

    if (result['success'] != true || result['windowsLocalFallback'] == true) {
      return;
    }

    await _importGoogleList(
      sourceName: 'students',
      collection: 'students_directory',
      rawList: result['students'],
      idFor: (item) => _canonicalStudentDocumentId(item),
      coreFirebaseCollection: true,
    );

    await _importGoogleList(
      sourceName: 'teachers',
      collection: 'teachers_directory',
      rawList: result['teachers'],
      idFor: (item) => item['teacherId']?.toString().trim() ?? '',
      coreFirebaseCollection: true,
    );

    await _importGoogleList(
      sourceName: 'feePayments',
      collection: 'fee_payments',
      rawList: result['feePayments'],
      idFor: (item) => item['paymentId']?.toString().trim() ?? '',
      coreFirebaseCollection: true,
    );

    await _importGoogleList(
      sourceName: 'documents',
      collection: '_local_student_documents',
      rawList: result['documents'],
      idFor: (item) => item['documentId']?.toString().trim() ?? '',
      deleteMissing: true,
    );

    await _importGoogleList(
      sourceName: 'studentAttendance',
      collection: '_local_student_attendance',
      rawList: result['studentAttendance'],
      idFor: (item) => item['attendanceId']?.toString().trim() ?? '',
      deleteMissing: true,
    );

    await _importGoogleList(
      sourceName: 'teacherAttendance',
      collection: '_local_teacher_attendance',
      rawList: result['teacherAttendance'],
      idFor: (item) => item['attendanceId']?.toString().trim() ?? '',
      deleteMissing: true,
    );

    await _importGoogleList(
      sourceName: 'exams',
      collection: '_local_exam_center_exams',
      rawList: result['exams'],
      idFor: (item) => item['examId']?.toString().trim() ?? '',
      deleteMissing: true,
    );

    await _importGoogleList(
      sourceName: 'results',
      collection: '_local_exam_center_results',
      rawList: result['results'],
      idFor: (item) {
        final examId = item['examId']?.toString().trim() ?? '';
        final studentId = item['studentId']?.toString().trim() ?? '';

        if (examId.isEmpty || studentId.isEmpty) {
          return '';
        }

        return '${examId}_$studentId';
      },
      deleteMissing: true,
    );

    final profile = result['schoolProfile'];

    if (profile is Map) {
      await _mergeGoogleDocument(
        collection: 'school_config',
        documentId: 'school_profile_cache',
        remote: Map<String, dynamic>.from(profile),
        coreFirebaseCollection: true,
      );
    }
  }

  Future<void> _importGoogleList({
    required String sourceName,
    required String collection,
    required dynamic rawList,
    required String Function(Map<String, dynamic> item) idFor,
    bool coreFirebaseCollection = false,
    bool deleteMissing = false,
  }) async {
    if (rawList is! List) return;

    final remoteIds = <String>{};

    for (final raw in rawList) {
      if (raw is! Map) continue;

      final item = Map<String, dynamic>.from(raw);

      final id = idFor(item);

      if (id.isEmpty) continue;

      remoteIds.add(id);

      await _mergeGoogleDocument(
        collection: collection,
        documentId: id,
        remote: item,
        coreFirebaseCollection: coreFirebaseCollection,
      );
    }

    if (collection == 'students_directory' && remoteIds.isNotEmpty) {
      await _cleanupStudentAliases(remoteIds);
    }

    if (!deleteMissing) {
      return;
    }

    final manifestRef = FirebaseFirestore.instance
        .collection('_windows_sync_manifest')
        .doc(_manifestId('google', sourceName));

    final manifest = await manifestRef.get();

    final oldIds = _stringSet(manifest.data()?['ids']);

    for (final id in oldIds.difference(remoteIds)) {
      await _remoteDeleteLocal(collection, id);
    }

    await WindowsLocalFirestoreSyncControl.runWithoutSyncTracking(
      () => manifestRef.set(<String, dynamic>{
        'source': 'google',
        'collection': collection,
        'ids': remoteIds.toList()..sort(),
        'updatedAt': FieldValue.serverTimestamp(),
      }),
    );
  }

  String _normalizeStudentRoll(dynamic value) {
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return '';

    if (RegExp(r'^\d+$').hasMatch(raw)) {
      final normalized = raw.replaceFirst(RegExp(r'^0+(?=\d)'), '');
      return normalized.isEmpty ? '0' : normalized;
    }

    return raw.toLowerCase();
  }

  int _studentClassNumber(dynamic value) {
    final raw = value?.toString() ?? '';
    return int.tryParse(raw.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
  }

  String _canonicalStudentDocumentId(Map<String, dynamic> item) {
    final classValue = item['class'] ?? item['studentClass'];
    final rollValue = item['rollNo'] ?? item['roll'];
    final classNumber = _studentClassNumber(classValue);
    final roll = _normalizeStudentRoll(rollValue);

    if (classNumber <= 0 || roll.isEmpty) {
      return '';
    }

    return 'Class ${classNumber}_Roll_$roll';
  }

  Future<void> _cleanupStudentAliases(Set<String> canonicalRemoteIds) async {
    final snapshot = await FirebaseFirestore.instance
        .collection('students_directory')
        .get();

    for (final doc in snapshot.docs) {
      final data = doc.data();
      final canonicalId = _canonicalStudentDocumentId(data);

      if (canonicalId.isEmpty ||
          !canonicalRemoteIds.contains(canonicalId) ||
          doc.id == canonicalId) {
        continue;
      }

      // This is a real tracked delete on purpose. It removes old Firebase
      // aliases such as Class 1_Roll_01 after the canonical Roll_1 record
      // has been imported from Google.
      await doc.reference.delete();
    }
  }

  Future<void> _mergeGoogleDocument({
    required String collection,
    required String documentId,
    required Map<String, dynamic> remote,
    required bool coreFirebaseCollection,
  }) async {
    final ref = FirebaseFirestore.instance
        .collection(collection)
        .doc(documentId);

    final current = await ref.get();
    final local = current.data();

    if (local == null) {
      if (coreFirebaseCollection) {
        await ref.set(remote);
      } else {
        await _remoteSetLocal(collection, documentId, remote);
      }
      return;
    }

    final localMs = _modifiedMillis(local);
    final remoteMs = _modifiedMillis(remote);

    if (remoteMs > 0 && localMs > 0 && remoteMs < localMs) {
      return;
    }

    final merged = <String, dynamic>{...local, ...remote};

    if (coreFirebaseCollection) {
      // Only create a Firebase outbox entry when
      // Google is actually newer or fills a missing
      // record/field set.
      if (_jsonStable(local) != _jsonStable(merged)) {
        await ref.set(merged);
      }
    } else {
      await _remoteSetLocal(collection, documentId, merged);
    }
  }

  Future<void> _remoteSetLocal(
    String collection,
    String documentId,
    Map<String, dynamic> data,
  ) {
    final db = FirebaseFirestore.instance;
    return db.applySyncedDocument(
      db.collection(collection).doc(documentId),
      data,
    );
  }

  Future<void> _remoteDeleteLocal(String collection, String documentId) {
    final db = FirebaseFirestore.instance;
    return db.applySyncedDocument(
      db.collection(collection).doc(documentId),
      null,
    );
  }

  String _pendingKey(String collection, String documentId) {
    return '$collection\u0000$documentId';
  }

  String _manifestId(String source, String collection) {
    return base64Url
        .encode(utf8.encode('$source\n$collection'))
        .replaceAll('=', '');
  }

  Set<String> _stringSet(dynamic value) {
    if (value is! Iterable) {
      return <String>{};
    }

    return value
        .map((item) => item.toString())
        .where((item) => item.isNotEmpty)
        .toSet();
  }

  int _modifiedMillis(Map<String, dynamic> data) {
    const keys = <String>[
      'updatedAt',
      'lastEdited',
      'timestamp',
      'paidAt',
      'uploadedAt',
      'createdAt',
      'queuedAt',
    ];

    for (final key in keys) {
      final value = data[key];

      if (value is Timestamp) {
        return value.millisecondsSinceEpoch;
      }

      if (value is DateTime) {
        return value.millisecondsSinceEpoch;
      }

      if (value is num) {
        return value.toInt();
      }

      if (value is String) {
        final asInt = int.tryParse(value);
        if (asInt != null) {
          return asInt;
        }

        final parsed = DateTime.tryParse(value);
        if (parsed != null) {
          return parsed.millisecondsSinceEpoch;
        }
      }
    }

    return 0;
  }

  String _jsonStable(Map<String, dynamic> value) {
    dynamic clean(dynamic input) {
      if (input is Timestamp) {
        return input.millisecondsSinceEpoch;
      }

      if (input is DateTime) {
        return input.millisecondsSinceEpoch;
      }

      if (input is Map) {
        final keys = input.keys.map((key) => key.toString()).toList()..sort();

        return <String, dynamic>{
          for (final key in keys) key: clean(input[key]),
        };
      }

      if (input is Iterable) {
        return input.map(clean).toList();
      }

      return input;
    }

    return jsonEncode(clean(value));
  }

  void dispose() {
    _closeLiveRuntime();
    _schedule.stop();
    _changeTimer?.cancel();
    _historyExpiryTimer?.cancel();
    _driveDeliveryTimer?.cancel();
    _remoteFeed.stop();
    _pauseTimer?.cancel();
    _dispatch.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _initialized = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed) _schedule.wake();
  }
}

class _GoogleIdentity {
  const _GoogleIdentity({
    required this.schoolSyncId,
    required this.backendInstanceId,
  });

  final String schoolSyncId;
  final String backendInstanceId;
}

class _ResolvedSyncProfile {
  const _ResolvedSyncProfile({
    required this.profileId,
    required this.schoolSyncId,
    required this.firebaseProjectId,
    required this.googleUrl,
    required this.googleEmail,
    required this.googleBackendId,
    required this.blocked,
    required this.message,
  });

  final String profileId;
  final String schoolSyncId;
  final String firebaseProjectId;
  final String googleUrl;
  final String googleEmail;
  final String googleBackendId;
  final bool blocked;
  final String message;

  _ResolvedSyncProfile copyWith({String? googleEmail}) {
    return _ResolvedSyncProfile(
      profileId: profileId,
      schoolSyncId: schoolSyncId,
      firebaseProjectId: firebaseProjectId,
      googleUrl: googleUrl,
      googleEmail: googleEmail ?? this.googleEmail,
      googleBackendId: googleBackendId,
      blocked: blocked,
      message: message,
    );
  }
}

class _SyncAdmissionPaused implements Exception {
  const _SyncAdmissionPaused();
}
