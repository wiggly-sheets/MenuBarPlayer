import Foundation

/// Kodi HTTP password in the login Keychain. Saving an empty password
/// deletes the item, leaving basic auth with no secret.
enum KodiKeychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.zm.menubarplayer.kodi",
        kSecAttrAccount as String: "password",
    ]

    static func password() -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ password: String) -> Bool {
        guard !password.isEmpty else {
            SecItemDelete(query as CFDictionary)
            return true
        }
        let data = Data(password.utf8)
        var query = query
        query[kSecValueData as String] = data
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update: [String: Any] = [kSecValueData as String: data]
            return SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecSuccess
        }
        return status == errSecSuccess
    }
}