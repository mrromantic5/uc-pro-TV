import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/security/aes_gcm_engine.dart';
import '../../core/security/ucpv_vault_codec.dart';

/// Ephemeral, token-authenticated `127.0.0.1` HTTP Range streaming decryptor.
///
/// Serves decrypted video bytes directly from `.ucpv` containers to the in-app
/// hardware video player (ExoPlayer / AVPlayer) with full `206 Partial Content`
/// seeking and ZERO plaintext bytes ever written to disk.
class LoopbackStreamServer {
  HttpServer? _server;
  String? _sessionToken;
  File? _activeFile;
  UcpvHeader? _activeHeader;
  bool _forceSoftware = false;

  bool get isRunning => _server != null;

  /// Starts streaming [encryptedFile] and returns the ephemeral loopback stream URI.
  Future<Uri> startForFile(File encryptedFile, {bool forceSoftware = false}) async {
    await stop();
    _forceSoftware = forceSoftware;

    // Authenticate & parse container header before binding port.
    final header = await UcpvVaultCodec.inspectFile(encryptedFile, forceSoftware: forceSoftware);

    final tokenBytes = AesGcmEngine.randomBytes(32);
    final token = base64Url.encode(tokenBytes).replaceAll('=', '');

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: false);
    _server = server;
    _sessionToken = token;
    _activeFile = encryptedFile;
    _activeHeader = header;

    server.listen(_handleRequest, cancelOnError: false);

    return Uri.parse('http://127.0.0.1:${server.port}/stream/$token/${header.metadata.id}.mp4');
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    try {
      // Strictly reject any non-loopback peer.
      final remote = req.connectionInfo?.remoteAddress;
      if (remote == null || !remote.isLoopback) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }

      if (req.method != 'GET' && req.method != 'HEAD') {
        res.statusCode = HttpStatus.methodNotAllowed;
        await res.close();
        return;
      }

      final segments = req.uri.pathSegments;
      final expectedToken = _sessionToken;
      final file = _activeFile;
      final header = _activeHeader;

      if (segments.length < 3 ||
          segments[0] != 'stream' ||
          expectedToken == null ||
          file == null ||
          header == null) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }

      if (!AesGcmEngine.constantTimeEquals(utf8.encode(segments[1]), utf8.encode(expectedToken))) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }

      final totalLen = header.plaintextLength;
      final mime = header.metadata.mimeType.isNotEmpty ? header.metadata.mimeType : 'video/mp4';

      var start = 0;
      var end = totalLen > 0 ? totalLen - 1 : 0;
      var isPartial = false;

      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null && rangeHeader.startsWith('bytes=') && totalLen > 0) {
        final spec = rangeHeader.substring(6).split(',').first.trim();
        final dash = spec.indexOf('-');
        if (dash >= 0) {
          final left = spec.substring(0, dash).trim();
          final right = spec.substring(dash + 1).trim();
          if (left.isEmpty && right.isNotEmpty) {
            final suffix = int.tryParse(right) ?? 0;
            start = (totalLen - suffix).clamp(0, totalLen - 1);
            end = totalLen - 1;
          } else {
            start = int.tryParse(left) ?? 0;
            end = right.isNotEmpty ? (int.tryParse(right) ?? (totalLen - 1)) : (totalLen - 1);
          }

          if (start < 0 || start >= totalLen || end < start) {
            res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
            res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$totalLen');
            await res.close();
            return;
          }
          if (end >= totalLen) end = totalLen - 1;
          isPartial = true;
        }
      }

      final contentLength = totalLen == 0 ? 0 : (end - start + 1);
      res.statusCode = isPartial ? HttpStatus.partialContent : HttpStatus.ok;
      res.headers.set(HttpHeaders.contentTypeHeader, mime);
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      res.headers.set(HttpHeaders.contentLengthHeader, contentLength);
      res.headers.set(HttpHeaders.cacheControlHeader, 'no-store, no-cache, must-revalidate');
      res.headers.set('X-Content-Type-Options', 'nosniff');
      if (isPartial) {
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$totalLen');
      }

      if (req.method == 'HEAD' || contentLength == 0) {
        await res.close();
        return;
      }

      // Open a dedicated RandomAccessFile per HTTP request so concurrent seeks from ExoPlayer
      // never race on file seek position!
      final raf = await file.open(mode: FileMode.read);
      try {
        await for (final chunk in UcpvVaultCodec.decryptRange(
          raf: raf,
          header: header,
          start: start,
          end: end,
          forceSoftware: _forceSoftware,
        )) {
          res.add(chunk);
          await res.flush();
        }
      } on SocketException {
        // Player cancelled range request while scrubbing — normal behavior.
      } on HttpException {
        // Client closed connection early.
      } finally {
        await raf.close();
      }
      await res.close();
    } catch (_) {
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _sessionToken = null;
    _activeFile = null;
    _activeHeader = null;
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (_) {}
    }
  }
}
