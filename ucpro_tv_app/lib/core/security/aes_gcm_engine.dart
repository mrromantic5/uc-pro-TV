import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../platform/native_security_channel.dart';

/// Exception thrown when AES-256-GCM authentication fails (tampered/forged data or wrong app key).
class VaultAuthenticationException implements Exception {
  final String message;
  const VaultAuthenticationException([this.message = 'Vault integrity verification failed']);

  @override
  String toString() => 'VaultAuthenticationException: $message';
}

/// Dual-engine NIST SP 800-38D AES-256-GCM & RFC 5869 HKDF-SHA256.
///
/// - On Android & iOS runtime: invokes hardware-accelerated `javax.crypto` (BoringSSL/Conscrypt)
///   or Apple `CryptoKit` via [NativeSecurityChannel] on native background threads (0ms UI jank).
/// - In unit tests / non-mobile hosts (or when [forceSoftware] is true): executes a bit-exact
///   FIPS-197 AES-256 + NIST SP 800-38D GCM implementation in Dart.
class AesGcmEngine {
  AesGcmEngine._();

  static final Random _secureRandom = Random.secure();

  /// Generates [length] cryptographically secure random bytes.
  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  /// Constant-time equality comparison to prevent timing side channels.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// RFC 5869 HKDF-SHA256 key derivation returning [length] bytes (up to 255 * 32).
  static Uint8List hkdfSha256({
    required Uint8List ikm,
    required Uint8List salt,
    required Uint8List info,
    int length = 32,
  }) {
    final actualSalt = salt.isEmpty ? Uint8List(32) : salt;
    final prk = Uint8List.fromList(Hmac(sha256, actualSalt).convert(ikm).bytes);

    final out = Uint8List(length);
    var offset = 0;
    var counter = 1;
    var prev = Uint8List(0);
    while (offset < length) {
      final input = Uint8List(prev.length + info.length + 1);
      input.setRange(0, prev.length, prev);
      input.setRange(prev.length, prev.length + info.length, info);
      input[input.length - 1] = counter;
      prev = Uint8List.fromList(Hmac(sha256, prk).convert(input).bytes);
      final take = (length - offset) < prev.length ? (length - offset) : prev.length;
      out.setRange(offset, offset + take, prev);
      offset += take;
      counter++;
    }
    return out;
  }

  /// Encrypts [plaintext] using AES-256-GCM (32-byte key, 12-byte nonce).
  /// Returns `ciphertext || 16-byte authentication tag`.
  static Future<Uint8List> encrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List plaintext,
    Uint8List? aad,
    bool forceSoftware = false,
  }) async {
    _validateKeyAndNonce(key, nonce);
    if (!forceSoftware) {
      final native = await NativeSecurityChannel.aesGcmEncrypt(
        key: key,
        nonce: nonce,
        data: plaintext,
        aad: aad,
      );
      if (native != null) return native;
    }
    return encryptSync(key: key, nonce: nonce, plaintext: plaintext, aad: aad);
  }

  /// Decrypts [ciphertextWithTag] (`ciphertext || 16-byte tag`) using AES-256-GCM.
  /// Throws [VaultAuthenticationException] if authentication fails.
  static Future<Uint8List> decrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertextWithTag,
    Uint8List? aad,
    bool forceSoftware = false,
  }) async {
    _validateKeyAndNonce(key, nonce);
    if (ciphertextWithTag.length < 16) {
      throw const VaultAuthenticationException('Ciphertext shorter than 16-byte GCM tag');
    }
    if (!forceSoftware) {
      try {
        final native = await NativeSecurityChannel.aesGcmDecrypt(
          key: key,
          nonce: nonce,
          ciphertextWithTag: ciphertextWithTag,
          aad: aad,
        );
        if (native != null) return native;
      } on PlatformException catch (e) {
        throw VaultAuthenticationException(e.message ?? 'Hardware AES-GCM authentication failed');
      }
    }
    return decryptSync(
      key: key,
      nonce: nonce,
      ciphertextWithTag: ciphertextWithTag,
      aad: aad,
    );
  }

  /// Synchronous pure-Dart NIST SP 800-38D AES-256-GCM encryption.
  static Uint8List encryptSync({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List plaintext,
    Uint8List? aad,
  }) {
    _validateKeyAndNonce(key, nonce);
    final roundKeys = _expandKey256(key);

    // H = E_K(0^128)
    final h = Uint8List(16);
    _aesEncryptBlock(h, 0, roundKeys);

    // J0 = IV || 0x00000001
    final j0 = Uint8List(16);
    j0.setRange(0, 12, nonce);
    j0[15] = 1;

    // Encrypt plaintext with GCTR starting at inc32(J0)
    final counter = Uint8List.fromList(j0);
    _inc32(counter);
    final out = Uint8List(plaintext.length + 16);
    _gctr(roundKeys, counter, plaintext, out, 0);

    // Compute GHASH(H, AAD, C)
    final ciphertextView = Uint8List.sublistView(out, 0, plaintext.length);
    final s = _ghash(h, aad ?? Uint8List(0), ciphertextView);

    // Tag = S XOR E_K(J0)
    final mask = Uint8List.fromList(j0);
    _aesEncryptBlock(mask, 0, roundKeys);
    final tagOffset = plaintext.length;
    for (var i = 0; i < 16; i++) {
      out[tagOffset + i] = s[i] ^ mask[i];
    }
    return out;
  }

  /// Synchronous pure-Dart NIST SP 800-38D AES-256-GCM authenticated decryption.
  static Uint8List decryptSync({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertextWithTag,
    Uint8List? aad,
  }) {
    _validateKeyAndNonce(key, nonce);
    if (ciphertextWithTag.length < 16) {
      throw const VaultAuthenticationException('Ciphertext shorter than 16-byte GCM tag');
    }
    final ctLen = ciphertextWithTag.length - 16;
    final ciphertext = Uint8List.sublistView(ciphertextWithTag, 0, ctLen);
    final providedTag = Uint8List.sublistView(ciphertextWithTag, ctLen);

    final roundKeys = _expandKey256(key);

    final h = Uint8List(16);
    _aesEncryptBlock(h, 0, roundKeys);

    final j0 = Uint8List(16);
    j0.setRange(0, 12, nonce);
    j0[15] = 1;

    // Verify tag BEFORE releasing plaintext
    final s = _ghash(h, aad ?? Uint8List(0), ciphertext);
    final expectedTag = Uint8List.fromList(j0);
    _aesEncryptBlock(expectedTag, 0, roundKeys);
    for (var i = 0; i < 16; i++) {
      expectedTag[i] ^= s[i];
    }

    if (!constantTimeEquals(expectedTag, providedTag)) {
      throw const VaultAuthenticationException('GCM authentication tag mismatch');
    }

    final counter = Uint8List.fromList(j0);
    _inc32(counter);
    final plaintext = Uint8List(ctLen);
    _gctr(roundKeys, counter, ciphertext, plaintext, 0);
    return plaintext;
  }

  static void _validateKeyAndNonce(Uint8List key, Uint8List nonce) {
    if (key.length != 32) {
      throw ArgumentError.value(key.length, 'key.length', 'AES-256 requires a 32-byte key');
    }
    if (nonce.length != 12) {
      throw ArgumentError.value(nonce.length, 'nonce.length', 'AES-GCM requires a 12-byte nonce');
    }
  }

  static void _inc32(Uint8List block) {
    var carry = 1;
    for (var i = 15; i >= 12 && carry > 0; i--) {
      final sum = block[i] + carry;
      block[i] = sum & 0xFF;
      carry = sum >> 8;
    }
  }

  static void _gctr(
    Uint32List roundKeys,
    Uint8List counter,
    Uint8List input,
    Uint8List output,
    int outOffset,
  ) {
    final keystream = Uint8List(16);
    var pos = 0;
    final len = input.length;
    while (pos < len) {
      keystream.setRange(0, 16, counter);
      _aesEncryptBlock(keystream, 0, roundKeys);
      _inc32(counter);
      final blockLen = (len - pos) < 16 ? (len - pos) : 16;
      for (var i = 0; i < blockLen; i++) {
        output[outOffset + pos + i] = input[pos + i] ^ keystream[i];
      }
      pos += blockLen;
    }
  }

  /// Computes GHASH(H, AAD, C) using a 4-bit Shoup lookup table for fast GF(2^128) multiplication.
  static Uint8List _ghash(Uint8List h, Uint8List aad, Uint8List ciphertext) {
    final bd = ByteData.sublistView(h);
    final hWords = Uint32List(4);
    for (var i = 0; i < 4; i++) {
      hWords[i] = bd.getUint32(i * 4, Endian.big);
    }

    final table = List<Uint32List>.generate(16, (_) => Uint32List(4));
    // table[8] = H (MSB of 4-bit nibble represents x^0)
    table[8].setAll(0, hWords);
    for (var bit = 4; bit >= 1; bit >>= 1) {
      _gfRightShift1(table[bit << 1], table[bit]);
    }
    for (var i = 2; i < 16; i <<= 1) {
      for (var j = 1; j < i; j++) {
        final dst = table[i + j];
        final a = table[i];
        final b = table[j];
        dst[0] = a[0] ^ b[0];
        dst[1] = a[1] ^ b[1];
        dst[2] = a[2] ^ b[2];
        dst[3] = a[3] ^ b[3];
      }
    }

    final y = Uint32List(4);

    void absorb(Uint8List data) {
      var pos = 0;
      final len = data.length;
      while (pos + 16 <= len) {
        y[0] ^= (data[pos] << 24) | (data[pos + 1] << 16) | (data[pos + 2] << 8) | data[pos + 3];
        y[1] ^= (data[pos + 4] << 24) | (data[pos + 5] << 16) | (data[pos + 6] << 8) | data[pos + 7];
        y[2] ^= (data[pos + 8] << 24) | (data[pos + 9] << 16) | (data[pos + 10] << 8) | data[pos + 11];
        y[3] ^= (data[pos + 12] << 24) | (data[pos + 13] << 16) | (data[pos + 14] << 8) | data[pos + 15];
        _ghashMultiply4Bit(y, table);
        pos += 16;
      }
      if (pos < len) {
        final rem = Uint8List(16);
        rem.setRange(0, len - pos, data, pos);
        y[0] ^= (rem[0] << 24) | (rem[1] << 16) | (rem[2] << 8) | rem[3];
        y[1] ^= (rem[4] << 24) | (rem[5] << 16) | (rem[6] << 8) | rem[7];
        y[2] ^= (rem[8] << 24) | (rem[9] << 16) | (rem[10] << 8) | rem[11];
        y[3] ^= (rem[12] << 24) | (rem[13] << 16) | (rem[14] << 8) | rem[15];
        _ghashMultiply4Bit(y, table);
      }
    }

    absorb(aad);
    absorb(ciphertext);

    // Final length block: 64-bit big-endian bit lengths of AAD and ciphertext
    final aadBits = aad.length * 8;
    final ctBits = ciphertext.length * 8;
    y[0] ^= (aadBits ~/ 0x100000000) & 0xFFFFFFFF;
    y[1] ^= aadBits & 0xFFFFFFFF;
    y[2] ^= (ctBits ~/ 0x100000000) & 0xFFFFFFFF;
    y[3] ^= ctBits & 0xFFFFFFFF;
    _ghashMultiply4Bit(y, table);

    final out = Uint8List(16);
    final outBd = ByteData.sublistView(out);
    outBd.setUint32(0, y[0], Endian.big);
    outBd.setUint32(4, y[1], Endian.big);
    outBd.setUint32(8, y[2], Endian.big);
    outBd.setUint32(12, y[3], Endian.big);
    return out;
  }

  /// Reduction lookup for 4-bit shift in GF(2^128) (polynomial x^128 + x^7 + x^2 + x + 1).
  static const List<int> _red4 = <int>[
    0x00000000, 0x1C200000, 0x38400000, 0x24600000,
    0x70800000, 0x6CA00000, 0x48C00000, 0x54E00000,
    0xE1000000, 0xFD200000, 0xD9400000, 0xC5600000,
    0x91800000, 0x8DA00000, 0xA9C00000, 0xB5E00000,
  ];

  static void _gfRightShift1(Uint32List src, Uint32List dst) {
    final lsb = src[3] & 1;
    dst[3] = ((src[3] >>> 1) | ((src[2] & 1) << 31)) & 0xFFFFFFFF;
    dst[2] = ((src[2] >>> 1) | ((src[1] & 1) << 31)) & 0xFFFFFFFF;
    dst[1] = ((src[1] >>> 1) | ((src[0] & 1) << 31)) & 0xFFFFFFFF;
    dst[0] = (src[0] >>> 1) ^ (lsb != 0 ? 0xE1000000 : 0);
  }

  static void _ghashMultiply4Bit(Uint32List y, List<Uint32List> table) {
    var z0 = 0;
    var z1 = 0;
    var z2 = 0;
    var z3 = 0;

    for (var wordIdx = 3; wordIdx >= 0; wordIdx--) {
      var w = y[wordIdx];
      for (var nib = 0; nib < 8; nib++) {
        final idx = w & 0xF;
        w >>>= 4;
        final t = table[idx];
        z0 ^= t[0];
        z1 ^= t[1];
        z2 ^= t[2];
        z3 ^= t[3];

        if (wordIdx > 0 || nib < 7) {
          final rem = z3 & 0xF;
          z3 = ((z3 >>> 4) | ((z2 & 0xF) << 28)) & 0xFFFFFFFF;
          z2 = ((z2 >>> 4) | ((z1 & 0xF) << 28)) & 0xFFFFFFFF;
          z1 = ((z1 >>> 4) | ((z0 & 0xF) << 28)) & 0xFFFFFFFF;
          z0 = ((z0 >>> 4) ^ _red4[rem]) & 0xFFFFFFFF;
        }
      }
    }
    y[0] = z0;
    y[1] = z1;
    y[2] = z2;
    y[3] = z3;
  }

  // =========================================================================
  // FIPS-197 AES-256 Block Cipher (Encryption only — required by GCM)
  // =========================================================================

  static const List<int> _sbox = <int>[
    0x63, 0x7C, 0x77, 0x7B, 0xF2, 0x6B, 0x6F, 0xC5, 0x30, 0x01, 0x67, 0x2B, 0xFE, 0xD7, 0xAB, 0x76,
    0xCA, 0x82, 0xC9, 0x7D, 0xFA, 0x59, 0x47, 0xF0, 0xAD, 0xD4, 0xA2, 0xAF, 0x9C, 0xA4, 0x72, 0xC0,
    0xB7, 0xFD, 0x93, 0x26, 0x36, 0x3F, 0xF7, 0xCC, 0x34, 0xA5, 0xE5, 0xF1, 0x71, 0xD8, 0x31, 0x15,
    0x04, 0xC7, 0x23, 0xC3, 0x18, 0x96, 0x05, 0x9A, 0x07, 0x12, 0x80, 0xE2, 0xEB, 0x27, 0xB2, 0x75,
    0x09, 0x83, 0x2C, 0x1A, 0x1B, 0x6E, 0x5A, 0xA0, 0x52, 0x3B, 0xD6, 0xB3, 0x29, 0xE3, 0x2F, 0x84,
    0x53, 0xD1, 0x00, 0xED, 0x20, 0xFC, 0xB1, 0x5B, 0x6A, 0xCB, 0xBE, 0x39, 0x4A, 0x4C, 0x58, 0xCF,
    0xD0, 0xEF, 0xAA, 0xFB, 0x43, 0x4D, 0x33, 0x85, 0x45, 0xF9, 0x02, 0x7F, 0x50, 0x3C, 0x9F, 0xA8,
    0x51, 0xA3, 0x40, 0x8F, 0x92, 0x9D, 0x38, 0xF5, 0xBC, 0xB6, 0xDA, 0x21, 0x10, 0xFF, 0xF3, 0xD2,
    0xCD, 0x0C, 0x13, 0xEC, 0x5F, 0x97, 0x44, 0x17, 0xC4, 0xA7, 0x7E, 0x3D, 0x64, 0x5D, 0x19, 0x73,
    0x60, 0x81, 0x4F, 0xDC, 0x22, 0x2A, 0x90, 0x88, 0x46, 0xEE, 0xB8, 0x14, 0xDE, 0x5E, 0x0B, 0xDB,
    0xE0, 0x32, 0x3A, 0x0A, 0x49, 0x06, 0x24, 0x5C, 0xC2, 0xD3, 0xAC, 0x62, 0x91, 0x95, 0xE4, 0x79,
    0xE7, 0xC8, 0x37, 0x6D, 0x8D, 0xD5, 0x4E, 0xA9, 0x6C, 0x56, 0xF4, 0xEA, 0x65, 0x7A, 0xAE, 0x08,
    0xBA, 0x78, 0x25, 0x2E, 0x1C, 0xA6, 0xB4, 0xC6, 0xE8, 0xDD, 0x74, 0x1F, 0x4B, 0xBD, 0x8B, 0x8A,
    0x70, 0x3E, 0xB5, 0x66, 0x48, 0x03, 0xF6, 0x0E, 0x61, 0x35, 0x57, 0xB9, 0x86, 0xC1, 0x1D, 0x9E,
    0xE1, 0xF8, 0x98, 0x11, 0x69, 0xD9, 0x8E, 0x94, 0x9B, 0x1E, 0x87, 0xE9, 0xCE, 0x55, 0x28, 0xDF,
    0x8C, 0xA1, 0x89, 0x0D, 0xBF, 0xE6, 0x42, 0x68, 0x41, 0x99, 0x2D, 0x0F, 0xB0, 0x54, 0xBB, 0x16,
  ];

  static const List<int> _rcon = <int>[
    0x00000000, 0x01000000, 0x02000000, 0x04000000,
    0x08000000, 0x10000000, 0x20000000, 0x40000000,
  ];

  static int _subWord(int w) {
    return (_sbox[(w >>> 24) & 0xFF] << 24) |
        (_sbox[(w >>> 16) & 0xFF] << 16) |
        (_sbox[(w >>> 8) & 0xFF] << 8) |
        _sbox[w & 0xFF];
  }

  static Uint32List _expandKey256(Uint8List key) {
    final w = Uint32List(60);
    for (var i = 0; i < 8; i++) {
      final o = i * 4;
      w[i] = (key[o] << 24) | (key[o + 1] << 16) | (key[o + 2] << 8) | key[o + 3];
    }
    for (var i = 8; i < 60; i++) {
      var temp = w[i - 1];
      if (i % 8 == 0) {
        final rot = ((temp << 8) | (temp >>> 24)) & 0xFFFFFFFF;
        temp = _subWord(rot) ^ _rcon[i ~/ 8];
      } else if (i % 8 == 4) {
        temp = _subWord(temp);
      }
      w[i] = (w[i - 8] ^ temp) & 0xFFFFFFFF;
    }
    return w;
  }

  static int _xtime(int a) => ((a << 1) ^ ((a & 0x80) != 0 ? 0x1B : 0)) & 0xFF;

  static void _aesEncryptBlock(Uint8List block, int offset, Uint32List rk) {
    var s0 = ((block[offset] << 24) | (block[offset + 1] << 16) | (block[offset + 2] << 8) | block[offset + 3]) ^ rk[0];
    var s1 = ((block[offset + 4] << 24) | (block[offset + 5] << 16) | (block[offset + 6] << 8) | block[offset + 7]) ^ rk[1];
    var s2 = ((block[offset + 8] << 24) | (block[offset + 9] << 16) | (block[offset + 10] << 8) | block[offset + 11]) ^ rk[2];
    var s3 = ((block[offset + 12] << 24) | (block[offset + 13] << 16) | (block[offset + 14] << 8) | block[offset + 15]) ^ rk[3];

    for (var r = 1; r <= 14; r++) {
      // SubBytes + ShiftRows
      final b0 = _sbox[(s0 >>> 24) & 0xFF];
      final b1 = _sbox[(s1 >>> 16) & 0xFF];
      final b2 = _sbox[(s2 >>> 8) & 0xFF];
      final b3 = _sbox[s3 & 0xFF];

      final b4 = _sbox[(s1 >>> 24) & 0xFF];
      final b5 = _sbox[(s2 >>> 16) & 0xFF];
      final b6 = _sbox[(s3 >>> 8) & 0xFF];
      final b7 = _sbox[s0 & 0xFF];

      final b8 = _sbox[(s2 >>> 24) & 0xFF];
      final b9 = _sbox[(s3 >>> 16) & 0xFF];
      final b10 = _sbox[(s0 >>> 8) & 0xFF];
      final b11 = _sbox[s1 & 0xFF];

      final b12 = _sbox[(s3 >>> 24) & 0xFF];
      final b13 = _sbox[(s0 >>> 16) & 0xFF];
      final b14 = _sbox[(s1 >>> 8) & 0xFF];
      final b15 = _sbox[s2 & 0xFF];

      final kOff = r * 4;
      if (r < 14) {
        s0 = _mixCol(b0, b1, b2, b3) ^ rk[kOff];
        s1 = _mixCol(b4, b5, b6, b7) ^ rk[kOff + 1];
        s2 = _mixCol(b8, b9, b10, b11) ^ rk[kOff + 2];
        s3 = _mixCol(b12, b13, b14, b15) ^ rk[kOff + 3];
      } else {
        s0 = ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3) ^ rk[kOff];
        s1 = ((b4 << 24) | (b5 << 16) | (b6 << 8) | b7) ^ rk[kOff + 1];
        s2 = ((b8 << 24) | (b9 << 16) | (b10 << 8) | b11) ^ rk[kOff + 2];
        s3 = ((b12 << 24) | (b13 << 16) | (b14 << 8) | b15) ^ rk[kOff + 3];
      }
    }

    block[offset] = (s0 >>> 24) & 0xFF;
    block[offset + 1] = (s0 >>> 16) & 0xFF;
    block[offset + 2] = (s0 >>> 8) & 0xFF;
    block[offset + 3] = s0 & 0xFF;
    block[offset + 4] = (s1 >>> 24) & 0xFF;
    block[offset + 5] = (s1 >>> 16) & 0xFF;
    block[offset + 6] = (s1 >>> 8) & 0xFF;
    block[offset + 7] = s1 & 0xFF;
    block[offset + 8] = (s2 >>> 24) & 0xFF;
    block[offset + 9] = (s2 >>> 16) & 0xFF;
    block[offset + 10] = (s2 >>> 8) & 0xFF;
    block[offset + 11] = s2 & 0xFF;
    block[offset + 12] = (s3 >>> 24) & 0xFF;
    block[offset + 13] = (s3 >>> 16) & 0xFF;
    block[offset + 14] = (s3 >>> 8) & 0xFF;
    block[offset + 15] = s3 & 0xFF;
  }

  static int _mixCol(int a0, int a1, int a2, int a3) {
    final t = a0 ^ a1 ^ a2 ^ a3;
    final r0 = a0 ^ t ^ _xtime(a0 ^ a1);
    final r1 = a1 ^ t ^ _xtime(a1 ^ a2);
    final r2 = a2 ^ t ^ _xtime(a2 ^ a3);
    final r3 = a3 ^ t ^ _xtime(a3 ^ a0);
    return (r0 << 24) | (r1 << 16) | (r2 << 8) | r3;
  }
}
