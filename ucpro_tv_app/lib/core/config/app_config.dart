/// Central security, network, and encrypted vault configuration for UCPRO TV.
class AppConfig {
  AppConfig._();

  static const String appName = 'UCPRO TV';
  static const String baseWebUrl = 'https://ucpro-tv-main.vercel.app/';
  static const String primaryHost = 'ucpro-tv-main.vercel.app';
  static const String relayEndpoint = 'https://ucpro-tv-main.vercel.app/api/relay';

  /// Strict domain allowlist for top-level WebView navigation.
  /// External ad redirects, phishing domains, and unsafe schemes are blocked.
  static const Set<String> allowedNavigationHosts = <String>{
    'ucpro-tv-main.vercel.app',
  };

  /// Schemes strictly blocked in the WebView.
  static const Set<String> blockedSchemes = <String>{
    'file',
    'content',
    'javascript',
    'intent',
    'market',
    'tel',
    'sms',
    'mailto',
    'data',
  };

  /// Encrypted UCPRO Video Vault (.ucpv) container constants.
  static const String vaultFileExtension = '.ucpv';
  static const int vaultChunkSize = 65536; // 64 KiB for fast O(1) Range seeks & low RAM
  static const int vaultGcmTagSize = 16; // 128-bit GCM authentication tag
  static const int vaultNonceSize = 12; // 96-bit GCM IV
  static const int vaultVersion = 1;

  /// Wi-Fi P2P LAN discovery and transfer constants.
  static const int wifiDiscoveryUdpPort = 45871;
  static const String wifiBeaconMagic = 'UCPRO_TV_WIFI_V1';
  static const String wifiShareScheme = 'ucpro://wifi';

  /// Determines if a URI is permitted for top-level navigation in the WebView.
  static bool isAllowedNavigation(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (blockedSchemes.contains(scheme)) return false;
    if (scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    if (allowedNavigationHosts.contains(host)) return true;
    // Allow preview deployments strictly under ucpro-tv-main*.vercel.app
    if (host.startsWith('ucpro-tv-main') && host.endsWith('.vercel.app')) {
      return true;
    }
    return false;
  }

  /// Heuristic check for direct downloadable video URLs intercepted by WebView.
  static bool looksLikeVideoDownload(Uri uri) {
    final lowerPath = uri.path.toLowerCase();
    final lowerQuery = uri.query.toLowerCase();
    if (lowerPath.endsWith('.mp4') ||
        lowerPath.endsWith('.mkv') ||
        lowerPath.endsWith('.webm') ||
        lowerPath.endsWith('.mov') ||
        lowerPath.endsWith('.m4v') ||
        lowerPath.endsWith('.ts')) {
      return true;
    }
    if (lowerQuery.contains('action=video') ||
        lowerQuery.contains('download=1') ||
        lowerQuery.contains('response-content-disposition=attachment') ||
        lowerQuery.contains('.mp4')) {
      return true;
    }
    return false;
  }

  /// Validates that a host is a private RFC-1918 LAN IPv4 address for Wi-Fi sharing.
  static bool isPrivateLanIpv4(String host) {
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = parts.map(int.tryParse).toList();
    if (octets.any((o) => o == null || o < 0 || o > 255)) return false;
    final a = octets[0]!;
    final b = octets[1]!;
    if (a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    return false;
  }
}
