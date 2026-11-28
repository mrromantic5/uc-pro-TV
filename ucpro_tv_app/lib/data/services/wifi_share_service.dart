import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/config/app_config.dart';
import '../../core/platform/native_security_channel.dart';
import '../../core/security/aes_gcm_engine.dart';
import '../../core/security/ucpv_vault_codec.dart';
import '../models/vault_video.dart';
import '../models/wifi_peer.dart';
import 'vault_repository.dart';

/// Encrypted peer-to-peer Wi-Fi video sharing service (Sender + Receiver).
///
/// Security model:
/// - Transfers ONLY the already-encrypted `.ucpv` container bytes over LAN/Hotspot Wi-Fi.
///   Even on shared Wi-Fi, sniffed packets remain AES-256-GCM ciphertext locked to UCPRO TV.
/// - Requires a random 6-digit PIN with constant-time validation & brute-force lockout (5 tries).
/// - Receiver strictly enforces RFC-1918 private LAN IPs (or loopback in tests), checks
///   SHA-256 integrity, authenticates the `.ucpv` AES-256-GCM header & chunks, and imports
///   straight into the private offline vault.
/// - Zero-config nearby discovery via UDP LAN broadcast + direct share code (`UCPRO://ip:port:pin`)
///   + manual IP/PIN fallback for isolated Wi-Fi hotspots.
class WifiShareService extends ChangeNotifier {
  static const int _maxFailedPinAttempts = 5;

  final VaultRepository vault;
  final bool allowLoopbackForTests;
  final bool forceSoftwareCrypto;

  // Sender state
  HttpServer? _hostServer;
  RawDatagramSocket? _beaconSocket;
  Timer? _beaconTimer;
  WifiHostSession? _hostSession;
  String? _activeTransferToken;
  int _failedPinAttempts = 0;

  // Receiver discovery state
  RawDatagramSocket? _discoverySocket;
  Timer? _pruneTimer;
  final Map<String, WifiPeerOffer> _discoveredPeers = <String, WifiPeerOffer>{};
  bool _discovering = false;

  // Receiver transfer state
  WifiReceiveState _receiveState = const WifiReceiveState();
  HttpClient? _activeClient;
  bool _disposed = false;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  WifiShareService({
    required this.vault,
    this.allowLoopbackForTests = false,
    this.forceSoftwareCrypto = false,
  });

  WifiHostSession? get hostSession => _hostSession;
  bool get isHosting => _hostSession != null;
  bool get isDiscovering => _discovering;
  List<WifiPeerOffer> get discoveredPeers => _discoveredPeers.values.toList()
    ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
  WifiReceiveState get receiveState => _receiveState;

  // =========================================================================
  // SENDER (HOST) MODE
  // =========================================================================

  /// Starts hosting an encrypted `.ucpv` video over local Wi-Fi / Hotspot.
  Future<WifiHostSession> startHosting(VaultVideo video, {String? overrideBindIp}) async {
    await stopHosting();

    final file = File(video.encryptedFilePath);
    if (!await file.exists()) {
      throw const FileSystemException('Encrypted video file not found in vault');
    }

    final ip = overrideBindIp ?? await NativeSecurityChannel.getLocalWifiIp();
    if (ip == null || ip.isEmpty) {
      throw const SocketException(
        'No Wi-Fi or Hotspot network detected. Connect both devices to the same Wi-Fi or enable a mobile hotspot.',
      );
    }

    final deviceName = await NativeSecurityChannel.getDeviceName();
    final pin = _generateSixDigitPin();
    final sessionId = const Uuid().v4();
    final fileSize = await file.length();

    final bindAddress = allowLoopbackForTests && ip == '127.0.0.1'
        ? InternetAddress.loopbackIPv4
        : InternetAddress.anyIPv4;

    final server = await HttpServer.bind(bindAddress, 0, shared: false);
    _hostServer = server;
    _failedPinAttempts = 0;
    _activeTransferToken = null;

    _hostSession = WifiHostSession(
      sessionId: sessionId,
      deviceName: deviceName,
      ip: ip,
      port: server.port,
      pin: pin,
      video: video,
      totalBytes: fileSize,
    );

    server.listen(_handleHostRequest, cancelOnError: false);
    await NativeSecurityChannel.setKeepScreenOn(true);
    await _startUdpBeacon();

    _safeNotify();
    return _hostSession!;
  }

  Future<void> stopHosting() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    try {
      _beaconSocket?.close();
    } catch (_) {}
    _beaconSocket = null;

    final srv = _hostServer;
    _hostServer = null;
    if (srv != null) {
      try {
        await srv.close(force: true);
      } catch (_) {}
    }

    _hostSession = null;
    _activeTransferToken = null;
    _failedPinAttempts = 0;
    await NativeSecurityChannel.setKeepScreenOn(false);
    _safeNotify();
  }

  Future<void> _startUdpBeacon() async {
    if (allowLoopbackForTests) return;
    try {
      await NativeSecurityChannel.acquireMulticastLock(true);
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      _beaconSocket = socket;

      void sendBeacon() {
        final s = _hostSession;
        if (s == null) return;
        final payload = utf8.encode(
          jsonEncode(<String, dynamic>{
            'magic': AppConfig.wifiBeaconMagic,
            'sessionId': s.sessionId,
            'device': s.deviceName,
            'ip': s.ip,
            'port': s.port,
            'title': s.video.title,
            'subtitle': s.video.subtitle,
            'quality': s.video.quality,
            'size': s.totalBytes,
          }),
        );
        try {
          socket.send(payload, InternetAddress('255.255.255.255'), AppConfig.wifiDiscoveryUdpPort);
          final subnetBroadcast = _subnetBroadcast(s.ip);
          if (subnetBroadcast != null) {
            socket.send(payload, InternetAddress(subnetBroadcast), AppConfig.wifiDiscoveryUdpPort);
          }
        } catch (_) {}
      }

      sendBeacon();
      _beaconTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) => sendBeacon());
    } catch (_) {
      // Discovery broadcast is best-effort; manual IP/Share Code always works.
    }
  }

  String? _subnetBroadcast(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return null;
    return '${parts[0]}.${parts[1]}.${parts[2]}.255';
  }

  Future<void> _handleHostRequest(HttpRequest req) async {
    final res = req.response;
    final session = _hostSession;
    if (session == null) {
      res.statusCode = HttpStatus.serviceUnavailable;
      await res.close();
      return;
    }

    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/info') {
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode(<String, dynamic>{
            'app': AppConfig.appName,
            'sessionId': session.sessionId,
            'device': session.deviceName,
            'title': session.video.title,
            'subtitle': session.video.subtitle,
            'quality': session.video.quality,
            'size': session.totalBytes,
            'encrypted': true,
            'format': 'UCPV1-AES-256-GCM',
          }),
        );
        await res.close();
        return;
      }

      if (req.method == 'POST' && path == '/pair') {
        if (_failedPinAttempts >= _maxFailedPinAttempts) {
          res.statusCode = HttpStatus.tooManyRequests;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(<String, dynamic>{'error': 'Too many invalid PIN attempts. Restart sharing.'}));
          await res.close();
          return;
        }

        final bodyStr = await utf8.decoder.bind(req).join();
        final dynamic decoded = jsonDecode(bodyStr);
        final providedPin = decoded is Map<String, dynamic> ? (decoded['pin'] as String? ?? '') : '';

        if (!AesGcmEngine.constantTimeEquals(utf8.encode(providedPin), utf8.encode(session.pin))) {
          _failedPinAttempts++;
          if (_failedPinAttempts >= _maxFailedPinAttempts) {
            _hostSession = session.copyWith(lockedOut: true);
            _safeNotify();
          }
          res.statusCode = HttpStatus.unauthorized;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(<String, dynamic>{'error': 'Incorrect 6-digit PIN'}));
          await res.close();
          return;
        }

        final token = base64Url.encode(AesGcmEngine.randomBytes(24)).replaceAll('=', '');
        _activeTransferToken = token;

        final file = File(session.video.encryptedFilePath);
        final sha = session.video.sha256.isNotEmpty
            ? session.video.sha256
            : await UcpvVaultCodec.sha256File(file);

        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode(<String, dynamic>{
            'token': token,
            'title': session.video.title,
            'subtitle': session.video.subtitle,
            'quality': session.video.quality,
            'size': session.totalBytes,
            'sha256': sha,
          }),
        );
        await res.close();
        return;
      }

      if (req.method == 'GET' && path.startsWith('/download/')) {
        final token = path.substring('/download/'.length);
        final expected = _activeTransferToken;
        if (expected == null ||
            !AesGcmEngine.constantTimeEquals(utf8.encode(token), utf8.encode(expected))) {
          res.statusCode = HttpStatus.forbidden;
          await res.close();
          return;
        }

        final file = File(session.video.encryptedFilePath);
        final total = await file.length();
        res.statusCode = HttpStatus.ok;
        res.headers.set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
        res.headers.set(HttpHeaders.contentLengthHeader, total);
        res.headers.set('X-UCPRO-Container', 'UCPV1');

        var sent = 0;
        var lastNotify = DateTime.now();
        await for (final chunk in file.openRead()) {
          res.add(chunk);
          sent += chunk.length;
          final now = DateTime.now();
          if (now.difference(lastNotify).inMilliseconds >= 200) {
            lastNotify = now;
            _hostSession = _hostSession?.copyWith(bytesSent: sent, totalBytes: total);
            _safeNotify();
          }
        }
        await res.flush();
        await res.close();

        _hostSession = _hostSession?.copyWith(
          bytesSent: total,
          totalBytes: total,
          completedTransfers: (_hostSession?.completedTransfers ?? 0) + 1,
        );
        _safeNotify();
        return;
      }

      res.statusCode = HttpStatus.notFound;
      await res.close();
    } catch (_) {
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {}
    }
  }

  // =========================================================================
  // RECEIVER DISCOVERY & TRANSFER
  // =========================================================================

  /// Listens for nearby UCPRO TV Wi-Fi share broadcasts on the local LAN/Hotspot.
  Future<void> startDiscovery() async {
    if (_discovering) return;
    _discovering = true;
    _discoveredPeers.clear();
    _safeNotify();

    try {
      await NativeSecurityChannel.acquireMulticastLock(true);
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        AppConfig.wifiDiscoveryUdpPort,
        reuseAddress: true,
      );
      socket.broadcastEnabled = true;
      _discoverySocket = socket;

      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = socket.receive();
        if (dg == null) return;
        _processBeacon(dg);
      }, cancelOnError: false);

      _pruneTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        final cutoff = DateTime.now().subtract(const Duration(seconds: 6));
        final before = _discoveredPeers.length;
        _discoveredPeers.removeWhere((_, peer) => peer.lastSeen.isBefore(cutoff));
        if (_discoveredPeers.length != before) _safeNotify();
      });
    } catch (_) {
      // If UDP bind fails (port busy), manual IP/Share Code still works cleanly.
    }
  }

  void _processBeacon(Datagram dg) {
    try {
      final dynamic decoded = jsonDecode(utf8.decode(dg.data));
      if (decoded is! Map<String, dynamic>) return;
      if (decoded['magic'] != AppConfig.wifiBeaconMagic) return;

      final sessionId = (decoded['sessionId'] as String?) ?? '';
      if (sessionId.isEmpty || sessionId == _hostSession?.sessionId) return;

      final ip = (decoded['ip'] as String?)?.trim() ?? dg.address.address;
      final port = (decoded['port'] as num?)?.toInt() ?? 0;
      if (!AppConfig.isPrivateLanIpv4(ip) || port <= 0 || port > 65535) return;

      _discoveredPeers[sessionId] = WifiPeerOffer(
        sessionId: sessionId,
        deviceName: (decoded['device'] as String?) ?? 'UCPRO Device',
        ip: ip,
        port: port,
        videoTitle: (decoded['title'] as String?) ?? 'Encrypted Video',
        videoSubtitle: (decoded['subtitle'] as String?) ?? '',
        quality: (decoded['quality'] as String?) ?? 'HD',
        fileSize: (decoded['size'] as num?)?.toInt() ?? 0,
        lastSeen: DateTime.now(),
      );
      _safeNotify();
    } catch (_) {}
  }

  Future<void> stopDiscovery() async {
    _discovering = false;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    try {
      _discoverySocket?.close();
    } catch (_) {}
    _discoverySocket = null;
    if (!isHosting) {
      await NativeSecurityChannel.acquireMulticastLock(false);
    }
    _safeNotify();
  }

  /// Parses `UCPRO://192.168.1.42:54321:123456` into `(ip, port, pin)`.
  static ({String ip, int port, String pin})? parseShareCode(String raw) {
    final trimmed = raw.trim();
    final cleaned = trimmed.replaceFirst(RegExp(r'^ucpro://', caseSensitive: false), '');
    final parts = cleaned.split(':');
    if (parts.length != 3) return null;
    final ip = parts[0].trim();
    final port = int.tryParse(parts[1].trim());
    final pin = parts[2].trim();
    if (port == null || port <= 0 || port > 65535) return null;
    if (pin.length != 6 || int.tryParse(pin) == null) return null;
    return (ip: ip, port: port, pin: pin);
  }

  /// Pairs with a nearby sender over Wi-Fi, downloads the encrypted `.ucpv` container,
  /// verifies SHA-256 + AES-256-GCM integrity, and imports it into the offline vault.
  Future<VaultVideo> receiveFromPeer({
    required String ip,
    required int port,
    required String pin,
  }) async {
    final cleanIp = ip.trim();
    final allowedIp = AppConfig.isPrivateLanIpv4(cleanIp) || (allowLoopbackForTests && cleanIp == '127.0.0.1');
    if (!allowedIp) {
      throw const SocketException('Wi-Fi sharing only permits private local network (LAN/Hotspot) addresses.');
    }

    _receiveState = WifiReceiveState(
      stage: WifiReceiveStage.pairing,
      peerAddress: '$cleanIp:$port',
    );
    _safeNotify();

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 30);
    _activeClient = client;

    File? rxFile;

    try {
      await NativeSecurityChannel.setKeepScreenOn(true);

      // Step 1: Authenticate 6-digit PIN & obtain transfer token + SHA-256 digest
      final pairReq = await client.postUrl(Uri.parse('http://$cleanIp:$port/pair'));
      pairReq.headers.contentType = ContentType.json;
      pairReq.write(jsonEncode(<String, String>{'pin': pin.trim()}));
      final pairRes = await pairReq.close();
      final pairBody = await utf8.decoder.bind(pairRes).join();
      final dynamic pairJson = jsonDecode(pairBody);

      if (pairRes.statusCode != HttpStatus.ok || pairJson is! Map<String, dynamic>) {
        final msg = pairJson is Map<String, dynamic> ? (pairJson['error'] as String?) : null;
        throw HttpException(msg ?? 'Pairing rejected (HTTP ${pairRes.statusCode})');
      }

      final token = (pairJson['token'] as String?) ?? '';
      final videoTitle = (pairJson['title'] as String?) ?? 'Encrypted Video';
      final expectedSize = (pairJson['size'] as num?)?.toInt() ?? 0;
      final expectedSha = (pairJson['sha256'] as String?) ?? '';

      if (token.isEmpty) {
        throw const HttpException('Sender returned an invalid transfer token');
      }

      // Step 2: Stream encrypted `.ucpv` container over Wi-Fi into private temp vault file
      _receiveState = WifiReceiveState(
        stage: WifiReceiveStage.transferring,
        videoTitle: videoTitle,
        peerAddress: '$cleanIp:$port',
        totalBytes: expectedSize,
      );
      _safeNotify();

      final vaultDir = await vault.getVaultDir();
      rxFile = File(p.join(vaultDir.path, 'rx_${const Uuid().v4()}.ucpv.part'));
      final sink = rxFile.openWrite();

      final dlReq = await client.getUrl(Uri.parse('http://$cleanIp:$port/download/$token'));
      final dlRes = await dlReq.close();
      if (dlRes.statusCode != HttpStatus.ok) {
        await sink.close();
        throw HttpException('Transfer failed (HTTP ${dlRes.statusCode})');
      }

      final totalBytes = dlRes.contentLength > 0 ? dlRes.contentLength : expectedSize;
      var received = 0;
      var windowBytes = 0;
      var lastTick = DateTime.now();

      try {
        await for (final chunk in dlRes) {
          sink.add(chunk);
          received += chunk.length;
          windowBytes += chunk.length;

          final now = DateTime.now();
          final elapsedMs = now.difference(lastTick).inMilliseconds;
          if (elapsedMs >= 250) {
            final bps = (windowBytes * 1000.0) / elapsedMs;
            windowBytes = 0;
            lastTick = now;
            _receiveState = WifiReceiveState(
              stage: WifiReceiveStage.transferring,
              videoTitle: videoTitle,
              peerAddress: '$cleanIp:$port',
              receivedBytes: received,
              totalBytes: totalBytes > 0 ? totalBytes : received,
              speedBytesPerSec: bps,
            );
            _safeNotify();
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      // Step 3: Verify SHA-256 + AES-256-GCM `.ucpv` cryptographic authenticity
      _receiveState = WifiReceiveState(
        stage: WifiReceiveStage.verifying,
        videoTitle: videoTitle,
        peerAddress: '$cleanIp:$port',
        receivedBytes: received,
        totalBytes: received,
      );
      _safeNotify();

      if (expectedSha.isNotEmpty) {
        final actualSha = await UcpvVaultCodec.sha256File(rxFile);
        if (!AesGcmEngine.constantTimeEquals(utf8.encode(actualSha), utf8.encode(expectedSha))) {
          throw const VaultAuthenticationException('Wi-Fi transfer checksum mismatch — file corrupted');
        }
      }

      final imported = await vault.importEncryptedContainer(
        rxFile,
        viaWifi: true,
        moveSource: true,
        forceSoftware: forceSoftwareCrypto,
      );
      rxFile = null;

      _receiveState = WifiReceiveState(
        stage: WifiReceiveStage.completed,
        videoTitle: imported.title,
        peerAddress: '$cleanIp:$port',
        receivedBytes: imported.encryptedBytes,
        totalBytes: imported.encryptedBytes,
        importedVideo: imported,
      );
      _safeNotify();
      return imported;
    } catch (e) {
      if (rxFile != null) {
        try {
          if (await rxFile.exists()) await rxFile.delete();
        } catch (_) {}
      }
      _receiveState = WifiReceiveState(
        stage: WifiReceiveStage.failed,
        peerAddress: '$cleanIp:$port',
        error: e.toString().replaceFirst('Exception: ', ''),
      );
      _safeNotify();
      rethrow;
    } finally {
      client.close(force: true);
      if (_activeClient == client) _activeClient = null;
      if (!isHosting) {
        await NativeSecurityChannel.setKeepScreenOn(false);
      }
    }
  }

  void cancelReceive() {
    _activeClient?.close(force: true);
    _activeClient = null;
    _receiveState = const WifiReceiveState();
    _safeNotify();
  }

  void resetReceiveState() {
    _receiveState = const WifiReceiveState();
    _safeNotify();
  }

  String _generateSixDigitPin() {
    final rng = Random.secure();
    final value = rng.nextInt(1000000);
    return value.toString().padLeft(6, '0');
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stopHosting());
    unawaited(stopDiscovery());
    _activeClient?.close(force: true);
    super.dispose();
  }
}
