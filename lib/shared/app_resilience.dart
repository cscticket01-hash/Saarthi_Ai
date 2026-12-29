import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

/// Debounces rapid search input (default 300ms) to keep large-list filtering
/// smooth across Windows, Android, and Web without per-keystroke rebuilds.
class SearchDebouncer {
  SearchDebouncer({this.delay = const Duration(milliseconds: 300)});

  final Duration delay;
  Timer? _timer;

  void run(VoidCallback action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Lightweight circuit breaker for external HTTP/Drive/Render calls.
/// Opens after [failureThreshold] consecutive failures for [cooldown] so UI
/// fails fast with a clear offline/unavailable message instead of hanging.
class ExternalCircuitBreaker {
  ExternalCircuitBreaker({
    this.failureThreshold = 3,
    this.cooldown = const Duration(seconds: 20),
  });

  final int failureThreshold;
  final Duration cooldown;
  int _failures = 0;
  DateTime? _openUntil;

  bool get isOpen {
    final until = _openUntil;
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _openUntil = null;
      _failures = 0;
      return false;
    }
    return true;
  }

  void recordSuccess() {
    _failures = 0;
    _openUntil = null;
  }

  void recordFailure() {
    _failures++;
    if (_failures >= failureThreshold) {
      _openUntil = DateTime.now().add(cooldown);
    }
  }
}

/// Account-scoped exponential backoff guard for password/PIN verification.
/// Never permanently locks an account; after [freeAttempts] wrong tries,
/// enforces an increasing cooldown (5s -> 15s -> 30s -> 60s max).
class AccountBackoffGuard {
  AccountBackoffGuard({this.freeAttempts = 3});

  final int freeAttempts;
  final Map<String, int> _failures = <String, int>{};
  final Map<String, DateTime> _waitUntil = <String, DateTime>{};

  int remainingWaitSeconds(String key, {DateTime? now}) {
    final until = _waitUntil[key];
    if (until == null) return 0;
    final current = now ?? DateTime.now();
    if (!current.isBefore(until)) {
      _waitUntil.remove(key);
      return 0;
    }
    return until.difference(current).inSeconds + 1;
  }

  void recordSuccess(String key) {
    _failures.remove(key);
    _waitUntil.remove(key);
  }

  int recordFailure(String key, {DateTime? now}) {
    final count = (_failures[key] ?? 0) + 1;
    _failures[key] = count;
    if (count < freeAttempts) return 0;
    final step = count - freeAttempts;
    const waits = [5, 15, 30, 60];
    final seconds = waits[step < waits.length ? step : waits.length - 1];
    _waitUntil[key] = (now ?? DateTime.now()).add(Duration(seconds: seconds));
    return seconds;
  }
}

/// Smoothly hands off from skeleton placeholder cards to loaded content,
/// respecting OS reduced-motion accessibility settings.
class SkeletonHandoff extends StatelessWidget {
  const SkeletonHandoff({
    super.key,
    required this.loading,
    required this.child,
    this.itemCount = 4,
    this.itemHeight = 68,
  });

  final bool loading;
  final Widget child;
  final int itemCount;
  final double itemHeight;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return AnimatedSwitcher(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
      child: loading
          ? ListView.separated(
              key: const ValueKey('skeleton-handoff-loading'),
              physics: const NeverScrollableScrollPhysics(),
              shrinkWrap: true,
              itemCount: itemCount,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, __) => Container(
                height: itemHeight,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            height: 11,
                            width: 150,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            height: 9,
                            width: 220,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            )
          : KeyedSubtree(
              key: const ValueKey('skeleton-handoff-ready'),
              child: child,
            ),
    );
  }
}

/// Prevents duplicate execution of payments, donations, or reminders
/// caused by accidental double-taps or network retries within [ttl].
class IdempotencyGuard {
  IdempotencyGuard({this.ttl = const Duration(minutes: 2)});

  final Duration ttl;
  final Map<String, DateTime> _seen = <String, DateTime>{};

  bool tryAcquire(String key, {DateTime? now}) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return true;
    final current = now ?? DateTime.now();
    _seen.removeWhere((_, exp) => !exp.isAfter(current));
    final existing = _seen[trimmed];
    if (existing != null && existing.isAfter(current)) {
      return false;
    }
    _seen[trimmed] = current.add(ttl);
    return true;
  }

  void release(String key) => _seen.remove(key.trim());
}

/// QR Gate Entry status inspired by access control cards:
/// - [greenWelcome]: Active student with cleared/advance-covered fee
/// - [yellowFeeDue]: Active student with pending/partial fee due
/// - [redBlocked]: Inactive, suspended, or invalid card
enum QrGateStatus { greenWelcome, yellowFeeDue, redBlocked }

class QrGateEvaluation {
  const QrGateEvaluation({
    required this.status,
    required this.title,
    required this.subtitle,
  });

  final QrGateStatus status;
  final String title;
  final String subtitle;
}

class QrGateEntryEvaluator {
  const QrGateEntryEvaluator._();

  static QrGateEvaluation evaluate({
    required Map<String, dynamic> student,
    Map<String, dynamic>? currentMonthLedger,
  }) {
    final rawStatus = (student['status'] ?? 'active').toString().trim().toLowerCase();
    final blocked = student['blocked'] == true ||
        student['inactive'] == true ||
        student['active'] == false ||
        (rawStatus.isNotEmpty && rawStatus != 'active');
    if (blocked) {
      return const QrGateEvaluation(
        status: QrGateStatus.redBlocked,
        title: 'Entry Restricted',
        subtitle: 'Student ID card is inactive or blocked.',
      );
    }

    final paidByDonation = currentMonthLedger?['paidByDonation'] == true;
    final ledgerStatus = (currentMonthLedger?['status'] ?? '').toString().trim().toUpperCase();
    final exp = (currentMonthLedger?['expectedAmount'] as num?)?.toDouble() ?? 0.0;
    final paid = (currentMonthLedger?['totalPaid'] as num?)?.toDouble() ?? 0.0;
    final adv = (student['feeAdvanceCredit'] as num?)?.toDouble() ?? 0.0;
    final rewardUntil = (student['rewardFreeUntil'] ?? '').toString().trim();
    final rewardParsed = rewardUntil.isNotEmpty ? DateTime.tryParse(rewardUntil) : null;
    final rewardActive = rewardParsed != null && !DateTime.now().isAfter(rewardParsed);

    if (paidByDonation ||
        ledgerStatus == 'PAID' ||
        (exp > 0 && paid >= exp) ||
        adv > 0 ||
        rewardActive) {
      return const QrGateEvaluation(
        status: QrGateStatus.greenWelcome,
        title: 'Welcome • Fee Clear',
        subtitle: 'Verified active student.',
      );
    }

    return const QrGateEvaluation(
      status: QrGateStatus.yellowFeeDue,
      title: 'Fee Due • Reminder',
      subtitle: 'Monthly fee is pending. Entry allowed with reminder.',
    );
  }
}

/// Generates & verifies 30-second rotating QR tokens to prevent screenshot sharing.
class RotatingQrTokenHelper {
  const RotatingQrTokenHelper._();

  static String generateSlotToken(
    String studentId, {
    DateTime? now,
    int windowSeconds = 30,
  }) {
    final ts = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final slot = ts ~/ windowSeconds;
    return _signSlot(studentId, slot);
  }

  static bool verifySlotToken(
    String studentId,
    String token, {
    DateTime? now,
    int windowSeconds = 30,
  }) {
    final ts = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final slot = ts ~/ windowSeconds;
    // Allow current slot and previous 1 slot for clock/camera scan latency
    return token == _signSlot(studentId, slot) ||
        token == _signSlot(studentId, slot - 1);
  }

  static String _signSlot(String studentId, int slot) {
    final bytes = utf8.encode('$studentId:$slot:vs-qr-v1');
    var hash = 2166136261;
    for (final b in bytes) {
      hash ^= b;
      hash = (hash * 16777619) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0').toUpperCase();
  }
}

/// Consistent empty-state widget with unified rounded iconography and 1 optional CTA.
class EmptyStateCard extends StatelessWidget {
  const EmptyStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, size: 26, color: Colors.white60),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Colors.white54),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
