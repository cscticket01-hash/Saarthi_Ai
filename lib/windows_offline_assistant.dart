import 'package:flutter/material.dart';

import 'windows_appearance.dart';
import 'windows_local_firestore.dart';
import 'windows_sync_engine.dart';
import 'windows_ui_localization.dart' show WindowsUiLanguage;

/// Text-only, RAM-only offline school assistant for Vidya Saarthi Windows.
/// History is never persisted to disk and clears automatically on close/logout.
class WindowsOfflineAssistantOverlay extends StatefulWidget {
  const WindowsOfflineAssistantOverlay({
    super.key,
    required this.child,
    required this.currentPage,
  });

  final Widget child;
  final String currentPage;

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

  void _dodgeIfNearPoint(Offset globalPos) {
    if (!mounted || _dragging) return;
    final size = MediaQuery.sizeOf(context);
    _dodgeRect(Rect.fromCenter(center: globalPos, width: 64, height: 48), size.width, size.height);
  }

  void _handleFocusChange() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _dragging) return;
      final focusCtx = FocusManager.instance.primaryFocus?.context;
      if (focusCtx == null) return;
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
        // Never allow dragging over the top AppBar (settings / notification bell / timer)
        final maxBottom = (maxH - 132.0).clamp(16.0, maxH);
        final maxRight = (maxW - 155.0).clamp(12.0, maxW);
        return Stack(
          children: [
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (event) => _dodgeIfNearPoint(event.position),
              child: widget.child,
            ),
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
                  if (_pointerDownGlobal != null &&
                      (event.position - _pointerDownGlobal!).distance > 5.0) {
                    _movedDuringPointer = true;
                  }
                  final cur = _pos.value;
                  _pos.value = (
                    right: (cur.right - event.delta.dx).clamp(12.0, maxRight),
                    bottom: (cur.bottom - event.delta.dy).clamp(16.0, maxBottom),
                  );
                },
                onPointerUp: (_) {
                  final wasClick = !_movedDuringPointer;
                  _pointerDownGlobal = null;
                  _movedDuringPointer = false;
                  if (_dragging) {
                    setState(() => _dragging = false);
                  }
                  if (wasClick && mounted) {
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
                child: MouseRegion(
                  cursor: _dragging ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
                  child: Material(
                    key: _pillKey,
                    elevation: 6,
                    borderRadius: BorderRadius.circular(28),
                    color: WindowsAppearance.primary,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 11,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.smart_toy_outlined,
                            size: 19,
                            color: WindowsAppearance.onPrimary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            WindowsUiLanguage.translate('Saarthi Help'),
                            style: TextStyle(
                              fontFamily: 'Segoe UI',
                              fontWeight: FontWeight.w700,
                              color: WindowsAppearance.onPrimary,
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
  const WindowsOfflineAssistantButton({
    super.key,
    this.currentPage = 'Dashboard',
  });

  final String currentPage;

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return FloatingActionButton.extended(
      heroTag: 'saarthi-offline-assistant-fab',
      backgroundColor: WindowsAppearance.primary,
      foregroundColor: WindowsAppearance.onPrimary,
      onPressed: () => showDialog<void>(
        context: context,
        builder: (ctx) => _OfflineAssistantDialog(currentPage: currentPage),
      ),
      icon: const Icon(Icons.smart_toy_outlined),
      label: Text(WindowsUiLanguage.translate('Saarthi Help')),
    );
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
    _messages.add(_ChatMessage(fromUser: false, text: _greeting()));
  }

  @override
  void dispose() {
    _messages.clear();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _lang() => WindowsUiLanguage.current;

  String _greeting() {
    switch (_lang()) {
      case 'hi':
        return 'नमस्ते! मैं Vidya Saarthi ऑफलाइन सहायक हूँ (${widget.currentPage})। आप स्कूल डेटा, किसी पेज का उपयोग, या सिंक मदद के बारे में पूछ सकते हैं। ऐप बंद करने पर चैट अपने आप हट जाएगी।';
      case 'bn':
        return 'নমস্কার! আমি Vidya Saarthi অফলাইন সহায়ক (${widget.currentPage})। স্কুল ডেটা, পেজ গাইড বা সিঙ্ক সাহায্য সম্পর্কে জিজ্ঞাসা করুন। অ্যাপ বন্ধ করলে চ্যাট মুছে যাবে।';
      case 'as':
        return 'নমস্কাৰ! মই Vidya Saarthi অফলাইন সহায়ক (${widget.currentPage})। স্কুলৰ তথ্য, পেজ গাইড বা চিংক সহায়ৰ বিষয়ে সুধিব পাৰে। এপ বন্ধ কৰিলে চাট মচি যাব।';
      default:
        return 'Hello! I am the offline Vidya Saarthi Assistant (${widget.currentPage}). Ask about school counts, how to use a page, or sync help. Chat clears when closed.';
    }
  }

  static final _blockedPattern = RegExp(
    r'\b(hack|crack|bypass|exploit|steal|password|pin|otp|token|secret|firebase|firestore|sqlite|sql|database|source\s*code|script\s*url|admin\s*lock|licence\s*key|license\s*key|unlock\s*without)\b',
    caseSensitive: false,
  );

  String _blockedReply() {
    switch (_lang()) {
      case 'hi':
        return 'सुरक्षा कारणों से मैं पासवर्ड, टोकन, लाइसेंस कुंजी, डेटाबेस या किसी भी बायपास/हैक से जुड़ी जानकारी नहीं दे सकता।';
      case 'bn':
        return 'নিরাপত্তার কারণে আমি পাসওয়ার্ড, টোকেন, লাইসেন্স কী, ডেটাবেস বা কোনো বাইপাস/হ্যাক সংক্রান্ত তথ্য দিতে পারি না।';
      case 'as':
        return 'সুৰক্ষাৰ কাৰণে মই পাছৱৰ্ড, টোকেন, লাইচেন্স কী, ডাটাবেছ বা কোনো বাইপাছ/হেক সম্পৰ্কীয় তথ্য দিব নোৱাৰোঁ।';
      default:
        return 'For security reasons, I cannot share passwords, tokens, licence keys, database internals, or bypass instructions.';
    }
  }

  String _outOfScopeReply() {
    switch (_lang()) {
      case 'hi':
        return 'मैं केवल Vidya Saarthi स्कूल प्रबंधन (छात्र, फीस, उपस्थिति, परीक्षा, वेतन, टेम्पलेट्स, सिंक और रिसायकल बिन) में मदद कर सकता हूँ।';
      case 'bn':
        return 'আমি শুধুমাত্র Vidya Saarthi স্কুল পরিচালনায় (ছাত্র, ফি, উপস্থিতি, পরীক্ষা, বেতন, টেমপ্লেট, সিঙ্ক ও রিসাইকেল বিন) সাহায্য করতে পারি।';
      case 'as':
        return 'মই কেৱল Vidya Saarthi স্কুল পৰিচালনাত (ছাত্ৰ, ফী, উপস্থিতি, পৰীক্ষা, দৰমহা, টেমপ্লেট, চিংক আৰু ৰিচাইকেল বিন) সহায় কৰিব পাৰোঁ।';
      default:
        return 'I can only help with Vidya Saarthi school management (Students, Fees, Attendance, Exams, Salary, Templates, Sync, and Recycle Bin).';
    }
  }

  Future<void> _ask(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _busy) return;
    _input.clear();
    setState(() {
      _messages.add(_ChatMessage(fromUser: true, text: text));
      _busy = true;
    });
    final reply = await _replyFor(text);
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

  Future<String> _replyFor(String query) async {
    final db = FirebaseFirestore.instance;
    if (db.activeProfileId != _originProfile) {
      return 'School changed. Reopen Saarthi Help.';
    }
    if (_blockedPattern.hasMatch(query)) {
      return _blockedReply();
    }
    final q = query.toLowerCase();

    if (q.contains('student') || q.contains('छात्र') || q.contains('ছাত্র') || q.contains('id card')) {
      final snap = await db.collection('students_directory').get();
      final count = snap.docs.where((d) => d.data()['deleted'] != true).length;
      if (_lang() == 'hi') {
        return 'इस स्कूल में कुल $count छात्र दर्ज हैं। Student Records में जाकर आप छात्र जोड़/संपादित कर सकते हैं, Excel या 1-क्लिक Bulk ID Cards डाउनलोड कर सकते हैं।';
      }
      return 'There are $count active students in this school. Open Student Records to add/edit students, export Excel, or download 1-click Bulk ID Cards.';
    }
    if (q.contains('teacher') || q.contains('staff') || q.contains('salary') || q.contains('शिक्षक') || q.contains('বেতন')) {
      final snap = await db.collection('teachers_directory').get();
      final count = snap.docs.where((d) => d.data()['deleted'] != true).length;
      if (_lang() == 'hi') {
        return 'कुल $count शिक्षक/स्टाफ दर्ज हैं। Teachers में प्रोफाइल और Bulk ID Card, तथा Staff Salary में मासिक वेतन और Payslip जनरेट कर सकते हैं।';
      }
      return 'There are $count active teachers & staff. Use Teachers / Staff for profiles and Bulk ID Cards, and Staff Salary for monthly payroll and payslips.';
    }
    if (q.contains('fee') || q.contains('fees') || q.contains('फीस') || q.contains('ফি')) {
      final snap = await db.collection('fee_payments').get();
      if (_lang() == 'hi') {
        return 'कुल ${snap.docs.length} फीस रसीदें लोकल डेटाबेस में सुरक्षित हैं। Fees Collection से नई फीस जमा करें और रसीद प्रिंट/PDF सेव करें।';
      }
      return 'There are ${snap.docs.length} fee payment receipts saved locally. Open Fees Collection to collect fees and print or save receipts.';
    }
    if (q.contains('sync') || q.contains('backup') || q.contains('drive') || q.contains('error') || q.contains('सिंक')) {
      final pending = (WindowsSyncEngine.instance.details.value['pending'] as num?)?.toInt() ?? 0;
      final state = WindowsSyncEngine.instance.state.value.name;
      if (_lang() == 'hi') {
        return 'सिंक स्थिति: $state (लंबित: $pending)। किसी भी त्रुटि के लिए Sync & Backup Control Center खोलें और "Run Safe Repair" चलाएं।';
      }
      return 'Sync status: $state (Pending: $pending). If any item is stuck, open Sync & Backup Control Center and click "Run Safe Repair".';
    }
    if (q.contains('recycle') || q.contains('delete') || q.contains('restore')) {
      return 'Deleted students, teachers, fees, exams, and notices stay in Recycle Bin (inside Sync Control Center) for 30 days and can be restored anytime.';
    }
    if (q.contains('attendance') || q.contains('उपस्थिति') || q.contains('উপস্থিতি')) {
      return 'Open Attendance to view daily student/staff check-ins, mark leaves or verified absents, and export monthly attendance registers.';
    }
    if (q.contains('exam') || q.contains('marksheet') || q.contains('परीक्षा')) {
      return 'Open Exam Center to schedule exams, enter student marks, generate report cards, and run final-exam promotions.';
    }
    if (q.contains('template') || q.contains('how') || q.contains('help') || q.contains('guide') || q.contains('कैसे')) {
      return 'Use the left sidebar to open any module (Students, Fees, Exam Center, Teachers, Staff Salary, Expenses, Attendance, Templates). Select verified ID/Receipt/Report Card layouts in Templates.';
    }
    return _outOfScopeReply();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final quickPrompts = _lang() == 'hi'
        ? const ['कुल छात्र कितने हैं?', 'सिंक स्थिति बताओ', 'फीस और रसीद गाइड', 'रिसायकल बिन कैसे काम करता है?']
        : const ['How many students?', 'Check sync status', 'How to collect fees?', 'How does Recycle Bin work?'];
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.smart_toy_outlined, color: WindowsAppearance.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(WindowsUiLanguage.translate('Saarthi Offline Assistant'))),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: (size.width - 64).clamp(320.0, 520.0).toDouble(),
        height: (size.height - 180).clamp(300.0, 480.0).toDouble(),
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
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      constraints: const BoxConstraints(maxWidth: 400),
                      decoration: BoxDecoration(
                        color: msg.fromUser
                            ? WindowsAppearance.primary.withValues(alpha: 0.2)
                            : Theme.of(context).colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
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
                      hintText: WindowsUiLanguage.translate('Ask about this page or school data...'),
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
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
