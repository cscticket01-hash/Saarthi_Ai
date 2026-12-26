import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import '../lib/mobile/mobile_media_cache.dart';

void main() {
  test('MobileMediaCache persists photo, logo, and cover with revision checks',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('vs_media_cache_test');
    addTearDown(() async {
      MobileMediaCache.debugDirectoryOverride = null;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
    MobileMediaCache.debugDirectoryOverride = () async => tempDir;

    final cache = MobileMediaCache.instance;
    final photoKey = MobileMediaCache.scopedKey(
      schoolId: 'vs-school-1',
      kind: 'photo',
      personId: 'T-101',
    );
    final logoKey = MobileMediaCache.scopedKey(
      schoolId: 'vs-school-1',
      kind: 'logo',
    );
    final coverKey = MobileMediaCache.scopedKey(
      schoolId: 'vs-school-1',
      kind: 'cover',
    );

    final photoBytes = Uint8List.fromList([1, 2, 3, 4]);
    final logoBytes = Uint8List.fromList([5, 6, 7, 8]);
    final coverBytes = Uint8List.fromList([9, 10, 11, 12]);

    await cache.write(photoKey, photoBytes, revision: 'v1');
    await cache.write(logoKey, logoBytes, revision: 'logo-v1');
    await cache.write(coverKey, coverBytes, revision: 'cover-v1');

    expect(await cache.read(photoKey, expectedRevision: 'v1'), photoBytes);
    expect(await cache.read(logoKey, expectedRevision: 'logo-v1'), logoBytes);
    expect(await cache.read(coverKey, expectedRevision: 'cover-v1'), coverBytes);

    // Revision mismatch invalidates stale cache cleanly.
    expect(await cache.read(coverKey, expectedRevision: 'cover-v2'), isNull);

    // MemoryImage instance stays identical for unchanged bytes (zero flicker).
    final img1 = cache.memoryImage(coverKey, coverBytes);
    final img2 = cache.memoryImage(coverKey, coverBytes);
    expect(identical(img1, img2), isTrue);
  });
}
