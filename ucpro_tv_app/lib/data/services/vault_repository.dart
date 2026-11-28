import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/app_config.dart';
import '../../core/security/ucpv_vault_codec.dart';
import '../models/vault_video.dart';

/// Secure offline video vault repository.
///
/// - Stores encrypted `.ucpv` files exclusively inside the app's private support directory
///   (hidden from Android Gallery, MediaStore, and third-party players).
/// - Persists the vault index in hardware-backed [FlutterSecureStorage] (Keystore/Keychain).
/// - Authenticates every imported `.ucpv` container before adding it to the offline library.
class VaultRepository extends ChangeNotifier {
  static const String _indexKey = 'ucpro_vault_index_v1';
  static const String _secureFlagKey = 'ucpro_flag_secure_v1';

  final FlutterSecureStorage _secureStorage;
  final Directory? overrideVaultDir;
  final bool useInMemoryIndex;

  Directory? _vaultDir;
  Directory? _postersDir;
  final List<VaultVideo> _videos = <VaultVideo>[];
  bool _initialized = false;
  bool _screenProtectionEnabled = true;

  VaultRepository({
    FlutterSecureStorage? secureStorage,
    this.overrideVaultDir,
    this.useInMemoryIndex = false,
  }) : _secureStorage = secureStorage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
            );

  bool get isInitialized => _initialized;
  bool get screenProtectionEnabled => _screenProtectionEnabled;
  List<VaultVideo> get videos => List<VaultVideo>.unmodifiable(_videos);

  int get totalEncryptedBytes =>
      _videos.fold<int>(0, (sum, v) => sum + (v.encryptedBytes > 0 ? v.encryptedBytes : v.plaintextBytes));

  String get formattedTotalStorage => VaultVideo.formatBytes(totalEncryptedBytes);

  Future<Directory> getVaultDir() async {
    if (_vaultDir != null) return _vaultDir!;
    final base = overrideVaultDir ?? await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'ucpro_vault'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    // Create a `.nomedia` marker so Android MediaScanner never indexes vault artifacts.
    final noMedia = File(p.join(dir.path, '.nomedia'));
    if (!await noMedia.exists()) {
      await noMedia.create();
    }
    _vaultDir = dir;
    return dir;
  }

  Future<Directory> getPostersDir() async {
    if (_postersDir != null) return _postersDir!;
    final vault = await getVaultDir();
    final dir = Directory(p.join(vault.path, 'posters'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _postersDir = dir;
    return dir;
  }

  /// Allocates a private `.ucpv` target file path inside the app-only vault.
  Future<File> allocateEncryptedFile(String id) async {
    final vault = await getVaultDir();
    return File(p.join(vault.path, '$id${AppConfig.vaultFileExtension}'));
  }

  /// Allocates a private offline poster file path.
  Future<File> allocatePosterFile(String id) async {
    final posters = await getPostersDir();
    return File(p.join(posters.path, '$id.jpg'));
  }

  Future<void> init() async {
    if (_initialized) return;
    await getVaultDir();
    await getPostersDir();

    if (!useInMemoryIndex) {
      try {
        final flagRaw = await _secureStorage.read(key: _secureFlagKey);
        if (flagRaw != null) {
          _screenProtectionEnabled = flagRaw != 'false';
        }
      } catch (_) {}

      try {
        final raw = await _secureStorage.read(key: _indexKey);
        if (raw != null && raw.isNotEmpty) {
          final dynamic decoded = jsonDecode(raw);
          if (decoded is List) {
            for (final entry in decoded) {
              if (entry is Map<String, dynamic>) {
                final item = VaultVideo.fromJson(entry);
                if (item.encryptedFilePath.isNotEmpty && await File(item.encryptedFilePath).exists()) {
                  _videos.add(item);
                }
              }
            }
          }
        }
      } catch (_) {
        // Recover by scanning encrypted files on disk below.
      }
    }

    // Reconcile any `.ucpv` containers present in vault directory but missing from index.
    await _reconcileDiskContainers();
    _videos.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _initialized = true;
    notifyListeners();
  }

  Future<void> _reconcileDiskContainers() async {
    final dir = await getVaultDir();
    final indexedPaths = _videos.map((v) => v.encryptedFilePath).toSet();
    final entities = await dir.list().toList();
    var added = false;

    for (final entity in entities) {
      if (entity is! File) continue;
      if (!entity.path.endsWith(AppConfig.vaultFileExtension)) continue;
      if (indexedPaths.contains(entity.path)) continue;
      try {
        final header = await UcpvVaultCodec.inspectFile(entity);
        final stat = await entity.stat();
        final digest = await UcpvVaultCodec.sha256File(entity);
        _videos.add(
          VaultVideo(
            id: header.metadata.id.isNotEmpty ? header.metadata.id : const Uuid().v4(),
            title: header.metadata.title,
            subtitle: header.metadata.subtitle,
            quality: header.metadata.quality,
            mimeType: header.metadata.mimeType,
            posterUrl: header.metadata.posterUrl,
            encryptedFilePath: entity.path,
            plaintextBytes: header.plaintextLength,
            encryptedBytes: stat.size,
            durationMs: header.metadata.durationMs,
            sha256: digest,
            createdAt: header.metadata.createdAt,
          ),
        );
        added = true;
      } catch (_) {
        // Ignore corrupted/partial artifacts.
      }
    }
    if (added) {
      await _persistIndex();
    }
  }

  Future<void> setScreenProtection(bool enabled) async {
    _screenProtectionEnabled = enabled;
    if (!useInMemoryIndex) {
      try {
        await _secureStorage.write(key: _secureFlagKey, value: enabled ? 'true' : 'false');
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> addOrUpdate(VaultVideo video) async {
    final idx = _videos.indexWhere((v) => v.id == video.id);
    if (idx >= 0) {
      _videos[idx] = video;
    } else {
      _videos.insert(0, video);
    }
    await _persistIndex();
    notifyListeners();
  }

  Future<void> updatePlaybackProgress(String id, int positionMs, int durationMs) async {
    final idx = _videos.indexWhere((v) => v.id == id);
    if (idx < 0) return;
    _videos[idx] = _videos[idx].copyWith(
      lastPositionMs: positionMs,
      durationMs: durationMs > 0 ? durationMs : _videos[idx].durationMs,
    );
    await _persistIndex();
    notifyListeners();
  }

  Future<void> deleteVideo(String id) async {
    final idx = _videos.indexWhere((v) => v.id == id);
    if (idx < 0) return;
    final video = _videos.removeAt(idx);
    try {
      final f = File(video.encryptedFilePath);
      if (await f.exists()) await f.delete();
    } catch (_) {}
    if (video.localPosterPath.isNotEmpty) {
      try {
        final pf = File(video.localPosterPath);
        if (await pf.exists()) await pf.delete();
      } catch (_) {}
    }
    await _persistIndex();
    notifyListeners();
  }

  Future<void> wipeVault() async {
    for (final v in List<VaultVideo>.from(_videos)) {
      try {
        final f = File(v.encryptedFilePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
      if (v.localPosterPath.isNotEmpty) {
        try {
          final pf = File(v.localPosterPath);
          if (await pf.exists()) await pf.delete();
        } catch (_) {}
      }
    }
    _videos.clear();
    await _persistIndex();
    notifyListeners();
  }

  /// Authenticates and imports an encrypted `.ucpv` container (from Wi-Fi share or file picker).
  /// Rejects any unencrypted video or tampered container with [VaultAuthenticationException].
  Future<VaultVideo> importEncryptedContainer(
    File sourceFile, {
    bool viaWifi = false,
    bool moveSource = false,
    bool forceSoftware = false,
  }) async {
    final header = await UcpvVaultCodec.verifyContainer(
      sourceFile,
      fullScan: false,
      forceSoftware: forceSoftware,
    );

    final id = const Uuid().v4();
    final targetFile = await allocateEncryptedFile(id);
    if (moveSource) {
      try {
        await sourceFile.rename(targetFile.path);
      } catch (_) {
        await sourceFile.copy(targetFile.path);
        try {
          await sourceFile.delete();
        } catch (_) {}
      }
    } else {
      await sourceFile.copy(targetFile.path);
    }

    final stat = await targetFile.stat();
    final digest = await UcpvVaultCodec.sha256File(targetFile);

    final video = VaultVideo(
      id: id,
      title: header.metadata.title,
      subtitle: header.metadata.subtitle,
      quality: header.metadata.quality,
      mimeType: header.metadata.mimeType,
      posterUrl: header.metadata.posterUrl,
      encryptedFilePath: targetFile.path,
      plaintextBytes: header.plaintextLength,
      encryptedBytes: stat.size,
      durationMs: header.metadata.durationMs,
      sha256: digest,
      createdAt: DateTime.now().toUtc(),
      importedViaWifi: viaWifi,
    );

    await addOrUpdate(video);
    return video;
  }

  /// Creates a cleanly named temporary copy of the ALREADY-ENCRYPTED `.ucpv` container
  /// for system sharing (Quick Share / AirDrop / messaging). Remains 100% app-locked.
  Future<File> prepareEncryptedShareFile(VaultVideo video) async {
    final src = File(video.encryptedFilePath);
    if (!await src.exists()) {
      throw const FileSystemException('Encrypted vault file is missing');
    }
    final tempDir = await getTemporaryDirectory();
    final shareDir = Directory(p.join(tempDir.path, 'ucpro_share_out'));
    if (!await shareDir.exists()) {
      await shareDir.create(recursive: true);
    }
    final safeName = video.title
        .replaceAll(RegExp(r'[^a-zA-Z0-9 _-]+'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    final fileName = '${safeName.isEmpty ? 'UCPRO_Video' : safeName}_${video.quality}${AppConfig.vaultFileExtension}';
    final dst = File(p.join(shareDir.path, fileName));
    if (await dst.exists()) {
      await dst.delete();
    }
    return src.copy(dst.path);
  }

  Future<void> _persistIndex() async {
    if (useInMemoryIndex) return;
    try {
      final jsonStr = jsonEncode(_videos.map((v) => v.toJson()).toList());
      await _secureStorage.write(key: _indexKey, value: jsonStr);
    } catch (_) {}
  }
}
