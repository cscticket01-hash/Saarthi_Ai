import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

/// Indic grapheme shaping is performed by Flutter/Skia (HarfBuzz) before
/// embedding the field as a high-resolution PNG in the PDF. This avoids the
/// naive per-codepoint PDF positioning that breaks combining marks.
///
/// Bundled, unmodified OFL Noto fonts provide offline Indic glyph coverage.
/// Actual shaping and native print quality still require visual inspection.
/// It intentionally leaves Latin-only text on the existing searchable PDF path.
class IdCardIndicText {
  static const bengaliFamily = 'VidyaNotoBengali';
  static const devanagariFamily = 'VidyaNotoDevanagari';
  static Future<void>? _fontLoad;
  static Future<void> ensureBundledFonts() => _fontLoad ??= _loadFonts().catchError((Object error, StackTrace stack) {
    _fontLoad = null;
    Error.throwWithStackTrace(error, stack);
  });
  static Future<void> _loadFonts() async {
    final bengali = FontLoader(bengaliFamily)..addFont(rootBundle.load('assets/fonts/NotoSansBengali[wdth,wght].ttf'));
    final devanagari = FontLoader(devanagariFamily)..addFont(rootBundle.load('assets/fonts/NotoSansDevanagari[wdth,wght].ttf'));
    await Future.wait([bengali.load(), devanagari.load()]);
  }

  static bool needsShaping(String text) =>
      RegExp(r'[\u0900-\u097F\u0980-\u09FF]').hasMatch(text);

  static Future<Uint8List?> rasterize(
    String text, {
    required double width,
    required double height,
    required double fontSize,
    required double minFontSize,
    required int maxLines,
    required String align,
    int color = 0xFF000000,
    bool bold=false,
    bool italic = false,
    bool underline = false,
    String? fontFamily,
    double? variableFontWeight,
    bool allowEllipsis = false,
    List<String> optionalParts = const [],
  }) async {
    if (fontFamily == null && !italic && !underline && !needsShaping(text) && !optionalParts.any(needsShaping)) return null;
    if (text.runes.length > 400 ||
        !width.isFinite || !height.isFinite ||
        !fontSize.isFinite || !minFontSize.isFinite ||
        width <= 0 || height <= 0 ||
        width > 10000 || height > 10000 ||
        minFontSize <= 0 || fontSize < minFontSize ||
        maxLines < 1 || maxLines > 10) {
      throw const FormatException('Invalid multilingual ID text region');
    }
    final scale = [3.0, 1500.0 / width, 1500.0 / height]
        .reduce((a, b) => a < b ? a : b);
    if (scale < .5) {
      throw const FormatException('Multilingual print region is too large');
    }
    final pxW = (width * scale).ceil();
    final pxH = (height * scale).ceil();
    await ensureBundledFonts();
    final hasBengali = RegExp(r'[\u0980-\u09FF]').hasMatch([text, ...optionalParts].join(' '));
    final language = hasBengali ? 'bn' : 'hi';
    TextPainter? painter;
    var font = fontSize;
    try {
      TextPainter layout(String value, {int? lineLimit}) => TextPainter(
          text: TextSpan(
            text: value,
            style: TextStyle(
              color: ui.Color(color),
              fontSize: font,
              fontWeight:bold?ui.FontWeight.bold:null,
              fontVariations: variableFontWeight == null
                  ? null : [ui.FontVariation.weight(variableFontWeight)],
              height: 1.25,
              fontFamily: fontFamily ?? (needsShaping(value)
                  ? (hasBengali ? bengaliFamily : devanagariFamily)
                  : 'VidyaIdCardSans'),
              fontStyle: italic ? ui.FontStyle.italic : null,
              decoration: underline ? ui.TextDecoration.underline : null,
              fontFamilyFallback: const [bengaliFamily, devanagariFamily],
              locale: ui.Locale(language),
            ),
          ),
          textDirection: ui.TextDirection.ltr,
          maxLines: lineLimit ?? maxLines,
          ellipsis: lineLimit == null ? null : '…',
          textAlign: align == 'center'
              ? ui.TextAlign.center
              : align == 'right'
              ? ui.TextAlign.right
              : ui.TextAlign.left,
        )..layout(maxWidth: width);
      bool fits(TextPainter candidate) => !candidate.didExceedMaxLines &&
          candidate.height <= height && candidate.width <= width;
      while (true) {
        final candidate = layout(text);
        if (fits(candidate)) {
          painter = candidate;
          break;
        }
        candidate.dispose();
        if(font<=minFontSize)break;
        font=(font-.25).clamp(minFontSize,fontSize).toDouble();
      }
      if (painter == null && allowEllipsis) {
        for (var lines = maxLines; lines >= 1; lines--) {
          final candidate = layout(text, lineLimit: lines);
          if (candidate.height <= height && candidate.width <= width) {
            painter = candidate;
            break;
          }
          candidate.dispose();
        }
      }
      if (painter == null) {
        throw const FormatException('Text cannot fit at the readable minimum font size.');
      }
      var output = text;
      for (final extra in painter.didExceedMaxLines ? const <String>[] : optionalParts) {
        final value = output.isEmpty ? extra : '$output, $extra';
        final candidate = layout(value);
        if (value.runes.length <= 400 && fits(candidate)) {
          painter?.dispose();
          painter = candidate;
          output = value;
        } else {
          candidate.dispose();
        }
      }
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.scale(scale);
      painter!.paint(canvas, const ui.Offset(0, 0));
      final picture = recorder.endRecording();
      final image = await picture.toImage(pxW, pxH);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) {
          throw const FormatException('Indic text could not be rasterized');
        }
        return data.buffer.asUint8List();
      } finally {
        image.dispose();
        picture.dispose();
      }
    } finally {
      painter?.dispose();
    }
  }
}
