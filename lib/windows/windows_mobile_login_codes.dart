import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'windows_admin_sidebar.dart';
import 'windows_appearance.dart';
import '../shared/search_debouncer.dart';
import '../windows_connect/managed_school_session.dart';

class WindowsMobileLoginCodes extends StatefulWidget {
  const WindowsMobileLoginCodes({super.key});

  @override
  State<WindowsMobileLoginCodes> createState() =>
      _WindowsMobileLoginCodesState();
}

class _WindowsMobileLoginCodesState extends State<WindowsMobileLoginCodes> {
  late Future<List<Map<String, dynamic>>> _requests = _load();
  final TextEditingController _searchCtrl = TextEditingController();
  final SearchDebouncer _searchDebouncer = SearchDebouncer();
  String _roleFilter = 'all';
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
    _searchDebouncer.dispose();
    _searchCtrl.dispose();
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

  String _roleCategory(Map<String, dynamic> row) {
    final role = (row['role'] ?? '').toString().trim().toLowerCase();
    if (role == 'teacher') return 'teacher';
    if (role == 'student') return 'student';
    return 'staff';
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }

  Future<void> _reveal(Map<String, dynamic> row) async {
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
      final codeText = result['code'].toString().trim();
      var copied = false;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDlg) => AlertDialog(
            backgroundColor: WindowsAppearance.background(const Color(0xFF1A2436)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.2)),
            ),
            title: const Text('School login code'),
            content: SizedBox(
              width: 390,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${row['displayName']} · Ref $reference',
                    style: TextStyle(color: WindowsAppearance.foreground(Colors.white70)),
                  ),
                  const SizedBox(height: 14),
                  if (codeText.length == 6)
                    Row(
                      children: [
                        for (var i = 0; i < 6; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: Container(
                              height: 52,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: WindowsAppearance.background(const Color(0xFF101826)),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: WindowsAppearance.primary.withValues(alpha: 0.5),
                                ),
                              ),
                              child: SelectableText(
                                codeText[i],
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  color: WindowsAppearance.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    )
                  else
                    SelectableText(
                      codeText,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            letterSpacing: 6,
                          ),
                    ),
                  const SizedBox(height: 12),
                  Text(
                    'Share this 6-digit code with the verified user (in person or on phone call).',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: WindowsAppearance.foreground(Colors.white60),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: codeText));
                  if (dialogContext.mounted) setDlg(() => copied = true);
                },
                icon: Icon(copied ? Icons.check_rounded : Icons.copy_rounded, size: 16),
                label: Text(copied ? 'Copied!' : 'Copy Code'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: WindowsAppearance.primary,
                  foregroundColor: WindowsAppearance.onPrimary,
                ),
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Widget _panel({required Widget child, EdgeInsetsGeometry padding = const EdgeInsets.all(16)}) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF162032)),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.2),
        ),
      ),
      child: child,
    );
  }

  Widget _filterButton(String key, String label, int count) {
    final selected = _roleFilter == key;
    return InkWell(
      onTap: () => setState(() => _roleFilter = key),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? WindowsAppearance.primary.withValues(alpha: 0.14)
              : WindowsAppearance.background(const Color(0xFF101826)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? WindowsAppearance.primary
                : WindowsAppearance.outline(Colors.white).withValues(alpha: 0.2),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected
                    ? WindowsAppearance.primary
                    : WindowsAppearance.foreground(Colors.white70),
              ),
            ),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: selected
                    ? WindowsAppearance.primary
                    : WindowsAppearance.foreground(Colors.white54),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepRow(String num, String text) {
    return Row(
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: WindowsAppearance.background(const Color(0xFF101826)),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.2),
            ),
          ),
          child: Text(
            num,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: WindowsAppearance.primary,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              color: WindowsAppearance.foreground(Colors.white70),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSidebar(List<Map<String, dynamic>> active) {
    final teacherCount = active.where((r) => _roleCategory(r) == 'teacher').length;
    final studentCount = active.where((r) => _roleCategory(r) == 'student').length;
    final staffCount = active.where((r) => _roleCategory(r) == 'staff').length;
    final hasActive = active.isNotEmpty;
    const emerald = Color(0xFF00A884);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _panel(
          child: Row(
            children: [
              SizedBox(
                width: 68,
                height: 68,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 68,
                      height: 68,
                      child: CircularProgressIndicator(
                        value: hasActive ? 1.0 : 0.0,
                        strokeWidth: 7,
                        backgroundColor: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.08),
                        valueColor: const AlwaysStoppedAnimation<Color>(emerald),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${active.length}',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: WindowsAppearance.foreground(Colors.white),
                          ),
                        ),
                        Text(
                          'ACTIVE',
                          style: TextStyle(
                            fontSize: 8.5,
                            letterSpacing: 0.6,
                            color: WindowsAppearance.foreground(Colors.white54),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        color: emerald.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: emerald.withValues(alpha: 0.35)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.circle, size: 7, color: emerald),
                          SizedBox(width: 6),
                          Text(
                            'Live Queue',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: emerald,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Auto-updates every second',
                      style: TextStyle(
                        fontSize: 12,
                        color: WindowsAppearance.foreground(Colors.white60),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'FILTER BY ROLE',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: WindowsAppearance.foreground(Colors.white54),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: _filterButton('all', 'All', active.length)),
                  const SizedBox(width: 8),
                  Expanded(child: _filterButton('teacher', 'Teacher', teacherCount)),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: _filterButton('student', 'Student', studentCount)),
                  const SizedBox(width: 8),
                  Expanded(child: _filterButton('staff', 'Staff', staffCount)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'VERIFICATION STEPS',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                  color: WindowsAppearance.foreground(Colors.white54),
                ),
              ),
              const SizedBox(height: 10),
              _stepRow('1', 'Match 8-char Ref ID with caller'),
              const SizedBox(height: 8),
              _stepRow('2', 'Click Show code for 6-digit OTP'),
              const SizedBox(height: 8),
              _stepRow('3', 'Share code with verified user'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRequestCard(Map<String, dynamic> row) {
    final name = row['displayName']?.toString() ?? '';
    final roleLabel = (row['role'] ?? '').toString().replaceAll('_', ' ');
    final reference = _shortRef(row);
    final secs = _seconds(row);
    final isLow = secs < 60;
    final statusColor = isLow ? const Color(0xFFF59E0B) : const Color(0xFF00A884);
    final progress = (secs / 300.0).clamp(0.04, 1.0);

    return _panel(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: WindowsAppearance.background(const Color(0xFF101826)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.2),
              ),
            ),
            child: Text(
              _initials(name),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: WindowsAppearance.primary,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: WindowsAppearance.foreground(Colors.white),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.tealAccent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.tealAccent.withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        roleLabel,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.tealAccent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      'Ref $reference',
                      style: TextStyle(
                        fontSize: 12,
                        color: WindowsAppearance.foreground(Colors.white60),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 110,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 5,
                          backgroundColor: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.08),
                          valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${secs}s left',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: WindowsAppearance.primary,
              foregroundColor: WindowsAppearance.onPrimary,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            ),
            onPressed: () => _reveal(row),
            child: const Text('Show code', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return Scaffold(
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
          if (snapshot.hasError) {
            return Center(
              child: _panel(
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(snapshot.error.toString(), textAlign: TextAlign.center),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _requests = _load()),
                      icon: const Icon(Icons.refresh, size: 17),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final active = snapshot.data!.where((row) => _seconds(row) > 0).toList();
          final query = _searchCtrl.text.trim().toLowerCase();
          final filtered = active.where((row) {
            if (_roleFilter != 'all' && _roleCategory(row) != _roleFilter) return false;
            if (query.isNotEmpty) {
              final name = (row['displayName'] ?? '').toString().toLowerCase();
              final reqId = (row['requestId'] ?? '').toString().toLowerCase();
              if (!name.contains(query) && !reqId.contains(query)) return false;
            }
            return true;
          }).toList();

          final mainArea = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _searchCtrl,
                onChanged: (_) => _searchDebouncer.run(() {
                  if (mounted) setState(() {});
                }),
                decoration: InputDecoration(
                  hintText: 'Search by name or Ref ID...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  filled: true,
                  fillColor: WindowsAppearance.background(const Color(0xFF162032)),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: BorderSide(
                      color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.2),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: BorderSide(
                      color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.2),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(11),
                    borderSide: BorderSide(color: WindowsAppearance.primary, width: 1.4),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (filtered.isEmpty)
                _panel(
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 52),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          color: WindowsAppearance.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: WindowsAppearance.primary.withValues(alpha: 0.35)),
                        ),
                        child: Icon(Icons.vpn_key_outlined, size: 32, color: WindowsAppearance.primary),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'No active login code requests',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'When a teacher, student, or staff member requests a login code from the mobile app, it will appear here in real time.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: WindowsAppearance.foreground(Colors.white60),
                        ),
                      ),
                      const SizedBox(height: 18),
                      OutlinedButton.icon(
                        onPressed: () => setState(() => _requests = _load()),
                        icon: const Icon(Icons.refresh, size: 17),
                        label: const Text('Refresh Requests'),
                      ),
                    ],
                  ),
                )
              else
                Expanded(
                  child: ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, index) => _buildRequestCard(filtered[index]),
                  ),
                ),
            ],
          );

          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1240),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth >= 820) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 300,
                            child: SingleChildScrollView(child: _buildSidebar(active)),
                          ),
                          const SizedBox(width: 18),
                          Expanded(child: mainArea),
                        ],
                      );
                    }
                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildSidebar(active),
                          const SizedBox(height: 14),
                          SizedBox(height: 460, child: mainArea),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
