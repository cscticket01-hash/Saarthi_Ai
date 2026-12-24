import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import 'windows_appearance.dart';
import 'windows_fee_receipt_preview.dart';
import '../windows_local_firestore.dart';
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
  final LayerLink _layerLink = LayerLink();
  final GlobalKey _barKey = GlobalKey();
  OverlayEntry? _overlayEntry;
  bool _dropdownVisible = false;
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
      setState(() {
        _hasFocus = _focusNode.hasFocus;
        if (_hasFocus && _query.isNotEmpty) {
          _dropdownVisible = true;
        }
      });
      _syncOverlay();
    });
    _hintIndex = _hintRng.nextInt(_animatedWords.length);
    _hintTimer = Timer.periodic(const Duration(milliseconds: 65), (_) {
      if (!mounted || _hasFocus || _query.isNotEmpty) return;
      if (_pauseTicks > 0) {
        _pauseTicks--;
        return;
      }
      final word = _animatedWords[_hintIndex];
      setState(() {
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

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry?.dispose();
    _overlayEntry = null;
  }

  void _dismissDropdown() {
    _dropdownVisible = false;
    _focusNode.unfocus();
    _removeOverlay();
    if (mounted) setState(() {});
  }

  void _syncOverlay() {
    if (!mounted) return;
    if (!_dropdownVisible || _query.isEmpty) {
      _removeOverlay();
      return;
    }
    if (_overlayEntry != null) {
      _overlayEntry!.markNeedsBuild();
      return;
    }
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    _overlayEntry = OverlayEntry(builder: (_) => _buildFloatingDropdown());
    overlay.insert(_overlayEntry!);
  }

  @override
  void deactivate() {
    _removeOverlay();
    super.deactivate();
  }

  @override
  void dispose() {
    _removeOverlay();
    _hintTimer?.cancel();
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  String _cleanStudentClassLabel(Object? raw) {
    final value = (raw ?? '').toString().trim();
    if (value.isEmpty) return '';
    final stripped = value.replaceFirst(RegExp(r'^class\s*', caseSensitive: false), '').trim();
    return stripped.isEmpty ? '' : 'Class $stripped';
  }

  Future<void> _runSearch(String raw) async {
    final q = raw.trim().toLowerCase();
    setState(() {
      _query = q;
      if (q.isEmpty) {
        _hits = const [];
        _searching = false;
        _dropdownVisible = false;
      } else {
        _searching = true;
        _dropdownVisible = true;
      }
    });
    _syncOverlay();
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
          results.add(_UniversalHit(
            category: _SearchCategory.students,
            id: d.id,
            title: data['name']?.toString() ?? 'Student',
            subtitle: _cleanStudentClassLabel(data['class']),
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
          final subject = (data['subject'] ?? '').toString().trim();
          final fallback = (data['designation'] ?? '').toString().trim();
          results.add(_UniversalHit(
            category: _SearchCategory.teachers,
            id: d.id,
            title: data['name']?.toString() ?? 'Teacher',
            subtitle: subject.isNotEmpty ? subject : fallback,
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
          final designation = (row['designation'] ?? '').toString().trim();
          final role = (row['role'] ?? '').toString().trim();
          results.add(_UniversalHit(
            category: _SearchCategory.staff,
            id: row['id']?.toString() ?? '',
            title: row['name']?.toString() ?? 'Staff',
            subtitle: designation.isNotEmpty ? designation : role,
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
          data['receiptType'],
          data['feeType'],
          data['category'],
          data['mode'],
          data['paymentMode'],
        ].map((e) => (e ?? '').toString().toLowerCase()).join(' ');
        if (hay.contains(q)) {
          final receiptType = (data['receiptType'] ??
                  data['feeType'] ??
                  data['category'] ??
                  data['title'] ??
                  'Fee Receipt')
              .toString()
              .trim();
          results.add(_UniversalHit(
            category: _SearchCategory.receipts,
            id: d.id,
            title: receiptType.isEmpty ? 'Fee Receipt' : receiptType,
            subtitle: 'Receipt No: $receiptNo',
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
    _syncOverlay();
  }

  void _openHit(_UniversalHit hit) {
    _dismissDropdown();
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

  Widget _buildFloatingDropdown() {
    final box = _barKey.currentContext?.findRenderObject() as RenderBox?;
    final width = box?.size.width ?? 640;
    final barHeight = box?.size.height ?? 56;
    final primary = WindowsAppearance.primary;
    final cardBg = WindowsAppearance.background(const Color(0xFF111B21));
    final visibleHits = _filter == _SearchCategory.all
        ? _hits
        : _hits.where((h) => h.category == _filter).toList();

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _dismissDropdown,
          ),
        ),
        CompositedTransformFollower(
          link: _layerLink,
          showWhenUnlinked: false,
          offset: Offset(0, barHeight + 8),
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: width,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: WindowsAppearance.outline(Colors.white).withValues(
                    alpha: WindowsAppearance.mode.value == ThemeMode.light
                        ? 0.55
                        : 0.28,
                  ),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.42),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
                          onSelected: (_) {
                            setState(() => _filter = entry.$1);
                            _syncOverlay();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_searching)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      ),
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
                      constraints: const BoxConstraints(maxHeight: 300),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: visibleHits.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          final hit = visibleHits[index];
                          final isReceipt =
                              hit.category == _SearchCategory.receipts;
                          return Material(
                            color: WindowsAppearance.background(
                              const Color(0xFF172229),
                            ),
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
                                        backgroundColor:
                                            primary.withValues(alpha: 0.16),
                                        child: Icon(
                                          Icons.receipt_long_rounded,
                                          color: primary,
                                          size: 18,
                                        ),
                                      )
                                    else
                                      WindowsPersonAvatar(
                                        person: hit.data,
                                        radius: 18,
                                      ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            hit.title,
                                            style: TextStyle(
                                              color:
                                                  WindowsAppearance.foreground(
                                                Colors.white,
                                              ),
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
                                                color: WindowsAppearance
                                                    .foreground(Colors.white60),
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
                                      color: WindowsAppearance.foreground(
                                        Colors.white54,
                                      ),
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
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    final primary = WindowsAppearance.primary;
    final cardBg = WindowsAppearance.background(const Color(0xFF111B21));

    return CompositedTransformTarget(
      link: _layerLink,
      child: Container(
        key: _barKey,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: WindowsAppearance.outline(Colors.white).withValues(
              alpha: WindowsAppearance.mode.value == ThemeMode.light
                  ? 0.55
                  : 0.24,
            ),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color:
                  WindowsAppearance.shadow(Colors.black.withValues(alpha: 0.12)),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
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
                                      _charCount.clamp(
                                        0,
                                        _animatedWords[_hintIndex].length,
                                      ),
                                    ),
                                    style: TextStyle(
                                      fontFamily: 'Segoe UI',
                                      color: WindowsAppearance.primary
                                          .withValues(alpha: 0.55),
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
      ),
    );
  }
}
