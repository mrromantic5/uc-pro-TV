import 'dart:io';

import 'package:flutter/services.dart';

/// Platform channel for hardware-accelerated AES-256-GCM, Android FLAG_SECURE,
/// wake-lock screen control, multicast lock, and local Wi-Fi IP discovery.
class NativeSecurityChannel {
  NativeSecurityChannel._();

  static const MethodChannel _channel = MethodChannel('com.ucprotv.app/security_vault');

  static bool _nativeCryptoChecked = false;
  static bool _nativeCryptoAvailable = false;

  static bool get _supportsMobilePlatform => !Platform.isWindows && !Platform.isLinux && !Platform.isMacOS;

  /// Encrypts [data] using native hardware AES-256-GCM (Android BoringSSL / iOS CryptoKit).
  /// Returns null if running on a host without the native channel so Dart fallback executes.
  static Future<Uint8List?> aesGcmEncrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List data,
    Uint8List? aad,
  }) async {
    if (!_supportsMobilePlatform) return null;
    if (_nativeCryptoChecked && !_nativeCryptoAvailable) return null;
    try {
      final result = await _channel.invokeMethod<Uint8List>('aesGcmEncrypt', <String, dynamic>{
        'key': key,
        'nonce': nonce,
        'data': data,
        if (aad != null && aad.isNotEmpty) 'aad': aad,
      });
      _nativeCryptoChecked = true;
      _nativeCryptoAvailable = result != null;
      return result;
    } on MissingPluginException {
      _nativeCryptoChecked = true;
      _nativeCryptoAvailable = false;
      return null;
    } on PlatformException {
      rethrow;
    }
  }

  /// Decrypts [ciphertextWithTag] (ciphertext || 16-byte tag) via native hardware AES-256-GCM.
  /// Returns null only if the native channel is unavailable (e.g. unit tests).
  /// Throws [PlatformException] on GCM authentication failure.
  static Future<Uint8List?> aesGcmDecrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertextWithTag,
    Uint8List? aad,
  }) async {
    if (!_supportsMobilePlatform) return null;
    if (_nativeCryptoChecked && !_nativeCryptoAvailable) return null;
    try {
      final result = await _channel.invokeMethod<Uint8List>('aesGcmDecrypt', <String, dynamic>{
        'key': key,
        'nonce': nonce,
        'data': ciphertextWithTag,
        if (aad != null && aad.isNotEmpty) 'aad': aad,
      });
      _nativeCryptoChecked = true;
      _nativeCryptoAvailable = result != null;
      return result;
    } on MissingPluginException {
      _nativeCryptoChecked = true;
      _nativeCryptoAvailable = false;
      return null;
    } on PlatformException {
      rethrow;
    }
  }

  /// Enables/disables Android `FLAG_SECURE` to prevent screenshots and screen recordings.
  static Future<bool> setSecureFlag(bool enabled) async {
    try {
      final res = await _channel.invokeMethod<bool>('setSecureFlag', <String, dynamic>{'enabled': enabled});
      return res ?? enabled;
    } catch (_) {
      return false;
    }
  }

  /// Keeps screen awake during offline video playback or active Wi-Fi file transfers.
  static Future<bool> setKeepScreenOn(bool enabled) async {
    try {
      final res = await _channel.invokeMethod<bool>('setKeepScreenOn', <String, dynamic>{'enabled': enabled});
      return res ?? enabled;
    } catch (_) {
      return false;
    }
  }

  /// Acquires/releases Android WifiManager.MulticastLock for LAN peer discovery.
  static Future<bool> acquireMulticastLock(bool acquire) async {
    try {
      final res = await _channel.invokeMethod<bool>('acquireMulticastLock', <String, dynamic>{'acquire': acquire});
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Detects the active LAN/Hotspot IPv4 address using native + Dart NetworkInterface lookup.
  static Future<String?> getLocalWifiIp() async {
    try {
      final nativeIp = await _channel.invokeMethod<String>('getLocalWifiIp');
      if (nativeIp != null && nativeIp.isNotEmpty) return nativeIp;
    } catch (_) {
      // Fall through to pure Dart interface scan.
    }
    return findLanIpv4ViaDart();
  }

  /// Pure-Dart LAN IPv4 lookup covering Wi-Fi (wlan0/en0) and mobile hotspot (ap0/swlan0).
  static Future<String?> findLanIpv4ViaDart() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      String? fallback;
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        final preferred = name.startsWith('wlan') ||
            name.startsWith('en') ||
            name.startsWith('ap') ||
            name.startsWith('swlan') ||
            name.contains('wi-fi') ||
            name.contains('wifi');
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.') || ip.startsWith('10.') || _is172Private(ip)) {
            if (preferred) return ip;
            fallback ??= ip;
          }
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }

  static bool _is172Private(String ip) {
    if (!ip.startsWith('172.')) return false;
    final parts = ip.split('.');
    if (parts.length < 2) return false;
    final second = int.tryParse(parts[1]) ?? -1;
    return second >= 16 && second <= 31;
  }

  static Future<String> getDeviceName() async {
    try {
      final name = await _channel.invokeMethod<String>('getDeviceName');
      if (name != null && name.trim().isNotEmpty) return name.trim();
    } catch (_) {
      // Fallback below
    }
    return Platform.localHostname.isNotEmpty ? Platform.localHostname : 'UCPRO Device';
  }
}
