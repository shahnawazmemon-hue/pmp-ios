import Foundation
import Security

struct Tokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var idToken: String?
    /// When the access token stops working; refreshed a little before.
    var expiresAt: Date

    var isFresh: Bool { expiresAt.timeIntervalSinceNow > 30 }
}

/// The signed-in session survives restarts in the Keychain, readable only on this device after the
/// first unlock (so background refresh works), never in backups.
struct TokenStore {
    var service = "com.pmp.app.session"
    var account = "tokens"

    func load() -> Tokens? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Tokens.self, from: data)
    }

    func save(_ tokens: Tokens) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        let update: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(base as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    func clear() {
        SecItemDelete(base as CFDictionary)
    }

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
