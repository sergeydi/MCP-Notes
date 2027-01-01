import Foundation

/// A server the notes folder is synced with over SSH.
struct SSHServer: Codable, Identifiable, Hashable {
    var id = UUID()
    var host = ""
    var port = 22
    var user = ""
    var remotePath = ""

    var title: String { user.isEmpty ? host : "\(user)@\(host)" }
}
