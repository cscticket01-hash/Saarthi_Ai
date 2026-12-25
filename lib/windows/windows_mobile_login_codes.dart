import 'dart:async';

import 'package:flutter/material.dart';

import 'windows_admin_sidebar.dart';
import '../windows_connect/managed_school_session.dart';

class WindowsMobileLoginCodes extends StatefulWidget {
  const WindowsMobileLoginCodes({super.key});

  @override
  State<WindowsMobileLoginCodes> createState() =>
      _WindowsMobileLoginCodesState();
}

class _WindowsMobileLoginCodesState extends State<WindowsMobileLoginCodes> {
  late Future<List<Map<String, dynamic>>> _requests = _load();
  Timer? _timer;

  Future<List<Map<String, dynamic>>> _load() async {
    final result = await ManagedSchoolSession.call(
      'managed/mobile-login-codes/list',
    );
    return (result['requests'] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  int _seconds(Map<String, dynamic> row) {
    final exp = row['expiresAt'];
    if (exp is! num) return 0;
    return ((exp.toInt() - DateTime.now().millisecondsSinceEpoch) / 1000).ceil();
  }

  String _shortRef(Map<String, dynamic> row) {
    final raw = (row['requestId'] ?? '').toString();
    return raw.length >= 8 ? raw.substring(0, 8) : raw;
  }

  Future<void> _reveal(Map<String, dynamic> row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm identity'),
        content: Text(
          'Confirm the identity and request reference for ${row['displayName']} before sharing the code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Show code'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      final result = await ManagedSchoolSession.call(
        'managed/mobile-login-codes/reveal',
        {
          'role': row['role'],
          'personId': row['personId'],
          'requestId': row['requestId'],
        },
      );
      if (!mounted) return;
      final reference = _shortRef(row);
      final codeText = result['code'].toString();
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('School login code'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${row['displayName']} · Ref $reference'),
              const SizedBox(height: 12),
              SelectableText(
                codeText,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      letterSpacing: 6,
                    ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Share this 6-digit code with the verified user (in person or on phone call).',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: windowsAdminLeadingButton(context) == null,
      leadingWidth: windowsAdminLeadingButton(context) != null ? 64 : null,
      leading: windowsAdminLeadingButton(context),
      title: const Text('Mobile Login Codes'),
      actions: [
        IconButton(
          tooltip: 'Refresh requests',
          icon: const Icon(Icons.refresh),
          onPressed: () => setState(() => _requests = _load()),
        ),
      ],
    ),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: _requests,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Center(child: Text(snapshot.error.toString()));
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final active = snapshot.data!
            .where((row) => _seconds(row) > 0)
            .toList();
        if (active.isEmpty)
          return const Center(child: Text('No active login code requests'));
        return ListView.builder(
          itemCount: active.length,
          itemBuilder: (context, index) {
            final row = active[index];
            final reference = _shortRef(row);
            return ListTile(
              title: Text(row['displayName'].toString()),
              subtitle: Text(
                '${row['role'].toString().replaceAll('_', ' ')} · Ref $reference · ${_seconds(row)}s left',
              ),
              trailing: OutlinedButton(
                onPressed: () => _reveal(row),
                child: const Text('Show code'),
              ),
            );
          },
        );
      },
    ),
  );
}
