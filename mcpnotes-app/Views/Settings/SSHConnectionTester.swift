import Citadel
import CryptoKit
import Foundation

/// One-shot connectivity check: connects and authenticates, then disconnects.
enum SSHConnectionTester {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Host keys are NOT verified here — this only checks reachability and credentials.
    nonisolated static func test(server: SSHServer, password: String, passphrase: String) async throws {
        let method = try authenticationMethod(for: server, password: password, passphrase: passphrase)
        let settings = SSHClientSettings(
            host: server.host.trimmingCharacters(in: .whitespaces),
            port: server.port,
            authenticationMethod: { method },
            hostKeyValidator: .acceptAnything()
        )
        let client = try await SSHClient.connect(to: settings)
        try? await client.close()
    }

    private nonisolated static func authenticationMethod(
        for server: SSHServer, password: String, passphrase: String
    ) throws -> SSHAuthenticationMethod {
        switch server.authMethod {
        case .password:
            return .passwordBased(username: server.user, password: password)
        case .privateKey:
            guard let bookmark = server.keyBookmark else {
                throw Failure(message: String(localized: "No key file selected."))
            }
            var isStale = false
            let url = try URL(
                resolvingBookmarkData: bookmark, options: .withSecurityScope,
                relativeTo: nil, bookmarkDataIsStale: &isStale)
            guard url.startAccessingSecurityScopedResource() else {
                throw Failure(message: String(localized: "Can't access the key file. Choose it again."))
            }
            defer { url.stopAccessingSecurityScopedResource() }
            let text = try String(contentsOf: url, encoding: .utf8)
            let decryptionKey = passphrase.isEmpty ? nil : Data(passphrase.utf8)

            if let key = try? Curve25519.Signing.PrivateKey(sshEd25519: text, decryptionKey: decryptionKey) {
                return .ed25519(username: server.user, privateKey: key)
            }
            if let key = try? Insecure.RSA.PrivateKey(sshRsa: text, decryptionKey: decryptionKey) {
                return .rsa(username: server.user, privateKey: key)
            }
            throw Failure(message: String(
                localized: "Unsupported key or wrong passphrase. Ed25519 and RSA OpenSSH keys are supported."))
        }
    }
}
