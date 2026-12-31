import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:cryptography/cryptography.dart';

/// Post-quantum resistant local cryptographic helpers.
///
/// Uses 256-bit symmetric encryption (AES-256-GCM) and 512-bit hashing
/// (SHA-512 / HMAC-SHA512) to retain >=128-bit / 256-bit security margins
/// against Grover's algorithm without breaking existing session formats.
class PostQuantumSecurity {
  PostQuantumSecurity._();

  static final AesGcm _aes256Gcm = AesGcm.with256bits();

  /// Returns a 512-bit SHA-512 hex digest for quantum-resistant integrity checks.
  static String sha512Hex(List<int> bytes) => crypto_hash.sha512.convert(bytes).toString();

  /// Computes an HMAC-SHA512 tag over [payload] using a 256-bit+ [key].
  static String hmacSha512Hex(List<int> key, List<int> payload) {
    return crypto_hash.Hmac(crypto_hash.sha512, key).convert(payload).toString();
  }

  /// Encrypts [plaintext] with AES-256-GCM using a 32-byte [keyBytes] and
  /// optional [aad] context binding, returning a compact JSON envelope.
  static Future<String> sealBytes({
    required Uint8List keyBytes,
    required List<int> plaintext,
    List<int> aad = const [],
  }) async {
    if (keyBytes.length != 32) {
      throw ArgumentError.value(keyBytes.length, 'keyBytes', 'Must be 32 bytes for AES-256-GCM');
    }
    final nonce = _aes256Gcm.newNonce();
    final secretBox = await _aes256Gcm.encrypt(
      plaintext,
      secretKey: SecretKey(keyBytes),
      nonce: nonce,
      aad: aad,
    );
    return jsonEncode({
      'v': 1,
      'alg': 'AES-256-GCM+SHA-512',
      'n': base64Encode(secretBox.nonce),
      'c': base64Encode(secretBox.cipherText),
      'm': base64Encode(secretBox.mac.bytes),
    });
  }

  /// Decrypts and verifies an envelope created by [sealBytes].
  static Future<Uint8List> openBytes({
    required Uint8List keyBytes,
    required String envelopeJson,
    List<int> aad = const [],
  }) async {
    if (keyBytes.length != 32) {
      throw ArgumentError.value(keyBytes.length, 'keyBytes', 'Must be 32 bytes for AES-256-GCM');
    }
    final decoded = jsonDecode(envelopeJson);
    if (decoded is! Map || decoded['v'] != 1) {
      throw const FormatException('Unsupported security envelope');
    }
    final box = SecretBox(
      base64Decode(decoded['c'].toString()),
      nonce: base64Decode(decoded['n'].toString()),
      mac: Mac(base64Decode(decoded['m'].toString())),
    );
    final clear = await _aes256Gcm.decrypt(
      box,
      secretKey: SecretKey(keyBytes),
      aad: aad,
    );
    return Uint8List.fromList(clear);
  }
}
