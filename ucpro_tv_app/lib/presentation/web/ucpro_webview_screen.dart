import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../core/config/app_config.dart';
import '../../core/platform/native_security_channel.dart';
import '../../core/security/aes_gcm_engine.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/encrypted_download_manager.dart';
import '../widgets/ucp_brand_widgets.dart';

/// Hardened, high-performance WebView wrapper for `https://ucpro-tv-main.vercel.app/`.
///
/// Security & Performance highlights:
/// - Strict HTTPS-only top-level domain allowlist (blocks ads/popups/phishing/file://).
/// - Session-nonce authenticated JS bridge intercepts every download link on UCPRO TV
///   and streams it straight into the AES-256-GCM `.ucpv` encrypted vault.
/// - Native fullscreen web video handling with automatic landscape rotation.
/// - Zero-reload preservation inside `IndexedStack` + instant offline fallback to Vault.
class UcproWebViewScreen extends StatefulWidget {
  final EncryptedDownloadManager downloadManager;
  final VoidCallback onOpenVault;

  const UcproWebViewScreen({
    super.key,
    required this.downloadManager,
    required this.onOpenVault,
  });

  @override
  State<UcproWebViewScreen> createState() => UcproWebViewScreenState();
}

class UcproWebViewScreenState extends State<UcproWebViewScreen> {
  late final WebViewController _controller;
  late final String _bridgeNonce;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  double _loadProgress = 0.0;
  bool _isOffline = false;
  bool _hasLoadError = false;
  String _errorMessage = '';
  Widget? _fullscreenVideoWidget;
  VoidCallback? _hideFullscreenCallback;

  @override
  void initState() {
    super.initState();
    _bridgeNonce = base64Url.encode(AesGcmEngine.randomBytes(18)).replaceAll('=', '');
    _initController();
    _watchConnectivity();
  }

  void _initController() {
    late final PlatformWebViewControllerCreationParams params;
    if (WebViewPlatform.instance is WebKitWebViewPlatform) {
      params = WebKitWebViewControllerCreationParams(
        allowsInlineMediaPlayback: true,
        mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{},
      );
    } else {
      params = const PlatformWebViewControllerCreationParams();
    }

    final controller = WebViewController.fromPlatformCreationParams(params);
    controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(AppTheme.bg)
      ..addJavaScriptChannel(
        'UcproNativeBridge',
        onMessageReceived: _handleBridgeMessage,
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (int progress) {
            if (!mounted) return;
            setState(() => _loadProgress = progress / 100.0);
          },
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() {
              _hasLoadError = false;
              _errorMessage = '';
            });
          },
          onPageFinished: (_) async {
            await _injectSecurityAndDownloadBridge();
            if (!mounted) return;
            setState(() => _loadProgress = 1.0);
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame ?? false) {
              if (!mounted) return;
              setState(() {
                _hasLoadError = true;
                _errorMessage = error.description;
              });
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;

            // Intercept direct video download navigations and encrypt into app vault.
            if (AppConfig.looksLikeVideoDownload(uri)) {
              _enqueueFromFallbackUrl(request.url);
              return NavigationDecision.prevent;
            }

            if (AppConfig.isAllowedNavigation(uri)) {
              return NavigationDecision.navigate;
            }

            // Strictly block untrusted external origins / popups / unsafe schemes.
            _showNotice('Blocked external redirect (${uri.host.isEmpty ? uri.scheme : uri.host})');
            return NavigationDecision.prevent;
          },
        ),
      );

    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      AndroidWebViewController.enableDebugging(kDebugMode);
      platform
        ..setMediaPlaybackRequiresUserGesture(false)
        ..setAllowFileAccess(false)
        ..setAllowContentAccess(false)
        ..setGeolocationEnabled(false)
        ..setMixedContentMode(MixedContentMode.neverAllow)
        ..setCustomWidgetCallbacks(
          onShowCustomWidget: (Widget widget, OnHideCustomWidgetCallback onHide) {
            _enterFullscreenVideo(widget, onHide);
          },
          onHideCustomWidget: _exitFullscreenVideo,
        );
    }

    _controller = controller;
    _controller.loadRequest(Uri.parse(AppConfig.baseWebUrl));
  }

  void _watchConnectivity() {
    unawaited(
      Connectivity().checkConnectivity().then((results) {
        if (!mounted) return;
        final offline = results.every((r) => r == ConnectivityResult.none);
        if (offline != _isOffline) setState(() => _isOffline = offline);
      }),
    );

    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      if (!mounted) return;
      final offline = results.every((r) => r == ConnectivityResult.none);
      final wasOffline = _isOffline;
      setState(() => _isOffline = offline);
      if (wasOffline && !offline && _hasLoadError) {
        reload();
      }
    });
  }

  /// Injects our authenticated download interceptor + native shell layout integration.
  Future<void> _injectSecurityAndDownloadBridge() async {
    final safeNonce = jsonEncode(_bridgeNonce);
    final js = '''
      (function() {
        if (window.__ucproNativeInstalled) return;
        window.__ucproNativeInstalled = true;
        const NONCE = $safeNonce;

        // Hide duplicate mobile web bottom bar since Flutter provides the native bottom shell.
        const style = document.createElement('style');
        style.textContent = '#bottomnav { display: none !important; } body { padding-bottom: 16px !important; }';
        document.head.appendChild(style);

        function scrapeContext(anchor) {
          const modal = anchor.closest('.modal');
          const qitem = anchor.closest('.qitem');
          let title = '';
          let poster = '';
          let subtitle = '';
          let quality = 'HD';

          if (modal) {
            const h1 = modal.querySelector('.banner h1');
            if (h1 && h1.textContent) title = h1.textContent.trim();
            const img = modal.querySelector('.banner img');
            if (img && img.src) poster = img.src;
            const sect = modal.querySelector('.sect-title');
            if (sect && sect.textContent) {
              const m = sect.textContent.match(/S\\d+:E\\d+/i);
              if (m) subtitle = m[0].toUpperCase();
            }
          }
          if (!title) {
            const pt = document.querySelector('.ptitle');
            if (pt && pt.textContent) title = pt.textContent.trim();
          }
          if (!title) title = (document.title || 'UCPRO Video').replace(/\\s*[—-]\\s*UCPRO.*\$/i, '').trim();

          if (qitem) {
            const b = qitem.querySelector('b');
            if (b && b.textContent) quality = b.textContent.trim();
          } else {
            const aria = anchor.getAttribute('aria-label') || '';
            const qm = aria.match(/(4K|2160p|1080p|720p|480p|360p|HD)/i);
            if (qm) quality = qm[1];
          }

          return { title, subtitle, quality, posterUrl: poster, referer: location.href };
        }

        function isDownloadAnchor(a) {
          if (!a || !a.href) return false;
          if (a.closest('.qitem')) return true;
          if (a.hasAttribute('download')) return true;
          const href = a.href.toLowerCase();
          if (/\\.(mp4|mkv|webm|mov|m4v)(\\?|\$)/.test(href)) return true;
          if (href.includes('action=video') || href.includes('response-content-disposition=attachment')) return true;
          return false;
        }

        // Capture-phase click interception guarantees no unencrypted browser download leaks out.
        document.addEventListener('click', function(e) {
          const el = e.target && e.target.closest ? e.target.closest('a[href]') : null;
          if (!el || !isDownloadAnchor(el)) return;
          e.preventDefault();
          e.stopPropagation();
          e.stopImmediatePropagation();
          const meta = scrapeContext(el);
          UcproNativeBridge.postMessage(JSON.stringify({
            nonce: NONCE,
            type: 'encrypted_download',
            url: el.href,
            title: meta.title,
            subtitle: meta.subtitle,
            quality: meta.quality,
            posterUrl: meta.posterUrl,
            referer: meta.referer
          }));
        }, true);

        // Block untrusted window.open popups cleanly while routing video popups into the vault.
        const origOpen = window.open;
        window.open = function(url) {
          if (typeof url === 'string' && /\\.(mp4|mkv|webm)|download|action=video/i.test(url)) {
            UcproNativeBridge.postMessage(JSON.stringify({
              nonce: NONCE,
              type: 'encrypted_download',
              url: url,
              title: document.title || 'UCPRO Video',
              subtitle: '',
              quality: 'HD',
              posterUrl: '',
              referer: location.href
            }));
            return null;
          }
          return null;
        };
      })();
    ''';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {}
  }

  void _handleBridgeMessage(JavaScriptMessage message) {
    try {
      final dynamic decoded = jsonDecode(message.message);
      if (decoded is! Map<String, dynamic>) return;

      final providedNonce = (decoded['nonce'] as String?) ?? '';
      if (!AesGcmEngine.constantTimeEquals(utf8.encode(providedNonce), utf8.encode(_bridgeNonce))) {
        return; // Reject unauthorized JS message
      }

      if (decoded['type'] == 'encrypted_download') {
        final url = (decoded['url'] as String?)?.trim() ?? '';
        if (url.isEmpty) return;

        final title = (decoded['title'] as String?)?.trim() ?? 'UCPRO Video';
        final subtitle = (decoded['subtitle'] as String?)?.trim() ?? '';
        final quality = (decoded['quality'] as String?)?.trim() ?? 'HD';
        final posterUrl = (decoded['posterUrl'] as String?)?.trim() ?? '';
        final referer = (decoded['referer'] as String?)?.trim() ?? AppConfig.baseWebUrl;

        widget.downloadManager.enqueue(
          url: url,
          title: title,
          subtitle: subtitle,
          quality: quality,
          posterUrl: posterUrl,
          referer: referer,
        );

        _showDownloadStartedToast(title, quality);
      }
    } catch (_) {}
  }

  void _enqueueFromFallbackUrl(String url) {
    widget.downloadManager.enqueue(
      url: url,
      title: 'UCPRO Video',
      quality: 'HD',
      referer: AppConfig.baseWebUrl,
    );
    _showDownloadStartedToast('UCPRO Video', 'HD');
  }

  void _showDownloadStartedToast(String title, String quality) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 4),
          content: Row(
            children: [
              Icon(Icons.lock_rounded, color: AppTheme.green, size: 18.sp),
              SizedBox(width: 10.w),
              Expanded(
                child: Text(
                  'Encrypting "$title" ($quality) into offline vault…',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5.sp, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          action: SnackBarAction(
            label: 'VAULT',
            textColor: AppTheme.red,
            onPressed: widget.onOpenVault,
          ),
        ),
      );
  }

  void _showNotice(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(text, style: TextStyle(fontSize: 12.sp)),
        ),
      );
  }

  void _enterFullscreenVideo(Widget widget, VoidCallback onHide) {
    setState(() {
      _fullscreenVideoWidget = widget;
      _hideFullscreenCallback = onHide;
    });
    unawaited(NativeSecurityChannel.setKeepScreenOn(true));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    unawaited(
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
  }

  void _exitFullscreenVideo() {
    if (!mounted) return;
    setState(() {
      _fullscreenVideoWidget = null;
      _hideFullscreenCallback = null;
    });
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

  /// Handles Android system Back button cleanly inside WebView.
  Future<bool> handleBackPress() async {
    if (_fullscreenVideoWidget != null) {
      _hideFullscreenCallback?.call();
      _exitFullscreenVideo();
      return true;
    }
    if (await _controller.canGoBack()) {
      await _controller.goBack();
      return true;
    }
    return false;
  }

  Future<void> reload() async {
    setState(() {
      _hasLoadError = false;
      _loadProgress = 0.0;
    });
    await _controller.reload();
  }

  Future<void> clearWebCache() async {
    await _controller.clearCache();
    await _controller.clearLocalStorage();
  }

  @override
  void dispose() {
    _connSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_fullscreenVideoWidget != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: _fullscreenVideoWidget,
      );
    }

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          Positioned.fill(
            child: WebViewWidget(controller: _controller),
          ),

          // Slim Netflix-red top loading bar
          if (_loadProgress > 0 && _loadProgress < 1.0)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                value: _loadProgress,
                minHeight: 2.5.h,
                backgroundColor: Colors.transparent,
                valueColor: const AlwaysStoppedAnimation<Color>(AppTheme.red),
              ),
            ),

          // Clean offline / network error overlay with instant jump to Offline Vault
          if (_isOffline || _hasLoadError)
            Positioned.fill(
              child: Container(
                color: AppTheme.bg,
                padding: EdgeInsets.symmetric(horizontal: 28.w),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const UcpBrandLogo(scale: 1.25),
                      SizedBox(height: 26.h),
                      Container(
                        width: 68.w,
                        height: 68.w,
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceElevated,
                          shape: BoxShape.circle,
                          border: Border.all(color: AppTheme.border),
                        ),
                        child: Icon(
                          _isOffline ? Icons.wifi_off_rounded : Icons.cloud_off_rounded,
                          color: AppTheme.red,
                          size: 32.sp,
                        ),
                      ),
                      SizedBox(height: 18.h),
                      Text(
                        _isOffline ? 'You’re Offline' : 'Connection Interrupted',
                        style: TextStyle(
                          fontSize: 20.sp,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      SizedBox(height: 8.h),
                      Text(
                        _isOffline
                            ? 'Watch your AES-256 encrypted videos offline or receive titles over Wi-Fi without internet.'
                            : (_errorMessage.isNotEmpty
                                ? _errorMessage
                                : 'Could not reach ucpro-tv-main.vercel.app. Check your connection or open your Offline Vault.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13.5.sp,
                          color: AppTheme.textSecondary,
                          height: 1.45,
                        ),
                      ),
                      SizedBox(height: 24.h),
                      SizedBox(
                        width: double.infinity,
                        height: 46.h,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.red,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8.r),
                            ),
                          ),
                          onPressed: widget.onOpenVault,
                          icon: Icon(Icons.lock_open_rounded, size: 19.sp),
                          label: Text(
                            'Open Offline Vault',
                            style: TextStyle(fontSize: 14.sp, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      SizedBox(height: 12.h),
                      SizedBox(
                        width: double.infinity,
                        height: 44.h,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textPrimary,
                            side: const BorderSide(color: AppTheme.border),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8.r),
                            ),
                          ),
                          onPressed: reload,
                          icon: Icon(Icons.refresh_rounded, size: 18.sp),
                          label: Text(
                            'Retry Online Stream',
                            style: TextStyle(fontSize: 13.5.sp, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
