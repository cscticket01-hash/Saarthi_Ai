import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../shared/app_resilience.dart';
import 'windows_admin_sidebar.dart';
import 'windows_appearance.dart';
import 'windows_delete_password.dart';
import 'windows_browser_print.dart';
import 'windows_calculation_engine.dart';
import 'windows_document_templates.dart';
import '../windows_local_firestore.dart';
import 'windows_local_settings.dart';
import 'windows_person_fields.dart';
import 'windows_save_pdf.dart';
import '../windows_sync_engine.dart';

/// Ultra-simple School Store (Books, Bag, Uniform, Copy, Pen, ID Card) &
/// Event/Extra Fees (Annual Function, Picnic, etc.) collection screen.
class WindowsStoreExtraFeesScreen extends StatefulWidget {
  const WindowsStoreExtraFeesScreen({super.key});

  @override
  State<WindowsStoreExtraFeesScreen> createState() =>
      _WindowsStoreExtraFeesScreenState();
}

class _WindowsStoreExtraFeesScreenState
    extends State<WindowsStoreExtraFeesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _discountCtrl = TextEditingController();
  final TextEditingController _walkInNameCtrl = TextEditingController();
  final TextEditingController _studentSearchCtrl = TextEditingController();
  final SearchDebouncer _searchDebouncer = SearchDebouncer();

  bool _loading = true;
  bool _saving = false;
  String _selectedClass = 'All';
  Map<String, dynamic>? _selectedStudent;
  bool _walkInMode = false;
  String _paymentMode = 'Cash';

  List<Map<String, dynamic>> _students = const [];
  List<Map<String, dynamic>> _catalog = const [];
  List<Map<String, dynamic>> _sales = const [];
  final Map<String, _CartLine> _cart = {};

  static const _defaultCatalog = <Map<String, dynamic>>[
    {'id': 'book_set', 'name': 'BOOK SET', 'category': 'Store Item', 'costPrice': 380, 'price': 500, 'stockQty': 50},
    {'id': 'copy', 'name': 'COPY / NOTEBOOK', 'category': 'Store Item', 'costPrice': 35, 'price': 50, 'stockQty': 100},
    {'id': 'pen', 'name': 'PEN', 'category': 'Store Item', 'costPrice': 6, 'price': 10, 'stockQty': 150},
    {'id': 'bag', 'name': 'SCHOOL BAG', 'category': 'Store Item', 'costPrice': 320, 'price': 450, 'stockQty': 40},
    {'id': 'uniform', 'name': 'SCHOOL UNIFORM', 'category': 'Store Item', 'costPrice': 520, 'price': 700, 'stockQty': 40},
    {'id': 'id_card', 'name': 'ID CARD', 'category': 'Store Item', 'costPrice': 25, 'price': 50, 'stockQty': 100},
    {'id': 'annual_fn', 'name': 'ANNUAL FUNCTION FEE', 'category': 'Event Fee', 'costPrice': 0, 'price': 200},
    {'id': 'picnic', 'name': 'PICNIC / TOUR FEE', 'category': 'Event Fee', 'costPrice': 0, 'price': 300},
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _discountCtrl.dispose();
    _walkInNameCtrl.dispose();
    _studentSearchCtrl.dispose();
    _searchDebouncer.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    if (mounted) setState(() => _loading = true);
    final db = FirebaseFirestore.instance;
    try {
      final results = await Future.wait([
        db.collection('students_directory').get(),
        db.collection('school_settings').doc('store_extra_fees_catalog').get(),
        db.collection('fee_payments').get(),
      ]);

      final studentsSnap = results[0] as QuerySnapshot<Map<String, dynamic>>;
      final catalogDoc = results[1] as DocumentSnapshot<Map<String, dynamic>>;
      final salesSnap = results[2] as QuerySnapshot<Map<String, dynamic>>;

      final students = studentsSnap.docs
          .map((d) => {'id': d.id, ...d.data()})
          .where((s) => s['deleted'] != true && s['_syncDeleted'] != true)
          .toList()
        ..sort((a, b) =>
            (a['name']?.toString() ?? '').compareTo(b['name']?.toString() ?? ''));

      final rawItems = (catalogDoc.data()?['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final catalog = (!catalogDoc.exists && rawItems.isEmpty)
          ? _defaultCatalog.map((e) => Map<String, dynamic>.from(e)).toList()
          : rawItems;

      final sales = salesSnap.docs
          .map((d) => {'id': d.id, ...d.data()})
          .where((s) =>
              s['deleted'] != true &&
              s['_syncDeleted'] != true &&
              s['paymentCategory'] == 'store_extra')
          .toList()
        ..sort((a, b) => (b['createdAtIso']?.toString() ??
                b['paymentDate']?.toString() ??
                '')
            .compareTo(a['createdAtIso']?.toString() ??
                a['paymentDate']?.toString() ??
                ''));

      if (!mounted) return;
      setState(() {
        _students = students;
        _catalog = catalog;
        _sales = sales;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<String> get _classes {
    final map = <String, String>{'ALL': 'All'};
    for (final s in _students) {
      final cls = s['class']?.toString().trim() ?? '';
      if (cls.isNotEmpty) {
        map.putIfAbsent(cls.toUpperCase(), () => cls);
      }
    }
    return map.values.toList();
  }

  List<Map<String, dynamic>> get _filteredStudents {
    final target = _selectedClass.trim().toUpperCase();
    final query = _studentSearchCtrl.text.trim().toLowerCase();
    return _students.where((s) {
      if (_selectedClass != 'All' &&
          (s['class']?.toString().trim().toUpperCase() ?? '') != target) {
        return false;
      }
      if (query.isNotEmpty) {
        final hay = '${s['name'] ?? ''} ${s['rollNo'] ?? ''} ${s['class'] ?? ''}'.toLowerCase();
        if (!hay.contains(query)) return false;
      }
      return true;
    }).toList();
  }

  int get _subtotalPaise {
    var total = 0;
    for (final line in _cart.values) {
      total += line.unitPricePaise * line.qty;
    }
    return total;
  }

  int get _discountPaise =>
      WindowsCalculationEngine.parseRupeesToPaise(_discountCtrl.text);

  FeeLedgerSummary get _billSummary =>
      WindowsCalculationEngine.calculateFeeSummary(
        totalFeePaise: _subtotalPaise,
        discountPaise: _discountPaise,
      );

  int? _maxStockFor(String id, String category) {
    if (category == 'Event Fee') return null;
    for (final item in _catalog) {
      if (item['id']?.toString() == id && item.containsKey('stockQty')) {
        return (item['stockQty'] as num?)?.toInt() ?? 0;
      }
    }
    return null;
  }

  void _addItemToCart(Map<String, dynamic> item) {
    final id = item['id']?.toString() ?? item['name']?.toString() ?? '';
    final name = item['name']?.toString() ?? 'ITEM';
    final category = item['category']?.toString() ?? 'Store Item';
    final pricePaise = WindowsCalculationEngine.parseRupeesToPaise(item['price']);
    final costPaise = WindowsCalculationEngine.parseRupeesToPaise(item['costPrice'] ?? 0);
    final maxStock = _maxStockFor(id, category);
    final currentQty = _cart[id]?.qty ?? 0;
    if (maxStock != null && currentQty + 1 > maxStock) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Only $maxStock in stock for $name.')),
      );
      return;
    }
    setState(() {
      final existing = _cart[id];
      if (existing != null) {
        existing.qty++;
      } else {
        _cart[id] = _CartLine(
          id: id,
          name: name,
          category: category,
          unitPricePaise: pricePaise,
          unitCostPaise: costPaise,
          qty: 1,
        );
      }
    });
  }

  Future<void> _addCustomItemDialog() async {
    final nameCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    var category = 'Store Item';
    final added = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Add Custom Item / Fee'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  inputFormatters: const [UpperCaseTextFormatter()],
                  decoration: const InputDecoration(
                    labelText: 'Item / Event Name *',
                    hintText: 'e.g. TIE & BELT / SPORTS DAY',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: const [
                    DropdownMenuItem(value: 'Store Item', child: Text('Store Item')),
                    DropdownMenuItem(value: 'Event Fee', child: Text('Event Fee')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlg(() => category = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: priceCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Price (₹) *'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add to Bill'),
            ),
          ],
        ),
      ),
    );
    final name = toUpperPersonField(nameCtrl.text);
    final pricePaise = WindowsCalculationEngine.parseRupeesToPaise(priceCtrl.text);
    nameCtrl.dispose();
    priceCtrl.dispose();
    if (added != true || name.isEmpty || pricePaise <= 0 || !mounted) return;
    _addItemToCart({
      'id': 'custom_${DateTime.now().millisecondsSinceEpoch}',
      'name': name,
      'category': category,
      'price': pricePaise / 100.0,
    });
  }

  Future<void> _collectAndPrint() async {
    if (_saving || _cart.isEmpty) return;
    if (!_walkInMode && _selectedStudent == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select a student or turn ON "Walk-in / No Student".'),
        ),
      );
      return;
    }
    final buyerName = _walkInMode
        ? (toUpperPersonField(_walkInNameCtrl.text).isEmpty
            ? 'WALK-IN STUDENT'
            : toUpperPersonField(_walkInNameCtrl.text))
        : (_selectedStudent?['name']?.toString() ?? 'STUDENT');

    final summary = _billSummary;
    if (summary.netPayablePaise <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Total amount must be greater than ₹0.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final db = FirebaseFirestore.instance;
      final now = DateTime.now();
      final prefix = 'EXT-${now.year}${now.month.toString().padLeft(2, '0')}-';
      var maxSeq = 0;
      for (final s in _sales) {
        final rNo = s['receiptNumber']?.toString() ?? '';
        if (rNo.startsWith(prefix)) {
          final seq = int.tryParse(rNo.substring(prefix.length)) ?? 0;
          if (seq > maxSeq) maxSeq = seq;
        }
      }
      final receiptNo = '$prefix${(maxSeq + 1).toString().padLeft(4, '0')}';
      final paymentDate =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      final itemsList = _cart.values
          .map((e) => {
                'id': e.id,
                'name': e.name,
                'category': e.category,
                'qty': e.qty,
                'unitCost': e.unitCostPaise / 100.0,
                'unitPrice': e.unitPricePaise / 100.0,
                'lineTotal': (e.unitPricePaise * e.qty) / 100.0,
              })
          .toList();

      final record = <String, dynamic>{
        'paymentCategory': 'store_extra',
        'receiptNumber': receiptNo,
        'receiptNo': receiptNo,
        'studentId': _walkInMode ? '' : (_selectedStudent?['id']?.toString() ?? ''),
        'studentName': buyerName,
        'class': _walkInMode ? '' : (_selectedStudent?['class']?.toString() ?? ''),
        'rollNo': _walkInMode ? '' : (_selectedStudent?['rollNo']?.toString() ?? ''),
        'items': itemsList,
        'itemsSummary': itemsList
            .map((e) => '${e['name']} x${e['qty']}')
            .join(', '),
        'subtotal': summary.totalFeePaise / 100.0,
        'discount': summary.discountPaise / 100.0,
        'amount': summary.netPayablePaise / 100.0,
        'paymentMode': _paymentMode,
        'paymentDate': paymentDate,
        'monthKey': '${now.year}-${now.month.toString().padLeft(2, '0')}',
        'createdAtIso': now.toIso8601String(),
        'updatedAt': now.toIso8601String(),
      };

      await WindowsLocalFirestoreSyncControl.runDirectorySave(() async {
        await db.collection('fee_payments').add(record);
        // Auto-deduct remaining stock for Store Items
        final updatedCatalog = _catalog.map((e) => Map<String, dynamic>.from(e)).toList();
        var stockChanged = false;
        for (final line in _cart.values) {
          if (line.category == 'Event Fee') continue;
          final idx = updatedCatalog.indexWhere((c) => c['id']?.toString() == line.id);
          if (idx >= 0 && updatedCatalog[idx].containsKey('stockQty')) {
            final currentStock = (updatedCatalog[idx]['stockQty'] as num?)?.toInt() ?? 0;
            updatedCatalog[idx]['stockQty'] = (currentStock - line.qty).clamp(0, 1000000);
            stockChanged = true;
          }
        }
        if (stockChanged) {
          await db
              .collection('school_settings')
              .doc('store_extra_fees_catalog')
              .set({'items': updatedCatalog, 'updatedAt': now.toIso8601String()});
        }
      });
      try {
        WindowsSyncEngine.instance.scheduleSoon();
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _selectedStudent = null;
        _studentSearchCtrl.clear();
        _cart.clear();
        _discountCtrl.clear();
        _walkInNameCtrl.clear();
        _saving = false;
      });
      await _loadData();
      if (!mounted) return;
      await _previewReceipt(record);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Save failed: $e')),
        );
      }
    }
  }

  Future<void> _previewReceipt(Map<String, dynamic> sale) async {
    final schoolName = FirebaseFirestore
            .instance
            .activeProfileIdentity['schoolName']
            ?.toString()
            .trim() ??
        'Vidya Saarthi School';
    final doc = pw.Document();
    final items = (sale['items'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a5,
        margin: const pw.EdgeInsets.all(20),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Center(
              child: pw.Text(
                schoolName,
                style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
              ),
            ),
            pw.Center(
              child: pw.Text(
                'STORE & EXTRA FEES RECEIPT',
                style: const pw.TextStyle(fontSize: 10),
              ),
            ),
            pw.Divider(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('Receipt: ${sale['receiptNumber'] ?? ''}'),
                pw.Text('Date: ${sale['paymentDate'] ?? ''}'),
              ],
            ),
            pw.SizedBox(height: 4),
            pw.Text('Name: ${sale['studentName'] ?? ''}'),
            if ((sale['class']?.toString().trim() ?? '').isNotEmpty)
              pw.Text('Class: ${sale['class']}  •  Roll: ${sale['rollNo'] ?? ''}'),
            pw.Text('Mode: ${sale['paymentMode'] ?? 'Cash'}'),
            pw.SizedBox(height: 10),
            pw.TableHelper.fromTextArray(
              headers: const ['Item', 'Qty', 'Rate', 'Total'],
              data: [
                for (final i in items)
                  [
                    '${i['name'] ?? ''}',
                    '${i['qty'] ?? 1}',
                    'Rs.${i['unitPrice'] ?? 0}',
                    'Rs.${i['lineTotal'] ?? 0}',
                  ],
              ],
            ),
            pw.SizedBox(height: 10),
            if ((sale['discount'] as num? ?? 0) > 0)
              pw.Align(
                alignment: pw.Alignment.centerRight,
                child: pw.Text('Discount: -Rs.${sale['discount']}'),
              ),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                'Total Paid: Rs.${sale['amount'] ?? 0}',
                style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );

    final bytes = Uint8List.fromList(await doc.save());
    if (!mounted) return;
    final receiptNo = sale['receiptNumber']?.toString() ?? 'Receipt';
    await WindowsDocumentTemplates.preview(
      context,
      bytes,
      title: 'Receipt $receiptNo',
      printLabel: 'Print Receipt',
      onPrint: () async {
        try {
          if (mounted) {
            await WindowsBrowserPrint.open(
              context,
              bytes,
              title: 'Receipt $receiptNo',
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
          await WindowsSavePdf.save(bytes, '$receiptNo.pdf');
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

  Future<void> _saveCatalog(List<Map<String, dynamic>> next) async {
    final db = FirebaseFirestore.instance;
    await WindowsLocalFirestoreSyncControl.runDirectorySave(() async {
      await db
          .collection('school_settings')
          .doc('store_extra_fees_catalog')
          .set({'items': next, 'updatedAt': DateTime.now().toIso8601String()});
    });
    try {
      WindowsSyncEngine.instance.scheduleSoon();
    } catch (_) {}
    if (mounted) setState(() => _catalog = next);
  }

  Future<void> _editCatalogItem([Map<String, dynamic>? existing]) async {
    final nameCtrl =
        TextEditingController(text: existing?['name']?.toString() ?? '');
    final costCtrl =
        TextEditingController(text: existing?['costPrice']?.toString() ?? '0');
    final priceCtrl =
        TextEditingController(text: existing?['price']?.toString() ?? '');
    final stockCtrl =
        TextEditingController(text: existing?['stockQty']?.toString() ?? '50');
    var category = existing?['category']?.toString() ?? 'Store Item';
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(existing == null ? 'Add Store / Event Item' : 'Edit Item'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  inputFormatters: const [UpperCaseTextFormatter()],
                  decoration: const InputDecoration(labelText: 'Item Name *'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: const [
                    DropdownMenuItem(value: 'Store Item', child: Text('Store Item')),
                    DropdownMenuItem(value: 'Event Fee', child: Text('Event Fee')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlg(() => category = v);
                  },
                ),
                const SizedBox(height: 10),
                if (category == 'Store Item') ...[
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: costCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: const InputDecoration(labelText: 'Buy / Cost (₹)'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: stockCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          decoration: const InputDecoration(labelText: 'Stock Qty'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: priceCtrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Selling Price (₹) *'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final name = toUpperPersonField(nameCtrl.text);
    final costPrice = WindowsCalculationEngine.parseRupeesToPaise(costCtrl.text) / 100.0;
    final price = WindowsCalculationEngine.parseRupeesToPaise(priceCtrl.text) / 100.0;
    final stockQty = int.tryParse(stockCtrl.text.trim()) ?? 0;
    nameCtrl.dispose();
    costCtrl.dispose();
    priceCtrl.dispose();
    stockCtrl.dispose();
    if (saved != true || name.isEmpty || price <= 0) return;

    final next = _catalog.map((e) => Map<String, dynamic>.from(e)).toList();
    if (existing == null) {
      next.add({
        'id': 'item_${DateTime.now().millisecondsSinceEpoch}',
        'name': name,
        'category': category,
        'costPrice': category == 'Store Item' ? costPrice : 0,
        'price': price,
        if (category == 'Store Item') 'stockQty': stockQty,
      });
    } else {
      final idx = next.indexWhere((e) => e['id'] == existing['id']);
      if (idx >= 0) {
        next[idx] = {
          ...next[idx],
          'name': name,
          'category': category,
          'costPrice': category == 'Store Item' ? costPrice : 0,
          'price': price,
          if (category == 'Store Item') 'stockQty': stockQty,
        };
      }
    }
    await _saveCatalog(next);
  }

  Future<void> _deleteSale(Map<String, dynamic> sale) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${sale['receiptNumber'] ?? 'Receipt'}?'),
        content: const Text('Are you sure you want to delete this receipt?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (!await WindowsDeletePassword.verifyWithDialog(context) || !mounted) {
      return;
    }
    final db = FirebaseFirestore.instance;
    final id = sale['id']?.toString() ?? '';
    if (id.isEmpty) return;
    await WindowsLocalFirestoreSyncControl.runDirectorySave(() async {
      await db.collection('fee_payments').doc(id).update({
        'deleted': true,
        'deletedAt': DateTime.now().toIso8601String(),
      });
      final saleItems = (sale['items'] as List? ?? const []).whereType<Map>();
      final updatedCatalog = _catalog.map((e) => Map<String, dynamic>.from(e)).toList();
      var stockRestored = false;
      for (final line in saleItems) {
        if (line['category']?.toString() == 'Event Fee') continue;
        final itemId = line['id']?.toString() ?? '';
        final qty = (line['qty'] as num?)?.toInt() ?? 0;
        if (qty <= 0 || itemId.isEmpty) continue;
        final idx = updatedCatalog.indexWhere((c) => c['id']?.toString() == itemId);
        if (idx >= 0 && updatedCatalog[idx].containsKey('stockQty')) {
          final currentStock = (updatedCatalog[idx]['stockQty'] as num?)?.toInt() ?? 0;
          updatedCatalog[idx]['stockQty'] = currentStock + qty;
          stockRestored = true;
        }
      }
      if (stockRestored) {
        await db
            .collection('school_settings')
            .doc('store_extra_fees_catalog')
            .set({'items': updatedCatalog, 'updatedAt': DateTime.now().toIso8601String()});
      }
    });
    try {
      WindowsSyncEngine.instance.scheduleSoon();
    } catch (_) {}
    await _loadData();
  }

  Future<void> _deleteCatalogItem(Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${item['name'] ?? 'Item'}?'),
        content: const Text('Are you sure you want to remove this item from the catalog?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (!await WindowsDeletePassword.verifyWithDialog(context) || !mounted) {
      return;
    }
    final next = _catalog.where((e) => e['id'] != item['id']).toList();
    await _saveCatalog(next);
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    final bg = WindowsAppearance.background(const Color(0xFF0B141A));
    final cardBg = WindowsAppearance.background(const Color(0xFF172229));
    final primary = WindowsAppearance.primary;

    final now = DateTime.now();
    final todayKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final todayPaise = WindowsCalculationEngine.summarizeFeeRecords(
      payments: _sales.where((s) => s['paymentDate'] == todayKey),
    ).paidPaise;
    final storeSummary = WindowsCalculationEngine.calculateStoreSummary(
      catalog: _catalog,
      sales: _sales,
    );

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: cardBg,
        automaticallyImplyLeading: windowsAdminLeadingButton(context) == null,
        leadingWidth: windowsAdminLeadingButton(context) != null ? 64 : null,
        leading: windowsAdminLeadingButton(context),
        title: const Text('Store & Extra Fees'),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: primary,
          labelColor: primary,
          tabs: const [
            Tab(icon: Icon(Icons.point_of_sale_rounded), text: 'Collect / Sale'),
            Tab(icon: Icon(Icons.inventory_2_outlined), text: 'Items & History'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Row(
                    children: [
                      _statBox(cardBg, "Today's Earning",
                          WindowsCalculationEngine.formatPaiseToRupees(todayPaise), Colors.greenAccent),
                      const SizedBox(width: 10),
                      _statBox(cardBg, 'Total Earning',
                          WindowsCalculationEngine.formatPaiseToRupees(storeSummary.totalRevenuePaise), primary),
                      const SizedBox(width: 10),
                      _statBox(cardBg, 'Store Profit',
                          WindowsCalculationEngine.formatPaiseToRupees(storeSummary.storeProfitPaise), Colors.amberAccent),
                      const SizedBox(width: 10),
                      _statBox(
                        cardBg,
                        storeSummary.lowStockItemCount > 0
                            ? 'Stock (${storeSummary.lowStockItemCount} Low)'
                            : 'Stock Remaining',
                        '${storeSummary.remainingStockUnits} pcs',
                        storeSummary.lowStockItemCount > 0 ? Colors.orangeAccent : Colors.tealAccent,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildCollectTab(cardBg, primary),
                      _buildManageAndHistoryTab(cardBg, primary),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _statBox(Color cardBg, String label, String value, Color accent) =>
      Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: TextStyle(
                      fontSize: 11,
                      color: WindowsAppearance.foreground(Colors.white60))),
              const SizedBox(height: 2),
              Text(value,
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: WindowsAppearance.foreground(accent))),
            ],
          ),
        ),
      );

  Widget _buildCollectTab(Color cardBg, Color primary) {
    final bill = _billSummary;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: ListView(
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('1. Student',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                          const Spacer(),
                          Row(
                            children: [
                              const Text('Walk-in / No Student', style: TextStyle(fontSize: 12)),
                              Switch(
                                value: _walkInMode,
                                onChanged: (v) => setState(() => _walkInMode = v),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_walkInMode)
                        TextField(
                          controller: _walkInNameCtrl,
                          inputFormatters: const [UpperCaseTextFormatter()],
                          decoration: const InputDecoration(
                            labelText: 'Buyer Name (optional)',
                            border: OutlineInputBorder(),
                          ),
                        )
                      else
                        Column(
                          children: [
                            TextField(
                              controller: _studentSearchCtrl,
                              onChanged: (_) => _searchDebouncer.run(() {
                                if (!mounted) return;
                                setState(() {
                                  if (_selectedStudent != null &&
                                      !_filteredStudents.any((s) => s['id'] == _selectedStudent!['id'])) {
                                    _selectedStudent = null;
                                  }
                                });
                              }),
                              decoration: const InputDecoration(
                                labelText: 'Search Student (Name / Roll)',
                                prefixIcon: Icon(Icons.search, size: 18),
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                SizedBox(
                                  width: 140,
                                  child: DropdownButtonFormField<String>(
                                    value: _classes.contains(_selectedClass) ? _selectedClass : 'All',
                                    decoration: const InputDecoration(
                                      labelText: 'Class',
                                      border: OutlineInputBorder(),
                                    ),
                                    items: [
                                      for (final c in _classes)
                                        DropdownMenuItem(value: c, child: Text(c)),
                                    ],
                                    onChanged: (v) {
                                      if (v == null) return;
                                      setState(() {
                                        _selectedClass = v;
                                        _selectedStudent = null;
                                      });
                                    },
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Builder(
                                    builder: (context) {
                                      final selectedId = _selectedStudent?['id']?.toString();
                                      final validSelectedId = selectedId != null &&
                                              _filteredStudents.any(
                                                (s) => s['id']?.toString() == selectedId,
                                              )
                                          ? selectedId
                                          : null;
                                      return DropdownButtonFormField<String>(
                                        value: validSelectedId,
                                    decoration: const InputDecoration(
                                      labelText: 'Select Student *',
                                      border: OutlineInputBorder(),
                                    ),
                                    hint: Text(_filteredStudents.isEmpty ? 'No matching student' : 'Choose student'),
                                    items: [
                                      for (final s in _filteredStudents)
                                        DropdownMenuItem(
                                          value: s['id']?.toString(),
                                          child: Text(
                                            '${s['name']} (${s['class'] ?? ''} - Roll ${s['rollNo'] ?? ''})',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                    ],
                                    onChanged: (id) {
                                      setState(() {
                                        _selectedStudent = _filteredStudents.firstWhere(
                                          (s) => s['id']?.toString() == id,
                                          orElse: () => <String, dynamic>{},
                                        );
                                        if (_selectedStudent!.isEmpty) _selectedStudent = null;
                                      });
                                        },
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('2. Tap Items / Event Fees to Add',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                          const Spacer(),
                          OutlinedButton.icon(
                            onPressed: _addCustomItemDialog,
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Custom Item'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_catalog.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.03),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: Column(
                            children: [
                              const Text('No items in catalog yet.', style: TextStyle(color: Colors.white70)),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: () => _editCatalogItem(),
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('Add First Item'),
                              ),
                            ],
                          ),
                        )
                      else
                        Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          for (final item in _catalog)
                            Builder(
                              builder: (context) {
                                final isEvent = item['category'] == 'Event Fee';
                                final hasStock = !isEvent && item.containsKey('stockQty');
                                final stock = (item['stockQty'] as num?)?.toInt() ?? 0;
                                final outOfStock = hasStock && stock <= 0;
                                final priceText = WindowsCalculationEngine.formatPaiseToRupees(
                                  WindowsCalculationEngine.parseRupeesToPaise(item['price']),
                                );
                                final stockSuffix = !hasStock
                                    ? ''
                                    : (outOfStock ? ' • Out of Stock' : ' • Stock: $stock');
                                return ActionChip(
                                  avatar: Icon(
                                    isEvent
                                        ? Icons.celebration_outlined
                                        : Icons.shopping_bag_outlined,
                                    size: 16,
                                    color: outOfStock ? Colors.redAccent : primary,
                                  ),
                                  label: Text('${item['name']} • $priceText$stockSuffix'),
                                  onPressed: outOfStock ? null : () => _addItemToCart(item),
                                );
                              },
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            flex: 2,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Bill Summary',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const Divider(),
                  Expanded(
                    child: _cart.isEmpty
                        ? Center(
                            child: Text(
                              'Tap items or event fees from the left panel.',
                              style: TextStyle(
                                color: WindowsAppearance.foreground(Colors.white54),
                              ),
                            ),
                          )
                        : ListView(
                            children: [
                              for (final line in _cart.values)
                                ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(line.name),
                                  subtitle: Text(
                                    '${WindowsCalculationEngine.formatPaiseToRupees(line.unitPricePaise)} x ${line.qty} = ${WindowsCalculationEngine.formatPaiseToRupees(line.unitPricePaise * line.qty)}',
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.remove_circle_outline, size: 18),
                                        onPressed: () {
                                          setState(() {
                                            if (line.qty > 1) {
                                              line.qty--;
                                            } else {
                                              _cart.remove(line.id);
                                            }
                                          });
                                        },
                                      ),
                                      Text('${line.qty}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                      IconButton(
                                        icon: const Icon(Icons.add_circle_outline, size: 18),
                                        onPressed: () {
                                          final maxStock = _maxStockFor(line.id, line.category);
                                          if (maxStock != null && line.qty + 1 > maxStock) {
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(content: Text('Only $maxStock in stock for ${line.name}.')),
                                            );
                                            return;
                                          }
                                          setState(() => line.qty++);
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                  ),
                  const Divider(),
                  TextField(
                    controller: _discountCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Discount (₹) - optional',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final mode in const ['Cash', 'UPI', 'Card'])
                        ChoiceChip(
                          label: Text(mode),
                          selected: _paymentMode == mode,
                          onSelected: (_) => setState(() => _paymentMode = mode),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Total Payable',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                      Text(
                        WindowsCalculationEngine.formatPaiseToRupees(
                          bill.netPayablePaise,
                        ),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: FilledButton.icon(
                      onPressed: _saving || _cart.isEmpty ? null : _collectAndPrint,
                      icon: const Icon(Icons.receipt_long_rounded),
                      label: Text(_saving ? 'Saving...' : 'Collect & Print Receipt'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildManageAndHistoryTab(Color cardBg, Color primary) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('Items & Prices',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: () => _editCatalogItem(),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Add Item'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final item in _catalog)
                          ListTile(
                            dense: true,
                            title: Text(item['name']?.toString() ?? ''),
                            subtitle: Text(
                              item['category'] == 'Event Fee'
                                  ? 'Event Fee • ${WindowsCalculationEngine.formatPaiseToRupees(WindowsCalculationEngine.parseRupeesToPaise(item['price']))}'
                                  : 'Store Item • Sell ${WindowsCalculationEngine.formatPaiseToRupees(WindowsCalculationEngine.parseRupeesToPaise(item['price']))} • Buy ${WindowsCalculationEngine.formatPaiseToRupees(WindowsCalculationEngine.parseRupeesToPaise(item['costPrice'] ?? 0))} • Stock: ${(item['stockQty'] as num?)?.toInt() ?? 0} pcs',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  onPressed: () => _editCatalogItem(item),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      size: 18, color: Colors.redAccent),
                                  onPressed: () => _deleteCatalogItem(item),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Recent Receipts',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  Expanded(
                    child: _sales.isEmpty
                        ? Center(
                            child: Text(
                              'No store or extra fee receipts recorded yet.',
                              style: TextStyle(
                                color: WindowsAppearance.foreground(Colors.white54),
                              ),
                            ),
                          )
                        : ListView(
                            children: [
                              for (final s in _sales)
                                ListTile(
                                  dense: true,
                                  title: Text(
                                    '${s['receiptNumber'] ?? ''} • ${s['studentName'] ?? ''}',
                                  ),
                                  subtitle: Text(
                                    '${s['itemsSummary'] ?? ''}\n${s['paymentDate'] ?? ''} • ${s['paymentMode'] ?? 'Cash'} • ${WindowsCalculationEngine.formatPaiseToRupees(WindowsCalculationEngine.parseRupeesToPaise(s['amount']))}',
                                  ),
                                  isThreeLine: true,
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Print / View Receipt',
                                        icon: const Icon(Icons.print_outlined, size: 18),
                                        onPressed: () => _previewReceipt(s),
                                      ),
                                      IconButton(
                                        tooltip: 'Delete Receipt',
                                        icon: const Icon(Icons.delete_outline,
                                            size: 18, color: Colors.redAccent),
                                        onPressed: () => _deleteSale(s),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CartLine {
  _CartLine({
    required this.id,
    required this.name,
    required this.category,
    required this.unitPricePaise,
    this.unitCostPaise = 0,
    required this.qty,
  });

  final String id;
  final String name;
  final String category;
  final int unitPricePaise;
  final int unitCostPaise;
  int qty;
}
