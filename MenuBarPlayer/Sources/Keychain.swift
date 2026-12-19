import Foundation
import Security

/// One generic-password item in the login Keychain. Blank saves delete
/// the item, so an empty setting means no credential.
struct KeychainItem {
    let service: String
    let account: String

    private var base: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func read() -> String? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func save(_ value: String) -> Bool {
        if value.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = value.data(using: .utf8) else { return false }
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(base as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return updateStatus == errSecSuccess
    }
}

/// Per-source credentials. Facades keep each source's call sites
/// unchanged while the Keychain logic lives once above.
enum MPDKeychain {
    private static let item = KeychainItem(service: "com.zm.menubarplayer.mpd", account: "password")
    static func password() -> String? { item.read() }
    @discardableResult static func save(_ value: String) -> Bool { item.save(value) }
}

enum VLCKeychain {
    private static let item = KeychainItem(service: "com.zm.menubarplayer.vlc", account: "password")
    static func password() -> String? { item.read() }
    @discardableResult static func save(_ value: String) -> Bool { item.save(value) }
}

enum KodiKeychain {
    private static let item = KeychainItem(service: "com.zm.menubarplayer.kodi", account: "password")
    static func password() -> String? { item.read() }
    @discardableResult static func save(_ value: String) -> Bool { item.save(value) }
}

enum JRiverKeychain {
    private static let item = KeychainItem(service: "com.zm.menubarplayer.jriver", account: "password")
    static func password() -> String? { item.read() }
    @discardableResult static func save(_ value: String) -> Bool { item.save(value) }
}

enum JellyfinKeychain {
    private static let item = KeychainItem(service: "com.zm.menubarplayer.jellyfin", account: "token")
    static func token() -> String? { item.read() }
    @discardableResult static func save(_ value: String) -> Bool { item.save(value) }
}

enum EmbyKeychain {
    private static let item = KeychainItem(service: "com.zm.menubarplayer.emby", account: "token")
    static func token() -> String? { item.read() }
    @discardableResult static func save(_ value: String) -> Bool { item.save(value) }
}

enum PlexampKeychain {
    private static let item = KeychainItem(service: "com.zm.menubarplayer.plexamp", account: "token")
    static func token() -> String? { item.read() }
    @discardableResult static func save(_ value: String) -> Bool { item.save(value) }
}
