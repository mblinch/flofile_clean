import FlutterMacOS
import Foundation
import Security

/// Clears stale Google / Firebase auth Keychain items so Sign-In can recover
/// without asking the user to open Keychain Access.
class MacAuthKeychainPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "caption_writer/auth_keychain",
      binaryMessenger: registrar.messenger
    )
    let instance = MacAuthKeychainPlugin()
    channel.setMethodCallHandler(instance.handle)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "clearStaleAuthItems":
      result(clearStaleAuthItems())
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Deletes generic-password items that look like FloFile / Google / Firebase
  /// auth leftovers, plus the file-backed Firebase Auth store. Returns how many
  /// Keychain items were removed.
  private func clearStaleAuthItems() -> Int {
    clearFileBackedAuthStore()
    return clearKeychainAuthItems()
  }

  private func clearFileBackedAuthStore() {
    let base = FileManager.default.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask
    ).first
    guard let base else { return }
    let dir = base.appendingPathComponent("FloFile/FirebaseAuthStore", isDirectory: true)
    try? FileManager.default.removeItem(at: dir)
  }

  private func clearKeychainAuthItems() -> Int {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecMatchLimit as String: kSecMatchLimitAll,
      kSecReturnAttributes as String: true,
    ]

    var raw: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &raw)
    guard status == errSecSuccess, let items = raw as? [[String: Any]] else {
      return 0
    }

    let bundleId = Bundle.main.bundleIdentifier?.lowercased() ?? ""
    var deleted = 0
    for item in items {
      guard shouldDelete(item, bundleId: bundleId) else { continue }
      var deleteQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
      ]
      if let service = item[kSecAttrService as String] {
        deleteQuery[kSecAttrService as String] = service
      }
      if let account = item[kSecAttrAccount as String] {
        deleteQuery[kSecAttrAccount as String] = account
      }
      if let accessGroup = item[kSecAttrAccessGroup as String] {
        deleteQuery[kSecAttrAccessGroup as String] = accessGroup
      }
      let del = SecItemDelete(deleteQuery as CFDictionary)
      if del == errSecSuccess || del == errSecItemNotFound {
        deleted += 1
      }
    }
    return deleted
  }

  private func shouldDelete(_ item: [String: Any], bundleId: String) -> Bool {
    let service = stringAttr(item[kSecAttrService as String]).lowercased()
    let account = stringAttr(item[kSecAttrAccount as String]).lowercased()
    let label = stringAttr(item[kSecAttrLabel as String]).lowercased()

    // FTP passwords and other app secrets share this app's keychain access
    // group. Matching the bundle id or "flofile" deleted them on the sign-in
    // retry that runs after an update.
    if account.hasPrefix("ftp_password_") || account == "flofile_device_id" {
      return false
    }
    if service == "flutter_secure_storage_service" {
      return false
    }

    let haystack = "\(service) \(account) \(label)"
    let markers = [
      "gtmappauth",
      "gidsignin",
      "google.gidsignin",
      "firebase_auth",
      "firebaseauth",
    ]
    if markers.contains(where: { haystack.contains($0) }) {
      return true
    }
    // Stale single-word "auth" items from older Google Sign-In builds.
    if service == "auth" || account == "auth" {
      return true
    }
    if label.contains("auth") &&
      (label.contains("google") || label.contains("firebase") || label.contains("gid")) {
      return true
    }
    _ = bundleId
    return false
  }

  private func stringAttr(_ value: Any?) -> String {
    if let s = value as? String { return s }
    if let data = value as? Data {
      return String(data: data, encoding: .utf8) ?? ""
    }
    return ""
  }
}
