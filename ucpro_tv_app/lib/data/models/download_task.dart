import 'vault_video.dart';

enum DownloadStatus {
  queued,
  downloading,
  finalizing,
  completed,
  failed,
  cancelled,
}

/// Live encrypted download task state streamed directly into `.ucpv`.
class DownloadTask {
  final String id;
  final String url;
  final String title;
  final String subtitle;
  final String quality;
  final String posterUrl;
  final String referer;
  final DownloadStatus status;
  final int receivedBytes;
  final int totalBytes;
  final double speedBytesPerSec;
  final String? error;

  const DownloadTask({
    required this.id,
    required this.url,
    required this.title,
    this.subtitle = '',
    this.quality = 'HD',
    this.posterUrl = '',
    this.referer = '',
    this.status = DownloadStatus.queued,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.speedBytesPerSec = 0,
    this.error,
  });

  double get progress {
    if (status == DownloadStatus.completed) return 1.0;
    if (totalBytes <= 0) return 0.0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  String get formattedSpeed {
    if (speedBytesPerSec <= 0) return '';
    return '${VaultVideo.formatBytes(speedBytesPerSec.round())}/s';
  }

  String get formattedProgress {
    if (totalBytes > 0) {
      return '${VaultVideo.formatBytes(receivedBytes)} / ${VaultVideo.formatBytes(totalBytes)}';
    }
    return VaultVideo.formatBytes(receivedBytes);
  }

  bool get isActive =>
      status == DownloadStatus.queued ||
      status == DownloadStatus.downloading ||
      status == DownloadStatus.finalizing;

  DownloadTask copyWith({
    DownloadStatus? status,
    int? receivedBytes,
    int? totalBytes,
    double? speedBytesPerSec,
    String? error,
    bool clearError = false,
  }) {
    return DownloadTask(
      id: id,
      url: url,
      title: title,
      subtitle: subtitle,
      quality: quality,
      posterUrl: posterUrl,
      referer: referer,
      status: status ?? this.status,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      error: clearError ? null : (error ?? this.error),
    );
  }
}
