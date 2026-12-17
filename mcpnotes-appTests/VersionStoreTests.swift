import Foundation
import Testing
@testable import mcpnotes_app

@Suite("VersionStore")
struct VersionStoreTests {
    private let store = VersionStore(
        root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    )
    private let noteID = UUID()
    private let start = Date(timeIntervalSince1970: 1_000_000)

    @Test func storesCompressedContentThatReadsBack() async throws {
        let text = String(repeating: "Привет, мир. ", count: 200)
        try store.record(text, noteID: noteID, source: .app)

        let version = try #require(store.versions(for: noteID).first)
        #expect(try await store.content(of: version) == text)
        #expect(store.totalSize() < text.utf8.count)
    }

    @Test func versionsAppEditOnlyAfterPause() throws {
        try store.record("one", noteID: noteID, source: .app, lastModified: start, now: start + 29 * 60)
        #expect(store.versions(for: noteID).isEmpty)

        try store.record("one", noteID: noteID, source: .app, lastModified: start, now: start + 30 * 60)
        #expect(store.versions(for: noteID).map(\.date) == [start])
    }

    @Test func keepsMCPResultEvenWithoutPause() throws {
        try store.record("before agent", noteID: noteID, source: .mcp, now: start)
        try store.record("agent text", noteID: noteID, source: .app, lastModified: start + 1, now: start + 2)
        #expect(store.versions(for: noteID).count == 2)

        try store.record("typing", noteID: noteID, source: .app, lastModified: start + 3, now: start + 4)
        #expect(store.versions(for: noteID).count == 2)
    }

    @Test func oldConfigWithoutIntervalKeepsOtherValues() throws {
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data(#"{"enabled":false,"maxVersions":3}"#.utf8)
            .write(to: store.root.appendingPathComponent("config.json"))
        #expect(store.config() == VersioningConfig(enabled: false, maxVersions: 3, intervalMinutes: 30))
    }

    @Test func skipsDuplicatesAndBookmarkOnlyChanges() throws {
        try store.record("a", replacedBy: "a", noteID: noteID, source: .mcp, now: start)
        try store.record("bookmarked: true\nx", replacedBy: "x", noteID: noteID, source: .mcp, now: start)
        #expect(store.versions(for: noteID).isEmpty)

        try store.record("a", noteID: noteID, source: .mcp, now: start)
        try store.record("a", noteID: noteID, source: .mcp, now: start + 1)
        #expect(store.versions(for: noteID).count == 1)
    }

    @Test func keepsOnlyNewestUpToLimit() throws {
        try store.save(VersioningConfig(enabled: true, maxVersions: 2))
        for index in 0..<4 {
            try store.record("text \(index)", noteID: noteID, source: .mcp, now: start + Double(index))
        }
        #expect(store.versions(for: noteID).map(\.date) == [start + 3, start + 2])
        #expect(store.excessCount(over: 1) == 1)

        try store.deleteAll()
        #expect(store.totalSize() == 0)
        #expect(store.config().maxVersions == 2)
    }

    @Test func recordsNothingWhenDisabled() throws {
        try store.save(VersioningConfig(enabled: false))
        try store.record("a", noteID: noteID, source: .mcp)
        #expect(store.versions(for: noteID).isEmpty)
    }
}

@Suite("FileService bookmark")
struct FileServiceBookmarkTests {
    @Test func togglingBookmarkKeepsModificationDate() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: url) }
        try FrontmatterParser.serialize(uid: UUID(), tags: [], isBookmarked: false, body: "text")
            .write(to: url, atomically: true, encoding: .utf8)
        let date = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)

        try FileService().setBookmarked(true, at: url)

        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.modificationDate] as? Date == date)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("bookmarked: true"))
    }
}
