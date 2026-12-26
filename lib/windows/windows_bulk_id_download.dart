import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../id_card/id_card_catalog.dart';
import '../id_card/id_card_engine.dart';
import 'windows_document_templates.dart';
import '../windows_local_firestore.dart';

/// Downloads a combined multi-page ID card PDF for a list of students,
/// teachers, or office/other staff using the school's selected ID template.
class WindowsBulkIdDownloader {
  static Future<void> download(
    BuildContext context, {
    required String kind,
    required String title,
    required List<Map<String, dynamic>> rows,
    required String defaultFilename,
    Future<String> Function(Map<String, dynamic> row)? buildQr,
  }) async {
    if (rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No records available to generate ID cards.')),
      );
      return;
    }
    final db = FirebaseFirestore.instance;
    final origin = db.activeProfileId;
    final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';

    bool current() =>
        db.activeProfileId == origin &&
        (db.activeProfileIdentity['schoolSyncId']?.toString() ?? '') == school;

    try {
      final selections = await WindowsDocumentTemplates.selections();
      if (!current()) return;
      final selected = selections[kind];
      if (selected is! String ||
          !selected.startsWith('manifest:') ||
          !IdCardCatalog.isGlobalId(selected.substring(9))) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Select a verified ID card template in Templates first.'),
            ),
          );
        }
        return;
      }

      final safeName = defaultFilename.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final saveLoc = await fs.getSaveLocation(
        suggestedName: safeName.toLowerCase().endsWith('.pdf') ? safeName : '$safeName.pdf',
        acceptedTypeGroups: const [
          fs.XTypeGroup(label: 'PDF Document', extensions: ['pdf']),
        ],
      );
      if (saveLoc == null || !current() || !context.mounted) return;
      final targetPath = saveLoc.path.toLowerCase().endsWith('.pdf')
          ? saveLoc.path
          : '${saveLoc.path}.pdf';

      var cancelled = false;
      final progress = ValueNotifier<String>('Preparing 0 / ${rows.length}…');
      if (!context.mounted) return;
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: ValueListenableBuilder<String>(
              valueListenable: progress,
              builder: (_, text, __) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text),
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  cancelled = true;
                  Navigator.of(ctx).pop();
                },
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      );

      final combined = pw.Document();
      var generated = 0;
      var skipped = 0;
      try {
        for (var i = 0; i < rows.length; i++) {
          if (cancelled || !current()) break;
          progress.value = 'Generating ${i + 1} / ${rows.length}…';
          final row = rows[i];
          try {
            final card = await WindowsDocumentTemplates.nativePersonCard(kind, row);
            if (cancelled || !current()) break;
            if (card == null) {
              skipped++;
              continue;
            }
            var rawQr = (row['qrCodeData'] ?? row['qrData'] ?? '').toString().trim();
            if (rawQr.isEmpty && buildQr != null) {
              try {
                rawQr = (await buildQr(row)).trim();
              } catch (_) {}
            }
            if (cancelled || !current()) break;
            final compactQr = rawQr.isEmpty ? '' : IdCardEngine.compactQr(rawQr);
            final singlePdf = await IdCardEngine.renderLocalDownload(
              card.template,
              card.data,
              images: card.images,
              backgrounds: card.backgrounds,
              qr: compactQr,
            );
            await for (final page in Printing.raster(singlePdf, dpi: 300)) {
              if (cancelled || !current()) break;
              final pngBytes = await page.toPng();
              final format = PdfPageFormat(
                page.width * 72 / 300,
                page.height * 72 / 300,
              );
              combined.addPage(
                pw.Page(
                  pageFormat: format,
                  margin: pw.EdgeInsets.zero,
                  build: (_) => pw.Image(
                    pw.MemoryImage(pngBytes),
                    fit: pw.BoxFit.contain,
                  ),
                ),
              );
            }
            generated++;
          } catch (_) {
            skipped++;
          }
        }
      } finally {
        progress.dispose();
        if (context.mounted && !cancelled) {
          Navigator.of(context, rootNavigator: true).maybePop();
        }
      }

      if (cancelled || !current() || !context.mounted) return;
      if (generated == 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No ID cards could be generated. Check student/staff photos and required fields.'),
          ),
        );
        return;
      }

      final Uint8List outBytes = await combined.save();
      if (!current() || !context.mounted) return;
      await File(targetPath).writeAsBytes(outBytes, flush: true);
      if (context.mounted) {
        final skippedNote = skipped > 0 ? ' ($skipped skipped due to missing fields)' : '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved $generated ID cards to $targetPath$skippedNote')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bulk ID download failed: ${e.toString().replaceFirst('Bad state: ', '')}')),
        );
      }
    }
  }
}
