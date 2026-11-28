import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../core/theme/app_theme.dart';

/// Official glossy UC emblem + UCPRO TV brand lockup scaled via ScreenUtil.
class UcpBrandLogo extends StatelessWidget {
  final double scale;
  final bool showWordmark;

  const UcpBrandLogo({
    super.key,
    this.scale = 1.0,
    this.showWordmark = true,
  });

  @override
  Widget build(BuildContext context) {
    final iconSize = (32 * scale).w;
    final emblem = Container(
      width: iconSize,
      height: iconSize,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular((8 * scale).r),
        boxShadow: [
          BoxShadow(
            color: AppTheme.red.withValues(alpha: 0.35),
            blurRadius: (12 * scale).r,
            offset: Offset(0, (3 * scale).h),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular((8 * scale).r),
        child: Image.asset(
          'assets/images/app_logo.png',
          width: iconSize,
          height: iconSize,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );

    if (!showWordmark) return emblem;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        emblem,
        SizedBox(width: (9 * scale).w),
        Text(
          'UCPRO',
          style: TextStyle(
            color: AppTheme.textPrimary,
            fontSize: (19 * scale).sp,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.6,
            height: 1.0,
          ),
        ),
        SizedBox(width: (5 * scale).w),
        Container(
          padding: EdgeInsets.symmetric(horizontal: (6 * scale).w, vertical: (2.5 * scale).h),
          decoration: BoxDecoration(
            color: AppTheme.red,
            borderRadius: BorderRadius.circular((4 * scale).r),
          ),
          child: Text(
            'TV',
            style: TextStyle(
              color: Colors.white,
              fontSize: (11 * scale).sp,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.4,
              height: 1.0,
            ),
          ),
        ),
      ],
    );
  }
}

/// Compact security/metadata status chip scaled with flutter_screenutil.
class SecurityBadgeChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color color;

  const SecurityBadgeChip({
    super.key,
    required this.label,
    this.icon,
    this.color = AppTheme.green,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 3.5.h),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6.r),
        border: Border.all(color: color.withValues(alpha: 0.38), width: 0.9.w),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11.sp, color: color),
            SizedBox(width: 4.w),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 10.sp,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// Offline-first poster artwork widget: prefers private local cached poster,
/// falls back to network cache, then sleek dark cinema gradient.
class VaultPosterThumb extends StatelessWidget {
  final String localPath;
  final String remoteUrl;
  final double width;
  final double height;
  final double radius;

  const VaultPosterThumb({
    super.key,
    required this.localPath,
    required this.remoteUrl,
    required this.width,
    required this.height,
    this.radius = 8,
  });

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (localPath.isNotEmpty && File(localPath).existsSync()) {
      child = Image.file(
        File(localPath),
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    } else if (remoteUrl.isNotEmpty) {
      child = CachedNetworkImage(
        imageUrl: remoteUrl,
        width: width,
        height: height,
        fit: BoxFit.cover,
        placeholder: (_, _) => _placeholder(),
        errorWidget: (_, _, _) => _placeholder(),
      );
    } else {
      child = _placeholder();
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius.r),
      child: child,
    );
  }

  Widget _placeholder() {
    return Container(
      width: width,
      height: height,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF282828), Color(0xFF151515)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.movie_filter_rounded,
          color: AppTheme.red.withValues(alpha: 0.75),
          size: 26.sp,
        ),
      ),
    );
  }
}
