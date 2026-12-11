import Flutter
import Foundation
import Security

/// Keychain-backed storage for the `agent_shell/secure_store` channel.
///
/// Values are generic passwords scoped to this app (`agent-shell`), readable
/// after first unlock and never migrated to another device. The channel is
/// only used for small secrets such as a bridge token.
final class SecureStorePlugin: NSObject, FlutterPlugin {
  static let channelName = "agent_shell/secure_store"
  private static let service = "agent-shell"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(SecureStorePlugin(), channel: channel)
  }

  private func baseQuery(_ key: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Self.service,
      kSecAttrAccount as String: key,
    ]
  }

  private func fail(_ result: FlutterResult, _ status: OSStatus) {
    result(
      FlutterError(
        code: "keychain",
        message: "keychain operation failed (\(status))",
        details: nil
      )
    )
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let key = args["key"] as? String,
          !key.isEmpty
    else {
      result(FlutterError(code: "bad_args", message: "key is required", details: nil))
      return
    }

    switch call.method {
    case "read":
      var query = baseQuery(key)
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var item: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &item)
      if status == errSecItemNotFound {
        result(nil)
        return
      }
      if status != errSecSuccess {
        fail(result, status)
        return
      }
      result(String(data: (item as? Data) ?? Data(), encoding: .utf8))

    case "write":
      guard let value = args["value"] as? String else {
        result(FlutterError(code: "bad_args", message: "value is required", details: nil))
        return
      }
      let data = Data(value.utf8)
      let update: [String: Any] = [kSecValueData as String: data]
      let updated = SecItemUpdate(baseQuery(key) as CFDictionary, update as CFDictionary)
      if updated == errSecSuccess {
        result(nil)
        return
      }
      if updated != errSecItemNotFound {
        fail(result, updated)
        return
      }
      var query = baseQuery(key)
      query[kSecValueData as String] = data
      query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      let added = SecItemAdd(query as CFDictionary, nil)
      if added != errSecSuccess {
        fail(result, added)
        return
      }
      result(nil)

    case "delete":
      let status = SecItemDelete(baseQuery(key) as CFDictionary)
      if status != errSecSuccess && status != errSecItemNotFound {
        fail(result, status)
        return
      }
      result(nil)

    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
