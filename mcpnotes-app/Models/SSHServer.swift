import Foundation

/// How a server is authenticated. Secrets (password, key passphrase) never live in the model —
/// they are kept in the Keychain by `SSHCredentialStore`, keyed by `SSHServer.id`.
enum SSHAuthMethod: String, Codable, CaseIterable, Identifiable {
    case password
    case key

    var id: Self { self }

    var label: String {
        switch self {
        case .password: "Password"
        case .key: "Private Key"
        }
    }
}

/// A server the notes folder is synced with over SSH.
struct SSHServer: Codable, Identifiable, Hashable {
    var id = UUID()
    var host = ""
    var port = 22
    var user = ""
    var remotePath = "~/mcp-notes"
    var auth = SSHAuthMethod.password
    /// Security-scoped bookmark of the chosen private key file (the app is sandboxed).
    var keyBookmark: Data?
    /// File name of the private key, for display only.
    var keyName = ""

    var title: String { user.isEmpty ? host : "\(user)@\(host)" }

    /// `UserDefaults` key the server list is stored under (as a JSON string).
    static let storageKey = "sshSync.servers"

    static func decode(_ json: String) -> [SSHServer] {
        (try? JSONDecoder().decode([SSHServer].self, from: Data(json.utf8))) ?? []
    }

    static func encode(_ servers: [SSHServer]) -> String? {
        guard let data = try? JSONEncoder().encode(servers) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

extension SSHServer {
    // Every field falls back to its default, so records saved by older versions still decode.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 22
        user = try c.decodeIfPresent(String.self, forKey: .user) ?? ""
        remotePath = try c.decodeIfPresent(String.self, forKey: .remotePath) ?? "~/mcp-notes"
        auth = try c.decodeIfPresent(SSHAuthMethod.self, forKey: .auth) ?? .password
        keyBookmark = try c.decodeIfPresent(Data.self, forKey: .keyBookmark)
        keyName = try c.decodeIfPresent(String.self, forKey: .keyName) ?? ""
    }
}
