import 'dart:async';

import 'package:flutter/foundation.dart';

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
