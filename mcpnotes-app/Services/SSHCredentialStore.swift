import Foundation
import Security

/// Keychain storage for SSH secrets, one item per server and kind.
nonisolated enum SSHCredentialStore {
    enum Kind: String {
        case password
        case passphrase
    }

    private static let service = "mcp-notes.ssh"

    private static func query(_ kind: Kind, _ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "\(id.uuidString).\(kind.rawValue)",
        ]
    }

    static func get(_ kind: Kind, for id: UUID) -> String? {
        var q = query(kind, id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Stores `value`, or removes the item when it is `nil` or empty.
    static func set(_ value: String?, _ kind: Kind, for id: UUID) {
        SecItemDelete(query(kind, id) as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var q = query(kind, id)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        SecItemAdd(q as CFDictionary, nil)
    }

    static func deleteAll(for id: UUID) {
        set(nil, .password, for: id)
        set(nil, .passphrase, for: id)
    }
}
