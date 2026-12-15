import Foundation
import Security

/// Keychain storage for SSH secrets. Secrets never live in the `SSHServer` model / UserDefaults.
enum SSHCredentialStore {
    enum Kind: String {
        case password
        case passphrase
    }

    private static let service = "mcp-notes.ssh"

    private static func query(_ id: UUID, _ kind: Kind) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: "\(id.uuidString).\(kind.rawValue)",
        ]
    }

    static func secret(for id: UUID, kind: Kind) -> String? {
        var q = query(id, kind)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Stores `value`, or removes the item when it is nil/empty.
    static func setSecret(_ value: String?, for id: UUID, kind: Kind) {
        SecItemDelete(query(id, kind) as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var q = query(id, kind)
        q[kSecValueData] = Data(value.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlocked
        SecItemAdd(q as CFDictionary, nil)
    }

    static func deleteAll(for id: UUID) {
        setSecret(nil, for: id, kind: .password)
        setSecret(nil, for: id, kind: .passphrase)
    }
}
