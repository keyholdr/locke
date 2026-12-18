import Foundation
import Security
import LockeCore

public enum Keychain {
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"org.locke.desktop",
         kSecAttrAccount as String:name]
    }

    public static func read(_ name: String) throws -> String? {
        var attributes = query(name)
        attributes[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw LockeError.invalid("Could not access the key in Keychain.")
        }
        return String(decoding: data, as: UTF8.self)
    }

    public static func save(_ name: String, secret: String) throws {
        let base = query(name)
        let fields = [kSecValueData as String: Data(secret.utf8)]
        var status = SecItemUpdate(base as CFDictionary,fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(base.merging(fields) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw LockeError.invalid("Could not save the key in Keychain.") }
    }

    public static func remove(_ name: String) throws {
        let status = SecItemDelete(query(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LockeError.invalid("Could not delete this key from Keychain.")
        }
    }
}
