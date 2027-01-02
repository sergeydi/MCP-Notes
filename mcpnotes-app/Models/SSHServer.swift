import Foundation

/// A server the notes folder is synced with over SSH.
struct SSHServer: Codable, Identifiable, Hashable {
    var id = UUID()
    var host = ""
    var port = 22
    var user = ""
    var remotePath = "~/mcp-notes"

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
