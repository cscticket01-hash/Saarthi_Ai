import 'dart:async';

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
