import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/config/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/download_task.dart';
import '../../data/models/vault_video.dart';
import '../../data/services/encrypted_download_manager.dart';
import '../../data/services/vault_repository.dart';
import '../player/offline_video_player_screen.dart';
import '../widgets/ucp_brand_widgets.dart';

/// Netflix-grade Offline Encrypted Vault screen.
///
/// Shows live streaming AES-256-GCM downloads, offline playable library,
/// one-tap Wi-Fi P2P sharing, encrypted `.ucpv` file sharing, and `.ucpv` import.
class VaultScreen extends StatelessWidget {
  final VaultRepository vault;
  final EncryptedDownloadManager downloadManager;
  final ValueChanged<VaultVideo> onShareOverWifi;
  final VoidCallback onBrowseOnline;

  const VaultScreen({
    super.key,
    required this.vault,
    required this.downloadManager,
    required this.onShareOverWifi,
    required this.onBrowseOnline,
  });

  Future<void> _importEncryptedFile(BuildContext context) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
      );
      final path = result?.files.single.path;
      if (path == null || path.isEmpty) return;

      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Authenticating encrypted .ucpv container…',
            style: TextStyle(fontSize: 12.5.sp),
          ),
        ),
      );

      final imported = await vault.importEncryptedContainer(File(path));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Imported "${imported.title}" into your offline vault!',
              style: TextStyle(fontSize: 12.5.sp, fontWeight: FontWeight.w700),
            ),
          ),
        );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Import rejected: ${e.toString().replaceFirst("VaultAuthenticationException: ", "")}',
              style: TextStyle(fontSize: 12.sp),
            ),
          ),
        );
    }
  }

  Future<void> _shareEncryptedContainer(BuildContext context, VaultVideo video) async {
    try {
      final file = await vault.prepareEncryptedShareFile(video);
      await Share.shareXFiles(
        <XFile>[XFile(file.path)],
        subject: '${video.title} (UCPRO TV Encrypted)',
        text: 'Open this encrypted ${AppConfig.vaultFileExtension} video inside UCPRO TV to watch offline.',
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not export encrypted container: $e')),
      );
    }
  }

  Future<void> _confirmDelete(BuildContext context, VaultVideo video) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        title: Text('Remove from Vault?', style: TextStyle(fontSize: 17.sp, fontWeight: FontWeight.w800)),
        content: Text(
          'Delete "${video.title}" (${video.formattedSize}) permanently from offline storage?',
          style: TextStyle(fontSize: 13.5.sp, color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(fontSize: 13.sp, color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Delete', style: TextStyle(fontSize: 13.sp, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await vault.deleteVideo(video.id);
    }
  }

  void _playOffline(BuildContext context, VaultVideo video) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OfflineVideoPlayerScreen(video: video, vault: vault),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[vault, downloadManager]),
      builder: (context, _) {
        final tasks = downloadManager.activeTasks;
        final videos = vault.videos;

        return Scaffold(
          backgroundColor: AppTheme.bg,
          appBar: AppBar(
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    'Offline Vault',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 19.sp, fontWeight: FontWeight.w800),
                  ),
                ),
                SizedBox(width: 8.w),
                const SecurityBadgeChip(
                  label: 'AES-256',
                  icon: Icons.lock_rounded,
                  color: AppTheme.green,
                ),
              ],
            ),
            actions: [
              TextButton.icon(
                onPressed: () => unawaited(_importEncryptedFile(context)),
                icon: Icon(Icons.file_open_rounded, size: 17.sp, color: AppTheme.cyan),
                label: Text(
                  'Import .ucpv',
                  style: TextStyle(color: AppTheme.cyan, fontSize: 12.sp, fontWeight: FontWeight.w700),
                ),
              ),
              SizedBox(width: 4.w),
            ],
          ),
          body: CustomScrollView(
            slivers: [
              // Summary metrics banner
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16.w, 6.h, 16.w, 16.h),
                  child: Container(
                    padding: EdgeInsets.all(14.r),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF211618), Color(0xFF181818)],
                      ),
                      borderRadius: BorderRadius.circular(14.r),
                      border: Border.all(color: AppTheme.red.withValues(alpha: 0.25)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 42.w,
                          height: 42.w,
                          decoration: BoxDecoration(
                            color: AppTheme.red.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10.r),
                          ),
                          child: Icon(Icons.shield_rounded, color: AppTheme.red, size: 22.sp),
                        ),
                        SizedBox(width: 12.w),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${videos.length} Encrypted ${videos.length == 1 ? "Title" : "Titles"} • ${vault.formattedTotalStorage}',
                                style: TextStyle(
                                  fontSize: 14.sp,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              SizedBox(height: 3.h),
                              Text(
                                'App-locked .ucpv vault — unplayable outside UCPRO TV, watchable offline & shareable over Wi-Fi.',
                                style: TextStyle(fontSize: 11.5.sp, color: AppTheme.textSecondary, height: 1.35),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Active / Failed Encrypted Downloads
              if (tasks.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16.w, 2.h, 16.w, 8.h),
                    child: Text(
                      'ENCRYPTING DOWNLOADS (${tasks.length})',
                      style: TextStyle(
                        fontSize: 11.sp,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: 16.w),
                  sliver: SliverList.separated(
                    itemCount: tasks.length,
                    separatorBuilder: (_, _) => SizedBox(height: 10.h),
                    itemBuilder: (_, idx) => _buildDownloadCard(tasks[idx]),
                  ),
                ),
                SliverToBoxAdapter(child: SizedBox(height: 18.h)),
              ],

              // Offline Vault Library
              if (videos.isEmpty && tasks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildEmptyVault(context),
                )
              else if (videos.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16.w, 2.h, 16.w, 10.h),
                    child: Text(
                      'READY TO WATCH OFFLINE',
                      style: TextStyle(
                        fontSize: 11.sp,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16.w, 0, 16.w, 28.h),
                  sliver: SliverList.separated(
                    itemCount: videos.length,
                    separatorBuilder: (_, _) => SizedBox(height: 12.h),
                    itemBuilder: (ctx, idx) => _buildVaultCard(ctx, videos[idx]),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildDownloadCard(DownloadTask task) {
    final isFailed = task.status == DownloadStatus.failed;
    final pct = (task.progress * 100).round();

    return Container(
      padding: EdgeInsets.all(12.r),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12.r),
        border: Border.all(
          color: isFailed ? AppTheme.red.withValues(alpha: 0.45) : AppTheme.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isFailed ? Icons.error_outline_rounded : Icons.enhanced_encryption_rounded,
                color: isFailed ? AppTheme.red : AppTheme.green,
                size: 18.sp,
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: Text(
                  task.subtitle.isNotEmpty ? '${task.title} (${task.subtitle})' : task.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5.sp, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                ),
              ),
              Text(
                task.quality,
                style: TextStyle(fontSize: 11.sp, fontWeight: FontWeight.w800, color: AppTheme.cyan),
              ),
              SizedBox(width: 6.w),
              if (isFailed)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => downloadManager.retry(task.id),
                  icon: Icon(Icons.refresh_rounded, color: Colors.white, size: 19.sp),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => isFailed ? downloadManager.dismissTask(task.id) : downloadManager.cancel(task.id),
                icon: Icon(Icons.close_rounded, color: AppTheme.textSecondary, size: 19.sp),
              ),
            ],
          ),
          SizedBox(height: 8.h),
          ClipRRect(
            borderRadius: BorderRadius.circular(4.r),
            child: LinearProgressIndicator(
              value: task.status == DownloadStatus.queued || task.status == DownloadStatus.finalizing
                  ? null
                  : task.progress,
              minHeight: 4.5.h,
              backgroundColor: Colors.white12,
              valueColor: AlwaysStoppedAnimation<Color>(isFailed ? AppTheme.red : AppTheme.green),
            ),
          ),
          SizedBox(height: 7.h),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  isFailed
                      ? (task.error ?? 'Download failed')
                      : task.status == DownloadStatus.finalizing
                          ? 'Sealing AES-256-GCM authentication tag…'
                          : task.status == DownloadStatus.queued
                              ? 'Queued for encrypted download…'
                              : '${task.formattedProgress} • ${task.formattedSpeed}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5.sp,
                    color: isFailed ? const Color(0xFFFF8A8A) : AppTheme.textSecondary,
                  ),
                ),
              ),
              if (!isFailed)
                Text(
                  '$pct%',
                  style: TextStyle(
                    fontSize: 11.5.sp,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVaultCard(BuildContext context, VaultVideo video) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: AppTheme.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14.r),
        onTap: () => _playOffline(context, video),
        child: Padding(
          padding: EdgeInsets.all(11.r),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      VaultPosterThumb(
                        localPath: video.localPosterPath,
                        remoteUrl: video.posterUrl,
                        width: 82.w,
                        height: 114.h,
                        radius: 8,
                      ),
                      Positioned.fill(
                        child: Center(
                          child: Container(
                            width: 34.w,
                            height: 34.w,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.68),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.5.w),
                            ),
                            child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22.sp),
                          ),
                        ),
                      ),
                      if (video.watchProgress > 0.02)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: ClipRRect(
                            borderRadius: BorderRadius.vertical(bottom: Radius.circular(8.r)),
                            child: LinearProgressIndicator(
                              value: video.watchProgress,
                              minHeight: 3.5.h,
                              backgroundColor: Colors.black54,
                              valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.red),
                            ),
                          ),
                        ),
                    ],
                  ),
                  SizedBox(width: 12.w),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          video.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.sp,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                            height: 1.2,
                          ),
                        ),
                        SizedBox(height: 6.h),
                        Wrap(
                          spacing: 6.w,
                          runSpacing: 6.h,
                          children: [
                            if (video.subtitle.isNotEmpty)
                              SecurityBadgeChip(label: video.subtitle, color: AppTheme.textSecondary),
                            SecurityBadgeChip(label: video.quality, color: AppTheme.cyan),
                            SecurityBadgeChip(
                              label: video.importedViaWifi ? 'WI-FI VAULT' : 'ENCRYPTED',
                              icon: video.importedViaWifi ? Icons.wifi_rounded : Icons.lock_rounded,
                              color: AppTheme.green,
                            ),
                          ],
                        ),
                        SizedBox(height: 8.h),
                        Text(
                          '${video.formattedSize} • Offline Ready',
                          style: TextStyle(fontSize: 12.sp, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 10.h),
              Divider(height: 1.h, color: AppTheme.border),
              SizedBox(height: 8.h),
              Row(
                children: [
                  Expanded(
                    child: _actionChip(
                      icon: Icons.play_arrow_rounded,
                      label: video.watchProgress > 0.02 ? 'Resume' : 'Watch',
                      primary: true,
                      onTap: () => _playOffline(context, video),
                    ),
                  ),
                  SizedBox(width: 8.w),
                  Expanded(
                    child: _actionChip(
                      icon: Icons.wifi_tethering_rounded,
                      label: 'Wi-Fi Share',
                      onTap: () => onShareOverWifi(video),
                    ),
                  ),
                  SizedBox(width: 6.w),
                  IconButton(
                    tooltip: 'Export encrypted .ucpv file',
                    onPressed: () => unawaited(_shareEncryptedContainer(context, video)),
                    icon: Icon(Icons.ios_share_rounded, color: AppTheme.textSecondary, size: 19.sp),
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: () => unawaited(_confirmDelete(context, video)),
                    icon: Icon(Icons.delete_outline_rounded, color: AppTheme.textMuted, size: 20.sp),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionChip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool primary = false,
  }) {
    return SizedBox(
      height: 36.h,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary ? Colors.white : AppTheme.surfaceElevated,
          foregroundColor: primary ? Colors.black : Colors.white,
          elevation: 0,
          padding: EdgeInsets.symmetric(horizontal: 10.w),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8.r),
            side: primary ? BorderSide.none : const BorderSide(color: AppTheme.border),
          ),
        ),
        onPressed: onTap,
        icon: Icon(icon, size: 17.sp),
        label: Text(
          label,
          style: TextStyle(fontSize: 12.5.sp, fontWeight: FontWeight.w800),
        ),
      ),
    );
  }

  Widget _buildEmptyVault(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 28.w),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72.w,
              height: 72.w,
              decoration: BoxDecoration(
                color: AppTheme.surfaceElevated,
                shape: BoxShape.circle,
                border: Border.all(color: AppTheme.border),
              ),
              child: Icon(Icons.lock_clock_rounded, color: AppTheme.red, size: 34.sp),
            ),
            SizedBox(height: 18.h),
            Text(
              'Your Encrypted Vault is Empty',
              style: TextStyle(fontSize: 18.sp, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
            ),
            SizedBox(height: 8.h),
            Text(
              'Tap any download button inside UCPRO TV to encrypt videos for offline playback, or receive one from a nearby device over Wi-Fi.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.sp, color: AppTheme.textSecondary, height: 1.45),
            ),
            SizedBox(height: 22.h),
            SizedBox(
              width: 220.w,
              height: 44.h,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.red,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8.r)),
                ),
                onPressed: onBrowseOnline,
                icon: Icon(Icons.explore_rounded, size: 18.sp),
                label: Text('Browse UCPRO TV', style: TextStyle(fontSize: 13.5.sp, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
