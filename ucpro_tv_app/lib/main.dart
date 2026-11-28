import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import 'core/config/app_config.dart';
import 'core/theme/app_theme.dart';
import 'data/services/encrypted_download_manager.dart';
import 'data/services/vault_repository.dart';
import 'data/services/wifi_share_service.dart';
import 'presentation/shell/app_shell.dart';
import 'presentation/widgets/ucp_brand_widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: AppTheme.bg,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  final vault = VaultRepository();
  final downloadManager = EncryptedDownloadManager(vault: vault);
  final wifiShare = WifiShareService(vault: vault);

  runApp(
    UcproTvApp(
      vault: vault,
      downloadManager: downloadManager,
      wifiShare: wifiShare,
    ),
  );
}

class UcproTvApp extends StatefulWidget {
  final VaultRepository vault;
  final EncryptedDownloadManager downloadManager;
  final WifiShareService wifiShare;

  const UcproTvApp({
    super.key,
    required this.vault,
    required this.downloadManager,
    required this.wifiShare,
  });

  @override
  State<UcproTvApp> createState() => _UcproTvAppState();
}

class _UcproTvAppState extends State<UcproTvApp> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    await widget.vault.init();
    if (!mounted) return;
    setState(() => _ready = true);
  }

  @override
  void dispose() {
    widget.downloadManager.dispose();
    widget.wifiShare.dispose();
    widget.vault.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScreenUtilInit(
      designSize: const Size(390, 844),
      minTextAdapt: true,
      splitScreenMode: true,
      builder: (context, child) {
        return MaterialApp(
          title: AppConfig.appName,
          debugShowCheckedModeBanner: false,
          theme: AppTheme.buildDarkTheme(),
          home: _ready
              ? AppShell(
                  vault: widget.vault,
                  downloadManager: widget.downloadManager,
                  wifiShare: widget.wifiShare,
                )
              : const _BootSplashScreen(),
        );
      },
    );
  }
}

class _BootSplashScreen extends StatelessWidget {
  const _BootSplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.oled,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const UcpBrandLogo(scale: 3.1, showWordmark: false),
            SizedBox(height: 18.h),
            const UcpBrandLogo(scale: 1.15),
            SizedBox(height: 16.h),
            const SecurityBadgeChip(
              label: 'INITIALIZING AES-256 VAULT',
              icon: Icons.lock_rounded,
              color: AppTheme.green,
            ),
            SizedBox(height: 22.h),
            SizedBox(
              width: 24.w,
              height: 24.w,
              child: const CircularProgressIndicator(color: AppTheme.red, strokeWidth: 2.5),
            ),
          ],
        ),
      ),
    );
  }
}
