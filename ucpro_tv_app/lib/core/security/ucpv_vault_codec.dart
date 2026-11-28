import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../config/app_config.dart';
import 'aes_gcm_engine.dart';

/// Metadata sealed inside every encrypted `.ucpv` video container.
/// Encrypted with AES-256-GCM so inspecting the file outside UCPRO TV leaks zero info.
class UcpvMetadata {
  final String id;
  final String title;
  final String subtitle;
  final String quality;
  final String mimeType;
  final String posterUrl;
  final int durationMs;
  final DateTime createdAt;

  const UcpvMetadata({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.quality = 'HD',
    this.mimeType = 'video/mp4',
    this.posterUrl = '',
    this.durationMs = 0,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'quality': quality,
        'mimeType': mimeType,
        'posterUrl': posterUrl,
        'durationMs': durationMs,
        'createdAt': createdAt.toUtc().toIso8601String(),
      };

  factory UcpvMetadata.fromJson(Map<String, dynamic> json) {
    return UcpvMetadata(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Untitled Video',
      subtitle: (json['subtitle'] as String?) ?? '',
      quality: (json['quality'] as String?) ?? 'HD',
      mimeType: (json['mimeType'] as String?) ?? 'video/mp4',
      posterUrl: (json['posterUrl'] as String?) ?? '',
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ?? DateTime.now().toUtc(),
    );
  }
}

/// Decrypted header descriptor for O(1) random-access range decryption of a `.ucpv` file.
class UcpvHeader {
  final int chunkSize;
  final int plaintextLength;
  final Uint8List salt;
  final Uint8List noncePrefix;
  final Uint8List contentKey;
  final UcpvMetadata metadata;
  final int dataOffset;

  const UcpvHeader({
    required this.chunkSize,
    required this.plaintextLength,
    required this.salt,
    required this.noncePrefix,
    required this.contentKey,
    required this.metadata,
    required this.dataOffset,
  });

  int get encryptedChunkStride => chunkSize + AppConfig.vaultGcmTagSize;

  int get totalChunks => plaintextLength == 0 ? 0 : (plaintextLength + chunkSize - 1) ~/ chunkSize;

  /// Exact expected `.ucpv` file byte length for integrity verification.
  int get expectedFileSize =>
      dataOffset + plaintextLength + (totalChunks * AppConfig.vaultGcmTagSize);
}

/// App-only `.ucpv` v1 encrypted video container codec.
///
/// Binary layout:
/// ```
/// [0..3]    Magic "UCPV"
/// [4]       Version = 0x01
/// [5]       Flags   = 0x01 (AES-256-GCM chunked)
/// [6..9]    uint32 BE chunkSize (65536)
/// [10..17]  uint64 BE plaintextLength
/// [18..49]  32-byte random salt
/// [50..61]  12-byte random noncePrefix
/// [62..109] 48-byte AES-256-GCM wrapped contentKey (32-byte key + 16-byte tag, AAD = bytes 0..61)
/// [110..113] uint32 BE metaCipherLen (including 16-byte tag)
/// [114 .. 114+metaCipherLen-1] AES-256-GCM encrypted metadata JSON
/// [dataOffset .. EOF] Sequence of AES-256-GCM chunks (plainLen <= chunkSize + 16-byte tag)
/// ```
///
/// Any downloaded video is encrypted stream-by-stream directly into `.ucpv`.
/// No plaintext video is ever written to disk. Only UCPRO TV can unwrap the key
/// and stream-decrypt chunks into its private loopback player — even after
/// sharing the `.ucpv` container over Wi-Fi to another UCPRO TV device.
class UcpvVaultCodec {
  UcpvVaultCodec._();

  static const int fixedHeaderSize = 114;
  static const List<int> _magic = <int>[0x55, 0x43, 0x50, 0x56]; // "UCPV"

  // Split obfuscated app-binding key shares combined via HKDF-SHA256 at runtime.
  static const List<int> _kShareA = <int>[
    0x7B, 0x19, 0xD4, 0x52, 0x8F, 0xA1, 0x3C, 0xE6,
    0x44, 0x90, 0x2B, 0xF8, 0x61, 0x0D, 0xC3, 0x5A,
    0xE2, 0x77, 0x18, 0x9B, 0x4E, 0xA6, 0x03, 0xD9,
    0x55, 0x82, 0xF1, 0x29, 0x6C, 0xB4, 0x37, 0x0E,
  ];
  static const List<int> _kShareB = <int>[
    0x2E, 0x4A, 0x81, 0x37, 0xC9, 0x14, 0x5B, 0x92,
    0x11, 0xE3, 0x7F, 0x48, 0x96, 0x52, 0x1A, 0xC7,
    0x85, 0x30, 0x6F, 0xDC, 0x22, 0x79, 0xB1, 0x4E,
    0x0C, 0xF5, 0x63, 0xA8, 0x1D, 0x47, 0xE0, 0x99,
  ];
  static const String _domainContext = 'com.ucprotv.app::ucpv-vault-v1::app-locked-cinema';

  /// Derives the per-file 256-bit key-encryption-key (KEK) bound to UCPRO TV and [salt].
  static Uint8List deriveWrapKey(Uint8List salt) {
    final master = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      master[i] = (_kShareA[i] ^ _kShareB[i] ^ ((i * 37 + 0x5D) & 0xFF)) & 0xFF;
    }
    return AesGcmEngine.hkdfSha256(
      ikm: master,
      salt: salt,
      info: Uint8List.fromList(utf8.encode(_domainContext)),
      length: 32,
    );
  }

  /// Derives a unique 12-byte GCM nonce for key wrapping (`noncePrefix ^ 0xFFFFFFFFFFFFFFFF`).
  static Uint8List wrapNonce(Uint8List noncePrefix) {
    final out = Uint8List.fromList(noncePrefix);
    for (var i = 4; i < 12; i++) {
      out[i] ^= 0xFF;
    }
    return out;
  }

  /// Derives a unique 12-byte GCM nonce for metadata (`noncePrefix ^ 0xFFFFFFFFFFFFFFFE`).
  static Uint8List metaNonce(Uint8List noncePrefix) {
    final out = Uint8List.fromList(noncePrefix);
    for (var i = 4; i < 11; i++) {
      out[i] ^= 0xFF;
    }
    out[11] ^= 0xFE;
    return out;
  }

  /// Derives a unique 12-byte GCM nonce for chunk [chunkIndex].
  static Uint8List chunkNonce(Uint8List noncePrefix, int chunkIndex) {
    final out = Uint8List.fromList(noncePrefix);
    final idxBytes = _uint64Be(chunkIndex);
    for (var i = 0; i < 8; i++) {
      out[4 + i] ^= idxBytes[i];
    }
    return out;
  }

  static Uint8List chunkAad(int chunkIndex) => _uint64Be(chunkIndex);

  static Uint8List _uint64Be(int value) {
    final b = Uint8List(8);
    final bd = ByteData.sublistView(b);
    final hi = (value ~/ 0x100000000) & 0xFFFFFFFF;
    final lo = value & 0xFFFFFFFF;
    bd.setUint32(0, hi, Endian.big);
    bd.setUint32(4, lo, Endian.big);
    return b;
  }

  static int _readUint64Be(ByteData bd, int offset) {
    final hi = bd.getUint32(offset, Endian.big);
    final lo = bd.getUint32(offset + 4, Endian.big);
    return (hi * 0x100000000) + lo;
  }

  /// Inspects and cryptographically authenticates a `.ucpv` container header and metadata.
  static Future<UcpvHeader> inspectFile(File file, {bool forceSoftware = false}) async {
    final raf = await file.open(mode: FileMode.read);
    try {
      return await inspectRandomAccess(raf, forceSoftware: forceSoftware);
    } finally {
      await raf.close();
    }
  }

  /// Authenticates header & metadata from an already-open [RandomAccessFile].
  static Future<UcpvHeader> inspectRandomAccess(
    RandomAccessFile raf, {
    bool forceSoftware = false,
  }) async {
    final fileLen = await raf.length();
    if (fileLen < fixedHeaderSize) {
      throw const VaultAuthenticationException('File is not a valid UCPRO encrypted video');
    }

    await raf.setPosition(0);
    final fixed = await raf.read(fixedHeaderSize);
    if (fixed.length < fixedHeaderSize) {
      throw const VaultAuthenticationException('Truncated UCPV header');
    }

    for (var i = 0; i < 4; i++) {
      if (fixed[i] != _magic[i]) {
        throw const VaultAuthenticationException('Invalid UCPV magic signature');
      }
    }
    final version = fixed[4];
    if (version != AppConfig.vaultVersion) {
      throw VaultAuthenticationException('Unsupported UCPV container version: $version');
    }

    final bd = ByteData.sublistView(fixed);
    final chunkSize = bd.getUint32(6, Endian.big);
    if (chunkSize < 4096 || chunkSize > 4 * 1024 * 1024) {
      throw const VaultAuthenticationException('Invalid chunk size in UCPV header');
    }

    final plaintextLength = _readUint64Be(bd, 10);
    final salt = Uint8List.fromList(fixed.sublist(18, 50));
    final noncePrefix = Uint8List.fromList(fixed.sublist(50, 62));
    final wrappedKeyWithTag = Uint8List.fromList(fixed.sublist(62, 110));
    final metaCipherLen = bd.getUint32(110, Endian.big);

    final dataOffset = fixedHeaderSize + metaCipherLen;
    if (metaCipherLen < 16 || dataOffset > fileLen) {
      throw const VaultAuthenticationException('Corrupted UCPV metadata section');
    }

    // Authenticate & unwrap the per-file content key using bytes [0..61] as AAD.
    final wrapKey = deriveWrapKey(salt);
    final headerAad = Uint8List.sublistView(fixed, 0, 62);
    final contentKey = await AesGcmEngine.decrypt(
      key: wrapKey,
      nonce: wrapNonce(noncePrefix),
      ciphertextWithTag: wrappedKeyWithTag,
      aad: headerAad,
      forceSoftware: forceSoftware,
    );

    // Authenticate & decrypt metadata JSON.
    final metaCipher = await raf.read(metaCipherLen);
    if (metaCipher.length != metaCipherLen) {
      throw const VaultAuthenticationException('Truncated UCPV metadata');
    }
    final metaPlain = await AesGcmEngine.decrypt(
      key: contentKey,
      nonce: metaNonce(noncePrefix),
      ciphertextWithTag: metaCipher,
      aad: Uint8List.fromList(utf8.encode('ucpv-meta-v1')),
      forceSoftware: forceSoftware,
    );

    final dynamic decoded = jsonDecode(utf8.decode(metaPlain));
    if (decoded is! Map<String, dynamic>) {
      throw const VaultAuthenticationException('Malformed UCPV metadata JSON');
    }

    final header = UcpvHeader(
      chunkSize: chunkSize,
      plaintextLength: plaintextLength,
      salt: salt,
      noncePrefix: noncePrefix,
      contentKey: contentKey,
      metadata: UcpvMetadata.fromJson(decoded),
      dataOffset: dataOffset,
    );

    if (fileLen != header.expectedFileSize) {
      throw VaultAuthenticationException(
        'Container size mismatch (expected ${header.expectedFileSize}, found $fileLen)',
      );
    }

    return header;
  }

  /// Decrypts an arbitrary inclusive byte range `[start, end]` in O(1) seek time.
  /// Yields plaintext slices chunk-by-chunk with full per-chunk GCM authentication.
  static Stream<Uint8List> decryptRange({
    required RandomAccessFile raf,
    required UcpvHeader header,
    required int start,
    required int end,
    bool forceSoftware = false,
  }) async* {
    if (header.plaintextLength == 0 || start > end) return;
    final clampedStart = start.clamp(0, header.plaintextLength - 1);
    final clampedEnd = end.clamp(clampedStart, header.plaintextLength - 1);

    final firstChunk = clampedStart ~/ header.chunkSize;
    final lastChunk = clampedEnd ~/ header.chunkSize;
    final stride = header.encryptedChunkStride;

    for (var idx = firstChunk; idx <= lastChunk; idx++) {
      final chunkPlainStart = idx * header.chunkSize;
      final remainingPlain = header.plaintextLength - chunkPlainStart;
      final expectedPlainLen = remainingPlain < header.chunkSize ? remainingPlain : header.chunkSize;
      final cipherLen = expectedPlainLen + AppConfig.vaultGcmTagSize;

      await raf.setPosition(header.dataOffset + (idx * stride));
      final encChunk = await raf.read(cipherLen);
      if (encChunk.length != cipherLen) {
        throw VaultAuthenticationException('Truncated encrypted chunk #$idx');
      }

      final plainChunk = await AesGcmEngine.decrypt(
        key: header.contentKey,
        nonce: chunkNonce(header.noncePrefix, idx),
        ciphertextWithTag: encChunk,
        aad: chunkAad(idx),
        forceSoftware: forceSoftware,
      );

      final sliceStart = idx == firstChunk ? (clampedStart - chunkPlainStart) : 0;
      final sliceEnd = idx == lastChunk ? (clampedEnd - chunkPlainStart + 1) : plainChunk.length;

      if (sliceStart == 0 && sliceEnd == plainChunk.length) {
        yield plainChunk;
      } else {
        yield Uint8List.sublistView(plainChunk, sliceStart, sliceEnd);
      }
    }
  }

  /// Verifies header + first and last chunks (or all chunks when [fullScan] is true).
  static Future<UcpvHeader> verifyContainer(
    File file, {
    bool fullScan = false,
    bool forceSoftware = false,
  }) async {
    final raf = await file.open(mode: FileMode.read);
    try {
      final header = await inspectRandomAccess(raf, forceSoftware: forceSoftware);
      if (header.totalChunks == 0) return header;

      if (fullScan) {
        await for (final _ in decryptRange(
          raf: raf,
          header: header,
          start: 0,
          end: header.plaintextLength - 1,
          forceSoftware: forceSoftware,
        )) {}
      } else {
        // Authenticate first chunk and last chunk quickly for instant import validation.
        final firstEnd = (header.chunkSize - 1).clamp(0, header.plaintextLength - 1);
        await for (final _ in decryptRange(
          raf: raf,
          header: header,
          start: 0,
          end: firstEnd,
          forceSoftware: forceSoftware,
        )) {}
        if (header.totalChunks > 1) {
          final lastStart = (header.totalChunks - 1) * header.chunkSize;
          await for (final _ in decryptRange(
            raf: raf,
            header: header,
            start: lastStart,
            end: header.plaintextLength - 1,
            forceSoftware: forceSoftware,
          )) {}
        }
      }
      return header;
    } finally {
      await raf.close();
    }
  }

  /// Computes SHA-256 hex digest of an encrypted `.ucpv` file for transfer verification.
  static Future<String> sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}

/// Streaming AES-256-GCM writer that encrypts incoming video bytes straight into `.ucpv`.
/// Memory usage stays strictly bounded to ~2 * chunkSize (~128 KiB), regardless of video size.
class UcpvVaultWriter {
  final File targetFile;
  final File _partFile;
  final UcpvMetadata metadata;
  final int chunkSize;
  final bool forceSoftware;

  late final Uint8List _salt;
  late final Uint8List _noncePrefix;
  late final Uint8List _contentKey;
  late final Uint8List _metaCipher;
  late final RandomAccessFile _raf;

  final Uint8List _buffer;
  int _bufPos = 0;
  int _chunkIndex = 0;
  int _totalPlaintextBytes = 0;
  bool _opened = false;
  bool _closed = false;

  UcpvVaultWriter({
    required this.targetFile,
    required this.metadata,
    this.chunkSize = AppConfig.vaultChunkSize,
    this.forceSoftware = false,
  })  : _partFile = File('${targetFile.path}.part'),
        _buffer = Uint8List(chunkSize);

  int get plaintextBytesWritten => _totalPlaintextBytes;

  Future<void> open() async {
    if (_opened) return;
    _opened = true;

    _salt = AesGcmEngine.randomBytes(32);
    _noncePrefix = AesGcmEngine.randomBytes(AppConfig.vaultNonceSize);
    _contentKey = AesGcmEngine.randomBytes(32);

    final metaPlain = Uint8List.fromList(utf8.encode(jsonEncode(metadata.toJson())));
    _metaCipher = await AesGcmEngine.encrypt(
      key: _contentKey,
      nonce: UcpvVaultCodec.metaNonce(_noncePrefix),
      plaintext: metaPlain,
      aad: Uint8List.fromList(utf8.encode('ucpv-meta-v1')),
      forceSoftware: forceSoftware,
    );

    if (!await _partFile.parent.exists()) {
      await _partFile.parent.create(recursive: true);
    }
    _raf = await _partFile.open(mode: FileMode.write);
    // Reserve fixed header bytes; final authenticated header is written at finish().
    await _raf.writeFrom(Uint8List(UcpvVaultCodec.fixedHeaderSize));
    await _raf.writeFrom(_metaCipher);
  }

  /// Appends incoming raw video bytes, encrypting every full 64 KiB block immediately.
  Future<void> addBytes(List<int> data) async {
    if (!_opened || _closed) {
      throw StateError('UcpvVaultWriter must be open before adding bytes');
    }
    var srcOffset = 0;
    while (srcOffset < data.length) {
      final space = chunkSize - _bufPos;
      final take = (data.length - srcOffset) < space ? (data.length - srcOffset) : space;
      _buffer.setRange(_bufPos, _bufPos + take, data, srcOffset);
      _bufPos += take;
      srcOffset += take;

      if (_bufPos == chunkSize) {
        await _flushBlock(chunkSize);
        _bufPos = 0;
      }
    }
  }

  Future<void> _flushBlock(int length) async {
    final plainSlice = length == chunkSize
        ? Uint8List.fromList(_buffer)
        : Uint8List.fromList(_buffer.sublist(0, length));
    final encrypted = await AesGcmEngine.encrypt(
      key: _contentKey,
      nonce: UcpvVaultCodec.chunkNonce(_noncePrefix, _chunkIndex),
      plaintext: plainSlice,
      aad: UcpvVaultCodec.chunkAad(_chunkIndex),
      forceSoftware: forceSoftware,
    );
    await _raf.writeFrom(encrypted);
    _chunkIndex++;
    _totalPlaintextBytes += length;
  }

  /// Flushes the final partial block, authenticates the header with exact plaintext length,
  /// and atomically moves `.ucpv.part` to the final `.ucpv` path.
  Future<UcpvHeader> finish() async {
    if (!_opened || _closed) {
      throw StateError('UcpvVaultWriter is not open');
    }
    _closed = true;

    if (_bufPos > 0) {
      await _flushBlock(_bufPos);
      _bufPos = 0;
    }

    // Build authenticated fixed header [0..61]
    final fixed = Uint8List(UcpvVaultCodec.fixedHeaderSize);
    fixed[0] = 0x55; // U
    fixed[1] = 0x43; // C
    fixed[2] = 0x50; // P
    fixed[3] = 0x56; // V
    fixed[4] = AppConfig.vaultVersion;
    fixed[5] = 0x01; // AES-256-GCM chunked

    final bd = ByteData.sublistView(fixed);
    bd.setUint32(6, chunkSize, Endian.big);
    final hi = (_totalPlaintextBytes ~/ 0x100000000) & 0xFFFFFFFF;
    final lo = _totalPlaintextBytes & 0xFFFFFFFF;
    bd.setUint32(10, hi, Endian.big);
    bd.setUint32(14, lo, Endian.big);
    fixed.setRange(18, 50, _salt);
    fixed.setRange(50, 62, _noncePrefix);

    final wrapKey = UcpvVaultCodec.deriveWrapKey(_salt);
    final headerAad = Uint8List.sublistView(fixed, 0, 62);
    final wrappedKey = await AesGcmEngine.encrypt(
      key: wrapKey,
      nonce: UcpvVaultCodec.wrapNonce(_noncePrefix),
      plaintext: _contentKey,
      aad: headerAad,
      forceSoftware: forceSoftware,
    );
    fixed.setRange(62, 110, wrappedKey);
    bd.setUint32(110, _metaCipher.length, Endian.big);

    await _raf.setPosition(0);
    await _raf.writeFrom(fixed);
    await _raf.flush();
    await _raf.close();

    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await _partFile.rename(targetFile.path);

    return UcpvHeader(
      chunkSize: chunkSize,
      plaintextLength: _totalPlaintextBytes,
      salt: _salt,
      noncePrefix: _noncePrefix,
      contentKey: _contentKey,
      metadata: metadata,
      dataOffset: UcpvVaultCodec.fixedHeaderSize + _metaCipher.length,
    );
  }

  /// Aborts an in-progress write and securely deletes the partial encrypted file.
  Future<void> abort() async {
    if (_closed) return;
    _closed = true;
    try {
      if (_opened) await _raf.close();
    } catch (_) {}
    try {
      if (await _partFile.exists()) await _partFile.delete();
    } catch (_) {}
  }
}
