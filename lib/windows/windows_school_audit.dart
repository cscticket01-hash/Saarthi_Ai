import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'windows_appearance.dart';
import 'windows_browser_print.dart';
import 'windows_calculation_engine.dart';
import 'windows_document_templates.dart';
import '../windows_local_firestore.dart';
import 'windows_save_pdf.dart';

/// Admin-only School Financial & Security Audit Screen.
class WindowsSchoolAuditScreen extends StatefulWidget {
  const WindowsSchoolAuditScreen({super.key});

  @override
  State<WindowsSchoolAuditScreen> createState() =>
      _WindowsSchoolAuditScreenState();
}

enum _AuditPeriod { thisMonth, fullSession, custom }

class _WindowsSchoolAuditScreenState extends State<WindowsSchoolAuditScreen> {
  bool _loading = true;
  _AuditPeriod _period = _AuditPeriod.thisMonth;
  DateTimeRange? _customRange;

  List<Map<String, dynamic>> _payments = const [];
  List<Map<String, dynamic>> _ledgers = const [];
  List<Map<String, dynamic>> _expenses = const [];
  List<Map<String, dynamic>> _salaries = const [];
  List<Map<String, dynamic>> _catalog = const [];
  List<Map<String, dynamic>> _deletedTrail = const [];
  int _activeStudentsCount = 0;
  int _activeTeachersCount = 0;
  int _examResultsCount = 0;
  List<Map<String, dynamic>> _studentAttendanceRows = const [];
  List<Map<String, dynamic>> _teacherAttendanceRows = const [];

  @override
  void initState() {
    super.initState();
    _loadAuditData();
  }

  DateTime? _parseDate(Map<String, dynamic> row) {
    for (final k in const [
      'paymentDate',
      'date',
      'expenseDate',
      'createdAtIso',
      'timestamp',
      'deletedAt',
      'updatedAt',
    ]) {
      final raw = row[k]?.toString().trim() ?? '';
      if (raw.isEmpty) continue;
      final iso = DateTime.tryParse(raw);
      if (iso != null) return iso;
      final m = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$').firstMatch(raw);
      if (m != null) {
        return DateTime(
          int.parse(m.group(3)!),
          int.parse(m.group(2)!),
          int.parse(m.group(1)!),
        );
      }
    }
    return null;
  }

  bool _inPeriod(Map<String, dynamic> row) {
    final dt = _parseDate(row);
    if (dt == null) return _period == _AuditPeriod.fullSession;
    final now = DateTime.now();
    return switch (_period) {
      _AuditPeriod.thisMonth => dt.year == now.year && dt.month == now.month,
      _AuditPeriod.fullSession => dt.year >= now.year - 1,
      _AuditPeriod.custom => _customRange == null
          ? true
          : (!dt.isBefore(_customRange!.start) &&
              !dt.isAfter(_customRange!.end.add(const Duration(days: 1)))),
    };
  }

  String get _periodLabel {
    final now = DateTime.now();
    return switch (_period) {
      _AuditPeriod.thisMonth =>
        '${now.year}-${now.month.toString().padLeft(2, '0')} (This Month)',
      _AuditPeriod.fullSession => 'Full Session',
      _AuditPeriod.custom => _customRange == null
          ? 'Custom Range'
          : '${_customRange!.start.toString().substring(0, 10)} to ${_customRange!.end.toString().substring(0, 10)}',
    };
  }

  Future<void> _loadAuditData() async {
    if (mounted) setState(() => _loading = true);
    final db = FirebaseFirestore.instance;
    try {
      final results = await Future.wait([
        db.collection('fee_payments').get(),
        db.collection('fee_ledger').get(),
        db.collection('school_expenses').get(),
        db.collection('teacher_salary').get(),
        db.collection('school_settings').doc('store_extra_fees_catalog').get(),
        db.collection('students_directory').get(),
        db.collection('teachers_directory').get(),
        db.collection('attendance_records').get(),
        db.collection('teacher_attendance').get(),
        db.collection('exam_center_results').get(),
        db.collection('school_settings').doc('staff_payroll_directory').get(),
      ]);

      final payDocs = (results[0] as QuerySnapshot<Map<String, dynamic>>)
          .docs
          .map((d) => {'id': d.id, ...d.data()})
          .toList();
      final ledgerDocs = (results[1] as QuerySnapshot<Map<String, dynamic>>)
          .docs
          .map((d) => {'id': d.id, ...d.data()})
          .toList();
      final expDocs = (results[2] as QuerySnapshot<Map<String, dynamic>>)
          .docs
          .map((d) => {'id': d.id, ...d.data()})
          .toList();
      final salDocs = (results[3] as QuerySnapshot<Map<String, dynamic>>)
          .docs
          .map((d) => {'id': d.id, ...d.data()})
          .toList();
      final catalogDoc = results[4] as DocumentSnapshot<Map<String, dynamic>>;
      final stuDocs = (results[5] as QuerySnapshot<Map<String, dynamic>>)
          .docs
          .map((d) => {'id': d.id, ...d.data()})
          .toList();
      final teachDocs = (results[6] as QuerySnapshot<Map<String, dynamic>>)
          .docs
          .map((d) => {'id': d.id, ...d.data()})
          .toList();
      final stuAttDocs = (results[7] as QuerySnapshot<Map<String, dynamic>>)
          .docs
          .map((d) => {'id': d.id, ...d.data()})
          .toList();
      final teachAttDocs = (results[8] as QuerySnapshot<Map<String, dynamic>>)
          .docs
          .map((d) => {'id': d.id, ...d.data()})
          .toList();
      final examResDocs = (results[9] as QuerySnapshot<Map<String, dynamic>>)
          .docs
          .map((d) => {'id': d.id, ...d.data()})
          .where((r) => r['deleted'] != true && r['_syncDeleted'] != true)
          .toList();
      final staffDoc = results[10] as DocumentSnapshot<Map<String, dynamic>>;
      final staffDocs = (staffDoc.data()?['staff'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final catalog = (catalogDoc.data()?['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      final trail = <Map<String, dynamic>>[];
      void collectDeleted(String type, List<Map<String, dynamic>> list) {
        for (final r in list) {
          if (r['deleted'] == true || r['cancelled'] == true) {
            trail.add({
              'type': type,
              'label': r['receiptNumber'] ??
                  r['receiptNo'] ??
                  r['studentName'] ??
                  r['name'] ??
                  r['title'] ??
                  r['category'] ??
                  r['id'],
              'amount': WindowsCalculationEngine.parseRupeesToPaise(
                r['installmentAmount'] ?? r['amount'] ?? 0,
              ),
              'date': r['deletedAt'] ?? r['updatedAt'] ?? r['paymentDate'] ?? '',
            });
          }
        }
      }

      collectDeleted('Fee / Store Receipt', payDocs);
      collectDeleted('School Expense', expDocs);
      collectDeleted('Student Record', stuDocs);
      collectDeleted('Teacher Record', teachDocs);
      collectDeleted('Staff Record', staffDocs);

      if (!mounted) return;
      setState(() {
        _payments = payDocs;
        _ledgers = ledgerDocs;
        _expenses = expDocs;
        _salaries = salDocs;
        _catalog = catalog;
        _deletedTrail = trail;
        _activeStudentsCount =
            stuDocs.where((s) => s['deleted'] != true && s['_syncDeleted'] != true).length;
        _activeTeachersCount =
            teachDocs.where((t) => t['deleted'] != true && t['_syncDeleted'] != true).length;
        _studentAttendanceRows = stuAttDocs;
        _teacherAttendanceRows = teachAttDocs;
        _examResultsCount = examResDocs.length;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 1),
      initialDateRange: _customRange ??
          DateTimeRange(
            start: DateTime(now.year, now.month, 1),
            end: now,
          ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _customRange = picked;
      _period = _AuditPeriod.custom;
    });
  }

  SchoolAuditSummary _computeSummary() =>
      WindowsCalculationEngine.calculateAuditSummary(
        payments: _payments.where(_inPeriod),
        ledgers: _ledgers,
        expenses: _expenses.where(_inPeriod),
        salaries: _salaries.where(_inPeriod),
        catalog: _catalog,
      );

  Future<void> _exportPdf(SchoolAuditSummary audit) async {
    final stuAtt = WindowsCalculationEngine.calculateAttendance(
      _studentAttendanceRows.where(_inPeriod),
    );
    final teachAtt = WindowsCalculationEngine.calculateAttendance(
      _teacherAttendanceRows.where(_inPeriod),
    );
    final schoolName = FirebaseFirestore
            .instance
            .activeProfileIdentity['schoolName']
            ?.toString()
            .trim() ??
        'Vidya Saarthi School';
    final doc = pw.Document();
    String rs(int paise) =>
        'Rs.${WindowsCalculationEngine.formatPaiseToRupees(paise, withSymbol: false)}';

    const auditColWidths = <int, pw.TableColumnWidth>{
      0: pw.FlexColumnWidth(2.6),
      1: pw.FlexColumnWidth(1.4),
    };
    const auditAlignments = <int, pw.Alignment>{
      0: pw.Alignment.centerLeft,
      1: pw.Alignment.centerRight,
    };

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              schoolName,
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              'OFFICIAL SCHOOL FINANCIAL AUDIT REPORT',
              style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text('Period: $_periodLabel   |   Generated: ${DateTime.now().toString().substring(0, 16)}'),
            pw.Divider(),
            pw.SizedBox(height: 8),
            pw.Text('1. INCOME SUMMARY', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              columnWidths: auditColWidths,
              cellAlignments: auditAlignments,
              headerAlignments: auditAlignments,
              headers: const ['Particulars', 'Amount'],
              data: [
                ['Regular Tuition Fees', rs(audit.tuitionIncomePaise)],
                ['Store & Extra Fees', rs(audit.storeExtraIncomePaise)],
                ['Cash Collection', rs(audit.cashIncomePaise)],
                ['Bank / UPI Collection', rs(audit.bankUpiIncomePaise)],
                ['TOTAL INCOME', rs(audit.totalIncomePaise)],
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Text('2. EXPENSE & OUTFLOW SUMMARY', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              columnWidths: auditColWidths,
              cellAlignments: auditAlignments,
              headerAlignments: auditAlignments,
              headers: const ['Particulars', 'Amount'],
              data: [
                ['School Operating Expenses', rs(audit.expensesPaise)],
                ['Teacher & Staff Salary', rs(audit.salaryPaidPaise)],
                ['Store Stock Cost', rs(audit.storeCostPaise)],
                ['TOTAL OUTFLOW', rs(audit.totalOutflowPaise)],
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Text('3. CLOSING SUMMARY', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              columnWidths: auditColWidths,
              cellAlignments: auditAlignments,
              headerAlignments: auditAlignments,
              headers: const ['Metric', 'Value'],
              data: [
                ['Net Surplus / Balance', rs(audit.netSurplusPaise)],
                ['Pending Student Dues', rs(audit.pendingDuesPaise)],
                ['Closing Store Stock', '${audit.closingStockUnits} pcs (${rs(audit.closingStockValuePaise)})'],
                ['Deleted / Cancelled Audit Items', '${_deletedTrail.length}'],
              ],
            ),
            pw.SizedBox(height: 12),
            pw.Text('4. ACADEMIC & ATTENDANCE SUMMARY', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              columnWidths: auditColWidths,
              cellAlignments: auditAlignments,
              headerAlignments: auditAlignments,
              headers: const ['Metric', 'Value'],
              data: [
                ['Active Students / Teachers', '$_activeStudentsCount / $_activeTeachersCount'],
                ['Student Attendance', '${stuAtt.percentageLabel} (${stuAtt.present} P / ${stuAtt.absent} A)'],
                ['Teacher Attendance', '${teachAtt.percentageLabel} (${teachAtt.present} P / ${teachAtt.absent} A)'],
                ['Exam Results Recorded', '$_examResultsCount'],
              ],
            ),
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(children: [
                  pw.Container(width: 130, height: 1, color: PdfColors.black),
                  pw.SizedBox(height: 4),
                  pw.Text('Accountant'),
                ]),
                pw.Column(children: [
                  pw.Container(width: 130, height: 1, color: PdfColors.black),
                  pw.SizedBox(height: 4),
                  pw.Text('Principal'),
                ]),
                pw.Column(children: [
                  pw.Container(width: 130, height: 1, color: PdfColors.black),
                  pw.SizedBox(height: 4),
                  pw.Text('Auditor / CA'),
                ]),
              ],
            ),
          ],
        ),
      ),
    );

    final bytes = Uint8List.fromList(await doc.save());
    if (!mounted) return;
    await WindowsDocumentTemplates.preview(
      context,
      bytes,
      title: 'School Audit Report',
      printLabel: 'Print Audit Report',
      onPrint: () async {
        try {
          if (mounted) {
            await WindowsBrowserPrint.open(
              context,
              bytes,
              title: 'School Audit Report',
              preserveActualSize: true,
            );
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Print error: $e')),
            );
          }
        }
      },
      onDownload: () async {
        try {
          await WindowsSavePdf.save(
            bytes,
            'School_Audit_Report_${DateTime.now().toString().substring(0, 10)}.pdf',
          );
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Download error: $e')),
            );
          }
        }
      },
    );
  }

  Future<void> _exportCsv(SchoolAuditSummary audit) async {
    final location = await fs.getSaveLocation(
      suggestedName: 'School_Audit_Report_${DateTime.now().toString().substring(0, 10)}.csv',
      acceptedTypeGroups: const [
        fs.XTypeGroup(label: 'CSV', extensions: ['csv']),
      ],
    );
    if (location == null) return;
    String rs(int paise) =>
        WindowsCalculationEngine.formatPaiseToRupees(paise, withSymbol: false);
    final rows = [
      ['Section', 'Item', 'Value'],
      ['Period', 'Selected Range', _periodLabel],
      ['Income', 'Regular Tuition Fees', rs(audit.tuitionIncomePaise)],
      ['Income', 'Store & Extra Fees', rs(audit.storeExtraIncomePaise)],
      ['Income', 'Cash Collection', rs(audit.cashIncomePaise)],
      ['Income', 'Bank / UPI Collection', rs(audit.bankUpiIncomePaise)],
      ['Income', 'Total Income', rs(audit.totalIncomePaise)],
      ['Outflow', 'School Expenses', rs(audit.expensesPaise)],
      ['Outflow', 'Staff & Teacher Salary', rs(audit.salaryPaidPaise)],
      ['Outflow', 'Store Cost', rs(audit.storeCostPaise)],
      ['Outflow', 'Total Outflow', rs(audit.totalOutflowPaise)],
      ['Closing', 'Net Surplus / Balance', rs(audit.netSurplusPaise)],
      ['Closing', 'Pending Student Dues', rs(audit.pendingDuesPaise)],
      ['Closing', 'Closing Store Stock (pcs)', '${audit.closingStockUnits}'],
      ['Closing', 'Closing Store Stock Value', rs(audit.closingStockValuePaise)],
      ['Security', 'Deleted / Cancelled Records', '${_deletedTrail.length}'],
    ];
    final csv = rows
        .map((r) => r.map((c) => '"${c.replaceAll('"', '""')}"').join(','))
        .join('\n');
    await File(location.path).writeAsString(csv, encoding: utf8);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Audit CSV saved: ${location.path}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    final bg = WindowsAppearance.background(const Color(0xFF0B141A));
    final cardBg = WindowsAppearance.background(const Color(0xFF172229));
    final primary = WindowsAppearance.primary;
    final audit = _computeSummary();
    final stuAtt = WindowsCalculationEngine.calculateAttendance(
      _studentAttendanceRows.where(_inPeriod),
    );
    final teachAtt = WindowsCalculationEngine.calculateAttendance(
      _teacherAttendanceRows.where(_inPeriod),
    );

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: cardBg,
        title: const Text('School Audit & CA Report'),
        actions: [
          OutlinedButton.icon(
            onPressed: _loading ? null : () => _exportCsv(audit),
            icon: const Icon(Icons.table_view_outlined, size: 17),
            label: const Text('Export CSV'),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _loading ? null : () => _exportPdf(audit),
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 17),
            label: const Text('Print / PDF Report'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('This Month'),
                      selected: _period == _AuditPeriod.thisMonth,
                      onSelected: (_) => setState(() => _period = _AuditPeriod.thisMonth),
                    ),
                    ChoiceChip(
                      label: const Text('Full Session'),
                      selected: _period == _AuditPeriod.fullSession,
                      onSelected: (_) => setState(() => _period = _AuditPeriod.fullSession),
                    ),
                    ChoiceChip(
                      label: Text(_period == _AuditPeriod.custom ? _periodLabel : 'Custom Date Range'),
                      selected: _period == _AuditPeriod.custom,
                      onSelected: (_) => _pickCustomRange(),
                    ),
                    IconButton(
                      tooltip: 'Refresh Audit Data',
                      onPressed: _loadAuditData,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _auditCard(
                        cardBg,
                        '1. Income (Aamdani)',
                        Icons.trending_up_rounded,
                        Colors.greenAccent,
                        [
                          ('Tuition Fees', WindowsCalculationEngine.formatPaiseToRupees(audit.tuitionIncomePaise)),
                          ('Store & Extra Fees', WindowsCalculationEngine.formatPaiseToRupees(audit.storeExtraIncomePaise)),
                          ('Cash Collection', WindowsCalculationEngine.formatPaiseToRupees(audit.cashIncomePaise)),
                          ('Bank / UPI Collection', WindowsCalculationEngine.formatPaiseToRupees(audit.bankUpiIncomePaise)),
                          ('Total Income', WindowsCalculationEngine.formatPaiseToRupees(audit.totalIncomePaise)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _auditCard(
                        cardBg,
                        '2. Expenses & Salary (Kharcha)',
                        Icons.trending_down_rounded,
                        Colors.amberAccent,
                        [
                          ('School Expenses', WindowsCalculationEngine.formatPaiseToRupees(audit.expensesPaise)),
                          ('Staff & Teacher Salary', WindowsCalculationEngine.formatPaiseToRupees(audit.salaryPaidPaise)),
                          ('Store Stock Cost', WindowsCalculationEngine.formatPaiseToRupees(audit.storeCostPaise)),
                          ('Total Outflow', WindowsCalculationEngine.formatPaiseToRupees(audit.totalOutflowPaise)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _auditCard(
                        cardBg,
                        '3. Closing & Dues',
                        Icons.account_balance_rounded,
                        audit.netSurplusPaise >= 0 ? primary : Colors.redAccent,
                        [
                          ('Net Surplus / Balance', WindowsCalculationEngine.formatPaiseToRupees(audit.netSurplusPaise)),
                          ('Pending Student Dues', WindowsCalculationEngine.formatPaiseToRupees(audit.pendingDuesPaise)),
                          ('Closing Store Stock', '${audit.closingStockUnits} pcs (${WindowsCalculationEngine.formatPaiseToRupees(audit.closingStockValuePaise)})'),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _auditCard(
                  cardBg,
                  '4. Academic & Attendance Audit',
                  Icons.event_available_rounded,
                  Colors.lightBlueAccent,
                  [
                    ('Active Students / Teachers', '$_activeStudentsCount Students • $_activeTeachersCount Teachers'),
                    ('Student Attendance', '${stuAtt.percentageLabel} (${stuAtt.present} P / ${stuAtt.absent} A / ${stuAtt.totalDays} Total)'),
                    ('Teacher Attendance', '${teachAtt.percentageLabel} (${teachAtt.present} P / ${teachAtt.absent} A / ${teachAtt.totalDays} Total)'),
                    ('Exam Results Recorded', '$_examResultsCount records'),
                  ],
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.security_rounded, color: Colors.orangeAccent),
                          const SizedBox(width: 8),
                          Text(
                            '4. Deletion & Security Audit Trail (${_deletedTrail.length})',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: WindowsAppearance.foreground(Colors.white),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_deletedTrail.isEmpty)
                        Text(
                          'Koi deleted ya cancelled receipt/record nahi mila.',
                          style: TextStyle(color: WindowsAppearance.foreground(Colors.white60)),
                        )
                      else
                        for (final item in _deletedTrail.take(50))
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18),
                            title: Text('${item['type']} • ${item['label']}'),
                            subtitle: Text('Date: ${item['date']}'),
                            trailing: (item['amount'] as int) > 0
                                ? Text(
                                    WindowsCalculationEngine.formatPaiseToRupees(item['amount'] as int),
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  )
                                : null,
                          ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _auditCard(
    Color cardBg,
    String title,
    IconData icon,
    Color accent,
    List<(String, String)> rows,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: WindowsAppearance.foreground(Colors.white),
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          for (var i = 0; i < rows.length; i++) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    rows[i].$1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: i == rows.length - 1 ? FontWeight.w800 : FontWeight.w500,
                      color: WindowsAppearance.foreground(
                        i == rows.length - 1 ? Colors.white : Colors.white70,
                      ),
                    ),
                  ),
                ),
                Text(
                  rows[i].$2,
                  style: TextStyle(
                    fontSize: i == rows.length - 1 ? 15 : 13,
                    fontWeight: FontWeight.w800,
                    color: WindowsAppearance.foreground(
                      i == rows.length - 1 ? accent : Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            if (i < rows.length - 1) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}
