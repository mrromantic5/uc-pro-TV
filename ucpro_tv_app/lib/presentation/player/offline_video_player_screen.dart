import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:video_player/video_player.dart';

import '../../core/platform/native_security_channel.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/vault_video.dart';
import '../../data/services/loopback_stream_server.dart';
import '../../data/services/vault_repository.dart';
import '../widgets/ucp_brand_widgets.dart';

/// Netflix-grade offline hardware-accelerated video player.
///
/// Decrypts `.ucpv` AES-256-GCM chunks on the fly over an authenticated `127.0.0.1`
/// loopback stream — ZERO plaintext ever touches disk.
class OfflineVideoPlayerScreen extends StatefulWidget {
  final VaultVideo video;
  final VaultRepository vault;

  const OfflineVideoPlayerScreen({
    super.key,
    required this.video,
    required this.vault,
  });

  @override
  State<OfflineVideoPlayerScreen> createState() => _OfflineVideoPlayerScreenState();
}

class _OfflineVideoPlayerScreenState extends State<OfflineVideoPlayerScreen> {
  final LoopbackStreamServer _streamServer = LoopbackStreamServer();
  VideoPlayerController? _controller;

  bool _initializing = true;
  String? _error;
  bool _showHud = true;
  bool _locked = false;
  bool _fillScreen = false;
  double _playbackSpeed = 1.0;
  String? _seekRippleLabel;

  Timer? _hudTimer;
  Timer? _progressTimer;
  Timer? _rippleTimer;

  static const List<double> _speeds = <double>[0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  void initState() {
    super.initState();
    _enterCinemaChrome();
    unawaited(_bootPlayer());
  }

  void _enterCinemaChrome() {
    unawaited(NativeSecurityChannel.setKeepScreenOn(true));
    unawaited(NativeSecurityChannel.setSecureFlag(widget.vault.screenProtectionEnabled));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    unawaited(
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
  }

  void _restoreChrome() {
    unawaited(NativeSecurityChannel.setKeepScreenOn(false));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    unawaited(
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
  }

  Future<void> _bootPlayer() async {
    try {
      final file = File(widget.video.encryptedFilePath);
      if (!await file.exists()) {
        throw const FileSystemException('Encrypted vault file is missing.');
      }

      final streamUri = await _streamServer.startForFile(file);
      final controller = VideoPlayerController.networkUrl(streamUri);
      await controller.initialize();

      // Resume from last saved position if > 5s and not at very end
      if (widget.video.lastPositionMs > 5000 &&
          controller.value.duration.inMilliseconds > widget.video.lastPositionMs + 10000) {
        await controller.seekTo(Duration(milliseconds: widget.video.lastPositionMs));
      }

      await controller.play();
      controller.addListener(_onVideoTick);

      if (!mounted) {
        await controller.dispose();
        await _streamServer.stop();
        return;
      }

      setState(() {
        _controller = controller;
        _initializing = false;
      });

      _scheduleHudHide();
      _progressTimer = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(_saveProgress()));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _onVideoTick() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _saveProgress() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final posMs = c.value.position.inMilliseconds;
    final durMs = c.value.duration.inMilliseconds;
    if (durMs > 0) {
      await widget.vault.updatePlaybackProgress(widget.video.id, posMs, durMs);
    }
  }

  void _toggleHud() {
    setState(() => _showHud = !_showHud);
    if (_showHud) {
      _scheduleHudHide();
    } else {
      _hudTimer?.cancel();
    }
  }

  void _scheduleHudHide() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      if (_controller?.value.isPlaying ?? false) {
        setState(() => _showHud = false);
      }
    });
  }

  Future<void> _togglePlayPause() async {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
      _hudTimer?.cancel();
    } else {
      await c.play();
      _scheduleHudHide();
    }
    setState(() {});
  }

  Future<void> _seekBy(int deltaSeconds) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final target = c.value.position + Duration(seconds: deltaSeconds);
    final clamped = Duration(
      milliseconds: target.inMilliseconds.clamp(0, c.value.duration.inMilliseconds),
    );
    await c.seekTo(clamped);

    _rippleTimer?.cancel();
    setState(() {
      _seekRippleLabel = deltaSeconds > 0 ? '+${deltaSeconds}s' : '${deltaSeconds}s';
    });
    _rippleTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _seekRippleLabel = null);
    });
    _scheduleHudHide();
  }

  Future<void> _cycleSpeed() async {
    final c = _controller;
    if (c == null) return;
    final nextIdx = (_speeds.indexOf(_playbackSpeed) + 1) % _speeds.length;
    final nextSpeed = _speeds[nextIdx];
    await c.setPlaybackSpeed(nextSpeed);
    setState(() => _playbackSpeed = nextSpeed);
    _scheduleHudHide();
  }

  String _fmt(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 359999);
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _hudTimer?.cancel();
    _progressTimer?.cancel();
    _rippleTimer?.cancel();
    unawaited(_saveProgress());
    final c = _controller;
    c?.removeListener(_onVideoTick);
    unawaited(c?.dispose());
    unawaited(_streamServer.stop());
    _restoreChrome();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final initialized = c != null && c.value.isInitialized;
    final duration = initialized ? c.value.duration : Duration.zero;
    final position = initialized ? c.value.position : Duration.zero;
    final isPlaying = initialized && c.value.isPlaying;
    final isBuffering = initialized && c.value.isBuffering;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleHud,
        onDoubleTapDown: (details) {
          if (_locked || !initialized) return;
          final halfWidth = MediaQuery.sizeOf(context).width / 2;
          if (details.globalPosition.dx < halfWidth) {
            unawaited(_seekBy(-10));
          } else {
            unawaited(_seekBy(10));
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Video surface
            if (_error != null)
              _buildErrorState()
            else if (_initializing || !initialized)
              _buildLoadingState()
            else
              Center(
                child: _fillScreen
                    ? SizedBox.expand(
                        child: FittedBox(
                          fit: BoxFit.cover,
                          clipBehavior: Clip.hardEdge,
                          child: SizedBox(
                            width: c.value.size.width > 0 ? c.value.size.width : 1280,
                            height: c.value.size.height > 0 ? c.value.size.height : 720,
                            child: VideoPlayer(c),
                          ),
                        ),
                      )
                    : AspectRatio(
                        aspectRatio: c.value.aspectRatio > 0 ? c.value.aspectRatio : 16 / 9,
                        child: VideoPlayer(c),
                      ),
              ),

            if (isBuffering && _error == null)
              const Center(
                child: CircularProgressIndicator(color: AppTheme.red, strokeWidth: 3),
              ),

            // Double-tap seek feedback indicator
            if (_seekRippleLabel != null)
              Center(
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 10.h),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(24.r),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Text(
                    _seekRippleLabel!,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18.sp,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),

            // Netflix-style Cinema HUD Overlay
            if (_error == null)
              AnimatedOpacity(
                opacity: _showHud ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 220),
                child: IgnorePointer(
                  ignoring: !_showHud,
                  child: Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0xCC000000),
                          Color(0x22000000),
                          Color(0x22000000),
                          Color(0xDD000000),
                        ],
                        stops: [0.0, 0.28, 0.68, 1.0],
                      ),
                    ),
                    child: SafeArea(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 18.w, vertical: 10.h),
                        child: _locked
                            ? _buildLockedOverlay()
                            : Column(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  _buildTopBar(),
                                  if (initialized) _buildCenterControls(isPlaying),
                                  if (initialized) _buildBottomBar(position, duration),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Row(
      children: [
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: Icon(Icons.arrow_back_rounded, color: Colors.white, size: 24.sp),
        ),
        SizedBox(width: 6.w),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.video.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15.sp,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (widget.video.subtitle.isNotEmpty)
                Text(
                  '${widget.video.subtitle} • ${widget.video.quality}',
                  style: TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 11.5.sp,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
        const SecurityBadgeChip(
          label: 'AES-256 OFFLINE',
          icon: Icons.verified_user_rounded,
          color: AppTheme.green,
        ),
        SizedBox(width: 8.w),
        IconButton(
          tooltip: 'Lock Controls',
          onPressed: () => setState(() => _locked = true),
          icon: Icon(Icons.lock_open_rounded, color: Colors.white70, size: 20.sp),
        ),
      ],
    );
  }

  Widget _buildCenterControls(bool isPlaying) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _circleAction(
          icon: Icons.replay_10_rounded,
          size: 46.r,
          iconSize: 28.sp,
          onTap: () => unawaited(_seekBy(-10)),
        ),
        SizedBox(width: 34.w),
        _circleAction(
          icon: isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
          size: 62.r,
          iconSize: 38.sp,
          filled: true,
          onTap: () => unawaited(_togglePlayPause()),
        ),
        SizedBox(width: 34.w),
        _circleAction(
          icon: Icons.forward_10_rounded,
          size: 46.r,
          iconSize: 28.sp,
          onTap: () => unawaited(_seekBy(10)),
        ),
      ],
    );
  }

  Widget _circleAction({
    required IconData icon,
    required double size,
    required double iconSize,
    required VoidCallback onTap,
    bool filled = false,
  }) {
    return Material(
      color: filled ? Colors.white.withValues(alpha: 0.92) : Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: filled ? Colors.black : Colors.white, size: iconSize),
        ),
      ),
    );
  }

  Widget _buildBottomBar(Duration position, Duration duration) {
    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
    final curMs = position.inMilliseconds.clamp(0, duration.inMilliseconds).toDouble();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              _fmt(position),
              style: TextStyle(
                color: Colors.white,
                fontSize: 11.5.sp,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: AppTheme.red,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: AppTheme.red,
                  trackHeight: 3.5.h,
                  thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6.5.r),
                  overlayShape: RoundSliderOverlayShape(overlayRadius: 14.r),
                ),
                child: Slider(
                  value: curMs,
                  max: maxMs,
                  onChanged: (v) {
                    _controller?.seekTo(Duration(milliseconds: v.round()));
                    _scheduleHudHide();
                  },
                ),
              ),
            ),
            Text(
              _fmt(duration),
              style: TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 11.5.sp,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton.icon(
              onPressed: () => unawaited(_cycleSpeed()),
              icon: Icon(Icons.speed_rounded, color: Colors.white, size: 16.sp),
              label: Text(
                '${_playbackSpeed}x',
                style: TextStyle(color: Colors.white, fontSize: 12.sp, fontWeight: FontWeight.w700),
              ),
            ),
            SizedBox(width: 8.w),
            TextButton.icon(
              onPressed: () {
                setState(() => _fillScreen = !_fillScreen);
                _scheduleHudHide();
              },
              icon: Icon(
                _fillScreen ? Icons.fit_screen_rounded : Icons.aspect_ratio_rounded,
                color: Colors.white,
                size: 16.sp,
              ),
              label: Text(
                _fillScreen ? 'Zoom' : 'Fit',
                style: TextStyle(color: Colors.white, fontSize: 12.sp, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildLockedOverlay() {
    return Align(
      alignment: Alignment.centerRight,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.black.withValues(alpha: 0.72),
          foregroundColor: Colors.white,
          side: const BorderSide(color: Colors.white30),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24.r)),
        ),
        onPressed: () {
          setState(() => _locked = false);
          _scheduleHudHide();
        },
        icon: Icon(Icons.lock_rounded, size: 18.sp),
        label: Text('Unlock', style: TextStyle(fontSize: 12.5.sp, fontWeight: FontWeight.w700)),
      ),
    );
  }

  Widget _buildLoadingState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: AppTheme.red, strokeWidth: 3),
          SizedBox(height: 14.h),
          Text(
            'Authenticating AES-256-GCM vault stream…',
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.sp, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 28.w),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.gpp_bad_rounded, color: AppTheme.red, size: 46.sp),
            SizedBox(height: 12.h),
            Text(
              'Unable to Decrypt Video',
              style: TextStyle(color: Colors.white, fontSize: 17.sp, fontWeight: FontWeight.w800),
            ),
            SizedBox(height: 6.h),
            Text(
              _error ?? 'Container authentication failed.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5.sp),
            ),
            SizedBox(height: 18.h),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.red, foregroundColor: Colors.white),
              onPressed: () => Navigator.of(context).pop(),
              child: Text('Back to Vault', style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }
}
