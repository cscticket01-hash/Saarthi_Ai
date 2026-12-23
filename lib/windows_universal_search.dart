import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import 'windows_appearance.dart';
import 'windows_fee_receipt_preview.dart';
import 'windows_local_firestore.dart';
import 'windows_person_avatar.dart';
import 'windows_person_profile_screen.dart';

class WindowsUniversalSearchPanel extends StatefulWidget {
  const WindowsUniversalSearchPanel({super.key});

  @override
  State<WindowsUniversalSearchPanel> createState() =>
      _WindowsUniversalSearchPanelState();
}

enum _SearchCategory { all, students, teachers, staff, receipts }

class _UniversalHit {
  const _UniversalHit({
    required this.category,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.data,
  });

  final _SearchCategory category;
  final String id;
  final String title;
  final String subtitle;
  final String badge;
  final Map<String, dynamic> data;
}

class _WindowsUniversalSearchPanelState
    extends State<WindowsUniversalSearchPanel> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _hasFocus = false;
  _SearchCategory _filter = _SearchCategory.all;
  bool _searching = false;
  List<_UniversalHit> _hits = const [];
  String _query = '';
  Timer? _hintTimer;
  final Random _hintRng = Random();
  int _hintIndex = 0;
  int _charCount = 0;
  bool _erasing = false;
  int _pauseTicks = 0;

  static const _animatedWords = <String>[
    'Student',
    'Teacher',
    'Staff',
    'Receipt',
  ];

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(() {
      if (!mounted) return;
      setState(() => _hasFocus = _focusNode.hasFocus);
    });
    _hintIndex = _hintRng.nextInt(_animatedWords.length);
    _hintTimer = Timer.periodic(const Duration(milliseconds: 65), (_) {
      if (!mounted || _hasFocus || _query.isNotEmpty) return;
      final word = _animatedWords[_hintIndex];
      setState(() {
        if (_pauseTicks > 0) {
          _pauseTicks--;
          return;
        }
        if (!_erasing) {
          if (_charCount < word.length) {
            _charCount++;
            if (_charCount == word.length) _pauseTicks = 85;
          } else {
            _erasing = true;
          }
        } else {
          if (_charCount > 0) {
            _charCount--;
          } else {
            _erasing = false;
            var next = _hintRng.nextInt(_animatedWords.length);
            if (next == _hintIndex && _animatedWords.length > 1) {
              next = (_hintIndex + 1 + _hintRng.nextInt(_animatedWords.length - 1)) %
                  _animatedWords.length;
            }
            _hintIndex = next;
          }
        }
      });
    });
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String raw) async {
    final q = raw.trim().toLowerCase();
    setState(() {
      _query = q;
      if (q.isEmpty) {
        _hits = const [];
        _searching = false;
      } else {
        _searching = true;
      }
    });
    if (q.isEmpty) return;

    final db = FirebaseFirestore.instance;
    final results = <_UniversalHit>[];

    try {
      final studentsSnap = await db.collection('students_directory').get();
      for (final d in studentsSnap.docs) {
        final data = d.data();
        if (data['deleted'] == true || data['_syncDeleted'] == true) continue;
        final hay = [
          data['name'],
          data['rollNo'],
          data['admissionNo'],
          data['class'],
          data['phone'],
          data['parentContact'],
          d.id,
        ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
        if (hay.contains(q)) {
          final phone = (data['parentContact'] ?? data['phone'] ?? '').toString();
          results.add(_UniversalHit(
            category: _SearchCategory.students,
            id: d.id,
            title: data['name']?.toString() ?? 'Student',
            subtitle: [
              if ((data['class']?.toString() ?? '').isNotEmpty) 'Class ${data['class']}',
              if ((data['rollNo']?.toString() ?? '').isNotEmpty) 'Roll ${data['rollNo']}',
              if (phone.isNotEmpty) phone,
            ].join(' • '),
            badge: 'STUDENT',
            data: {'id': d.id, ...data},
          ));
        }
      }

      final teachersSnap = await db.collection('teachers_directory').get();
      for (final d in teachersSnap.docs) {
        final data = d.data();
        if (data['deleted'] == true || data['_syncDeleted'] == true) continue;
        final hay = [
          data['name'],
          data['teacherId'],
          data['subject'],
          data['designation'],
          data['phone'],
          d.id,
        ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
        if (hay.contains(q)) {
          results.add(_UniversalHit(
            category: _SearchCategory.teachers,
            id: d.id,
            title: data['name']?.toString() ?? 'Teacher',
            subtitle: [
              if ((data['designation']?.toString() ?? '').isNotEmpty) data['designation'].toString(),
              if ((data['subject']?.toString() ?? '').isNotEmpty) data['subject'].toString(),
              if ((data['teacherId']?.toString() ?? '').isNotEmpty) 'ID ${data['teacherId']}',
            ].join(' • '),
            badge: 'TEACHER',
            data: {'id': d.id, ...data},
          ));
        }
      }

      final staffDoc = await db.collection('school_settings').doc('staff_payroll_directory').get();
      final staffRows = (staffDoc.data()?['staff'] as List? ?? [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      for (final row in staffRows) {
        if (row['deleted'] == true || row['_syncDeleted'] == true) continue;
        final hay = [
          row['name'],
          row['employeeId'],
          row['role'],
          row['designation'],
          row['mobile'],
          row['id'],
        ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
        if (hay.contains(q)) {
          results.add(_UniversalHit(
            category: _SearchCategory.staff,
            id: row['id']?.toString() ?? '',
            title: row['name']?.toString() ?? 'Staff',
            subtitle: [
              if ((row['role']?.toString() ?? '').isNotEmpty) row['role'].toString(),
              if ((row['designation']?.toString() ?? '').isNotEmpty) row['designation'].toString(),
              if ((row['employeeId']?.toString() ?? '').isNotEmpty) 'ID ${row['employeeId']}',
            ].join(' • '),
            badge: 'STAFF',
            data: row,
          ));
        }
      }

      final paySnap = await db.collection('fee_payments').get();
      for (final d in paySnap.docs) {
        final data = d.data();
        if (data['deleted'] == true || data['_syncDeleted'] == true) continue;
        final receiptNo = (data['receiptNo'] ?? data['receiptNumber'] ?? d.id).toString();
        final hay = [
          receiptNo,
          data['studentName'],
          data['studentClass'],
          data['class'],
          data['rollNo'],
          data['parentContact'],
          data['mode'],
          data['paymentMode'],
        ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
        if (hay.contains(q)) {
          final amt = data['amount'] ?? data['installmentAmount'] ?? 0;
          final dateLabel = data['paymentDate'] ?? data['dateText'] ?? '';
          results.add(_UniversalHit(
            category: _SearchCategory.receipts,
            id: d.id,
            title: 'Receipt $receiptNo',
            subtitle: '${data['studentName'] ?? 'Student'} • ₹$amt • $dateLabel',
            badge: 'RECEIPT',
            data: {'id': d.id, ...data},
          ));
        }
      }
    } catch (_) {}

    if (!mounted || _query != q) return;
    setState(() {
      _hits = results.take(40).toList();
      _searching = false;
    });
  }

  void _openHit(_UniversalHit hit) {
    if (hit.category == _SearchCategory.receipts) {
      WindowsFeeReceiptPreview.open(context, hit.data);
      return;
    }
    final kind = switch (hit.category) {
      _SearchCategory.students => WindowsPersonProfileKind.student,
      _SearchCategory.teachers => WindowsPersonProfileKind.teacher,
      _SearchCategory.staff => WindowsPersonProfileKind.staff,
      _ => WindowsPersonProfileKind.student,
    };
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WindowsPersonProfileScreen(
          kind: kind,
          personId: hit.id,
          personData: hit.data,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    final primary = WindowsAppearance.primary;
    final cardBg = WindowsAppearance.background(const Color(0xFF111B21));
    final visibleHits = _filter == _SearchCategory.all
        ? _hits
        : _hits.where((h) => h.category == _filter).toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: WindowsAppearance.outline(Colors.white).withValues(
            alpha: WindowsAppearance.mode.value == ThemeMode.light ? 0.55 : 0.24,
          ),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: WindowsAppearance.shadow(Colors.black.withValues(alpha: 0.12)),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.search_rounded, color: primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 36,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      TextField(
                        controller: _controller,
                        focusNode: _focusNode,
                        onChanged: _runSearch,
                        style: TextStyle(
                          fontFamily: 'Segoe UI',
                          color: WindowsAppearance.foreground(Colors.white),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        decoration: InputDecoration(
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(vertical: 8),
                          suffixIcon: _query.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.close_rounded, size: 18),
                                  onPressed: () {
                                    _controller.clear();
                                    _runSearch('');
                                  },
                                ),
                        ),
                      ),
                      if (!_hasFocus && _query.isEmpty)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: 'Search ',
                                      style: TextStyle(
                                        fontFamily: 'Segoe UI',
                                        color: WindowsAppearance.foreground(
                                          const Color(0xFFB7C2D0),
                                        ).withValues(alpha: 0.42),
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    TextSpan(
                                      text: _animatedWords[_hintIndex].substring(
                                        0,
                                        _charCount.clamp(0, _animatedWords[_hintIndex].length),
                                      ),
                                      style: TextStyle(
                                        fontFamily: 'Segoe UI',
                                        color: WindowsAppearance.primary.withValues(alpha: 0.55),
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (_query.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final entry in const [
                  (_SearchCategory.all, 'All'),
                  (_SearchCategory.students, 'Students'),
                  (_SearchCategory.teachers, 'Teachers'),
                  (_SearchCategory.staff, 'Staff / Other'),
                  (_SearchCategory.receipts, 'Receipts'),
                ])
                  ChoiceChip(
                    label: Text(entry.$2),
                    selected: _filter == entry.$1,
                    onSelected: (_) => setState(() => _filter = entry.$1),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (_searching)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
              )
            else if (visibleHits.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'Koi matching record nahi mila.',
                  style: TextStyle(
                    color: WindowsAppearance.foreground(Colors.white54),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: visibleHits.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final hit = visibleHits[index];
                    final isReceipt = hit.category == _SearchCategory.receipts;
                    return Material(
                      color: WindowsAppearance.background(const Color(0xFF172229)),
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        onTap: () => _openHit(hit),
                        borderRadius: BorderRadius.circular(12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              if (isReceipt)
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: primary.withValues(alpha: 0.16),
                                  child: Icon(
                                    Icons.receipt_long_rounded,
                                    color: primary,
                                    size: 18,
                                  ),
                                )
                              else
                                WindowsPersonAvatar(person: hit.data, radius: 18),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      hit.title,
                                      style: TextStyle(
                                        color: WindowsAppearance.foreground(Colors.white),
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    if (hit.subtitle.isNotEmpty)
                                      Text(
                                        hit.subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: WindowsAppearance.foreground(Colors.white60),
                                          fontSize: 11.5,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: primary.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  hit.badge,
                                  style: TextStyle(
                                    color: primary,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: WindowsAppearance.foreground(Colors.white54),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ],
      ),
    );
  }
}
