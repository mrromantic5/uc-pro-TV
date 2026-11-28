import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../core/config/app_config.dart';
import '../../core/platform/native_security_channel.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/vault_repository.dart';
import '../widgets/ucp_brand_widgets.dart';

/// Security, Encryption & Performance control center.
class SecurityScreen extends StatelessWidget {
  final VaultRepository vault;
  final Future<void> Function() onClearWebCache;

  const SecurityScreen({
    super.key,
    required this.vault,
    required this.onClearWebCache,
  });

  Future<void> _confirmWipeVault(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        title: Text('Wipe Offline Vault?', style: TextStyle(fontSize: 17.sp, fontWeight: FontWeight.w800)),
        content: Text(
          'This permanently deletes all ${vault.videos.length} encrypted videos (${vault.formattedTotalStorage}) from this device.',
          style: TextStyle(fontSize: 13.sp, color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(fontSize: 13.sp, color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Wipe All', style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok == true) {
      await vault.wipeVault();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Encrypted vault wiped cleanly.', style: TextStyle(fontSize: 12.5.sp))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: vault,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: AppTheme.bg,
          appBar: AppBar(
            title: Text('Security & Vault', style: TextStyle(fontSize: 20.sp, fontWeight: FontWeight.w800)),
          ),
          body: ListView(
            padding: EdgeInsets.fromLTRB(16.w, 8.h, 16.w, 28.h),
            children: [
              // Security Posture Hero Card
              Container(
                padding: EdgeInsets.all(16.r),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF142419), Color(0xFF171717)],
                  ),
                  borderRadius: BorderRadius.circular(14.r),
                  border: Border.all(color: AppTheme.green.withValues(alpha: 0.32)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const UcpBrandLogo(scale: 0.9),
                        const Spacer(),
                        const SecurityBadgeChip(
                          label: 'HARDENED',
                          icon: Icons.verified_user_rounded,
                          color: AppTheme.green,
                        ),
                      ],
                    ),
                    SizedBox(height: 12.h),
                    Text(
                      'App-Locked Media Protection Active',
                      style: TextStyle(fontSize: 15.5.sp, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                    SizedBox(height: 4.h),
                    Text(
                      'All downloads from ${AppConfig.primaryHost} are encrypted chunk-by-chunk using AES-256-GCM before touching disk and stream-decrypted in RAM over an authenticated 127.0.0.1 loopback token.',
                      style: TextStyle(fontSize: 12.sp, color: AppTheme.textSecondary, height: 1.45),
                    ),
                  ],
                ),
              ),

              SizedBox(height: 18.h),
              _sectionTitle('PROTECTION CONTROLS'),
              SizedBox(height: 8.h),

              Material(
                color: AppTheme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.r),
                  side: const BorderSide(color: AppTheme.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: SwitchListTile(
                  value: vault.screenProtectionEnabled,
                  activeThumbColor: AppTheme.green,
                  title: Text(
                    'Block Screenshots & Recording',
                    style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    'Enforces Android FLAG_SECURE across web playback & offline vault.',
                    style: TextStyle(fontSize: 11.5.sp, color: AppTheme.textSecondary),
                  ),
                  onChanged: (val) async {
                    await vault.setScreenProtection(val);
                    await NativeSecurityChannel.setSecureFlag(val);
                  },
                ),
              ),

              SizedBox(height: 18.h),
              _sectionTitle('ACTIVE CRYPTOGRAPHIC GUARANTEES'),
              SizedBox(height: 8.h),
              _specCard(
                icon: Icons.enhanced_encryption_rounded,
                title: 'AES-256-GCM Chunked Container (.ucpv)',
                subtitle: '64 KiB authenticated chunks with unique random salt, HKDF-SHA256 key wrap, and per-chunk GCM tags.',
              ),
              SizedBox(height: 8.h),
              _specCard(
                icon: Icons.memory_rounded,
                title: 'Zero Plaintext Disk Policy',
                subtitle: 'Videos are never decrypted to temporary storage — decrypted in memory on demand for O(1) seeking.',
              ),
              SizedBox(height: 8.h),
              _specCard(
                icon: Icons.https_rounded,
                title: 'Strict HTTPS WebView Sandbox',
                subtitle: 'Blocks external ad redirects, popups, mixed HTTP content, file:// access, and enforces session-nonce JS bridge.',
              ),
              SizedBox(height: 8.h),
              _specCard(
                icon: Icons.wifi_lock_rounded,
                title: 'PIN-Protected Wi-Fi P2P Transfer',
                subtitle: 'Shares encrypted .ucpv containers directly over Wi-Fi/Hotspot with 6-digit PIN + SHA-256 & GCM verification.',
              ),

              SizedBox(height: 20.h),
              _sectionTitle('STORAGE & MAINTENANCE'),
              SizedBox(height: 8.h),
              Material(
                color: AppTheme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.r),
                  side: const BorderSide(color: AppTheme.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(Icons.cleaning_services_rounded, color: AppTheme.cyan, size: 20.sp),
                      title: Text('Clear WebView Cache', style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w700)),
                      subtitle: Text('Frees browser cache without touching your encrypted offline videos.',
                          style: TextStyle(fontSize: 11.5.sp, color: AppTheme.textSecondary)),
                      onTap: () async {
                        await onClearWebCache();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('WebView cache cleared.', style: TextStyle(fontSize: 12.5.sp))),
                        );
                      },
                    ),
                    Divider(height: 1.h, color: AppTheme.border),
                    ListTile(
                      leading: Icon(Icons.delete_forever_rounded, color: AppTheme.red, size: 21.sp),
                      title: Text(
                        'Wipe Encrypted Vault (${vault.formattedTotalStorage})',
                        style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w700, color: const Color(0xFFFF8A8A)),
                      ),
                      subtitle: Text(
                        '${vault.videos.length} encrypted offline videos stored privately.',
                        style: TextStyle(fontSize: 11.5.sp, color: AppTheme.textSecondary),
                      ),
                      onTap: vault.videos.isEmpty ? null : () => unawaited(_confirmWipeVault(context)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionTitle(String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 11.sp,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.1,
        color: AppTheme.textMuted,
      ),
    );
  }

  Widget _specCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: EdgeInsets.all(12.r),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12.r),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36.w,
            height: 36.w,
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated,
              borderRadius: BorderRadius.circular(9.r),
            ),
            child: Icon(icon, color: AppTheme.green, size: 19.sp),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 13.5.sp, fontWeight: FontWeight.w700, color: Colors.white)),
                SizedBox(height: 3.h),
                Text(subtitle, style: TextStyle(fontSize: 11.5.sp, color: AppTheme.textSecondary, height: 1.35)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
