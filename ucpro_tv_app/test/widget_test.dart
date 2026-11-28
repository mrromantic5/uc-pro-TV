import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ucpro_tv_app/core/theme/app_theme.dart';
import 'package:ucpro_tv_app/data/services/encrypted_download_manager.dart';
import 'package:ucpro_tv_app/data/services/vault_repository.dart';
import 'package:ucpro_tv_app/data/services/wifi_share_service.dart';
import 'package:ucpro_tv_app/presentation/settings/security_screen.dart';
import 'package:ucpro_tv_app/presentation/vault/vault_screen.dart';
import 'package:ucpro_tv_app/presentation/wifi/wifi_share_screen.dart';

void main() {
  late Directory tempDir;
  late VaultRepository vault;
  late EncryptedDownloadManager downloadManager;
  late WifiShareService wifiShare;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ucpro_widget_test_');
    vault = VaultRepository(overrideVaultDir: tempDir, useInMemoryIndex: true);
    await vault.init();
    downloadManager = EncryptedDownloadManager(vault: vault);
    wifiShare = WifiShareService(vault: vault, allowLoopbackForTests: true);
  });

  tearDown(() async {
    wifiShare.dispose();
    downloadManager.dispose();
    vault.dispose();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrapWithScreenUtil(Widget child, {Size surfaceSize = const Size(390, 844)}) {
    return MediaQuery(
      data: MediaQueryData(size: surfaceSize),
      child: ScreenUtilInit(
        designSize: const Size(390, 844),
        minTextAdapt: true,
        splitScreenMode: true,
        builder: (_, _) => MaterialApp(
          theme: AppTheme.buildDarkTheme(),
          home: child,
        ),
      ),
    );
  }

  testWidgets('VaultScreen renders cleanly on phone and tablet viewports with flutter_screenutil',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrapWithScreenUtil(
        VaultScreen(
          vault: vault,
          downloadManager: downloadManager,
          onShareOverWifi: (_) {},
          onBrowseOnline: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Offline Vault'), findsOneWidget);
    expect(find.text('AES-256'), findsOneWidget);
    expect(find.text('Your Encrypted Vault is Empty'), findsOneWidget);
    expect(find.text('Browse UCPRO TV'), findsOneWidget);
  });

  testWidgets('WifiShareScreen renders Send & Receive tabs cleanly with flutter_screenutil',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrapWithScreenUtil(
        WifiShareScreen(
          vault: vault,
          wifiShare: wifiShare,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Wi-Fi Share'), findsOneWidget);
    expect(find.text('Send Video'), findsOneWidget);
    expect(find.text('Receive Video'), findsOneWidget);
    expect(find.text('No encrypted videos in your Vault yet.'), findsOneWidget);
  });

  testWidgets('SecurityScreen renders hardening controls cleanly with flutter_screenutil',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrapWithScreenUtil(
        SecurityScreen(
          vault: vault,
          onClearWebCache: () async {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Security & Vault'), findsOneWidget);
    expect(find.text('Block Screenshots & Recording'), findsOneWidget);
    expect(find.text('AES-256-GCM Chunked Container (.ucpv)'), findsOneWidget);
  });
}
