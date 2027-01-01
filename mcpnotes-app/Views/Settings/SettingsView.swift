import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("RAG", systemImage: "brain") {
                RAGSettingsView()
            }
            Tab("MCP", systemImage: "terminal") {
                MCPSettingsView()
            }
            Tab("Storage", systemImage: "externaldrive.badge.icloud") {
                StorageSettingsView()
            }
            Tab("Versions", systemImage: "clock.arrow.circlepath") {
                VersioningSettingsView()
            }
            Tab("Import", systemImage: "square.and.arrow.down") {
                ImportSettingsView()
            }
            Tab("SSH Sync", systemImage: "arrow.triangle.2.circlepath") {
                SSHSyncSettingsView()
            }
        }
        .frame(width: 480, height: 360)
    }
}
