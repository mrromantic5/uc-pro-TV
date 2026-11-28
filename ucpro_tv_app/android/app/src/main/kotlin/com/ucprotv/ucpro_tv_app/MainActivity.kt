package com.ucprotv.ucpro_tv_app

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.NetworkInterface
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.ucprotv.app/security_vault"
        private const val GCM_TAG_BITS = 128
    }

    private val cryptoExecutor = Executors.newFixedThreadPool(2)
    private val mainHandler = Handler(Looper.getMainLooper())
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Protect encrypted cinema playback & vault screens from screenshots/recording by default.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "aesGcmEncrypt" -> {
                        val key = call.argument<ByteArray>("key")
                        val nonce = call.argument<ByteArray>("nonce")
                        val plaintext = call.argument<ByteArray>("data")
                        val aad = call.argument<ByteArray>("aad")
                        if (key == null || nonce == null || plaintext == null) {
                            result.error("INVALID_ARGS", "Missing key, nonce, or data", null)
                            return@setMethodCallHandler
                        }
                        cryptoExecutor.execute {
                            try {
                                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                                cipher.init(
                                    Cipher.ENCRYPT_MODE,
                                    SecretKeySpec(key, "AES"),
                                    GCMParameterSpec(GCM_TAG_BITS, nonce)
                                )
                                if (aad != null && aad.isNotEmpty()) {
                                    cipher.updateAAD(aad)
                                }
                                val encrypted = cipher.doFinal(plaintext)
                                mainHandler.post { result.success(encrypted) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("ENCRYPT_ERROR", e.message ?: "AES-GCM encrypt failed", null)
                                }
                            }
                        }
                    }

                    "aesGcmDecrypt" -> {
                        val key = call.argument<ByteArray>("key")
                        val nonce = call.argument<ByteArray>("nonce")
                        val ciphertextWithTag = call.argument<ByteArray>("data")
                        val aad = call.argument<ByteArray>("aad")
                        if (key == null || nonce == null || ciphertextWithTag == null) {
                            result.error("INVALID_ARGS", "Missing key, nonce, or data", null)
                            return@setMethodCallHandler
                        }
                        cryptoExecutor.execute {
                            try {
                                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                                cipher.init(
                                    Cipher.DECRYPT_MODE,
                                    SecretKeySpec(key, "AES"),
                                    GCMParameterSpec(GCM_TAG_BITS, nonce)
                                )
                                if (aad != null && aad.isNotEmpty()) {
                                    cipher.updateAAD(aad)
                                }
                                val decrypted = cipher.doFinal(ciphertextWithTag)
                                mainHandler.post { result.success(decrypted) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error("DECRYPT_AUTH_ERROR", e.message ?: "Authentication failed", null)
                                }
                            }
                        }
                    }

                    "setSecureFlag" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                            result.success(enabled)
                        }
                    }

                    "setKeepScreenOn" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                            result.success(enabled)
                        }
                    }

                    "acquireMulticastLock" -> {
                        val acquire = call.argument<Boolean>("acquire") ?: false
                        try {
                            if (acquire) {
                                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                                if (multicastLock == null) {
                                    multicastLock = wm?.createMulticastLock("ucpro_wifi_share")?.apply {
                                        setReferenceCounted(false)
                                    }
                                }
                                if (multicastLock?.isHeld == false) {
                                    multicastLock?.acquire()
                                }
                            } else {
                                if (multicastLock?.isHeld == true) {
                                    multicastLock?.release()
                                }
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    "getLocalWifiIp" -> {
                        result.success(findLanIpv4Address())
                    }

                    "getDeviceName" -> {
                        val brand = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
                        val model = Build.MODEL
                        val label = if (model.startsWith(brand, ignoreCase = true)) model else "$brand $model"
                        result.success(label.trim())
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun findLanIpv4Address(): String? {
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces()?.toList() ?: return null
            var fallback: String? = null
            for (iface in interfaces) {
                if (!iface.isUp || iface.isLoopback || iface.isVirtual) continue
                val name = iface.name.lowercase()
                val isWifiOrHotspot = name.startsWith("wlan") || name.startsWith("ap") || name.startsWith("swlan") || name.startsWith("en")
                for (addr in iface.inetAddresses) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress && addr.isSiteLocalAddress) {
                        val ip = addr.hostAddress ?: continue
                        if (isWifiOrHotspot) return ip
                        if (fallback == null) fallback = ip
                    }
                }
            }
            return fallback
        } catch (_: Exception) {
            return null
        }
    }

    override fun onDestroy() {
        try {
            if (multicastLock?.isHeld == true) multicastLock?.release()
        } catch (_: Exception) {}
        cryptoExecutor.shutdown()
        super.onDestroy()
    }
}
