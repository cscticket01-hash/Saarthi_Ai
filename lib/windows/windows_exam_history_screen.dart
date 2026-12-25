import 'package:flutter/material.dart';
import 'windows_appearance.dart';
import 'windows_backend_bridge.dart';
import 'windows_exam_history_records.dart';
import '../windows_local_firestore.dart';
import 'windows_document_templates.dart';
import '../shared/school_media_budgets.dart';
import 'package:crypto/crypto.dart' as crypto;

/// Read-only history: never replays pending saves or creates cloud operations.
class WindowsExamHistoryScreen extends StatefulWidget {
  const WindowsExamHistoryScreen({super.key});

  @override
  State<WindowsExamHistoryScreen> createState() =>
      _WindowsExamHistoryScreenState();
}

class _WindowsExamHistoryScreenState extends State<WindowsExamHistoryScreen> {
  late final String _profile;
  late final String _school;
  bool _loading = true;
  String? _error;
  String _query = '';
  String _session = '';
  List<Map<String, dynamic>> _exams = [];
  List<Map<String, dynamic>> _results = [];

  bool get _sameSchool =>
      FirebaseFirestore.instance.activeProfileId == _profile &&
      (FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']
                  ?.toString() ??
              '') ==
          _school;

  @override
  void initState() {
    super.initState();
    _profile = FirebaseFirestore.instance.activeProfileId;
    _school =
        FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']
            ?.toString() ??
        '';
    _load();
  }

  Future<void> _load() async {
    if (!_sameSchool) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await WindowsBackendBridge.localExamAction({
        'action': 'list_exam_center',
      });
      if (!mounted) return;
      if (!_sameSchool) {
        setState(() => _loading = false);
        return;
      }
      if (data['success'] != true)
        throw StateError('Unable to load exam history.');
      List<Map<String, dynamic>> rows(dynamic value) => (value as List? ?? [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      setState(() {
        _exams = windowsExamHistoryRecords(
          rows(data['exams']),
          schoolId: _school,
        );
        _results = rows(data['results']);
        if (!_exams.any((row) => row['academicSession'] == _session))
          _session = '';
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (!_sameSchool) {
        setState(() => _loading = false);
        return;
      }
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  String _savedAt(Map<String, dynamic> exam) {
    final timestamp = int.tryParse(exam['timestamp']?.toString() ?? '');
    if (timestamp == null || timestamp <= 0 || timestamp > 8640000000000000)
      return 'Saved date unavailable';
    final date = DateTime.fromMillisecondsSinceEpoch(timestamp);
    return 'Saved ${date.day}/${date.month}/${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    if (!_sameSchool) {
      return Scaffold(
        appBar: AppBar(title: const Text('Exam History')),
        body: const Center(child: Text('School changed. Reopen exam history.')),
      );
    }
    final exams = windowsExamHistoryRecords(
      _exams,
      schoolId: _school,
      query: _query,
      session: _session,
    );
    final sessions =
        _exams
            .map((row) => row['academicSession']?.toString() ?? '')
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList()
          ..sort((a, b) => b.compareTo(a));
    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xFF0B141A)),
      appBar: AppBar(
        backgroundColor: WindowsAppearance.background(const Color(0xFF111B21)),
        elevation: 0,
        title: const Text(
          'Exam History',
          style: TextStyle(fontFamily: 'Segoe UI', fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh saved history',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 28),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: WindowsAppearance.background(const Color(0xFF111B21)),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.08),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: const Color(0xFF00A884).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.history_edu_rounded,
                            color: Color(0xFF00D9A5),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Saved Exam Records',
                                style: TextStyle(
                                  fontFamily: 'Segoe UI',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                'Archived exams and verified student results • Read only',
                                style: TextStyle(
                                  fontFamily: 'Segoe UI',
                                  fontSize: 12,
                                  color: WindowsAppearance.foreground(Colors.white60),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFF00A884).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${exams.length} records',
                            style: const TextStyle(
                              fontFamily: 'Segoe UI',
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF00D9A5),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            decoration: InputDecoration(
                              hintText: 'Search exam, class or session',
                              prefixIcon: const Icon(Icons.search_rounded),
                              filled: true,
                              fillColor: WindowsAppearance.background(const Color(0xFF0B141A)),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.1),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.1),
                                ),
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            ),
                            onChanged: (value) => setState(() => _query = value),
                          ),
                        ),
                        if (sessions.length > 1) ...[
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: sessions.contains(_session) ? _session : '',
                              decoration: InputDecoration(
                                labelText: 'Academic session',
                                filled: true,
                                fillColor: WindowsAppearance.background(const Color(0xFF0B141A)),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                              ),
                              items: [
                                const DropdownMenuItem(value: '', child: Text('All sessions')),
                                for (final session in sessions)
                                  DropdownMenuItem(value: session, child: Text(session)),
                              ],
                              onChanged: (value) => setState(() => _session = value ?? ''),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    children: [
                      Expanded(child: Text(_error!)),
                      TextButton(onPressed: _load, child: const Text('Retry')),
                    ],
                  ),
                ),
              if (!_loading && exams.isEmpty)
                Container(
                  padding: const EdgeInsets.all(36),
                  decoration: BoxDecoration(
                    color: WindowsAppearance.background(const Color(0xFF111B21)),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.08),
                    ),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.history_toggle_off_rounded,
                        size: 38,
                        color: WindowsAppearance.foreground(Colors.white38),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'No saved exams match this selection.',
                        style: TextStyle(
                          fontFamily: 'Segoe UI',
                          color: WindowsAppearance.foreground(Colors.white60),
                        ),
                      ),
                    ],
                  ),
                ),
              for (final exam in exams) _examCard(exam),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showOriginalMarksheet(Map<String,dynamic> result) async {
    if(!_sameSchool)return;
    try {
      final school=_school,db=FirebaseFirestore.instance;
      final student=result['studentId'],exam=result['examId'];
      final documentId=result['marksheetDocumentId'];
      if(student is! String||exam is! String||documentId is! String||
         !RegExp(r'^[A-Za-z0-9_-]{1,200}$').hasMatch(documentId))
        throw StateError('Saved marksheet identity unavailable.');
      final row=(await db.collection('_local_student_documents')
        .doc(documentId).get()).data()??
        (await db.collection('documents').doc(documentId).get()).data();
      if(!_sameSchool)return;
      if(row==null||row['schoolId']!=school||
         row['documentKind']!='marksheet'||
         row['examResultId']!='${exam}_$student'||
         row['studentId']!=student||
         row['ownerRole']!='student'||
         row['personId']!=result['personId']||
         row['contentHash'] is! String||
         !RegExp(r'^[a-f0-9]{64}$').hasMatch(row['contentHash']))
        throw StateError('This result has no verified matching marksheet.');
      final bytes=await WindowsBackendBridge.documentBytes(row);
      if(!_sameSchool)return;
      SchoolMediaBudgets.verifyGeneratedPdf('marksheet',bytes);
      if(crypto.sha256.convert(bytes).toString()!=row['contentHash'])
        throw StateError('Original marksheet PDF checksum differs.');
      if(mounted)await WindowsDocumentTemplates.preview(context,bytes,
        title:'Original Marksheet • ${result['studentName']??student}');
    } catch(error) {
      if(!mounted||!_sameSchool)return;
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Marksheet unavailable'),
        content:Text('$error'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),
          child:const Text('OK'))]));
    }
  }

  Widget _examCard(Map<String, dynamic> exam) {
    final results = windowsExamHistoryResults(
      _results,
      schoolId: _school,
      examId: exam['examId']?.toString() ?? '',
    );
    final passed = results.where((row) => row['result'] == 'PASS').length;
    final failed = results.where((row) => row['result'] == 'FAIL').length;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF111B21)),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.08),
        ),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: ValueKey('${exam['examId']}_${exam['academicSession']}'),
          tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFF00A884).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.history_edu_rounded, color: Color(0xFF00D9A5), size: 20),
          ),
          title: Text(
            '${exam['examName'] ?? 'Exam'} • ${exam['studentClass'] ?? 'Class unavailable'}',
            style: const TextStyle(fontFamily: 'Segoe UI', fontWeight: FontWeight.w700, fontSize: 14),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  '${exam['academicSession'] ?? 'Session not recorded'} • ${_savedAt(exam)}',
                  style: TextStyle(fontFamily: 'Segoe UI', fontSize: 12, color: WindowsAppearance.foreground(Colors.white60)),
                ),
                Text(
                  '• ${results.length} results ($passed pass, $failed fail)',
                  style: const TextStyle(fontFamily: 'Segoe UI', fontSize: 12, color: Color(0xFF00D9A5), fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        children: [
          if (results.isEmpty)
            const ListTile(
              title: Text('No saved student results for this exam.'),
            ),
          for (final row in results)
            ListTile(
              title: Text(row['studentName']?.toString() ?? 'Student'),
              subtitle: Text(
                'Roll ${row['rollNo'] ?? '—'} • ${row['result'] ?? 'Result pending'}\n'
                '${row['totalMarks'] ?? row['total'] ?? '—'} marks • '
                '${num.tryParse(row['percentage']?.toString() ?? '')?.toStringAsFixed(1) ?? '—'}%',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Preview Report Card',
                    icon: const Icon(Icons.visibility_outlined),
                    onPressed: () => WindowsDocumentTemplates.previewReport(
                      context, {...exam, ...row}),
                  ),
                  if (row['marksheetDocumentId'] is String)
                    IconButton(
                      tooltip: 'Open archived original marksheet',
                      icon: const Icon(Icons.history_edu_outlined),
                      onPressed: () => _showOriginalMarksheet(row),
                    ),
                ],
              ),
            ),
        ],
      ),
      ),
    );
  }
}
