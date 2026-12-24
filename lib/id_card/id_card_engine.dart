import 'dart:convert';
import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart' as zx;
import 'package:printing/printing.dart';

import '../sync/school_qr_link.dart';

import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../shared/school_media_budgets.dart';
import '../shared/school_pdf_media.dart';
import 'id_card_manifest.dart';
import 'id_card_identity.dart';
import 'package:crypto/crypto.dart';
import 'id_card_layout.dart';
import 'id_card_indic_text.dart';

/// Template metadata is the only source of placement/fit instructions.
class IdCardEngine {
  static String compactQr(String value) {
    if (value.startsWith('{')) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map && decoded['managed'] == true)
          return SchoolLink.encodeCompact(Map<String, dynamic>.from(decoded));
      } on FormatException {
        rethrow;
      }
    }
    return value;
  }

  static String decodeFinalRaster(Uint8List bytes) {
    final image = img.decodeImage(bytes);
    if (image == null) throw const FormatException('Invalid final ID raster.');

    String? scan(img.Image candidate) {
      final pixels = Int32List(candidate.width * candidate.height);
      for (final p in candidate) {
        pixels[p.y * candidate.width + p.x] =
            (p.r.toInt() << 16) | (p.g.toInt() << 8) | p.b.toInt();
      }
      try {
        return zx.QRCodeReader()
            .decode(
              zx.BinaryBitmap(
                zx.HybridBinarizer(
                  zx.RGBLuminanceSource(
                    candidate.width,
                    candidate.height,
                    pixels,
                  ),
                ),
              ),
            )
            .text;
      } catch (_) {
        return null;
      }
    }

    // A printed ID contains two composed faces. The full-page finder can
    // miss a small, otherwise valid QR even when an independent scanner reads
    // the exact final 300-DPI PDF. Keep the original scan first, then use
    // bounded, overlapping views of the same decoded raster. Never substitute
    // source QR data for actual printed pixels.
    final whole = scan(image);
    if (whole != null) return whole;
    final longEdge = image.width > image.height ? image.width : image.height;
    if (longEdge > 1400) {
      final reduced = img.copyResize(
        image,
        width: (image.width * 1400 / longEdge).round(),
        height: (image.height * 1400 / longEdge).round(),
        interpolation: img.Interpolation.nearest,
      );
      final result = scan(reduced);
      if (result != null) return result;
    }
    for (final columns in [2, 3]) {
      for (var column = 0; column < columns; column++) {
        final marginX = image.width ~/ (columns * 8);
        final x0 = (column * image.width ~/ columns - marginX)
            .clamp(0, image.width - 1).toInt();
        final x1 = ((column + 1) * image.width ~/ columns + marginX)
            .clamp(x0 + 1, image.width).toInt();
        for (var row = 0; row < 2; row++) {
          final marginY = image.height ~/ 16;
          final y0 = (row * image.height ~/ 2 - marginY)
              .clamp(0, image.height - 1).toInt();
          final y1 = ((row + 1) * image.height ~/ 2 + marginY)
              .clamp(y0 + 1, image.height).toInt();
          final tile = img.copyCrop(
            image,
            x: x0,
            y: y0,
            width: x1 - x0,
            height: y1 - y0,
          );
          final result = scan(tile);
          if (result != null) return result;
        }
      }
    }
    throw const FormatException(
      'Final printed ID QR cannot be decoded at 300 DPI.',
    );
  }

  static Future<void> verifyExport(Uint8List pdf, String expected) async {
    var pages = 0;
    await for (final page in Printing.raster(pdf, dpi: 300)) {
      pages++;
      try {
        if (decodeFinalRaster(await page.toPng()) == compactQr(expected))
          return;
      } catch (_) {}
    }
    throw FormatException(
      'Final ID QR failed independent decode on $pages pages. Regenerate the card before printing.',
    );
  }

  static String _romanClass(String value) {
    const grades = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII',
      'IX', 'X', 'XI', 'XII'];
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    final suffix = trimmed.toUpperCase().replaceFirst(
      RegExp(r'^CLASS(?:\s+|\s*[-:]\s*|(?=\d))'), '',
    );
    final grade = int.tryParse(suffix);
    if (grade != null) return grade >= 1 && grade <= 12 ? grades[grade - 1] : trimmed;
    return grades.contains(suffix) ? suffix : trimmed;
  }

  static String regionText(IdCardManifest template, IdCardRegion region, Map<String, dynamic> data) {
    final label = region.key == 'confirmedUniversalStudentUid' ||
            (IdCardIdentity.isGlobalId(template.id) && region.key == 'class')
        ? '' : region.label;
    return IdCardRegion.applyTextCase('$label${data[region.key] ?? ''}',region.textCase,region.key);
  }

  static bool hideStudentUid(IdCardRegion region, Map<String, dynamic> data) =>
      region.key == 'confirmedUniversalStudentUid' &&
      (data[region.key]?.toString().trim().isEmpty ?? true);

  static List<String> optionalAddressParts(
    IdCardManifest template, IdCardRegion region, Map<String, dynamic> data,
  ) {
    if (!IdCardIdentity.isGlobalId(template.id) || region.key != 'address') {
      return const [];
    }
    return [
      if ((data['pinCode'] as String?)?.isNotEmpty == true) "PIN: ${data['pinCode']}",
      if ((data['district'] as String?)?.isNotEmpty == true) "Dist: ${data['district']}",
    ].map((value)=>IdCardRegion.applyTextCase(value,region.textCase,region.key)).toList();
  }

  static bool imageCover(IdCardManifest template, IdCardRegion region) =>
      region.fit == 'cover' &&
      !(IdCardIdentity.isGlobalId(template.id) && region.key == 'logo');

  static Map<String,dynamic> normalizedInput(IdCardManifest template,Map<String,dynamic> data) {
    if(IdCardIdentity.isGlobalId(template.id)){
      String first(List<String> keys){
        for(final key in keys){
          final value=data[key]?.toString().trim()??'';
          if(value.isNotEmpty&&!['null','n/a'].contains(value.toLowerCase()))return value;
        }
        return '';
      }
      return {...data,'name':first(['name','studentName','teacherName']),
        'schoolName':first(['schoolName','nameOfSchool']),
        'schoolAddress':first(['schoolAddress','schoolLocation','address']),
        'schoolLocation':first(['schoolLocation','schoolAddress']),
        'schoolEmail':first(['schoolEmail','email']),
        'schoolContactNo':first(['schoolContactNo','contactNo','phone']),
        'email':first(['email']),
        'parentName':first(['parentName','fatherName','guardianName']),
        'dob':first(['dateOfBirth','dob']),'class':_romanClass(first(['studentClass','class'])),
        'section':first(['section']),
        'rollNo':first(['rollNo','roll']),'contact':first(['parentContact','contact','contactNo','phone']),
        'employeeId':first(['employeeId','teacherId','staffId']),
        'designation':first(['designation','role']),
        'subject':first(['subject']),
        'bloodGroup':first(['bloodGroup']),
        'emergencyContact':first(['emergencyContact','parentContact','contact']),
        'address':data['streetAddress'] != null ? first(['streetAddress']) : first(['address']),
        'district':first(['district']),
        'pinCode':first(['pinCode','pin','pincode']),'session':first(['academicSession','session','academicYear']),
        'confirmedUniversalStudentUid':first(['_greenBlueVerifiedUid']).isEmpty?'':'Student ID - ${first(['_greenBlueVerifiedUid'])}',
      };
    }
    if (template.id == 'student-svn-navy-green-v1' ||
        template.id == 'student-green-blue-modern-v1') {
      String first(List<String> keys) {
        for (final key in keys) {
          final value = data[key]?.toString().trim() ?? '';
          if (value.isNotEmpty && value.toLowerCase() != 'null') return value;
        }
        return '';
      }
      return {
        ...data,
        'schoolName': first(['schoolName', 'nameOfSchool']),
        'schoolLocation': first(['schoolLocation', 'schoolAddress', 'schoolArea']),
        'name': first(['name', 'studentName']),
        'parentName': first(['parentName', 'fatherName', 'guardianName']),
        'class': first(['studentClass', 'class']),
        'rollNo': first(['rollNo', 'roll']),
        'studentUid': template.id == 'student-green-blue-modern-v1' ? ''
            : first(['studentUid', 'studentCardId', 'studentId']),
        'dob': first(['dateOfBirth', 'dob']),
        'contact': first(['parentContact', 'contact', 'contactNo', 'phone']),
        'address': first(['streetAddress', 'address']),
        if (template.id == 'student-green-blue-modern-v1')
          'pinCode': first(['pinCode', 'pin', 'pincode']),
        if (template.id == 'student-green-blue-modern-v1')
          'confirmedUniversalStudentUid': first(['_greenBlueVerifiedUid']).isEmpty
              ? '' : 'Student ID - ${first(['_greenBlueVerifiedUid'])}',
      };
    }
    if(template.id == 'student-maroon-gold-v1') {
      String first(List<String> keys) {
        for(final key in keys) {
          final value=data[key]?.toString().trim()??'';
          if(value.isNotEmpty)return value;
        }
        return '';
      }
      data={...data,
        'name':first(['name','studentName']),
        'class':[first(['studentClass','class']), if(first(['section']).isNotEmpty) first(['section'])].where((v)=>v.isNotEmpty).join(' / '),
        'rollNo':first(['rollNo','roll']),
        'studentUid':first(['studentUid','studentId']),
        'session':first(['academicSession','session','academicYear']),
        'parentName':first(['parentName','fatherName']),
        'contact':first(['parentContact','contact','phone']),
        'address':first(['streetAddress','address']),
        'pinCode':first(['pinCode','pin','pincode']),
      };
    }
    return data;
  }

  static Future<PreparedIdCard> prepare(
    IdCardManifest template,
    Map<String, dynamic> data, {
    Map<String, Uint8List> images = const {},
    String qr = '',
    Map<String, Uint8List> backgrounds = const {},
    pw.Font? font,
    int printMediaStage = 0,
    String? demoStudentId,
    bool gallerySignatureAlignment = false,
  }) async {
    if (template.id == IdCardIdentity.greenBlueId && printMediaStage == 2 &&
        (backgrounds['front'] == null ||
         !IdCardIdentity.isApprovedGreenBlueArtwork(backgrounds['front']!))) {
      throw const FormatException('Original approved Green Blue Modern artwork is unavailable or changed.');
    }
    data = normalizedInput(template,data);
    if (demoStudentId != null) {
      data['confirmedUniversalStudentUid'] = demoStudentId;
    }
    qr = compactQr(qr);
    for (final r in template.regions) {
      if (r.isRequired &&
          (r.kind == 'image'
              ? images[r.key] == null
              : r.kind == 'qr'
              ? qr.isEmpty
              : (data[r.key]?.toString().trim().isEmpty ?? true)))
        throw FormatException('Required ID field missing: ${r.key}');
    }
    // Flutter shapes Indic combining marks using HarfBuzz before PDF placement.
    // Only Indic fields become images; other text stays in searchable PDF text.
    final shapedText = <String, Uint8List>{};
    for (final region in template.regions.where((r) => r.kind == 'text')) {
      if (hideStudentUid(region, data)) continue;
      final value = regionText(template, region, data);
      Uint8List? rendered;
      try {
      rendered = await IdCardIndicText.rasterize(
        value,
        width: region.contentWidth,
        height: region.contentHeight,
        fontSize: region.fontSize,
        minFontSize: region.minFontSize,
        maxLines: region.maxLines,
        align: region.align,
        color: 0xFF000000 | int.parse(region.textColor.substring(1),radix:16),
        bold:IdCardIdentity.isGlobalId(template.id)&&region.bold,
        allowEllipsis: region.key != 'confirmedUniversalStudentUid' && region.textFitWarningAccepted && region.overflow == 'ellipsis',
        italic: region.italic,
        underline: region.underline,
        fontFamily: region.fontFamily == 'sans' && region.key != 'confirmedUniversalStudentUid'
            ? null : IdCardRegion.fontFamilies[region.fontFamily],
        variableFontWeight: IdCardRegion.variableFontWeight(region.fontFamily, bold: region.bold),
        optionalParts: optionalAddressParts(template, region, data),
      );
      } on FormatException catch(e) {
        if(!IdCardIdentity.isGlobalId(template.id))rethrow;
        throw FormatException('${region.key} (${region.side}): ${e.message}');
      }
      if (rendered != null) {
        shapedText['${region.side}:${region.key}'] = rendered;
      }
    }
    return PreparedIdCard._(
      template,
      Map.unmodifiable(data),
      Map.unmodifiable(images),
      qr,
      Map.unmodifiable(backgrounds),
      Map.unmodifiable(shapedText),
      font ?? await loadFont(),
      IdCardIdentity.isGlobalId(template.id)&&template.regions.any((r)=>r.kind=='text'&&r.bold)
        ? pw.Font.ttf(await rootBundle.load('assets/id_card_bold.ttf')):null,
      printMediaStage,
      gallerySignatureAlignment,
    );
  }

  static Future<pw.Font> loadFont() async =>
      pw.Font.ttf(await rootBundle.load('assets/id_card_regular.ttf'));

  static Future<Uint8List> render(IdCardManifest template, Map<String,dynamic> data, {Map<String,Uint8List> images=const {},String qr='',Map<String,Uint8List> backgrounds=const {},bool frontOnly=false,bool printOnly=false,String? demoStudentId,bool gallerySignatureAlignment=false}) => _render(template,data,images:images,qr:qr,backgrounds:backgrounds,frontOnly:frontOnly,printOnly:printOnly,demoStudentId:demoStudentId,gallerySignatureAlignment:gallerySignatureAlignment);

  /// Explicit user-local download only; never enters the 85 KiB cloud outbox.
  static Future<Uint8List> renderLocalDownload(IdCardManifest template, Map<String,dynamic> data, {
    Map<String,Uint8List> images=const {}, String qr='', Map<String,Uint8List> backgrounds=const {},
  }) => render(template, data, images:images, qr:qr, backgrounds:backgrounds,
    printOnly:template.id == 'student-green-blue-modern-v1'||IdCardIdentity.isGlobalId(template.id));

  static Future<Uint8List> _render(
    IdCardManifest template,
    Map<String, dynamic> data, {
    Map<String, Uint8List> images = const {},
    String qr = '',
    Map<String, Uint8List> backgrounds = const {},
    bool useCompactVectorFont = false,
    bool compactBitmapAssets = false,
    bool frontOnly = false,
    bool printOnly = false,
    String? demoStudentId,
    bool gallerySignatureAlignment = false,
  }) async {
    // Embed school-owned source backgrounds at their actual CR80 print size.
    // This is bitmap-only optimization; the original image assets, vector
    // QR, Indic text shaping and layout geometry remain unchanged.
    final fullResolution = printOnly && (template.id == 'student-green-blue-modern-v1'||IdCardIdentity.isGlobalId(template.id));
    if (fullResolution && backgrounds['front'] == null) {
      throw const FormatException('Original full-resolution artwork is unavailable.');
    }
    final optimizedBackgrounds = fullResolution ? backgrounds : <String, Uint8List>{
      for (final entry in backgrounds.entries)
        entry.key: SchoolPdfMedia.cardBackground(
          entry.value, widthMm: template.printWidth,
          heightMm: template.printHeight,
          jpegQuality: compactBitmapAssets ? 88 : 92),
    };
    final prepared = await prepare(
      template,
      data,
      images: images,
      qr: qr,
      backgrounds: optimizedBackgrounds,
      font: useCompactVectorFont ? pw.Font.helvetica() : null,
      printMediaStage: fullResolution ? 2 : compactBitmapAssets ? 1 : 0,
      demoStudentId: demoStudentId,
      gallerySignatureAlignment: gallerySignatureAlignment,
    );
    final pdf = pw.Document(theme: pw.ThemeData.withFont(base: prepared.font));
    final width = template.printWidth * PdfPageFormat.mm;
    final height = template.printHeight * PdfPageFormat.mm;
    final gap = 8 * PdfPageFormat.mm;
    final includeBack = template.hasBack && !frontOnly;
    pw.Widget card(String name) => pw.SizedBox(
      width: width,
      height: height,
      child: pw.FittedBox(
        fit: pw.BoxFit.contain,
        child: prepared.buildSide(name),
      ),
    );
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat(includeBack ? 2 * width + gap : width, height),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Row(
          children: [
            card('front'),
            if (includeBack) ...[pw.SizedBox(width: gap), card('back')],
          ],
        ),
      ),
    );
    final output = await pdf.save();
    if (printOnly) return SchoolMediaBudgets.verifyPrintPdf(output);
    if (!IdCardIdentity.isGlobalId(template.id) &&
        !useCompactVectorFont && output.length > SchoolMediaBudgets.idCard) {
      // Original catalog font wins when it fits. Only ASCII-only oversized
      // cards retry with a non-embedded vector font; no QR/text rasterization,
      // geometry shift or loss of Indic glyphs.
      final asciiText = data.values.whereType<String>().every(
        (value) => value.runes.every((code) =>
            code == 9 || code == 10 || code == 13 ||
            (code >= 32 && code <= 126)));
      final asciiLabels = template.regions
          .where((r) => r.kind == 'text')
          .every((r) => r.label.runes.every((code) =>
              code >= 32 && code <= 126));
      if (asciiText && asciiLabels) {
        return _render(template, data, images: images, qr: qr,
            backgrounds: backgrounds, useCompactVectorFont: true,frontOnly:frontOnly);
      }
    }
    if (!compactBitmapAssets && output.length > SchoolMediaBudgets.idCard) {
      // Second safe pass: 280 DPI and JPEG quality 84 only on small embedded
      // photo/branding bitmaps; all QR and text remain vector and the source
      // bytes are untouched. Unicode retains the original embedded font.
      return _render(template, data, images: images, qr: qr,
          backgrounds: backgrounds,
          useCompactVectorFont: useCompactVectorFont,
          compactBitmapAssets: true,frontOnly:frontOnly);
    }
    return SchoolMediaBudgets.verifyGeneratedPdf('idCard', output);
  }
}

/// Existing single-card artwork reused by isolated bulk imposition.
class PreparedIdCard {
  PreparedIdCard._(
    this.template,
    this.data,
    this.images,
    this.qr,
    this.backgrounds,
    this.shapedText,
    this.font,
    this.boldFont,
    this.printMediaStage,
    this.gallerySignatureAlignment,
  );
  final IdCardManifest template;
  final Map<String, dynamic> data;
  final Map<String, Uint8List> images, backgrounds, shapedText;
  // Reuse identical JPEG/PNG objects across both sides of one generated ID.
  // The same school logo appears on front and back; duplicate PDF objects
  // increase byte size but add no print fidelity.
  final Map<String, pw.MemoryImage> _printImageCache = {};
  final String qr;
  final pw.Font font;
  final pw.Font? boldFont;
  final int printMediaStage;
  final bool gallerySignatureAlignment;
  pw.Widget _regionGeometry(IdCardRegion r, pw.Widget child) {
    if (r.shape == 'oval') return pw.ClipOval(child: child);
    if (r.rotation == -90) {
      return pw.Transform.rotateBox(
        angle: math.pi / 2,
        unconstrained: true,
        child: pw.SizedBox(width: r.contentWidth, height: r.contentHeight, child: child),
      );
    }
    return child;
  }
  pw.Widget buildSide(String name, {Map<String, pw.MemoryImage>? backgroundImageCache}) => pw.SizedBox(
    width: template.width,
    height: template.height,
    child: pw.Stack(
      children: [
        pw.Positioned.fill(child: pw.Container(color: PdfColors.white)),
        if (backgrounds[name] != null)
          pw.Positioned.fill(
            child: pw.Image(
              backgroundImageCache == null ? pw.MemoryImage(backgrounds[name]!) :
                backgroundImageCache.putIfAbsent(sha256.convert(backgrounds[name]!).toString(),
                  () => pw.MemoryImage(backgrounds[name]!)),
              fit: pw.BoxFit.contain,
            ),
          ),
        for (final r in template.regions.where((r) => r.side == name && !IdCardEngine.hideStudentUid(r, data)))
          pw.Positioned(
            left: r.x,
            top: r.y,
            child: pw.SizedBox(
              width: r.width,
              height: r.height,
              child: pw.Padding(
                padding: pw.EdgeInsets.all(r.padding),
                child: pw.ClipRect(
                  child: _regionGeometry(r, r.kind == 'image'
                      ? images[r.key] == null
                            ? pw.SizedBox()
                            : IdCardLayout.image(
                                images[r.key]!,
                                cover: IdCardEngine.imageCover(template, r),
                                focusX: r.focusX,
                                focusY: r.focusY,
                                imageCache: _printImageCache,
                                printDpi: printMediaStage == 2 ? 600 : printMediaStage == 0 ? 300 : 280,
                                jpegQuality: printMediaStage == 0 ? 88 : 84,
                                lossless: printMediaStage == 2,
                                matchNativeContain: gallerySignatureAlignment&&r.key=='signature',
                              )
                      : r.kind == 'qr'
                      ? qr.isEmpty
                            ? pw.SizedBox()
                            : IdCardLayout.qr(
                                qr,
                                millimetresPerUnit:
                                    template.printWidth / template.width,
                              )
                      : shapedText['${r.side}:${r.key}'] != null
                      ? pw.Image(
                          pw.MemoryImage(shapedText['${r.side}:${r.key}']!),
                          fit: pw.BoxFit.fill,
                        )
                      : IdCardLayout.text(
                          IdCardEngine.regionText(template, r, data),
                          optionalParts: IdCardEngine.optionalAddressParts(template, r, data),
                          font: r.bold ? (boldFont??font) : font,
                          color: PdfColor.fromHex(r.textColor),
                          fontSize: r.fontSize,
                          minFontSize: r.minFontSize,
                          wrap: r.wrap,
                          maxLines: r.maxLines,
                          italic: r.italic,
                          underline: r.underline,
                          overflow: r.key == 'confirmedUniversalStudentUid' || (IdCardIdentity.isGlobalId(template.id) &&
                                  !r.textFitWarningAccepted) ? 'error' : r.overflow,
                          fieldName: IdCardIdentity.isGlobalId(template.id)?'${r.key} (${r.side})':null,
                          align: r.align == 'center'
                              ? pw.TextAlign.center
                              : r.align == 'right'
                              ? pw.TextAlign.right
                              : pw.TextAlign.left,
                        )),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
