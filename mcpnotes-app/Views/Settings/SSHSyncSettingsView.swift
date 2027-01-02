import SwiftUI

/// Settings tab: the list of servers notes are synced with. Only stores the list for now —
/// the sync itself is not implemented yet.
struct SSHSyncSettingsView: View {
    @AppStorage(SSHServer.storageKey) private var stored = "[]"
    @State private var selection: SSHServer.ID?
    @State private var editing: SSHServer?
    @State private var pendingRemoval: SSHServer?

    private var servers: [SSHServer] {
        get { SSHServer.decode(stored) }
        nonmutating set { if let json = SSHServer.encode(newValue) { stored = json } }
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(servers) { server in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(server.title)
                        Text(subtitle(for: server))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .tag(server.id)
                    .contextMenu {
                        Button("Edit…") { editing = server }
                        Button("Remove…", role: .destructive) { pendingRemoval = server }
                    }
                }
            }
            .overlay {
                if servers.isEmpty {
                    ContentUnavailableView("No Servers", systemImage: "server.rack",
                                           description: Text("Add a server to sync your notes over SSH."))
                }
            }
            .onDoubleClick { if let s = servers.first(where: { $0.id == selection }) { editing = s } }
            Divider()
            HStack(spacing: 4) {
                Button { editing = SSHServer() } label: { toolbarIcon("plus") }
                    .help("Add Server")
                Button { pendingRemoval = servers.first { $0.id == selection } } label: { toolbarIcon("minus") }
                    .help("Remove Server")
                    .disabled(selection == nil)
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
        .alert("Remove Server?", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { server in
            Button("Remove", role: .destructive) { remove(server.id) }
            Button("Cancel", role: .cancel) {}
        } message: { server in
            Text("“\(server.title)” will no longer be synced. Notes already on the server are not deleted.")
        }
        .sheet(item: $editing) { server in
            SSHServerEditorView(server: server, onSave: save)
        }
    }

    private func subtitle(for server: SSHServer) -> String {
        var parts = ["Port \(server.port)", server.auth == .key ? "Key" : "Password"]
        if !server.remotePath.isEmpty { parts.append(server.remotePath) }
        return parts.joined(separator: " · ")
    }

    private func save(_ saved: SSHServer) {
        var list = servers
        if let index = list.firstIndex(where: { $0.id == saved.id }) {
            list[index] = saved
        } else {
            list.append(saved)
        }
        servers = list
        selection = saved.id
    }

    /// Icon with a full-size hit area — a borderless button otherwise reacts only on the glyph's strokes.
    private func toolbarIcon(_ name: String) -> some View {
        Image(systemName: name)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
    }

    private func remove(_ id: SSHServer.ID) {
        servers = servers.filter { $0.id != id }
        SSHCredentialStore.deleteAll(for: id)
        if selection == id { selection = nil }
    }
}

private extension View {
    /// Runs `action` on a double click without interfering with List selection.
    func onDoubleClick(perform action: @escaping () -> Void) -> some View {
        simultaneousGesture(TapGesture(count: 2).onEnded(action))
    }
}
