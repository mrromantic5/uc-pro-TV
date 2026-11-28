import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/vault_video.dart';
import '../../data/models/wifi_peer.dart';
import '../../data/services/vault_repository.dart';
import '../../data/services/wifi_share_service.dart';
import '../player/offline_video_player_screen.dart';
import '../widgets/ucp_brand_widgets.dart';

/// Peer-to-peer Wi-Fi & Hotspot encrypted video sharing hub (Send + Receive).
///
/// Transfers ONLY AES-256-GCM `.ucpv` containers over LAN/Hotspot Wi-Fi
/// protected by a 6-digit PIN, SHA-256 checksum verification, and UCPV header auth.
class WifiShareScreen extends StatefulWidget {
  final VaultRepository vault;
  final WifiShareService wifiShare;
  final VaultVideo? initialVideoToSend;

  const WifiShareScreen({
    super.key,
    required this.vault,
    required this.wifiShare,
    this.initialVideoToSend,
  });

  @override
  State<WifiShareScreen> createState() => WifiShareScreenState();
}

class WifiShareScreenState extends State<WifiShareScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _shareCodeCtrl = TextEditingController();
  final TextEditingController _ipCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController();
  final TextEditingController _pinCtrl = TextEditingController();

  bool _startingHost = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        if (_tabController.index == 1) {
          unawaited(widget.wifiShare.startDiscovery());
        } else {
          unawaited(widget.wifiShare.stopDiscovery());
        }
      }
    });

    if (widget.initialVideoToSend != null) {
      unawaited(startSendingVideo(widget.initialVideoToSend!));
    }
  }

  /// Programmatically jumps to the Send tab and begins hosting [video] over Wi-Fi.
  Future<void> startSendingVideo(VaultVideo video) async {
    _tabController.animateTo(0);
    setState(() => _startingHost = true);
    try {
      await widget.wifiShare.startHosting(video);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().replaceFirst('SocketException: ', ''),
            style: TextStyle(fontSize: 12.5.sp),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _startingHost = false);
    }
  }

  Future<void> _connectWithShareCode() async {
    final parsed = WifiShareService.parseShareCode(_shareCodeCtrl.text);
    if (parsed == null) {
      _toast('Invalid share code. Expected UCPRO://192.168.x.x:port:PIN');
      return;
    }
    await _runReceive(ip: parsed.ip, port: parsed.port, pin: parsed.pin);
  }

  Future<void> _connectManually() async {
    final ip = _ipCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 0;
    final pin = _pinCtrl.text.trim();
    if (ip.isEmpty || port <= 0 || pin.length != 6) {
      _toast('Enter a valid LAN IP, Port, and 6-digit PIN.');
      return;
    }
    await _runReceive(ip: ip, port: port, pin: pin);
  }

  Future<void> _promptPinForPeer(WifiPeerOffer peer) async {
    final pinInput = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        title: Text(
          'Connect to ${peer.deviceName}',
          style: TextStyle(fontSize: 16.sp, fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${peer.videoTitle} (${peer.quality} • ${peer.formattedSize})',
              style: TextStyle(fontSize: 13.sp, color: AppTheme.textSecondary),
            ),
            SizedBox(height: 14.h),
            TextField(
              controller: pinInput,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              style: TextStyle(
                fontSize: 20.sp,
                fontWeight: FontWeight.w800,
                letterSpacing: 6.w,
                color: Colors.white,
              ),
              textAlign: TextAlign.center,
              decoration: const InputDecoration(
                hintText: '000000',
                labelText: '6-Digit Sender PIN',
                counterText: '',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(fontSize: 13.sp, color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, pinInput.text.trim()),
            child: Text('Receive', style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    pinInput.dispose();

    if (pin != null && pin.length == 6) {
      await _runReceive(ip: peer.ip, port: peer.port, pin: pin);
    }
  }

  Future<void> _runReceive({
    required String ip,
    required int port,
    required String pin,
  }) async {
    FocusScope.of(context).unfocus();
    try {
      final imported = await widget.wifiShare.receiveFromPeer(ip: ip, port: port, pin: pin);
      if (!mounted) return;
      _toast('Saved "${imported.title}" securely to your Offline Vault!');
    } catch (e) {
      if (!mounted) return;
      _toast(e.toString().replaceFirst('HttpException: ', ''));
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg, style: TextStyle(fontSize: 12.5.sp))));
  }

  @override
  void dispose() {
    unawaited(widget.wifiShare.stopDiscovery());
    _tabController.dispose();
    _shareCodeCtrl.dispose();
    _ipCtrl.dispose();
    _portCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[widget.vault, widget.wifiShare]),
      builder: (context, _) {
        return Scaffold(
          backgroundColor: AppTheme.bg,
          appBar: AppBar(
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    'Wi-Fi Share',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 19.sp, fontWeight: FontWeight.w800),
                  ),
                ),
                SizedBox(width: 8.w),
                const SecurityBadgeChip(
                  label: 'ENCRYPTED LAN',
                  icon: Icons.wifi_protected_setup_rounded,
                  color: AppTheme.cyan,
                ),
              ],
            ),
            bottom: TabBar(
              controller: _tabController,
              indicatorColor: AppTheme.red,
              indicatorWeight: 3.h,
              labelColor: Colors.white,
              unselectedLabelColor: AppTheme.textMuted,
              labelStyle: TextStyle(fontSize: 13.5.sp, fontWeight: FontWeight.w800),
              tabs: const [
                Tab(icon: Icon(Icons.upload_rounded), text: 'Send Video'),
                Tab(icon: Icon(Icons.download_rounded), text: 'Receive Video'),
              ],
            ),
          ),
          body: TabBarView(
            controller: _tabController,
            children: [
              _buildSendTab(),
              _buildReceiveTab(),
            ],
          ),
        );
      },
    );
  }

  // =========================================================================
  // SEND TAB
  // =========================================================================

  Widget _buildSendTab() {
    final session = widget.wifiShare.hostSession;
    final videos = widget.vault.videos;

    return ListView(
      padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 28.h),
      children: [
        if (_startingHost)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 28.h),
            child: const Center(child: CircularProgressIndicator(color: AppTheme.red)),
          )
        else if (session != null)
          _buildActiveHostCard(session),

        SizedBox(height: session != null ? 20.h : 4.h),
        Text(
          session != null ? 'SWITCH SHARED VIDEO' : 'SELECT AN ENCRYPTED VIDEO TO SHARE OVER WI-FI',
          style: TextStyle(
            fontSize: 11.sp,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.0,
            color: AppTheme.textMuted,
          ),
        ),
        SizedBox(height: 10.h),

        if (videos.isEmpty)
          Container(
            padding: EdgeInsets.all(20.r),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(12.r),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              children: [
                Icon(Icons.video_library_outlined, color: AppTheme.textMuted, size: 32.sp),
                SizedBox(height: 10.h),
                Text(
                  'No encrypted videos in your Vault yet.',
                  style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 4.h),
                Text(
                  'Download a movie or series in UCPRO TV first, then share it offline over Wi-Fi or Hotspot.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.sp, color: AppTheme.textSecondary),
                ),
              ],
            ),
          )
        else
          ...videos.map((v) {
            final isHostingThis = session?.video.id == v.id;
            return Padding(
              padding: EdgeInsets.only(bottom: 10.h),
              child: Material(
                color: isHostingThis ? const Color(0xFF221517) : AppTheme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.r),
                  side: BorderSide(
                    color: isHostingThis ? AppTheme.red : AppTheme.border,
                    width: isHostingThis ? 1.4.w : 1.w,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                contentPadding: EdgeInsets.symmetric(horizontal: 12.w, vertical: 6.h),
                leading: VaultPosterThumb(
                  localPath: v.localPosterPath,
                  remoteUrl: v.posterUrl,
                  width: 46.w,
                  height: 64.h,
                  radius: 6,
                ),
                title: Text(
                  v.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '${v.quality} • ${v.formattedSize} • AES-256 .ucpv',
                  style: TextStyle(fontSize: 11.5.sp, color: AppTheme.textSecondary),
                ),
                trailing: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isHostingThis ? AppTheme.surfaceElevated : AppTheme.red,
                    foregroundColor: Colors.white,
                    padding: EdgeInsets.symmetric(horizontal: 12.w),
                    minimumSize: Size(0, 34.h),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8.r)),
                  ),
                  onPressed: () {
                    if (isHostingThis) {
                      unawaited(widget.wifiShare.stopHosting());
                    } else {
                      unawaited(startSendingVideo(v));
                    }
                  },
                  child: Text(
                    isHostingThis ? 'Stop' : 'Share',
                    style: TextStyle(fontSize: 12.sp, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ),
          );
          }),
      ],
    );
  }

  Widget _buildActiveHostCard(WifiHostSession session) {
    return Container(
      padding: EdgeInsets.all(16.r),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF221518), Color(0xFF171717)],
        ),
        borderRadius: BorderRadius.circular(16.r),
        border: Border.all(color: AppTheme.red.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10.w,
                height: 10.w,
                decoration: BoxDecoration(
                  color: session.lockedOut ? AppTheme.red : AppTheme.green,
                  shape: BoxShape.circle,
                ),
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: Text(
                  session.lockedOut
                      ? 'LOCKED — TOO MANY WRONG PIN ATTEMPTS'
                      : 'BROADCASTING ON WI-FI / HOTSPOT',
                  style: TextStyle(
                    fontSize: 11.sp,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: session.lockedOut ? AppTheme.red : AppTheme.green,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => unawaited(widget.wifiShare.stopHosting()),
                child: Text('Stop', style: TextStyle(color: AppTheme.red, fontSize: 12.5.sp, fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          SizedBox(height: 6.h),
          Text(
            session.video.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16.sp, fontWeight: FontWeight.w800, color: Colors.white),
          ),
          SizedBox(height: 14.h),

          // Big 6-Digit PIN box
          Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(vertical: 14.h, horizontal: 14.w),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(12.r),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              children: [
                Text(
                  '6-DIGIT PAIRING PIN',
                  style: TextStyle(
                    fontSize: 10.5.sp,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                    color: AppTheme.textMuted,
                  ),
                ),
                SizedBox(height: 6.h),
                Text(
                  '${session.pin.substring(0, 3)}  ${session.pin.substring(3)}',
                  style: TextStyle(
                    fontSize: 32.sp,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 4.w,
                    color: Colors.white,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                SizedBox(height: 8.h),
                Text(
                  'Address: ${session.ip}:${session.port}',
                  style: TextStyle(
                    fontSize: 12.5.sp,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.cyan,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),

          SizedBox(height: 12.h),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: AppTheme.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8.r)),
                  ),
                  onPressed: () {
                    unawaited(Clipboard.setData(ClipboardData(text: session.shareCode)));
                    _toast('Copied Wi-Fi share code!');
                  },
                  icon: Icon(Icons.copy_rounded, size: 16.sp),
                  label: Text('Copy Code', style: TextStyle(fontSize: 12.5.sp, fontWeight: FontWeight.w700)),
                ),
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: AppTheme.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8.r)),
                  ),
                  onPressed: () {
                    unawaited(
                      Share.share(
                        'Join the same Wi-Fi/Hotspot, open UCPRO TV → Wi-Fi Share → Receive, and paste:\n${session.shareCode}',
                      ),
                    );
                  },
                  icon: Icon(Icons.share_rounded, size: 16.sp),
                  label: Text('Send Code', style: TextStyle(fontSize: 12.5.sp, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),

          if (session.bytesSent > 0) ...[
            SizedBox(height: 14.h),
            ClipRRect(
              borderRadius: BorderRadius.circular(4.r),
              child: LinearProgressIndicator(
                value: session.progress,
                minHeight: 5.h,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.green),
              ),
            ),
            SizedBox(height: 6.h),
            Text(
              'Sent ${VaultVideo.formatBytes(session.bytesSent)} / ${VaultVideo.formatBytes(session.totalBytes)}'
              '${session.completedTransfers > 0 ? ' • ${session.completedTransfers} completed' : ''}',
              style: TextStyle(fontSize: 11.5.sp, color: AppTheme.textSecondary),
            ),
          ],
          SizedBox(height: 10.h),
          Text(
            'End-to-end vault lock: transmits encrypted .ucpv bytes directly over Wi-Fi. Playable exclusively inside UCPRO TV.',
            style: TextStyle(fontSize: 11.sp, color: AppTheme.textMuted, height: 1.35),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // RECEIVE TAB
  // =========================================================================

  Widget _buildReceiveTab() {
    final peers = widget.wifiShare.discoveredPeers;
    final rx = widget.wifiShare.receiveState;

    return ListView(
      padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 28.h),
      children: [
        if (rx.stage != WifiReceiveStage.idle) ...[
          _buildReceiveProgressCard(rx),
          SizedBox(height: 18.h),
        ],

        // Nearby Auto-Discovered Devices
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'NEARBY UCPRO DEVICES ON WI-FI',
              style: TextStyle(
                fontSize: 11.sp,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
                color: AppTheme.textMuted,
              ),
            ),
            Row(
              children: [
                SizedBox(
                  width: 12.w,
                  height: 12.w,
                  child: const CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyan),
                ),
                SizedBox(width: 6.w),
                Text('Scanning', style: TextStyle(fontSize: 11.sp, color: AppTheme.cyan, fontWeight: FontWeight.w700)),
              ],
            ),
          ],
        ),
        SizedBox(height: 10.h),

        if (peers.isEmpty)
          Container(
            padding: EdgeInsets.all(16.r),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(12.r),
              border: Border.all(color: AppTheme.border),
            ),
            child: Row(
              children: [
                Icon(Icons.radar_rounded, color: AppTheme.cyan, size: 26.sp),
                SizedBox(width: 12.w),
                Expanded(
                  child: Text(
                    'Connect both phones to the same Wi-Fi or mobile hotspot and open Send Video on the other phone to see it here automatically.',
                    style: TextStyle(fontSize: 12.sp, color: AppTheme.textSecondary, height: 1.4),
                  ),
                ),
              ],
            ),
          )
        else
          ...peers.map(
            (peer) => Padding(
              padding: EdgeInsets.only(bottom: 10.h),
              child: Material(
                color: AppTheme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.r),
                  side: BorderSide(color: AppTheme.cyan.withValues(alpha: 0.4)),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  contentPadding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 6.h),
                  leading: CircleAvatar(
                    backgroundColor: AppTheme.cyan.withValues(alpha: 0.16),
                    child: Icon(Icons.smartphone_rounded, color: AppTheme.cyan, size: 20.sp),
                  ),
                  title: Text(
                    peer.videoTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(
                    'From ${peer.deviceName} • ${peer.quality} • ${peer.formattedSize}',
                    style: TextStyle(fontSize: 11.5.sp, color: AppTheme.textSecondary),
                  ),
                  trailing: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.cyan,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8.r)),
                    ),
                    onPressed: rx.isBusy ? null : () => unawaited(_promptPinForPeer(peer)),
                    child: Text('Get', style: TextStyle(fontSize: 12.5.sp, fontWeight: FontWeight.w800)),
                  ),
                ),
              ),
            ),
          ),

        SizedBox(height: 22.h),

        // Quick Share Code Paste
        Text(
          'QUICK PASTE SHARE CODE',
          style: TextStyle(
            fontSize: 11.sp,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.0,
            color: AppTheme.textMuted,
          ),
        ),
        SizedBox(height: 8.h),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _shareCodeCtrl,
                style: TextStyle(fontSize: 13.sp, color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'UCPRO://192.168.1.42:54321:123456',
                  suffixIcon: IconButton(
                    tooltip: 'Paste',
                    onPressed: () async {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      if (data?.text != null) {
                        _shareCodeCtrl.text = data!.text!.trim();
                      }
                    },
                    icon: Icon(Icons.content_paste_rounded, size: 18.sp, color: AppTheme.textSecondary),
                  ),
                ),
              ),
            ),
            SizedBox(width: 8.w),
            SizedBox(
              height: 48.h,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.red,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10.r)),
                ),
                onPressed: rx.isBusy ? null : () => unawaited(_connectWithShareCode()),
                child: Text('Connect', style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),

        SizedBox(height: 22.h),

        // Manual IP / Port / PIN Fallback
        Text(
          'MANUAL WI-FI / HOTSPOT PAIRING',
          style: TextStyle(
            fontSize: 11.sp,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.0,
            color: AppTheme.textMuted,
          ),
        ),
        SizedBox(height: 10.h),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _ipCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: TextStyle(fontSize: 13.5.sp, color: Colors.white),
                decoration: const InputDecoration(labelText: 'Sender IP', hintText: '192.168.43.1'),
              ),
            ),
            SizedBox(width: 8.w),
            Expanded(
              flex: 2,
              child: TextField(
                controller: _portCtrl,
                keyboardType: TextInputType.number,
                style: TextStyle(fontSize: 13.5.sp, color: Colors.white),
                decoration: const InputDecoration(labelText: 'Port', hintText: '54321'),
              ),
            ),
          ],
        ),
        SizedBox(height: 10.h),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _pinCtrl,
                keyboardType: TextInputType.number,
                maxLength: 6,
                style: TextStyle(fontSize: 15.sp, fontWeight: FontWeight.w800, letterSpacing: 3.w, color: Colors.white),
                decoration: const InputDecoration(labelText: '6-Digit PIN', hintText: '123456', counterText: ''),
              ),
            ),
            SizedBox(width: 8.w),
            SizedBox(
              height: 48.h,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10.r)),
                ),
                onPressed: rx.isBusy ? null : () => unawaited(_connectManually()),
                icon: Icon(Icons.download_for_offline_rounded, size: 18.sp),
                label: Text('Receive', style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildReceiveProgressCard(WifiReceiveState rx) {
    final isDone = rx.stage == WifiReceiveStage.completed;
    final isFail = rx.stage == WifiReceiveStage.failed;
    final pct = (rx.progress * 100).round();

    String statusLabel;
    switch (rx.stage) {
      case WifiReceiveStage.pairing:
        statusLabel = 'Authenticating 6-digit PIN…';
      case WifiReceiveStage.transferring:
        statusLabel =
            'Receiving encrypted .ucpv (${VaultVideo.formatBytes(rx.receivedBytes)} / ${VaultVideo.formatBytes(rx.totalBytes)}) ${rx.formattedSpeed}';
      case WifiReceiveStage.verifying:
        statusLabel = 'Verifying SHA-256 & AES-256-GCM integrity…';
      case WifiReceiveStage.completed:
        statusLabel = 'Verified & saved to your Offline Vault!';
      case WifiReceiveStage.failed:
        statusLabel = rx.error ?? 'Transfer failed';
      case WifiReceiveStage.idle:
        statusLabel = '';
    }

    return Container(
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(
          color: isDone
              ? AppTheme.green.withValues(alpha: 0.5)
              : isFail
                  ? AppTheme.red.withValues(alpha: 0.5)
                  : AppTheme.cyan.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isDone
                    ? Icons.check_circle_rounded
                    : isFail
                        ? Icons.error_rounded
                        : Icons.wifi_tethering_rounded,
                color: isDone
                    ? AppTheme.green
                    : isFail
                        ? AppTheme.red
                        : AppTheme.cyan,
                size: 20.sp,
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: Text(
                  rx.videoTitle.isNotEmpty ? rx.videoTitle : rx.peerAddress,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w800),
                ),
              ),
              if (rx.isBusy)
                TextButton(
                  onPressed: widget.wifiShare.cancelReceive,
                  child: Text('Cancel', style: TextStyle(color: AppTheme.red, fontSize: 12.sp)),
                )
              else
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.wifiShare.resetReceiveState,
                  icon: Icon(Icons.close_rounded, size: 18.sp, color: AppTheme.textMuted),
                ),
            ],
          ),
          SizedBox(height: 8.h),
          ClipRRect(
            borderRadius: BorderRadius.circular(4.r),
            child: LinearProgressIndicator(
              value: rx.stage == WifiReceiveStage.pairing || rx.stage == WifiReceiveStage.verifying
                  ? null
                  : rx.progress,
              minHeight: 5.h,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(
                isDone
                    ? AppTheme.green
                    : isFail
                        ? AppTheme.red
                        : AppTheme.cyan,
              ),
            ),
          ),
          SizedBox(height: 7.h),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 12.sp,
                    color: isFail ? const Color(0xFFFF8A8A) : AppTheme.textSecondary,
                  ),
                ),
              ),
              if (!isFail)
                Text(
                  '$pct%',
                  style: TextStyle(fontSize: 12.sp, fontWeight: FontWeight.w800),
                ),
            ],
          ),
          if (isDone && rx.importedVideo != null) ...[
            SizedBox(height: 12.h),
            SizedBox(
              width: double.infinity,
              height: 40.h,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8.r)),
                ),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => OfflineVideoPlayerScreen(
                        video: rx.importedVideo!,
                        vault: widget.vault,
                      ),
                    ),
                  );
                },
                icon: Icon(Icons.play_arrow_rounded, size: 20.sp),
                label: Text('Watch Offline Now', style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
