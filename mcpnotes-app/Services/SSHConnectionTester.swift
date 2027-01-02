import Citadel
import Crypto
import Foundation
import NIOCore

/// Checks that a server can be reached and authenticated against (password or private key),
/// that SFTP is available, and whether the remote folder exists.
nonisolated enum SSHConnectionTester {
    enum Outcome: Equatable {
        case success(String)
        case failure(String)
    }

    struct Request: Sendable {
        var host: String
        var port: Int
        var user: String
        var remotePath: String
        var auth: SSHAuthMethod
        var keyBookmark: Data?
        /// Password, or the key passphrase (may be empty).
        var secret: String
    }

    private struct TestError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static let overallTimeout: Duration = .seconds(25)

    @concurrent
    static func test(_ request: Request) async -> Outcome {
        do {
            return try await withThrowingTaskGroup(of: Outcome.self) { group in
                group.addTask { try await connectAndCheck(request) }
                group.addTask {
                    try await Task.sleep(for: overallTimeout)
                    throw TestError("The connection timed out.")
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { return .failure("No result.") }
                return first
            }
        } catch {
            return .failure(describe(error))
        }
    }

    private static func connectAndCheck(_ request: Request) async throws -> Outcome {
        let host = request.host.trimmingCharacters(in: .whitespaces)
        let user = request.user.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !host.contains(where: \.isWhitespace), (1...65535).contains(request.port) else {
            throw TestError("Invalid host or port.")
        }
        guard !user.isEmpty else { throw TestError("Enter a user name.") }

        let authentication = try makeAuthentication(request, user: user)
        var settings = SSHClientSettings(
            host: host,
            port: request.port,
            authenticationMethod: { authentication },
            hostKeyValidator: .custom(SSHKnownHosts(host: host, port: request.port))
        )
        settings.connectTimeout = .seconds(10)

        let client = try await SSHClient.connect(to: settings)
        let remotePath = request.remotePath
        let outcome: Outcome
        do {
            outcome = try await client.withSFTP { sftp in
                let path = try await resolve(remotePath, using: sftp)
                do {
                    _ = try await sftp.getAttributes(at: path)
                    return .success("Connected. The remote folder exists.")
                } catch {
                    return .success("Connected. The remote folder does not exist yet.")
                }
            }
        } catch {
            try? await client.close()
            throw TestError("Logged in, but SFTP is not available: \(describe(error))")
        }
        try? await client.close()
        return outcome
    }

    /// SFTP does not expand `~`; the home folder is what the server reports for ".".
    private static func resolve(_ remotePath: String, using sftp: SFTPClient) async throws -> String {
        let trimmed = remotePath.trimmingCharacters(in: .whitespaces)
        let path = trimmed.isEmpty ? "~/mcp-notes" : trimmed
        guard path == "~" || path.hasPrefix("~/") else { return path }
        let home = try await sftp.getRealPath(atPath: ".")
        return path == "~" ? home : home + "/" + path.dropFirst(2)
    }

    private static func makeAuthentication(_ request: Request, user: String) throws -> SSHAuthenticationMethod {
        switch request.auth {
        case .password:
            return .passwordBased(username: user, password: request.secret)
        case .key:
            guard let bookmark = request.keyBookmark else { throw TestError("No private key selected.") }
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let text = try String(contentsOf: url, encoding: .utf8)
            let passphrase = request.secret.isEmpty ? nil : Data(request.secret.utf8)

            if let key = try? Curve25519.Signing.PrivateKey(sshEd25519: text, decryptionKey: passphrase) {
                return .ed25519(username: user, privateKey: key)
            }
            if let key = try? Insecure.RSA.PrivateKey(sshRsa: text, decryptionKey: passphrase) {
                return .rsa(username: user, privateKey: key)
            }
            throw TestError("Could not read the key. Only OpenSSH ed25519 and RSA keys are supported; check the passphrase.")
        }
    }

    private static func describe(_ error: Error) -> String {
        let text = String(describing: error)
        if text.contains("allAuthenticationOptionsFailed") {
            return "Authentication failed: check the user and the password or key."
        }
        if let localized = error as? LocalizedError, let message = localized.errorDescription { return message }
        if text.contains("connectionRefused") || text.contains("Connection refused") {
            return "Connection refused: is SSH running on that host and port?"
        }
        return text
    }
}
