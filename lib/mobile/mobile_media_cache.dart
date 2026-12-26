import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

/// Disk + in-memory cache for Android school media (person photo, school logo,
/// and school cover photo) so page switches and restarts render immediately
/// without flicker or repeated network fetches.
class MobileMediaCache {
  MobileMediaCache._();
  static final MobileMediaCache instance = MobileMediaCache._();

  @visibleForTesting
  static Future<Directory> Function()? debugDirectoryOverride;

  final Map<String, Uint8List> _bytes = {};
  final Map<String, String> _revisions = {};
  final Map<String, MemoryImage> _images = {};

  static String scopedKey({
    required String schoolId,
    required String kind,
    String personId = '',
  }) {
    final raw = '$schoolId|$kind|$personId';
    return sha256.convert(utf8.encode(raw)).toString();
  }

  Future<Directory?> _dir() async {
    if (kIsWeb) return null;
    try {
      final base = debugDirectoryOverride != null
          ? await debugDirectoryOverride!()
          : await getApplicationSupportDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}vs_media_cache');
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    } catch (_) {
      return null;
    }
  }

  Uint8List? peekMemory(String key) => _bytes[key];

  MemoryImage? memoryImage(String key, Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty) return null;
    final existing = _images[key];
    if (existing != null && identical(_bytes[key], bytes)) {
      return existing;
    }
    _bytes[key] = bytes;
    final img = MemoryImage(bytes);
    _images[key] = img;
    return img;
  }

  Future<Uint8List?> read(String key, {String? expectedRevision}) async {
    final mem = _bytes[key];
    if (mem != null && mem.isNotEmpty) {
      if (expectedRevision == null ||
          expectedRevision.isEmpty ||
          _revisions[key] == expectedRevision) {
        return mem;
      }
    }
    final dir = await _dir();
    if (dir == null) return mem;
    try {
      final binFile = File('${dir.path}${Platform.pathSeparator}$key.bin');
      if (!await binFile.exists()) return null;
      final revFile = File('${dir.path}${Platform.pathSeparator}$key.rev');
      final savedRev =
          await revFile.exists() ? (await revFile.readAsString()).trim() : '';
      if (expectedRevision != null &&
          expectedRevision.isNotEmpty &&
          savedRev.isNotEmpty &&
          savedRev != expectedRevision) {
        return null;
      }
      final loaded = await binFile.readAsBytes();
      if (loaded.isEmpty) return null;
      _bytes[key] = loaded;
      _revisions[key] = savedRev;
      _images.putIfAbsent(key, () => MemoryImage(loaded));
      return loaded;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(
    String key,
    Uint8List bytes, {
    String revision = '',
  }) async {
    if (bytes.isEmpty) return;
    final prev = _bytes[key];
    final sameBytes = prev != null &&
        prev.length == bytes.length &&
        listEquals(prev, bytes);
    if (!sameBytes) {
      _bytes[key] = bytes;
      _images[key] = MemoryImage(bytes);
    }
    if (revision.isNotEmpty) {
      _revisions[key] = revision;
    }
    final dir = await _dir();
    if (dir == null) return;
    try {
      final binFile = File('${dir.path}${Platform.pathSeparator}$key.bin');
      await binFile.writeAsBytes(bytes, flush: true);
      if (revision.isNotEmpty) {
        final revFile = File('${dir.path}${Platform.pathSeparator}$key.rev');
        await revFile.writeAsString(revision, flush: true);
      }
    } catch (_) {}
  }
}
