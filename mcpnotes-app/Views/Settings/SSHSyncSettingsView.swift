import SwiftUI

/// Settings tab: the list of servers notes are synced with. Only stores the list for now —
/// the sync itself is not implemented yet.
struct SSHSyncSettingsView: View {
    @AppStorage("sshSync.servers") private var stored = "[]"
    @State private var selection: SSHServer.ID?
    @State private var editing: SSHServer?
    @State private var pendingRemoval: SSHServer?

    private var servers: [SSHServer] {
        get { (try? JSONDecoder().decode([SSHServer].self, from: Data(stored.utf8))) ?? [] }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue), let json = String(data: data, encoding: .utf8) {
                stored = json
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(servers) { server in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(server.title)
                        Text(server.remotePath.isEmpty ? "Port \(server.port)" : "Port \(server.port) · \(server.remotePath)")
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
            SSHServerEditor(server: server) { saved in
                var list = servers
                if let i = list.firstIndex(where: { $0.id == saved.id }) {
                    list[i] = saved
                } else {
                    list.append(saved)
                }
                servers = list
                selection = saved.id
            }
        }
    }

    /// Icon with a full-size hit area — a borderless button otherwise reacts only on the glyph's strokes.
    private func toolbarIcon(_ name: String) -> some View {
        Image(systemName: name)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
    }

    private func remove(_ id: SSHServer.ID) {
        servers = servers.filter { $0.id != id }
        if selection == id { selection = nil }
    }
}

private struct SSHServerEditor: View {
    @State var server: SSHServer
    let onSave: (SSHServer) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            TextField("Host", text: $server.host, prompt: Text("example.com"))
            TextField("Port", value: $server.port, format: .number.grouping(.never))
            TextField("User", text: $server.user)
            TextField("Remote folder", text: $server.remotePath, prompt: Text("~/notes"))
        }
        .formStyle(.grouped)
        .frame(width: 360)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { onSave(server); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(server.host.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding([.horizontal, .bottom])
        }
    }
}

private extension View {
    /// Runs `action` on a double click without interfering with List selection.
    func onDoubleClick(perform action: @escaping () -> Void) -> some View {
        simultaneousGesture(TapGesture(count: 2).onEnded(action))
    }
}
