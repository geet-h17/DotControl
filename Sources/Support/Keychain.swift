import AVFoundation
import Foundation
import Security
import Speech

/// API keys live in your Keychain. They are never sent to the settings window or the log.
enum Keys {
    private static func query(_ provider: String) -> [String: Any] {
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.dotcontrol.app", kSecAttrAccount as String: provider]
    }

    static func has(_ provider: String) -> Bool {
        return SecItemCopyMatching(query(provider) as CFDictionary, nil) == errSecSuccess
    }

    static func read(_ provider: String) -> String? {
        var search = query(provider)
        search[kSecReturnData as String] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// An empty value removes the key.
    static func save(_ value: String, for provider: String) -> Bool {
        SecItemDelete(query(provider) as CFDictionary)
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { return true }
        var item = query(provider)
        item[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
