import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../shared/app_resilience.dart';
import '../windows_connect/central_school_cloud.dart';
import '../windows_connect/managed_school_session.dart';
import 'windows_appearance.dart';

/// Windows School License & Premium Templates Store.
/// Uses server-authoritative pricing, 2-second button throttling, and
/// per-checkout UUID idempotency keys so duplicate debits cannot happen.
class WindowsLicenseStoreScreen extends StatefulWidget {
  const WindowsLicenseStoreScreen({super.key});

  @override
  State<WindowsLicenseStoreScreen> createState() =>
      _WindowsLicenseStoreScreenState();
}

class _WindowsLicenseStoreScreenState extends State<WindowsLicenseStoreScreen> {
  bool _loading = true;
  bool _busy = false;
  final ExternalCircuitBreaker _breaker = ExternalCircuitBreaker();
  DateTime? _lastActionAt;
  String? _error;
  String? _info;
  Map<String, dynamic> _entitlements = {};
  Map<String, dynamic>? _license;
  Map<String, dynamic>? _pendingOrder;
  String? _pendingIdempotencyKey;

  static const _fallbackCatalog = <Map<String, dynamic>>[
    {
      'sku': 'license_6m',
      'title': 'School License (6 Months)',
      'category': 'license',
      'amountPaise': 299900,
      'description': 'Full Windows Admin, Android App & Cloud Sync for 6 months.',
    },
    {
      'sku': 'license_annual',
      'title': 'School License (1 Year)',
      'category': 'license',
      'amountPaise': 499900,
      'description': 'Full Windows Admin, Android App & Cloud Sync for 12 months.',
    },
    {
      'sku': 'template_pack_pro',
      'title': 'Premium ID Card & Marksheet Pack',
      'category': 'entitlement',
      'amountPaise': 99900,
      'description': 'Unlocks all Pro ID Card, Admit Card, Certificate & Marksheet templates.',
    },
    {
      'sku': 'addon_whatsapp_alerts',
      'title': 'Automated Parent Alerts Add-on (1 Year)',
      'category': 'entitlement',
      'amountPaise': 149900,
      'description': 'Unlocks automated fee reminders, attendance & notice alerts.',
    },
  ];

  List<Map<String, dynamic>> _catalog = _fallbackCatalog;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _newIdempotencyKey() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return 'vs_${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  }

  bool _throttled() {
    final now = DateTime.now();
    if (_lastActionAt != null &&
        now.difference(_lastActionAt!) < const Duration(seconds: 2)) {
      return true;
    }
    _lastActionAt = now;
    return false;
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final saved = await CentralSchoolCloud.saved();
      if (saved['managed'] == true) {
        final res = await ManagedSchoolSession.call(
          'schoolCloudApi',
          {'action': 'billing/entitlements'},
        );
        if (!mounted) return;
        final serverCatalog = (res['catalog'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        setState(() {
          if (serverCatalog.isNotEmpty) _catalog = serverCatalog;
          _entitlements = res['entitlements'] is Map
              ? Map<String, dynamic>.from(res['entitlements'] as Map)
              : {};
          _license = res['license'] is Map
              ? Map<String, dynamic>.from(res['license'] as Map)
              : null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _startCheckout(Map<String, dynamic> item) async {
    if (_busy || _throttled()) return;
    if (_breaker.isOpen) {
      setState(() => _error = 'Billing server is temporarily busy. Please retry in a few seconds.');
      return;
    }
    final sku = item['sku']?.toString() ?? '';
    final key = _pendingOrder?['sku'] == sku && _pendingIdempotencyKey != null
        ? _pendingIdempotencyKey!
        : _newIdempotencyKey();
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
      _pendingIdempotencyKey = key;
    });
    try {
      final res = await ManagedSchoolSession.call('schoolCloudApi', {
        'action': 'billing/create-order',
        'sku': sku,
        'idempotencyKey': key,
      });
      _breaker.recordSuccess();
      if (!mounted) return;
      final order = res['order'] is Map
          ? Map<String, dynamic>.from(res['order'] as Map)
          : null;
      setState(() {
        _pendingOrder = order;
        _info = order == null
            ? 'Order request queued.'
            : 'Order ${order['orderId']} created safely (Idempotency Key: $key). Complete gateway payment when enabled, then click Check Payment Status.';
      });
    } catch (e) {
      _breaker.recordFailure();
      if (mounted) {
        setState(() => _error = 'Checkout could not start: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkPendingOrder() async {
    final orderId = _pendingOrder?['orderId']?.toString() ?? '';
    if (orderId.isEmpty || _busy || _throttled()) return;
    setState(() { _busy = true; _error = null; _info = null; });
    try {
      final res = await ManagedSchoolSession.call('schoolCloudApi', {
        'action': 'billing/order-status',
        'orderId': orderId,
      });
      if (!mounted) return;
      final order = res['order'] is Map
          ? Map<String, dynamic>.from(res['order'] as Map)
          : null;
      setState(() {
        _pendingOrder = order;
        _info = 'Order $orderId status: ${order?['status'] ?? 'unknown'}';
      });
      if (order?['status'] == 'paid') {
        _pendingIdempotencyKey = null;
        await _load();
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Status check failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _formatPaise(dynamic raw) {
    final p = (raw as num?)?.toInt() ?? 0;
    return '₹${(p / 100).toStringAsFixed(0)}';
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    final bg = WindowsAppearance.background(const Color(0xFF0B141A));
    final cardBg = WindowsAppearance.background(const Color(0xFF172229));
    final primary = WindowsAppearance.primary;
    final expMs = (_license?['expiresAt'] as num?)?.toInt() ?? 0;
    final expText = expMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(expMs).toLocal().toString().substring(0, 10)
        : 'Trial / Not Purchased';

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: cardBg,
        title: const Text('License & Templates Store'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.16),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.verified_user_outlined, color: primary, size: 28),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('School License & Entitlements',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 3),
                            Text(
                              'License Valid Till: $expText',
                              style: TextStyle(color: WindowsAppearance.foreground(Colors.white70)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                ],
                if (_info != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.teal.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.tealAccent.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(_info!, style: const TextStyle(fontSize: 12.5))),
                        if (_pendingOrder != null)
                          TextButton(
                            onPressed: _busy ? null : _checkPendingOrder,
                            child: const Text('Check Payment Status'),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 14,
                  runSpacing: 14,
                  children: [
                    for (final item in _catalog)
                      Builder(
                        builder: (context) {
                          final sku = item['sku']?.toString() ?? '';
                          final unlocked = _entitlements[sku] is Map &&
                              (_entitlements[sku] as Map)['active'] == true;
                          return SizedBox(
                            width: 320,
                            child: Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: unlocked
                                      ? Colors.greenAccent.withValues(alpha: 0.5)
                                      : WindowsAppearance.outline(Colors.white).withValues(alpha: 0.16),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          item['title']?.toString() ?? '',
                                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                      Text(
                                        _formatPaise(item['amountPaise']),
                                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: primary),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    item['description']?.toString() ?? '',
                                    style: TextStyle(fontSize: 12.5, color: WindowsAppearance.foreground(Colors.white70)),
                                  ),
                                  const SizedBox(height: 14),
                                  SizedBox(
                                    width: double.infinity,
                                    child: FilledButton(
                                      onPressed: (_busy || unlocked) ? null : () => _startCheckout(item),
                                      child: Text(unlocked ? 'Active / Unlocked' : 'Buy / Renew'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ],
            ),
    );
  }
}
