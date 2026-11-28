import CryptoKit
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let channelName = "com.ucprotv.app/security_vault"
  private let cryptoQueue = DispatchQueue(label: "com.ucprotv.app.crypto", qos: .userInitiated, attributes: .concurrent)

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "aesGcmEncrypt":
        guard
          let args = call.arguments as? [String: Any],
          let key = (args["key"] as? FlutterStandardTypedData)?.data,
          let nonce = (args["nonce"] as? FlutterStandardTypedData)?.data,
          let data = (args["data"] as? FlutterStandardTypedData)?.data
        else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing key, nonce, or data", details: nil))
          return
        }
        let aad = (args["aad"] as? FlutterStandardTypedData)?.data
        self.cryptoQueue.async {
          do {
            let symKey = SymmetricKey(data: key)
            let gcmNonce = try AES.GCM.Nonce(data: nonce)
            let sealed: AES.GCM.SealedBox
            if let aad = aad, !aad.isEmpty {
              sealed = try AES.GCM.seal(data, using: symKey, nonce: gcmNonce, authenticating: aad)
            } else {
              sealed = try AES.GCM.seal(data, using: symKey, nonce: gcmNonce)
            }
            var combined = Data(capacity: sealed.ciphertext.count + sealed.tag.count)
            combined.append(sealed.ciphertext)
            combined.append(sealed.tag)
            DispatchQueue.main.async {
              result(FlutterStandardTypedData(bytes: combined))
            }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "ENCRYPT_ERROR", message: error.localizedDescription, details: nil))
            }
          }
        }

      case "aesGcmDecrypt":
        guard
          let args = call.arguments as? [String: Any],
          let key = (args["key"] as? FlutterStandardTypedData)?.data,
          let nonce = (args["nonce"] as? FlutterStandardTypedData)?.data,
          let data = (args["data"] as? FlutterStandardTypedData)?.data,
          data.count >= 16
        else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing or invalid arguments", details: nil))
          return
        }
        let aad = (args["aad"] as? FlutterStandardTypedData)?.data
        self.cryptoQueue.async {
          do {
            let symKey = SymmetricKey(data: key)
            let gcmNonce = try AES.GCM.Nonce(data: nonce)
            let split = data.count - 16
            let ciphertext = data.prefix(split)
            let tag = data.suffix(16)
            let box = try AES.GCM.SealedBox(nonce: gcmNonce, ciphertext: ciphertext, tag: tag)
            let decrypted: Data
            if let aad = aad, !aad.isEmpty {
              decrypted = try AES.GCM.open(box, using: symKey, authenticating: aad)
            } else {
              decrypted = try AES.GCM.open(box, using: symKey)
            }
            DispatchQueue.main.async {
              result(FlutterStandardTypedData(bytes: decrypted))
            }
          } catch {
            DispatchQueue.main.async {
              result(FlutterError(code: "DECRYPT_AUTH_ERROR", message: error.localizedDescription, details: nil))
            }
          }
        }

      case "setKeepScreenOn":
        let enabled = (call.arguments as? [String: Any])?["enabled"] as? Bool ?? false
        DispatchQueue.main.async {
          UIApplication.shared.isIdleTimerDisabled = enabled
          result(enabled)
        }

      case "setSecureFlag", "acquireMulticastLock":
        result(true)

      case "getDeviceName":
        result(UIDevice.current.name)

      case "getLocalWifiIp":
        result(nil)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
