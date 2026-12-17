import CryptoKit
import Foundation

// Keep in sync: mcpnotes-app/Services/VersionStore.swift and mcpnotes-server/VersionStore.swift
// are identical copies (the server does not depend on the app target).

/// Who was about to overwrite the note when the version was taken.
nonisolated enum VersionSource: String, Sendable {
    case app, mcp, restore
}

/// Settings shared by the app, the MCP server and other devices (`History/config.json`).
nonisolated struct VersioningConfig: Codable, Equatable, Sendable {
    var enabled = true
    var maxVersions = 10
    /// How long a note must stay unedited before the app versions it ahead of the next edit.
    var intervalMinutes = 30
}

nonisolated extension VersioningConfig {
    /// Keys missing from an older `config.json` keep their defaults instead of failing the decode.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        maxVersions = try values.decodeIfPresent(Int.self, forKey: .maxVersions) ?? maxVersions
        intervalMinutes = try values.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? intervalMinutes
    }
}

nonisolated struct NoteVersion: Identifiable, Hashable, Sendable {
    let url: URL
    let date: Date
    let source: VersionSource
    let contentHash: String
    var id: URL { url }
}

/// Note history: `<root>/<note uid>/<millis>_<source>_<hash>_<random>.ver`, each file being the
/// zlib-compressed full note. Files are never rewritten, so iCloud has nothing to conflict on.
nonisolated struct VersionStore: Sendable {

    let root: URL

    // MARK: - Config

    private var configURL: URL { root.appendingPathComponent("config.json") }

    func config() -> VersioningConfig {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(VersioningConfig.self, from: data)
        else { return VersioningConfig() }
        return config
    }

    func save(_ config: VersioningConfig) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(config).write(to: configURL, options: .atomic)
    }

    // MARK: - Versions

    /// Stores `content` (the note as it is right now, before being overwritten by `newContent`).
    /// Does nothing when versioning is off, when only the bookmark flag differs, when the latest
    /// version already holds this text, or — for app edits — when the note was edited recently
    /// (`lastModified`). The text an MCP change or a restore left behind is always kept.
    /// An app version is dated by `lastModified`, i.e. when that text was written.
    func record(
        _ content: String,
        replacedBy newContent: String? = nil,
        noteID: UUID,
        source: VersionSource,
        lastModified: Date? = nil,
        now: Date = Date()
    ) throws {
        let config = config()
        guard config.enabled else { return }
        let hash = Self.hash(of: content)
        if let newContent, Self.hash(of: newContent) == hash { return }
        if let latest = versions(for: noteID).first {
            if latest.contentHash == hash { return }
        }
        // No timer: a finished editing session is noticed when the next one starts.
        if source == .app, let lastModified,
           versions(for: noteID).first.map({ $0.source == .app }) ?? true,
           now.timeIntervalSince(lastModified) < TimeInterval(config.intervalMinutes * 60) {
            return
        }

        let folder = folder(for: noteID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let date = source == .app ? lastModified ?? now : now
        let millis = Int64(date.timeIntervalSince1970 * 1000)
        let random = UUID().uuidString.prefix(4)
        let name = "\(millis)_\(source.rawValue)_\(hash)_\(random).ver"
        let compressed = try (Data(content.utf8) as NSData).compressed(using: .zlib) as Data
        try compressed.write(to: folder.appendingPathComponent(name), options: .atomic)
        prune(folder: folder, keeping: config.maxVersions)
    }

    /// Newest first. Includes versions iCloud has not downloaded yet.
    func versions(for noteID: UUID) -> [NoteVersion] {
        versions(in: folder(for: noteID))
    }

    @concurrent
    func content(of version: NoteVersion) async throws -> String {
        if !FileManager.default.fileExists(atPath: version.url.path) {
            try FileManager.default.startDownloadingUbiquitousItem(at: version.url)
            for _ in 0..<150 where !FileManager.default.fileExists(atPath: version.url.path) {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        let compressed = try Data(contentsOf: version.url)
        let data = try (compressed as NSData).decompressed(using: .zlib) as Data
        guard let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return text
    }

    // MARK: - Maintenance

    func totalSize() -> Int {
        noteFolders().reduce(0) { total, folder in
            let files = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.fileSizeKey]
            )) ?? []
            return total + files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        }
    }

    /// How many stored versions exceed `limit` per note.
    func excessCount(over limit: Int) -> Int {
        noteFolders().reduce(0) { $0 + max(0, versions(in: $1).count - limit) }
    }

    func pruneAll(keeping limit: Int) {
        for folder in noteFolders() { prune(folder: folder, keeping: limit) }
    }

    func deleteAll() throws {
        for folder in noteFolders() { try FileManager.default.removeItem(at: folder) }
    }

    // MARK: - Private

    private func folder(for noteID: UUID) -> URL {
        root.appendingPathComponent(noteID.uuidString, isDirectory: true)
    }

    private func noteFolders() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return items.filter { UUID(uuidString: $0.lastPathComponent) != nil }
    }

    private func versions(in folder: URL) -> [NoteVersion] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { raw -> NoteVersion? in
            // A not-yet-downloaded iCloud file is listed as `.<name>.icloud`.
            var name = raw
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                name = String(name.dropFirst().dropLast(".icloud".count))
            }
            guard name.hasSuffix(".ver") else { return nil }
            let parts = name.dropLast(4).split(separator: "_")
            guard parts.count == 4,
                  let millis = Int64(parts[0]),
                  let source = VersionSource(rawValue: String(parts[1]))
            else { return nil }
            return NoteVersion(
                url: folder.appendingPathComponent(name),
                date: Date(timeIntervalSince1970: Double(millis) / 1000),
                source: source,
                contentHash: String(parts[2])
            )
        }
        .sorted { $0.date > $1.date }
    }

    private func prune(folder: URL, keeping limit: Int) {
        for version in versions(in: folder).dropFirst(max(0, limit)) {
            try? FileManager.default.removeItem(at: version.url)
        }
    }

    /// Ignores the `bookmarked:` frontmatter line so toggling a bookmark is not a new version.
    private static func hash(of content: String) -> String {
        var text = content
        if let range = text.range(of: "bookmarked: true\n") { text.removeSubrange(range) }
        return SHA256.hash(data: Data(text.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}
