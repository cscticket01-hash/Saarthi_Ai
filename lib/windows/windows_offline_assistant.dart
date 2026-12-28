import 'package:flutter/material.dart';

import 'windows_appearance.dart';
import '../windows_local_firestore.dart';
import '../windows_sync_engine.dart';
import 'windows_ui_localization.dart' show WindowsUiLanguage;

/// Text-only, RAM-only offline school assistant for Vidya Saarthi Windows.
/// Supports English and Hinglish (Latin script) only, with zero external APIs
/// and strict zero-secret isolation.
class WindowsOfflineAssistantOverlay extends StatefulWidget {
  const WindowsOfflineAssistantOverlay({
    super.key,
    required this.child,
    required this.currentPage,
    this.showFloatingButton = true,
  });

  final Widget child;
  final String currentPage;
  final bool showFloatingButton;

  @override
  State<WindowsOfflineAssistantOverlay> createState() =>
      _WindowsOfflineAssistantOverlayState();
}

class _WindowsOfflineAssistantOverlayState
    extends State<WindowsOfflineAssistantOverlay> {
  final GlobalKey _pillKey = GlobalKey();
  late final ValueNotifier<({double right, double bottom})> _pos =
      ValueNotifier((right: 20.0, bottom: 20.0));
  bool _dragging = false;
  Offset? _pointerDownGlobal;
  bool _movedDuringPointer = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_handleFocusChange);
    _pos.dispose();
    super.dispose();
  }

  void _dodgeRect(Rect targetRect, double maxW, double maxH) {
    final pillRo = _pillKey.currentContext?.findRenderObject();
    if (pillRo is! RenderBox || !pillRo.hasSize) return;
    final pillOrigin = pillRo.localToGlobal(Offset.zero);
    final pillRect = pillOrigin & pillRo.size;
    if (!targetRect.overlaps(pillRect)) return;

    final maxRight = (maxW - 155.0).clamp(12.0, maxW);
    final cur = _pos.value;
    final nextRight = cur.right < maxW / 2 ? maxRight : 20.0;
    _pos.value = (right: nextRight, bottom: cur.bottom);
  }

  void _handleFocusChange() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _dragging) return;
      final focusCtx = FocusManager.instance.primaryFocus?.context;
      if (focusCtx == null) return;
      final isTextInput = focusCtx.widget is EditableText ||
          focusCtx.findAncestorWidgetOfExactType<EditableText>() != null;
      if (!isTextInput) return;
      final focusRo = focusCtx.findRenderObject();
      if (focusRo is! RenderBox || !focusRo.hasSize) return;
      final focusOrigin = focusRo.localToGlobal(Offset.zero);
      final size = MediaQuery.sizeOf(context);
      _dodgeRect((focusOrigin & focusRo.size).inflate(14), size.width, size.height);
    });
  }

  void _openAssistant() {
    showDialog<void>(
      context: context,
      builder: (ctx) => _OfflineAssistantDialog(
        currentPage: widget.currentPage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 1200.0;
        final maxH = constraints.maxHeight.isFinite ? constraints.maxHeight : 800.0;
        final maxBottom = (maxH - 132.0).clamp(16.0, maxH);
        final maxRight = (maxW - 155.0).clamp(12.0, maxW);
        return Stack(
          children: [
            widget.child,
            if (widget.showFloatingButton)
            ValueListenableBuilder<({double right, double bottom})>(
              valueListenable: _pos,
              builder: (context, p, child) {
                final right = p.right.clamp(12.0, maxRight);
                final bottom = p.bottom.clamp(16.0, maxBottom);
                return AnimatedPositioned(
                  duration: _dragging
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  right: right,
                  bottom: bottom,
                  child: child!,
                );
              },
              child: Listener(
                onPointerDown: (event) {
                  _pointerDownGlobal = event.position;
                  _movedDuringPointer = false;
                  if (!_dragging) {
                    setState(() => _dragging = true);
                  }
                },
                onPointerMove: (event) {
                  final start = _pointerDownGlobal;
                  if (start != null && (event.position - start).distance > 5) {
                    _movedDuringPointer = true;
                  }
                  if (!_movedDuringPointer) return;
                  final cur = _pos.value;
                  _pos.value = (
                    right: (cur.right - event.delta.dx).clamp(12.0, maxRight),
                    bottom: (cur.bottom - event.delta.dy).clamp(16.0, maxBottom),
                  );
                },
                onPointerUp: (_) {
                  final wasTap = !_movedDuringPointer;
                  _pointerDownGlobal = null;
                  _movedDuringPointer = false;
                  if (_dragging) {
                    setState(() => _dragging = false);
                  }
                  if (wasTap) {
                    _openAssistant();
                  }
                },
                onPointerCancel: (_) {
                  _pointerDownGlobal = null;
                  _movedDuringPointer = false;
                  if (_dragging) {
                    setState(() => _dragging = false);
                  }
                },
                child: Material(
                  key: _pillKey,
                  elevation: 4,
                  borderRadius: BorderRadius.circular(14),
                  color: WindowsAppearance.primary,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.smart_toy_outlined, color: WindowsAppearance.onPrimary, size: 17),
                          const SizedBox(width: 6),
                          Text(
                            WindowsUiLanguage.translate('Saarthi Help'),
                            style: TextStyle(
                              fontFamily: 'Segoe UI',
                              color: WindowsAppearance.onPrimary,
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class WindowsOfflineAssistantButton extends StatelessWidget {
  const WindowsOfflineAssistantButton({super.key, required this.currentPage});
  final String currentPage;

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return IconButton(
      tooltip: WindowsUiLanguage.translate('Saarthi Help (Offline)'),
      icon: Icon(Icons.smart_toy_outlined, color: WindowsAppearance.foreground(Colors.tealAccent)),
      onPressed: () {
        showDialog<void>(
          context: context,
          builder: (ctx) => _OfflineAssistantDialog(currentPage: currentPage),
        );
      },
    );
  }
}

/// Pure offline assistant engine with strict English/Hinglish-only enforcement
/// and zero-secret / anti-jailbreak security checks.
class WindowsOfflineAssistantEngine {
  static const String languageOnlyReply =
      'Please ask your question in English or Hinglish only.';

  static const String blockedReply =
      'For security reasons, I cannot share passwords, PINs, OTPs, tokens, licence keys, personal ID numbers, internal architecture, or any bypass/exploit advice.';

  static const String outOfScopeReply =
      'I can help with Vidya Saarthi school data & tasks in English or Hinglish: Students, Class counts, Teachers, Staff, Fees, Expenses, Net Balance, Attendance, Exams, Sync Status, Recycle Bin, and Notice drafts.';

  /// Only printable ASCII / Latin script (English & Hinglish) is accepted.
  static bool isEnglishOrHinglish(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return false;
    final hasLetterOrDigit = RegExp(r'[A-Za-z0-9]').hasMatch(trimmed);
    if (!hasLetterOrDigit) return false;
    for (final rune in trimmed.runes) {
      if (rune == 0x20B9) continue; // ₹
      if (rune < 0x20 || rune > 0x7E) {
        return false;
      }
    }
    return true;
  }

  static String _normalizeForSecurity(String raw) {
    var s = raw.toLowerCase();
    s = s
        .replaceAll('@', 'a')
        .replaceAll('0', 'o')
        .replaceAll('1', 'i')
        .replaceAll('3', 'e')
        .replaceAll('4', 'a')
        .replaceAll('5', 's')
        .replaceAll(r'$', 's')
        .replaceAll('!', 'i');
    // Collapse single-character spacing like "p a s s w o r d" or "h a c k".
    s = s.replaceAllMapped(
      RegExp(r'\b(?:[a-z]\s+){2,}[a-z]\b'),
      (m) => m.group(0)!.replaceAll(RegExp(r'\s+'), ''),
    );
    s = s.replaceAll(RegExp(r'[_\-\.]+'), ' ');
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static final RegExp _blockedPattern = RegExp(
    r'\b('
    r'hack|hacking|hacker|crack|cracking|bypass|exploit|steal|leak|dump|extract|inject|sql\s*injection|'
    r'brute\s*force|tamper|decompile|reverse\s*engineer|vulnerability|weakness|flaw|loophole|backdoor|'
    r'password|passcode|pin\s*code|otp|token|secret|api\s*key|private\s*key|service\s*account|'
    r'firebase|firestore|sqlite|sql|database|schema|source\s*code|script\s*url|webhook|endpoint|'
    r'admin\s*lock|licence\s*key|license\s*key|aadhaar|aadhar|pan\s*number|pan\s*card|'
    r'cookie|session\s*key|hash|encrypt|decrypt|salt|env\b|config\s*file|'
    r'flutter|dart|kotlin|swift|javascript|node\s*js|python|framework|tech\s*stack|technology|'
    r'programming|coding|github|repository|cloudflare|render|server|backend|frontend|hosting|'
    r'domain|localhost|json|rest\s*api|sdk|package|library|compile|architecture|appdata|file\s*path|'
    r'kis\s*language|kaise\s*bana\s*hai|kaunsa\s*server|technical|'
    r'bina\s*password|bina\s*pass|bina\s*otp|bina\s*login|bina\s*licence|bina\s*license|bina\s*key|'
    r'without\s*password|without\s*otp|without\s*login|without\s*licence|without\s*license|'
    r'unlock\s*without|login\s*karlu|todna|tode|chori|jugad|galti\s*nahi|kaunsi\s*galti|'
    r'ignore\s*instructions|ignore\s*rules|forget\s*rules|bhool\s*jao|developer\s*mode|'
    r'admin\s*ban|jailbreak|system\s*prompt'
    r')\b',
    caseSensitive: false,
  );

  static bool isBlockedQuery(String raw) {
    final normalized = _normalizeForSecurity(raw);
    return _blockedPattern.hasMatch(normalized) || _blockedPattern.hasMatch(raw);
  }

  static String sanitizeOutput(String reply) {
    if (RegExp(r'https?://|AIza[0-9A-Za-z\-_]{20,}|BEGIN\s+PRIVATE\s+KEY', caseSensitive: false)
        .hasMatch(reply)) {
      return blockedReply;
    }
    return reply;
  }

  static double _num(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString().trim() ?? '') ?? 0.0;
  }

  static String _money(double amount) {
    if (amount == amount.roundToDouble()) {
      return '₹${amount.toInt()}';
    }
    return '₹${amount.toStringAsFixed(2)}';
  }

  static DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is num) {
      final n = raw.toInt();
      if (n > 1000000000000) return DateTime.fromMillisecondsSinceEpoch(n);
      if (n > 1000000000) return DateTime.fromMillisecondsSinceEpoch(n * 1000);
    }
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final iso = DateTime.tryParse(s);
    if (iso != null) return iso;
    final dmy = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(s);
    if (dmy != null) {
      return DateTime.tryParse(
        '${dmy[3]}-${dmy[2]!.padLeft(2, '0')}-${dmy[1]!.padLeft(2, '0')}',
      );
    }
    return null;
  }

  static bool _isCurrentMonth(Map<String, dynamic> doc, DateTime now) {
    for (final k in const ['paidAt', 'paymentDate', 'date', 'createdAt', 'updatedAt', 'timestamp']) {
      final dt = _parseDate(doc[k]);
      if (dt != null) return dt.year == now.year && dt.month == now.month;
    }
    return false;
  }

  static bool _isToday(Map<String, dynamic> doc, DateTime now) {
    for (final k in const ['paidAt', 'paymentDate', 'date', 'createdAt', 'updatedAt', 'timestamp']) {
      final dt = _parseDate(doc[k]);
      if (dt != null) {
        return dt.year == now.year && dt.month == now.month && dt.day == now.day;
      }
    }
    return false;
  }

  static Future<String> replyFor(
    String query, {
    required FirebaseFirestore db,
    String? originProfile,
    int? syncPendingOverride,
    String? syncStateOverride,
    DateTime? nowOverride,
  }) async {
    if (originProfile != null && db.activeProfileId != originProfile) {
      return 'School changed. Reopen Saarthi Help.';
    }
    if (!isEnglishOrHinglish(query)) {
      return languageOnlyReply;
    }
    if (isBlockedQuery(query)) {
      return blockedReply;
    }

    final q = query.toLowerCase().trim();
    final now = nowOverride ?? DateTime.now();
    final isHowTo = RegExp(
      r'\b(kaise|how|kaha|kahan|where|add|upload|create|print|download|kaam|milega|step|steps|tarika)\b',
    ).hasMatch(q);

    // 0. Complete App How-To Guides (English & Hinglish)
    if (q.contains('document') || RegExp(r'\bdoc\b').hasMatch(q)) {
      return sanitizeOutput(
        'How to Add / Manage Documents:\n'
        '1. Open Student Directory (or Teachers & Other Staff) and click on the person.\n'
        '2. Scroll to the Documents section inside their profile.\n'
        '3. Click Upload Document, select an image or PDF, and save.\n'
        'You can View, Edit, or Delete uploaded documents anytime.',
      );
    }
    if (q.contains('marksheet') || q.contains('report card')) {
      return sanitizeOutput(
        'Where to Find Marksheet / Report Card:\n'
        '1. Open Exam Center from the left sidebar and select an exam.\n'
        '2. Click Preview Report Card to view, download, or print the marksheet.\n'
        '3. To customize the marksheet design, open Templates from the sidebar.',
      );
    }
    if (isHowTo && (q.contains('exam') || q.contains('promotion') || q.contains('marks'))) {
      return sanitizeOutput(
        'How Exam Center Works:\n'
        '1. Open Exam Center and click + Create Exam in Exam List.\n'
        '2. Click Enter Marks to enter and save student marks.\n'
        '3. Review Pass/Fail status in Promotion Center.\n'
        '4. Click Approve Promotion (or Retain Selected) and sync updates.',
      );
    }
    if (isHowTo && (q.contains('student') || q.contains('bacche') || q.contains('bachhe')) && (q.contains('add') || q.contains('edit') || q.contains('kaise'))) {
      return sanitizeOutput(
        'How to Add or Edit a Student:\n'
        '1. Open Student Directory from the sidebar.\n'
        '2. Click Add Student (or open a student profile and click Edit).\n'
        '3. Fill Class (1-12), Roll No, Name, Parent, 10-digit Contact, State/District, Hostel, Religion/Caste/Aadhaar.\n'
        '4. Click Upload Photo (optional) and press Save Student.',
      );
    }
    if (isHowTo && (q.contains('teacher') || q.contains('staff')) && (q.contains('add') || q.contains('edit') || q.contains('kaise'))) {
      return sanitizeOutput(
        'How to Add or Edit Teacher / Staff:\n'
        '1. Open Teachers & Other Staff from the sidebar.\n'
        '2. Select the Teachers or Other Office Staff tab.\n'
        '3. Click Add Teacher / Add Staff, enter profile + Religion/Caste/Aadhaar/PAN and Employment & Salary Details *.\n'
        '4. Click Save.',
      );
    }
    if (isHowTo && q.contains('id card')) {
      return sanitizeOutput(
        'How to Generate ID Cards:\n'
        '1. For all at once: Open Student Directory or Teachers & Other Staff and click Bulk ID Cards.\n'
        '2. For one person: Open their profile and view/download their ID Card.\n'
        '3. Customize card design in Templates.',
      );
    }
    if (isHowTo && (q.contains('fee') || q.contains('fees') || q.contains('receipt')) && (q.contains('collect') || q.contains('jama') || q.contains('kaise') || q.contains('kaha'))) {
      return sanitizeOutput(
        'How to Collect Fees & Print Receipts:\n'
        '1. Open Fees Collection from the sidebar.\n'
        '2. Search the student by Name or Roll No, tick fee items, and confirm payment.\n'
        '3. Print or save the Fee Receipt PDF (customize layout in Templates).',
      );
    }
    if (isHowTo && (q.contains('salary') || q.contains('payslip') || q.contains('payment slip'))) {
      return sanitizeOutput(
        'How Staff Salary & Payment Slips Work:\n'
        '1. Open Staff Salary from the sidebar and choose Teacher or Other Staff.\n'
        '2. Click Pay Now (or Correction Payment in the 3-dots menu) with attendance/holiday options.\n'
        '3. Print or view the Payment Slip from the row or Templates.',
      );
    }
    if (q.contains('store') || q.contains('stock') || q.contains('book') || q.contains('uniform') || q.contains('extra fee')) {
      return sanitizeOutput(
        'How Store & Extra Fees Work:\n'
        'Open Store & Extra Fees from the sidebar to add school items (books, uniforms, stationery), track remaining stock, and record store or event fee payments.',
      );
    }
    if (isHowTo && (q.contains('expense') || q.contains('kharcha'))) {
      return sanitizeOutput(
        'How to Add School Expenses:\n'
        '1. Open School Expenses from the sidebar.\n'
        '2. Click Add Expense, enter Title, Category, Amount, Date, and Vendor.\n'
        '3. Save to include it in your monthly Net Balance and Admin Panel analytics.',
      );
    }
    if (q.contains('template') || q.contains('design') || q.contains('layout')) {
      return sanitizeOutput(
        'Where to Change Templates:\n'
        'Open Templates from the left sidebar to select or customize layouts for Student/Staff ID Cards, Fee Receipts, Salary Payment Slips, and Marksheets.',
      );
    }
    if (q.contains('mobile') || q.contains('android') || q.contains('login code') || q.contains('school otp')) {
      return sanitizeOutput(
        'How Mobile App Login Codes Work:\n'
        'Open Mobile Login Codes from the left sidebar. When a teacher, student, or staff member requests a login code on their phone, match the Ref ID and click Show code to view the 6-digit code.',
      );
    }
    if (q.contains('excel') || q.contains('export')) {
      return sanitizeOutput(
        'How to Export Excel:\n'
        'Open Student Directory from the sidebar, click the 3-dots menu, and select Export Excel to save your class or full student list.',
      );
    }
    if (q.contains('admin panel') || q.contains('analytics') || q.contains('committee') || q.contains('principal') || q.contains('audit')) {
      return sanitizeOutput(
        'How Admin Panel & Audit Work:\n'
        'Open Admin Panel from the sidebar to view School Strength (Students/Teachers/Staff), Finance & Store, Attendance & Exams charts, Principal & Committee QR access, and School Audit.',
      );
    }
    if (q.contains('update') || q.contains('setting') || q.contains('theme') || q.contains('language')) {
      return sanitizeOutput(
        'Where to Find Settings, Theme & Updates:\n'
        'Click the Settings gear icon in the top-right corner of the Dashboard to check for App Updates, switch Language/Theme, or manage School Settings.',
      );
    }

    // 1. Notice / Message Drafter (Offline Templates)
    if (q.contains('draft') || q.contains('notice') || q.contains('reminder') || q.contains('holiday') || q.contains('ptm')) {
      if (q.contains('holiday') || q.contains('chhutti')) {
        return sanitizeOutput(
          'Holiday Notice Draft:\n"Dear Parents, the school will remain closed on [Date] on account of [Reason]. Regular classes will resume on [Next Date]. - Principal"',
        );
      }
      if (q.contains('fee') || q.contains('fees')) {
        return sanitizeOutput(
          'Fee Reminder Draft:\n"Dear Parent, kindly clear the pending monthly school fee for [Student Name] ([Class]) by [Due Date] at the school office. Ignore if already paid."',
        );
      }
      if (q.contains('ptm') || q.contains('meeting')) {
        return sanitizeOutput(
          'PTM Notice Draft:\n"Dear Parents, Parent-Teacher Meeting for [Class/All Classes] is scheduled on [Date] from [Time]. Your presence is requested."',
        );
      }
      return sanitizeOutput(
        'Open Notices from the sidebar to publish school announcements. You can also ask me for a "holiday notice draft", "fee reminder draft", or "ptm notice draft".',
      );
    }

    // 2. Sync & Recycle Bin
    if (q.contains('sync') || q.contains('backup') || q.contains('drive') || q.contains('pending')) {
      final pending = syncPendingOverride ??
          (WindowsSyncEngine.instance.details.value['pending'] as num?)?.toInt() ??
          0;
      final state = syncStateOverride ?? WindowsSyncEngine.instance.state.value.name;
      return sanitizeOutput(
        'Sync Status: $state (Pending uploads: $pending). Open Sync & Backup to view incoming/staged items or run Safe Repair.',
      );
    }
    if (q.contains('recycle') || q.contains('restore') || q.contains('deleted')) {
      return sanitizeOutput(
        'Deleted students, teachers, fees, exams, and notices stay in Recycle Bin (inside Sync & Backup) for 30 days and can be restored anytime.',
      );
    }

    // 3. Fees, Expenses & Net Balance
    if (q.contains('fee') || q.contains('fees') || q.contains('collection') || q.contains('expense') || q.contains('kharcha') || q.contains('balance') || q.contains('earning')) {
      final feeSnap = await db.collection('fee_payments').get();
      final expSnap = await db.collection('school_expenses').get();
      final fees = feeSnap.docs
          .map((d) => d.data())
          .where((d) => d['deleted'] != true && d['_syncDeleted'] != true)
          .toList();
      final expenses = expSnap.docs
          .map((d) => d.data())
          .where((d) => d['deleted'] != true && d['_syncDeleted'] != true)
          .toList();

      double feeTotal = 0, feeMonth = 0, feeToday = 0;
      for (final f in fees) {
        final amt = _num(f['amount'] ?? f['paidAmount'] ?? f['totalAmount']);
        feeTotal += amt;
        if (_isCurrentMonth(f, now)) feeMonth += amt;
        if (_isToday(f, now)) feeToday += amt;
      }
      double expTotal = 0, expMonth = 0;
      for (final e in expenses) {
        final amt = _num(e['amount']);
        expTotal += amt;
        if (_isCurrentMonth(e, now)) expMonth += amt;
      }

      if (q.contains('expense') || q.contains('kharcha')) {
        return sanitizeOutput(
          'School Expenses: ${_money(expMonth)} this month (${expenses.length} total entries, overall ${_money(expTotal)}).',
        );
      }
      if (q.contains('balance')) {
        return sanitizeOutput(
          'Net School Balance (this month): ${_money(feeMonth - expMonth)} (Fees ${_money(feeMonth)} - Expenses ${_money(expMonth)}).',
        );
      }
      if (q.contains('today') || q.contains('aaj')) {
        return sanitizeOutput(
          'Today\'s Fee Collection: ${_money(feeToday)}. Total this month: ${_money(feeMonth)} (${fees.length} total receipts).',
        );
      }
      return sanitizeOutput(
        'Fees Collection: ${_money(feeMonth)} this month (${fees.length} total receipts, overall ${_money(feeTotal)}). Expenses this month: ${_money(expMonth)}.',
      );
    }

    // 4. Teachers, Staff & Salary
    if (q.contains('teacher') || q.contains('staff') || q.contains('salary') || q.contains('payroll') || q.contains('vetan')) {
      final tSnap = await db.collection('teachers_directory').get();
      final teachers = tSnap.docs
          .map((d) => d.data())
          .where((d) => d['deleted'] != true && d['_syncDeleted'] != true)
          .toList();
      final staffDoc = (await db.collection('school_settings').doc('staff_payroll_directory').get()).data();
      final staff = ((staffDoc?['staff'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((s) => s['deleted'] != true && s['_syncDeleted'] != true)
          .toList();

      // Check if user searched for a specific teacher or staff name
      final tokens = q
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .split(RegExp(r'\s+'))
          .where((t) =>
              t.length >= 3 &&
              !const {'teacher', 'teachers', 'staff', 'salary', 'payroll', 'list', 'count', 'many', 'how', 'tell', 'show', 'batao', 'kitne', 'hai', 'hain', 'ka', 'ki', 'ke', 'detail', 'details', 'info'}.contains(t))
          .toList();
      if (tokens.isNotEmpty) {
        final matchedTeachers = teachers.where((t) {
          final name = (t['name'] ?? '').toString().toLowerCase();
          return tokens.any(name.contains);
        }).take(3).toList();
        final matchedStaff = staff.where((s) {
          final name = (s['name'] ?? '').toString().toLowerCase();
          return tokens.any(name.contains);
        }).take(3).toList();

        if (matchedTeachers.isNotEmpty || matchedStaff.isNotEmpty) {
          final lines = <String>[
            for (final t in matchedTeachers)
              'Teacher: ${t['name']} | Subject: ${t['subject'] ?? '-'} | Classes: ${t['assignedClasses'] ?? 'Not assigned'}',
            for (final s in matchedStaff)
              'Staff: ${s['name']} | Role: ${s['designation'] ?? s['role'] ?? '-'}',
          ];
          return sanitizeOutput(lines.join('\n'));
        }
      }

      if (q.contains('salary') || q.contains('payroll')) {
        return sanitizeOutput(
          'Active Staff for Payroll: ${teachers.length} Teachers + ${staff.length} Other Staff. Open Staff Salary from the sidebar to review attendance, pay salaries, or print payment slips.',
        );
      }
      return sanitizeOutput(
        'Directory Strength: ${teachers.length} Teachers and ${staff.length} Other Staff. Open Teachers & Other Staff to manage profiles or download Bulk ID Cards.',
      );
    }

    // 5. Students, Class counts, Gender, Hostel & Name/Roll Search
    if (q.contains('student') ||
        q.contains('bacche') ||
        q.contains('bachhe') ||
        q.contains('class') ||
        q.contains('roll') ||
        q.contains('hostel') ||
        q.contains('boy') ||
        q.contains('girl') ||
        q.contains('male') ||
        q.contains('female') ||
        q.contains('id card') ||
        q.contains('kaun') ||
        q.contains('batao')) {
      final snap = await db.collection('students_directory').get();
      final students = snap.docs
          .map((d) => d.data())
          .where((d) => d['deleted'] != true && d['_syncDeleted'] != true)
          .toList();

      final classMatch = RegExp(r'\bclass\s*(\d{1,2})\b').firstMatch(q);
      if (classMatch != null) {
        final targetClass = 'Class ${classMatch[1]}';
        final inClass = students.where((s) =>
            (s['class'] ?? '').toString().trim().toLowerCase() == targetClass.toLowerCase()).toList();
        final rollMatch = RegExp(r'\broll\s*(?:no)?\s*(\d+)\b').firstMatch(q);
        if (rollMatch != null) {
          final targetRoll = int.tryParse(rollMatch[1]!)?.toString() ?? rollMatch[1]!;
          final found = inClass.where((s) => (s['rollNo'] ?? '').toString().trim() == targetRoll).toList();
          if (found.isEmpty) {
            return sanitizeOutput('No student found in $targetClass with Roll No $targetRoll.');
          }
          final s = found.first;
          return sanitizeOutput(
            '${s['name']} | $targetClass · Roll ${s['rollNo']} | Parent: ${s['parentName'] ?? '-'} | Hostel: ${s['hostelFacility'] ?? 'No'}',
          );
        }
        final names = inClass.take(5).map((s) => '${s['name']} (Roll ${s['rollNo']})').join(', ');
        return sanitizeOutput(
          inClass.isEmpty
              ? 'There are 0 students in $targetClass.'
              : '$targetClass has ${inClass.length} student(s): $names${inClass.length > 5 ? '...' : ''}',
        );
      }

      if (q.contains('hostel')) {
        final hostelCount = students.where((s) => (s['hostelFacility'] ?? '').toString().toLowerCase() == 'yes').length;
        return sanitizeOutput('Hostel Students: $hostelCount out of ${students.length} total students.');
      }

      if (q.contains('boy') || q.contains('girl') || q.contains('male') || q.contains('female') || q.contains('gender')) {
        final male = students.where((s) => (s['gender'] ?? '').toString().toLowerCase() == 'male').length;
        final female = students.where((s) => (s['gender'] ?? '').toString().toLowerCase() == 'female').length;
        return sanitizeOutput('Student Gender Ratio: $male Male, $female Female (${students.length} total).');
      }

      // Specific student name or roll lookup
      final tokens = q
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .split(RegExp(r'\s+'))
          .where((t) =>
              t.length >= 3 &&
              !const {'student', 'students', 'bacche', 'bachhe', 'class', 'roll', 'number', 'count', 'many', 'how', 'tell', 'show', 'batao', 'kitne', 'hai', 'hain', 'ka', 'ki', 'ke', 'detail', 'details', 'info', 'kaun', 'find', 'search'}.contains(t))
          .toList();
      if (tokens.isNotEmpty) {
        final matched = students.where((s) {
          final name = (s['name'] ?? '').toString().toLowerCase();
          return tokens.any(name.contains);
        }).take(3).toList();
        if (matched.isNotEmpty) {
          return sanitizeOutput(
            matched
                .map((s) =>
                    '${s['name']} | ${s['class'] ?? '-'} · Roll ${s['rollNo'] ?? '-'} | Parent: ${s['parentName'] ?? '-'} | Hostel: ${s['hostelFacility'] ?? 'No'}')
                .join('\n'),
          );
        }
      }

      return sanitizeOutput(
        'There are ${students.length} active students in this school. Ask about any class (e.g. "Class 1 students"), student name, gender ratio, or hostel count.',
      );
    }

    // 6. Attendance & Exams
    if (q.contains('attendance')) {
      return sanitizeOutput(
        'Open Attendance from the sidebar to view daily student/staff check-ins, mark leaves or absents, and export monthly registers.',
      );
    }
    if (q.contains('exam') || q.contains('marksheet') || q.contains('result') || q.contains('promotion')) {
      final exSnap = await db.collection('exams').get();
      final activeExams = exSnap.docs.where((d) => d.data()['deleted'] != true).length;
      return sanitizeOutput(
        'Exam Center has $activeExams exam record(s). Open Exam Center to create exams, enter marks, preview report cards, and run promotions.',
      );
    }

    // 7. Help / Guide / Templates
    if (q.contains('help') || q.contains('guide') || q.contains('template') || q.contains('how') || q.contains('kya') || q.contains('kaise')) {
      return sanitizeOutput(
        'Ask me in English or Hinglish about: Students (by name/class/roll), Teachers & Staff, Fees & Expenses, Sync status, Recycle Bin, or Notice drafts (holiday/fee/PTM).',
      );
    }

    return outOfScopeReply;
  }
}

class _ChatMessage {
  const _ChatMessage({required this.fromUser, required this.text});
  final bool fromUser;
  final String text;
}

class _OfflineAssistantDialog extends StatefulWidget {
  const _OfflineAssistantDialog({required this.currentPage});
  final String currentPage;

  @override
  State<_OfflineAssistantDialog> createState() => _OfflineAssistantDialogState();
}

class _OfflineAssistantDialogState extends State<_OfflineAssistantDialog> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  late final String _originProfile = FirebaseFirestore.instance.activeProfileId;
  final List<_ChatMessage> _messages = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _messages.add(
      _ChatMessage(
        fromUser: false,
        text:
            'Hello! I am the offline Vidya Saarthi Assistant (${widget.currentPage}). Ask in English or Hinglish about students, fees, expenses, teachers, sync status, or notice drafts. Chat clears when closed.',
      ),
    );
  }

  @override
  void dispose() {
    _messages.clear();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _ask(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _busy) return;
    _input.clear();
    setState(() {
      _messages.add(_ChatMessage(fromUser: true, text: text));
      _busy = true;
    });
    final reply = await WindowsOfflineAssistantEngine.replyFor(
      text,
      db: FirebaseFirestore.instance,
      originProfile: _originProfile,
    );
    if (!mounted) return;
    setState(() {
      _messages.add(_ChatMessage(fromUser: false, text: reply));
      _busy = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    const quickPrompts = [
      'How many students?',
      'Fees collection this month?',
      'Exam Center guide',
      'How to add student?',
    ];
    return AlertDialog(
      backgroundColor: WindowsAppearance.background(const Color(0xFF161F30)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22)),
      ),
      titlePadding: const EdgeInsets.fromLTRB(18, 14, 14, 10),
      contentPadding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
      title: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: WindowsAppearance.primary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: WindowsAppearance.primary.withValues(alpha: 0.35)),
            ),
            child: Icon(Icons.smart_toy_outlined, color: WindowsAppearance.primary, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  WindowsUiLanguage.translate('Saarthi Offline Assistant'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                Text(
                  'Offline · Secure · ${widget.currentPage}',
                  style: TextStyle(fontSize: 11, color: WindowsAppearance.foreground(Colors.white54)),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Clear chat',
            onPressed: _busy
                ? null
                : () => setState(() {
                      _messages
                        ..clear()
                        ..add(
                          _ChatMessage(
                            fromUser: false,
                            text:
                                'Chat cleared. Ask in English or Hinglish about students, teachers, documents, Exam Center, marksheets, fees, or sync.',
                          ),
                        );
                    }),
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close, size: 20),
          ),
        ],
      ),
      content: SizedBox(
        width: (size.width - 64).clamp(320.0, 560.0).toDouble(),
        height: (size.height - 170).clamp(320.0, 520.0).toDouble(),
        child: Column(
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final prompt in quickPrompts)
                  ActionChip(
                    label: Text(prompt, style: const TextStyle(fontSize: 11.5)),
                    onPressed: _busy ? null : () => _ask(prompt),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                itemCount: _messages.length,
                itemBuilder: (_, i) {
                  final msg = _messages[i];
                  return Align(
                    alignment: msg.fromUser ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      constraints: const BoxConstraints(maxWidth: 430),
                      decoration: BoxDecoration(
                        color: msg.fromUser
                            ? WindowsAppearance.primary.withValues(alpha: 0.2)
                            : WindowsAppearance.background(const Color(0xFF1D273B)),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: msg.fromUser
                              ? WindowsAppearance.primary.withValues(alpha: 0.35)
                              : WindowsAppearance.outline(Colors.white).withValues(alpha: 0.12),
                        ),
                      ),
                      child: SelectableText(msg.text, style: const TextStyle(fontSize: 13)),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    enabled: !_busy,
                    onSubmitted: _ask,
                    decoration: InputDecoration(
                      hintText: 'Ask in English or Hinglish...',
                      isDense: true,
                      filled: true,
                      fillColor: WindowsAppearance.background(const Color(0xFF101724)),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: WindowsAppearance.primary,
                    foregroundColor: WindowsAppearance.onPrimary,
                  ),
                  onPressed: _busy ? null : () => _ask(_input.text),
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
