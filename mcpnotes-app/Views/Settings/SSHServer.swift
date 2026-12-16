import Foundation

struct SSHServer: Identifiable, Codable, Hashable {
    enum AuthMethod: String, Codable, CaseIterable, Identifiable {
        case password
        case privateKey

        var id: Self { self }

        var label: String {
            switch self {
            case .password: String(localized: "Password")
            case .privateKey: String(localized: "Private Key")
            }
        }
    }

    enum SyncScope: String, Codable, CaseIterable, Identifiable {
        case all
        case tags

        var id: Self { self }

        var label: String {
            switch self {
            case .all: String(localized: "All Notes")
            case .tags: String(localized: "By Tags")
            }
        }
    }

    enum SyncDirection: String, Codable, CaseIterable, Identifiable {
        case twoWay
        case upload
        case download

        var id: Self { self }

        var label: String {
            switch self {
            case .twoWay: String(localized: "Two-way")
            case .upload: String(localized: "Upload only")
            case .download: String(localized: "Download only")
            }
        }
    }

    var id = UUID()
    var name = ""
    var host = ""
    var port = 22
    var user = ""
    var isEnabled = true
    var authMethod = AuthMethod.password
    /// Security-scoped bookmark to the private key file (only for `.privateKey`).
    var keyBookmark: Data?
    var keyFileName: String?
    var syncScope = SyncScope.all
    var syncDirection = SyncDirection.twoWay
    /// Empty means the default, `defaultRemotePath`.
    var remotePath = ""
    /// With `.tags` scope, only notes carrying at least one of these tags are synced.
    var tags: [String] = []

    init() {}

    // Tolerates data saved before authentication fields existed.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 22
        user = try c.decodeIfPresent(String.self, forKey: .user) ?? ""
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        authMethod = try c.decodeIfPresent(AuthMethod.self, forKey: .authMethod) ?? .password
        keyBookmark = try c.decodeIfPresent(Data.self, forKey: .keyBookmark)
        keyFileName = try c.decodeIfPresent(String.self, forKey: .keyFileName)
        syncScope = try c.decodeIfPresent(SyncScope.self, forKey: .syncScope) ?? .all
        remotePath = try c.decodeIfPresent(String.self, forKey: .remotePath) ?? ""
        syncDirection = try c.decodeIfPresent(SyncDirection.self, forKey: .syncDirection) ?? .twoWay
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }

    var defaultRemotePath: String { user.isEmpty ? "/home/mcp-notes" : "/home/\(user)/mcp-notes" }
    var effectiveRemotePath: String {
        let trimmed = remotePath.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? defaultRemotePath : trimmed
    }
    var displayName: String { name.isEmpty ? host : name }
    var address: String { "\(user.isEmpty ? "" : user + "@")\(host):\(port)" }
    var isValid: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty }
}
