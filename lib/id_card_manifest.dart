/// Coordinates are design units. Print dimensions are millimetres, independent
/// of preview size. Unknown schema versions and overflowing regions fail closed.
class IdCardManifest {
  factory IdCardManifest.fromJson(Map<String, dynamic> data) {
    try {
      return IdCardManifest._parse(data);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Malformed ID manifest.');
    }
  }
  IdCardManifest._parse(Map<String, dynamic> data)
      : id = data['id'] as String,
        width = (data['canvasWidth'] as num).toDouble(),
        height = (data['canvasHeight'] as num).toDouble(),
        printWidth = (data['printWidthMm'] as num).toDouble(),
        printHeight = (data['printHeightMm'] as num).toDouble(),
        regions = [
          for (final r in data['regions'] as List)
            IdCardRegion.fromJson(Map<String, dynamic>.from(r as Map)),
        ] {
    if (data['version'] != 1 ||
        id.isEmpty ||
        [
          width,
          height,
          printWidth,
          printHeight,
        ].any((n) => !n.isFinite || n <= 0) ||
        width > 10000 ||
        height > 10000 ||
        printWidth > 150 ||
        printHeight > 150) {
      throw const FormatException('Invalid ID template dimensions/version.');
    }
    if ((width / height - printWidth / printHeight).abs() > 0.01) {
      throw const FormatException(
        'ID artwork and physical aspect ratio differ.',
      );
    }
    final keys = <String>{};
    for (final r in regions) {
      if (!keys.add('${r.side}:${r.key}') ||
          r.x + r.width > width ||
          r.y + r.height > height) {
        throw const FormatException(
          'Duplicate or overflowing ID template region.',
        );
      }
    }
    for (final r in regions) {
      if (r.allowOverlapWith.any(
        (key) =>
            key == r.key ||
            !regions.any((other) => other.side == r.side && other.key == key),
      )) {
        throw const FormatException("Invalid overlap exception reference.");
      }
    }
    for (var i = 0; i < regions.length; i++) {
      final r = regions[i];
      if (r.kind == 'qr' &&
          (r.width < 8 ||
              r.height < 8 ||
              (r.width < r.height ? r.width : r.height) * printWidth / width <
                  12)) {
        throw const FormatException('ID QR region is too small.');
      }
      if (r.kind == 'image' &&
          r.key == 'photo' &&
          (r.width * printWidth / width < 8 ||
              r.height * printHeight / height < 10)) {
        throw const FormatException(
            "ID portrait region is too small for a usable photo.");
      }
      for (final other in regions.skip(i + 1)) {
        final overlaps = r.side == other.side &&
            r.x < other.x + other.width &&
            other.x < r.x + r.width &&
            r.y < other.y + other.height &&
            other.y < r.y + r.height;
        if (overlaps &&
            !(r.allowOverlapWith.contains(other.key) &&
                other.allowOverlapWith.contains(r.key))) {
          throw FormatException(
            'Overlapping ID regions: ${r.key} / ${other.key}',
          );
        }
      }
    }
    if (!regions.any((r) => r.side == 'front')) {
      throw const FormatException('ID template must expose a front side.');
    }
  }
  final String id;
  bool get hasBack => regions.any((region) => region.side == 'back');

  final double width, height, printWidth, printHeight;
  final List<IdCardRegion> regions;
}

class IdCardRegion {
  // Stable manifest IDs; do not persist platform-dependent font names.
  static const fontFamilies = {
    'sans': 'VidyaIdCardSans',
    'noto-bengali': 'VidyaNotoBengali',
    'noto-devanagari': 'VidyaNotoDevanagari',
    'mono': 'VidyaCardMono',
    'arimo': 'VidyaCardArimo',
    'cascadia-code': 'VidyaCardCascadiaCode',
    'cascadia-code-semibold': 'VidyaCardCascadiaCode',
    'carlito': 'VidyaCardCarlito',
    'serif': 'VidyaCardSerif',
    'roboto': 'VidyaCardRoboto',
    'roboto-mono': 'VidyaCardRobotoMono',
    'open-sans': 'VidyaCardOpenSans',
    'poppins': 'VidyaCardPoppins',
    'montserrat': 'VidyaCardMontserrat',
    'lora': 'VidyaCardLora',
    'anton': 'VidyaCardAnton',
    'abril-fatface': 'VidyaCardAbrilFatface',
    'pacifico': 'VidyaCardPacifico',
    'lobster': 'VidyaCardLobster',
    'bungee': 'VidyaCardBungee',
    'oswald': 'VidyaCardOswald',
    'raleway': 'VidyaCardRaleway',
    'great-vibes': 'VidyaCardGreatVibes',
    'dancing-script': 'VidyaCardDancingScript',
    'black-ops-one': 'VidyaCardBlackOpsOne',
    'fredoka': 'VidyaCardFredoka',
    'amiri': 'VidyaCardAmiri',
    'libre-baskerville': 'VidyaCardLibreBaskerville',
    'lexend': 'VidyaCardLexend',
    'comfortaa': 'VidyaCardComfortaa',
    'exo-2': 'VidyaCardExo2',
    'playfair-display': 'VidyaCardPlayfairDisplay',
    'cinzel': 'VidyaCardCinzel',
    'teko': 'VidyaCardTeko',
    'yanone': 'VidyaCardYanone',
  };
  static const fontNames = {
    'sans': 'DejaVu Sans',
    'noto-bengali': 'Noto Sans Bengali',
    'noto-devanagari': 'Noto Sans Devanagari',
    'mono': 'Cousine',
    'arimo': 'Arimo',
    'cascadia-code': 'Cascadia Code',
    'cascadia-code-semibold': 'Cascadia Code SemiBold',
    'carlito': 'Carlito',
    'serif': 'Caladea',
    'roboto': 'Roboto',
    'roboto-mono': 'Roboto Mono',
    'open-sans': 'Open Sans',
    'poppins': 'Poppins',
    'montserrat': 'Montserrat',
    'lora': 'Lora',
    'anton': 'Anton',
    'abril-fatface': 'Abril Fatface',
    'pacifico': 'Pacifico',
    'lobster': 'Lobster',
    'bungee': 'Bungee',
    'oswald': 'Oswald',
    'raleway': 'Raleway',
    'great-vibes': 'Great Vibes',
    'dancing-script': 'Dancing Script',
    'black-ops-one': 'Black Ops One',
    'fredoka': 'Fredoka',
    'amiri': 'Amiri',
    'libre-baskerville': 'Libre Baskerville',
    'lexend': 'Lexend',
    'comfortaa': 'Comfortaa',
    'exo-2': 'Exo 2',
    'playfair-display': 'Playfair Display',
    'cinzel': 'Cinzel',
    'teko': 'Teko',
    'yanone': 'Yanone Kaffeesatz',
  };
  IdCardRegion.fromJson(Map<String, dynamic> data)
      : key = data['key'] as String,
        side = data['side'] as String,
        kind = data['kind'] as String,
        fit = data['fit']?.toString() ?? 'contain',
        shape = data['shape']?.toString() ?? 'rect',
        rotation = (data['rotation'] as int? ?? 0),
        align = data['align']?.toString() ?? 'left',
        label = data['label']?.toString() ?? '',
        textColor = data['textColor']?.toString() ?? '#000000',
        isRequired = data['required'] == true &&
            data['key'] != 'confirmedUniversalStudentUid',
        bold = data['bold']==true,
        fontFamily = data['fontFamily'] as String? ?? 'sans',
        italic = data['italic'] == true,
        underline = data['underline'] == true,
        textCase = data['textCase'] as String? ?? 'original',
        padding = (data['padding'] as num? ?? 0).toDouble(),
        x = (data['x'] as num).toDouble(),
        y = (data['y'] as num).toDouble(),
        width = (data['width'] as num).toDouble(),
        height = (data['height'] as num).toDouble(),
        fontSize = (data['fontSize'] as num? ?? 12).toDouble(),
        minFontSize = (data['minFontSize'] as num? ?? 8).toDouble(),
        wrap = data['wrap'] == true,
        maxLines = (data['maxLines'] as int? ?? 1),
        overflow = data['overflow']?.toString() ?? 'ellipsis',
        textFitWarningAccepted = data['textFitWarningAccepted'] == true,
        focusX = (data['focusX'] as num? ?? .5).toDouble(),
        focusY = (data['focusY'] as num? ?? .35).toDouble(),
        allowOverlapWith = List<String>.from(
          data['allowOverlapWith'] as List? ?? const [],
        ) {
    if (!{'original','upper','lower'}.contains(textCase) ||
        (textCase!='original' && (kind!='text'||!canChangeCase(key))) ||
        !fontFamilies.containsKey(fontFamily) || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(textColor) || !padding.isFinite || padding<0 || padding*2>=width || padding*2>=height || key.isEmpty ||
        !{'front', 'back'}.contains(side) ||
        !{'text', 'image', 'qr'}.contains(kind) ||
        !{'contain', 'cover'}.contains(fit) ||
        !{'rect', 'oval'}.contains(shape) ||
        (shape == 'oval' && kind != 'image') ||
        !{0, -90}.contains(rotation) ||
        (rotation != 0 && kind != 'text') ||
        !{'left', 'center', 'right'}.contains(align) ||
        [x, y, width, height, fontSize].any((n) => !n.isFinite) ||
        x < 0 ||
        y < 0 ||
        width <= 0 ||
        height <= 0 ||
        !minFontSize.isFinite ||
        minFontSize < 6 ||
        minFontSize > fontSize ||
        maxLines < 1 ||
        maxLines > 12 ||
        (!wrap && maxLines != 1) ||
        !{'ellipsis', 'error'}.contains(overflow) ||
        !focusX.isFinite ||
        !focusY.isFinite ||
        focusX < 0 ||
        focusX > 1 ||
        focusY < 0 ||
        focusY > 1 ||
        ({'logo', 'seal', 'signature'}.contains(key) && fit != 'contain') ||
        fontSize < 4 ||
        fontSize > 72) {
      throw const FormatException('Invalid ID region.');
    }
  }
  final String key, side, kind, fit, align, label, textColor, shape;
  final int rotation;
  double get contentWidth => (rotation == 0 ? width : height) - 2 * padding;
  double get contentHeight => (rotation == 0 ? height : width) - 2 * padding;
  final double x, y, width, height, fontSize, minFontSize, focusX, focusY;
  static double? variableFontWeight(Object? fontId, {bool bold = false}) {
    if (fontId != 'cascadia-code-semibold') return null;
    return bold ? 700.0 : 600.0;
  }

  final String fontFamily, textCase;
  static bool canChangeCase(Object? key) => key!='confirmedUniversalStudentUid' && key!='employeeId';
  static String applyTextCase(String value,Object? mode,Object? key) {
    if(!canChangeCase(key))return value;
    if(mode=='upper')return value.toUpperCase();
    if(mode=='lower')return value.toLowerCase();
    return value;
  }
  final bool wrap, isRequired, bold, italic, underline;
  final double padding;
  final int maxLines;
  final String overflow;
  final bool textFitWarningAccepted;
  final List<String> allowOverlapWith;
}
