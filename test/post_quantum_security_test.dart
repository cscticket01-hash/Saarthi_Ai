import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import '../lib/shared/post_quantum_security.dart';
import '../lib/shared/school_text_data.dart';

void main() {
  test('PostQuantumSecurity seals and opens AES-256-GCM envelopes with AAD binding', () async {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final aad = utf8.encode('school:vs-test');
    final plain = utf8.encode('sensitive-sync-payload');

    final sealed = await PostQuantumSecurity.sealBytes(
      keyBytes: key,
      plaintext: plain,
      aad: aad,
    );
    final opened = await PostQuantumSecurity.openBytes(
      keyBytes: key,
      envelopeJson: sealed,
      aad: aad,
    );

    expect(utf8.decode(opened), 'sensitive-sync-payload');
    expect(PostQuantumSecurity.sha512Hex(plain).length, 128);
    expect(PostQuantumSecurity.hmacSha512Hex(key, plain).length, 128);

    await expectLater(
      PostQuantumSecurity.openBytes(
        keyBytes: key,
        envelopeJson: sealed,
        aad: utf8.encode('school:other'),
      ),
      throwsA(anything),
    );
  });

  test('schoolMediaFields includes coverUrl, coverBase64, and schoolCoverUrl', () {
    final cleaned = schoolTextData({
      'schoolName': 'Test School',
      'coverUrl': 'https://drive.google.com/file/d/abc/view',
      'coverBase64': 'data:image/png;base64,AAAA',
      'schoolCoverUrl': 'https://drive.google.com/file/d/abc/view',
    });
    expect(cleaned, {'schoolName': 'Test School'});
  });
}
