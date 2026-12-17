import Foundation

extension VersionStore {
    /// `History` next to `Documents` in the iCloud container (also used with a custom notes
    /// folder), falling back to Application Support without iCloud.
    nonisolated static let shared: VersionStore = {
        let base = FileManager.default.url(forUbiquityContainerIdentifier: nil)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("MCP Notes")
        return VersionStore(root: base.appendingPathComponent("History", isDirectory: true))
    }()
}

extension VersionStore {
    /// Serial, so versions are written in the order the saves happened and a later read of the
    /// history sees them. All history I/O goes through it: a file evicted by iCloud (even
    /// `config.json`) blocks while it downloads, which must not happen on the main thread.
    private nonisolated static let queue = DispatchQueue(label: "mcp-notes.versions", qos: .userInitiated)

    /// Fire-and-forget: saving a note never waits for its version.
    nonisolated static func enqueue(_ operation: @escaping @Sendable (VersionStore) -> Void) {
        queue.async { operation(.shared) }
    }

    /// Runs `operation` after everything already queued and returns its result.
    nonisolated func perform<T: Sendable>(_ operation: @escaping @Sendable (VersionStore) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async { continuation.resume(with: Result { try operation(self) }) }
        }
    }

    /// Waits for queued versions — for App Intents, whose process may be suspended on return.
    nonisolated static func flush() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }
}
