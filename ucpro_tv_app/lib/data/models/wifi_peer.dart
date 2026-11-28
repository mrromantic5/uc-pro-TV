import 'vault_video.dart';

/// A nearby UCPRO TV sender discovered over local Wi-Fi UDP broadcast.
class WifiPeerOffer {
  final String sessionId;
  final String deviceName;
  final String ip;
  final int port;
  final String videoTitle;
  final String videoSubtitle;
  final String quality;
  final int fileSize;
  final DateTime lastSeen;

  const WifiPeerOffer({
    required this.sessionId,
    required this.deviceName,
    required this.ip,
    required this.port,
    required this.videoTitle,
    required this.videoSubtitle,
    required this.quality,
    required this.fileSize,
    required this.lastSeen,
  });

  String get formattedSize => VaultVideo.formatBytes(fileSize);
}

/// Active local Wi-Fi sender session hosting an encrypted `.ucpv` container.
class WifiHostSession {
  final String sessionId;
  final String deviceName;
  final String ip;
  final int port;
  final String pin;
  final VaultVideo video;
  final int bytesSent;
  final int totalBytes;
  final int completedTransfers;
  final bool lockedOut;

  const WifiHostSession({
    required this.sessionId,
    required this.deviceName,
    required this.ip,
    required this.port,
    required this.pin,
    required this.video,
    this.bytesSent = 0,
    this.totalBytes = 0,
    this.completedTransfers = 0,
    this.lockedOut = false,
  });

  /// Compact one-tap share code pasteable on another UCPRO TV device.
  String get shareCode => 'UCPRO://$ip:$port:$pin';

  double get progress => totalBytes > 0 ? (bytesSent / totalBytes).clamp(0.0, 1.0) : 0.0;

  WifiHostSession copyWith({
    int? bytesSent,
    int? totalBytes,
    int? completedTransfers,
    bool? lockedOut,
  }) {
    return WifiHostSession(
      sessionId: sessionId,
      deviceName: deviceName,
      ip: ip,
      port: port,
      pin: pin,
      video: video,
      bytesSent: bytesSent ?? this.bytesSent,
      totalBytes: totalBytes ?? this.totalBytes,
      completedTransfers: completedTransfers ?? this.completedTransfers,
      lockedOut: lockedOut ?? this.lockedOut,
    );
  }
}

enum WifiReceiveStage {
  idle,
  pairing,
  transferring,
  verifying,
  completed,
  failed,
}

class WifiReceiveState {
  final WifiReceiveStage stage;
  final String videoTitle;
  final String peerAddress;
  final int receivedBytes;
  final int totalBytes;
  final double speedBytesPerSec;
  final String? error;
  final VaultVideo? importedVideo;

  const WifiReceiveState({
    this.stage = WifiReceiveStage.idle,
    this.videoTitle = '',
    this.peerAddress = '',
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.speedBytesPerSec = 0,
    this.error,
    this.importedVideo,
  });

  double get progress {
    if (stage == WifiReceiveStage.completed) return 1.0;
    if (totalBytes <= 0) return 0.0;
    return (receivedBytes / totalBytes).clamp(0.0, 1.0);
  }

  bool get isBusy =>
      stage == WifiReceiveStage.pairing ||
      stage == WifiReceiveStage.transferring ||
      stage == WifiReceiveStage.verifying;

  String get formattedSpeed =>
      speedBytesPerSec > 0 ? '${VaultVideo.formatBytes(speedBytesPerSec.round())}/s' : '';
}
