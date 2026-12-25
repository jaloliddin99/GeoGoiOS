import Foundation
import Security

/// Keeps the profile session in the Keychain, on this phone only and out of every backup.
struct KeychainProfileStore: ProfileStore {
    private let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "geogo.signup",
        kSecAttrAccount: "profile",
    ]

    func load() -> SignupProfile? {
        var query = item
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        guard let profile = try? JSONDecoder().decode(SignupProfile.self, from: data) else {
            clear()
            return nil
        }
        return profile
    }

    /// If the Keychain refuses, the session lasts until the app is closed.
    func save(_ profile: SignupProfile) {
        clear()
        guard let data = try? JSONEncoder().encode(profile) else { return }
        var new = item
        new[kSecValueData] = data
        new[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(new as CFDictionary, nil)
    }

    func clear() {
        SecItemDelete(item as CFDictionary)
    }
}
