/// Represents an encrypted offline video stored inside UCPRO TV's private vault.
class VaultVideo {
  final String id;
  final String title;
  final String subtitle;
  final String quality;
  final String mimeType;
  final String posterUrl;
  final String localPosterPath;
  final String encryptedFilePath;
  final int plaintextBytes;
  final int encryptedBytes;
  final int durationMs;
  final int lastPositionMs;
  final String sha256;
  final DateTime createdAt;
  final bool importedViaWifi;

  const VaultVideo({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.quality = 'HD',
    this.mimeType = 'video/mp4',
    this.posterUrl = '',
    this.localPosterPath = '',
    required this.encryptedFilePath,
    required this.plaintextBytes,
    required this.encryptedBytes,
    this.durationMs = 0,
    this.lastPositionMs = 0,
    this.sha256 = '',
    required this.createdAt,
    this.importedViaWifi = false,
  });

  double get watchProgress {
    if (durationMs <= 0 || lastPositionMs <= 0) return 0;
    return (lastPositionMs / durationMs).clamp(0.0, 1.0);
  }

  String get formattedSize => formatBytes(encryptedBytes > 0 ? encryptedBytes : plaintextBytes);

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
    var size = bytes.toDouble();
    var idx = 0;
    while (size >= 1024 && idx < units.length - 1) {
      size /= 1024;
      idx++;
    }
    return idx >= 2 ? '${size.toStringAsFixed(idx == 3 ? 2 : 1)} ${units[idx]}' : '${size.round()} ${units[idx]}';
  }

  VaultVideo copyWith({
    String? title,
    String? subtitle,
    String? quality,
    String? posterUrl,
    String? localPosterPath,
    String? encryptedFilePath,
    int? plaintextBytes,
    int? encryptedBytes,
    int? durationMs,
    int? lastPositionMs,
    String? sha256,
    bool? importedViaWifi,
  }) {
    return VaultVideo(
      id: id,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      quality: quality ?? this.quality,
      mimeType: mimeType,
      posterUrl: posterUrl ?? this.posterUrl,
      localPosterPath: localPosterPath ?? this.localPosterPath,
      encryptedFilePath: encryptedFilePath ?? this.encryptedFilePath,
      plaintextBytes: plaintextBytes ?? this.plaintextBytes,
      encryptedBytes: encryptedBytes ?? this.encryptedBytes,
      durationMs: durationMs ?? this.durationMs,
      lastPositionMs: lastPositionMs ?? this.lastPositionMs,
      sha256: sha256 ?? this.sha256,
      createdAt: createdAt,
      importedViaWifi: importedViaWifi ?? this.importedViaWifi,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'quality': quality,
        'mimeType': mimeType,
        'posterUrl': posterUrl,
        'localPosterPath': localPosterPath,
        'encryptedFilePath': encryptedFilePath,
        'plaintextBytes': plaintextBytes,
        'encryptedBytes': encryptedBytes,
        'durationMs': durationMs,
        'lastPositionMs': lastPositionMs,
        'sha256': sha256,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'importedViaWifi': importedViaWifi,
      };

  factory VaultVideo.fromJson(Map<String, dynamic> json) {
    return VaultVideo(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Untitled Video',
      subtitle: (json['subtitle'] as String?) ?? '',
      quality: (json['quality'] as String?) ?? 'HD',
      mimeType: (json['mimeType'] as String?) ?? 'video/mp4',
      posterUrl: (json['posterUrl'] as String?) ?? '',
      localPosterPath: (json['localPosterPath'] as String?) ?? '',
      encryptedFilePath: (json['encryptedFilePath'] as String?) ?? '',
      plaintextBytes: (json['plaintextBytes'] as num?)?.toInt() ?? 0,
      encryptedBytes: (json['encryptedBytes'] as num?)?.toInt() ?? 0,
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      lastPositionMs: (json['lastPositionMs'] as num?)?.toInt() ?? 0,
      sha256: (json['sha256'] as String?) ?? '',
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ?? DateTime.now().toUtc(),
      importedViaWifi: (json['importedViaWifi'] as bool?) ?? false,
    );
  }
}
