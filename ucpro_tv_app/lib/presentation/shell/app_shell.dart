import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../core/platform/native_security_channel.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/vault_video.dart';
import '../../data/services/encrypted_download_manager.dart';
import '../../data/services/vault_repository.dart';
import '../../data/services/wifi_share_service.dart';
import '../settings/security_screen.dart';
import '../vault/vault_screen.dart';
import '../web/ucpro_webview_screen.dart';
import '../wifi/wifi_share_screen.dart';

/// Main Netflix-grade app shell preserving WebView state via [IndexedStack]
/// with ScreenUtil-scaled navigation, live encryption/download badges, and Wi-Fi status.
class AppShell extends StatefulWidget {
  final VaultRepository vault;
  final EncryptedDownloadManager downloadManager;
  final WifiShareService wifiShare;

  const AppShell({
    super.key,
    required this.vault,
    required this.downloadManager,
    required this.wifiShare,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final GlobalKey<UcproWebViewScreenState> _webKey = GlobalKey<UcproWebViewScreenState>();
  final GlobalKey<WifiShareScreenState> _wifiKey = GlobalKey<WifiShareScreenState>();

  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    unawaited(NativeSecurityChannel.setSecureFlag(widget.vault.screenProtectionEnabled));
  }

  void _openTab(int index) {
    if (_currentIndex == index) return;
    setState(() => _currentIndex = index);
  }

  void _shareVideoOverWifi(VaultVideo video) {
    setState(() => _currentIndex = 2);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_wifiKey.currentState?.startSendingVideo(video));
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_currentIndex == 0) {
          final handled = await (_webKey.currentState?.handleBackPress() ?? Future<bool>.value(false));
          if (handled) return;
        } else {
          setState(() => _currentIndex = 0);
          return;
        }
      },
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        body: IndexedStack(
          index: _currentIndex,
          children: [
            UcproWebViewScreen(
              key: _webKey,
              downloadManager: widget.downloadManager,
              onOpenVault: () => _openTab(1),
            ),
            VaultScreen(
              vault: widget.vault,
              downloadManager: widget.downloadManager,
              onShareOverWifi: _shareVideoOverWifi,
              onBrowseOnline: () => _openTab(0),
            ),
            WifiShareScreen(
              key: _wifiKey,
              vault: widget.vault,
              wifiShare: widget.wifiShare,
            ),
            SecurityScreen(
              vault: widget.vault,
              onClearWebCache: () async {
                await _webKey.currentState?.clearWebCache();
              },
            ),
          ],
        ),
        bottomNavigationBar: ListenableBuilder(
          listenable: Listenable.merge(<Listenable>[
            widget.downloadManager,
            widget.wifiShare,
            widget.vault,
          ]),
          builder: (context, _) {
            final activeDownloads = widget.downloadManager.activeCount;
            final isHostingWifi = widget.wifiShare.isHosting;

            return Container(
              decoration: const BoxDecoration(
                color: Color(0xF5121212),
                border: Border(top: BorderSide(color: AppTheme.border)),
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: 60.h,
                  child: Row(
                    children: [
                      _navItem(
                        index: 0,
                        icon: Icons.play_circle_outline_rounded,
                        activeIcon: Icons.play_circle_filled_rounded,
                        label: 'Watch',
                      ),
                      _navItem(
                        index: 1,
                        icon: Icons.lock_outline_rounded,
                        activeIcon: Icons.lock_rounded,
                        label: 'Vault',
                        badgeCount: activeDownloads,
                      ),
                      _navItem(
                        index: 2,
                        icon: Icons.wifi_tethering_rounded,
                        activeIcon: Icons.wifi_tethering_rounded,
                        label: 'Wi-Fi Share',
                        activeDot: isHostingWifi,
                      ),
                      _navItem(
                        index: 3,
                        icon: Icons.shield_outlined,
                        activeIcon: Icons.shield_rounded,
                        label: 'Security',
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _navItem({
    required int index,
    required IconData icon,
    required IconData activeIcon,
    required String label,
    int badgeCount = 0,
    bool activeDot = false,
  }) {
    final selected = _currentIndex == index;
    return Expanded(
      child: InkWell(
        onTap: () => _openTab(index),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  selected ? activeIcon : icon,
                  size: 23.sp,
                  color: selected ? AppTheme.red : AppTheme.textMuted,
                ),
                if (badgeCount > 0)
                  Positioned(
                    top: -4.h,
                    right: -9.w,
                    child: Container(
                      padding: EdgeInsets.symmetric(horizontal: 5.w, vertical: 1.h),
                      decoration: BoxDecoration(
                        color: AppTheme.green,
                        borderRadius: BorderRadius.circular(10.r),
                      ),
                      child: Text(
                        '$badgeCount',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 9.5.sp,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                if (activeDot)
                  Positioned(
                    top: -2.h,
                    right: -5.w,
                    child: Container(
                      width: 8.w,
                      height: 8.w,
                      decoration: const BoxDecoration(
                        color: AppTheme.cyan,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
            SizedBox(height: 3.h),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5.sp,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? Colors.white : AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
