import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/app_config.dart';
import '../../core/platform/native_security_channel.dart';
import '../../core/security/ucpv_vault_codec.dart';
import '../models/download_task.dart';
import '../models/vault_video.dart';
import 'vault_repository.dart';

/// Streaming AES-256-GCM download manager.
///
/// Downloads video streams directly into `.ucpv` encrypted vault containers
/// chunk-by-chunk (64 KiB bounded RAM, zero plaintext bytes ever touching disk).
class EncryptedDownloadManager extends ChangeNotifier {
  static const int _maxConcurrent = 2;

  final VaultRepository vault;
  final Dio _dio;

  final List<DownloadTask> _tasks = <DownloadTask>[];
  final Map<String, CancelToken> _cancelTokens = <String, CancelToken>{};
  int _activeCount = 0;
  bool _disposed = false;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  EncryptedDownloadManager({
    required this.vault,
    Dio? dio,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 25),
                receiveTimeout: const Duration(minutes: 20),
                followRedirects: true,
                maxRedirects: 8,
                headers: const <String, String>{
                  'User-Agent':
                      'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36 UCPROTV/1.0',
                  'Accept': '*/*',
                },
              ),
            );

  List<DownloadTask> get tasks => List<DownloadTask>.unmodifiable(_tasks);

  List<DownloadTask> get activeTasks =>
      _tasks.where((t) => t.isActive || t.status == DownloadStatus.failed).toList();

  int get activeCount => _tasks.where((t) => t.isActive).length;

  /// Enqueues an encrypted video download. Deduplicates active downloads for the same URL.
  DownloadTask enqueue({
    required String url,
    required String title,
    String subtitle = '',
    String quality = 'HD',
    String posterUrl = '',
    String referer = AppConfig.baseWebUrl,
  }) {
    final existing = _tasks.cast<DownloadTask?>().firstWhere(
          (t) => t != null && t.url == url && t.isActive,
          orElse: () => null,
        );
    if (existing != null) return existing;

    final task = DownloadTask(
      id: const Uuid().v4(),
      url: url.trim(),
      title: title.trim().isEmpty ? 'UCPRO Video' : title.trim(),
      subtitle: subtitle.trim(),
      quality: quality.trim().isEmpty ? 'HD' : quality.trim(),
      posterUrl: posterUrl.trim(),
      referer: referer.trim().isEmpty ? AppConfig.baseWebUrl : referer.trim(),
      status: DownloadStatus.queued,
    );

    _tasks.insert(0, task);
    _safeNotify();
    _pumpQueue();
    return task;
  }

  void cancel(String taskId) {
    _cancelTokens[taskId]?.cancel('Cancelled by user');
    _updateTask(taskId, (t) => t.copyWith(status: DownloadStatus.cancelled, speedBytesPerSec: 0));
  }

  void retry(String taskId) {
    final idx = _tasks.indexWhere((t) => t.id == taskId);
    if (idx < 0) return;
    _tasks[idx] = _tasks[idx].copyWith(
      status: DownloadStatus.queued,
      receivedBytes: 0,
      speedBytesPerSec: 0,
      clearError: true,
    );
    _safeNotify();
    _pumpQueue();
  }

  void dismissTask(String taskId) {
    _cancelTokens[taskId]?.cancel('Dismissed');
    _cancelTokens.remove(taskId);
    _tasks.removeWhere((t) => t.id == taskId);
    _safeNotify();
  }

  void _pumpQueue() {
    while (_activeCount < _maxConcurrent) {
      final nextIdx = _tasks.indexWhere((t) => t.status == DownloadStatus.queued);
      if (nextIdx < 0) break;
      final task = _tasks[nextIdx];
      _activeCount++;
      unawaited(_runTask(task));
    }
    unawaited(NativeSecurityChannel.setKeepScreenOn(_activeCount > 0));
  }

  Future<void> _runTask(DownloadTask initialTask) async {
    final cancelToken = CancelToken();
    _cancelTokens[initialTask.id] = cancelToken;

    _updateTask(
      initialTask.id,
      (t) => t.copyWith(status: DownloadStatus.downloading, receivedBytes: 0, clearError: true),
    );

    final targetFile = await vault.allocateEncryptedFile(initialTask.id);
    UcpvVaultWriter? writer;

    try {
      final response = await _openStreamWithFallback(initialTask, cancelToken);
      final totalLenHeader = response.headers.value(Headers.contentLengthHeader);
      final totalBytes = int.tryParse(totalLenHeader ?? '') ?? 0;
      final mimeHeader = response.headers.value(Headers.contentTypeHeader) ?? 'video/mp4';
      final cleanMime = mimeHeader.split(';').first.trim();

      if (cleanMime.startsWith('text/html') || cleanMime.startsWith('application/json')) {
        throw const FormatException('Download link expired or returned non-video response');
      }

      final metadata = UcpvMetadata(
        id: initialTask.id,
        title: initialTask.title,
        subtitle: initialTask.subtitle,
        quality: initialTask.quality,
        mimeType: cleanMime.startsWith('video/') ? cleanMime : 'video/mp4',
        posterUrl: initialTask.posterUrl,
        createdAt: DateTime.now().toUtc(),
      );

      writer = UcpvVaultWriter(targetFile: targetFile, metadata: metadata);
      await writer.open();

      final stream = response.data?.stream;
      if (stream == null) {
        throw const FormatException('Empty response stream');
      }

      var received = 0;
      var windowBytes = 0;
      var lastTick = DateTime.now();

      await for (final chunk in stream) {
        if (cancelToken.isCancelled) {
          throw DioException.requestCancelled(requestOptions: response.requestOptions, reason: 'Cancelled');
        }
        await writer.addBytes(chunk);
        received += chunk.length;
        windowBytes += chunk.length;

        final now = DateTime.now();
        final elapsedMs = now.difference(lastTick).inMilliseconds;
        if (elapsedMs >= 300) {
          final bps = (windowBytes * 1000.0) / elapsedMs;
          windowBytes = 0;
          lastTick = now;
          _updateTask(
            initialTask.id,
            (t) => t.copyWith(
              receivedBytes: received,
              totalBytes: totalBytes > 0 ? totalBytes : received,
              speedBytesPerSec: bps,
            ),
          );
        }
      }

      if (received == 0) {
        throw const FormatException('Downloaded video was empty (0 bytes)');
      }

      _updateTask(
        initialTask.id,
        (t) => t.copyWith(
          status: DownloadStatus.finalizing,
          receivedBytes: received,
          totalBytes: totalBytes > 0 ? totalBytes : received,
          speedBytesPerSec: 0,
        ),
      );

      final header = await writer.finish();
      final stat = await targetFile.stat();
      final digest = await UcpvVaultCodec.sha256File(targetFile);
      final localPosterPath = await _cachePosterPrivately(initialTask.id, initialTask.posterUrl);

      final video = VaultVideo(
        id: initialTask.id,
        title: initialTask.title,
        subtitle: initialTask.subtitle,
        quality: initialTask.quality,
        mimeType: metadata.mimeType,
        posterUrl: initialTask.posterUrl,
        localPosterPath: localPosterPath,
        encryptedFilePath: targetFile.path,
        plaintextBytes: header.plaintextLength,
        encryptedBytes: stat.size,
        sha256: digest,
        createdAt: metadata.createdAt,
      );

      await vault.addOrUpdate(video);

      _updateTask(
        initialTask.id,
        (t) => t.copyWith(
          status: DownloadStatus.completed,
          receivedBytes: received,
          totalBytes: received,
          speedBytesPerSec: 0,
        ),
      );

      // Automatically clean completed banner from active queue after brief confirmation.
      Timer(const Duration(seconds: 4), () {
        _tasks.removeWhere((t) => t.id == initialTask.id && t.status == DownloadStatus.completed);
        _safeNotify();
      });
    } on DioException catch (e) {
      await writer?.abort();
      if (CancelToken.isCancel(e)) {
        _updateTask(initialTask.id, (t) => t.copyWith(status: DownloadStatus.cancelled, speedBytesPerSec: 0));
      } else {
        _updateTask(
          initialTask.id,
          (t) => t.copyWith(
            status: DownloadStatus.failed,
            speedBytesPerSec: 0,
            error: e.message ?? 'Network error during encrypted download',
          ),
        );
      }
    } catch (e) {
      await writer?.abort();
      _updateTask(
        initialTask.id,
        (t) => t.copyWith(
          status: DownloadStatus.failed,
          speedBytesPerSec: 0,
          error: e.toString().replaceFirst('Exception: ', ''),
        ),
      );
    } finally {
      _cancelTokens.remove(initialTask.id);
      _activeCount = (_activeCount - 1).clamp(0, _maxConcurrent);
      _pumpQueue();
    }
  }

  /// Tries direct HTTPS download first; automatically falls back to UCPRO relay if CDN rejects headers.
  Future<Response<ResponseBody>> _openStreamWithFallback(
    DownloadTask task,
    CancelToken cancelToken,
  ) async {
    final uri = Uri.tryParse(task.url);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw const FormatException('Invalid download URL');
    }

    // Upgrade http to https where applicable for strict transport security.
    final primaryUrl = uri.scheme == 'http' ? uri.replace(scheme: 'https').toString() : task.url;

    try {
      return await _dio.get<ResponseBody>(
        primaryUrl,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: <String, String>{
            'Referer': task.referer,
            'Origin': Uri.parse(task.referer).origin,
          },
          validateStatus: (code) => code != null && code >= 200 && code < 300,
        ),
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      if (primaryUrl.startsWith(AppConfig.relayEndpoint)) rethrow;

      // Fallback via UCPRO TV's own HTTPS relay with required provider headers.
      final relayUri = Uri.parse(AppConfig.relayEndpoint).replace(
        queryParameters: <String, String>{
          'u': task.url,
          'r': task.referer,
        },
      );
      return _dio.get<ResponseBody>(
        relayUri.toString(),
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          validateStatus: (code) => code != null && code >= 200 && code < 300,
        ),
      );
    }
  }

  /// Downloads thumbnail poster privately so offline vault shows full artwork without internet.
  Future<String> _cachePosterPrivately(String id, String posterUrl) async {
    if (posterUrl.isEmpty) return '';
    try {
      final uri = Uri.tryParse(posterUrl);
      if (uri == null || !uri.hasScheme) return '';
      final dst = await vault.allocatePosterFile(id);
      await _dio.download(
        posterUrl,
        dst.path,
        options: Options(receiveTimeout: const Duration(seconds: 15)),
      );
      if (await dst.exists() && await dst.length() > 0) {
        return dst.path;
      }
    } catch (_) {
      // Poster is optional; fallback artwork renders gracefully.
    }
    return '';
  }

  void _updateTask(String id, DownloadTask Function(DownloadTask) mutate) {
    final idx = _tasks.indexWhere((t) => t.id == id);
    if (idx < 0) return;
    _tasks[idx] = mutate(_tasks[idx]);
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final token in _cancelTokens.values) {
      token.cancel('Disposed');
    }
    _cancelTokens.clear();
    super.dispose();
  }
}
