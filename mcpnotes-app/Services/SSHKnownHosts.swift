import Foundation
import NIOCore
import NIOSSH

/// Trust-on-first-use host key check: the first key seen for `host:port` is remembered,
/// a different key later fails the connection (possible man-in-the-middle).
nonisolated final class SSHKnownHosts: NIOSSHClientServerAuthenticationDelegate, Sendable {
    struct HostKeyChanged: LocalizedError {
        let host: String
        var errorDescription: String? {
            "The host key of \(host) has changed. Someone may be intercepting the connection, or the server was reinstalled."
        }
    }

    private static let defaultsKey = "sshSync.knownHosts"
    private let identity: String

    init(host: String, port: Int) {
        identity = "\(host.lowercased()):\(port)"
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = String(openSSHPublicKey: hostKey)
        var known = UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: String] ?? [:]
        guard let stored = known[identity] else {
            known[identity] = presented
            UserDefaults.standard.set(known, forKey: Self.defaultsKey)
            validationCompletePromise.succeed(())
            return
        }
        if stored == presented {
            validationCompletePromise.succeed(())
        } else {
            validationCompletePromise.fail(HostKeyChanged(host: identity))
        }
    }
}
