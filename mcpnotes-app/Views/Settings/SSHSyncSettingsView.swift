import SwiftUI

struct SSHSyncSettingsView: View {
    @AppStorage("sshSync.servers") private var serversData = Data()
    @State private var selection: SSHServer.ID?
    @State private var editing: SSHServer?
    @State private var isNewServer = false
    @State private var serverToDelete: SSHServer?

    private var servers: [SSHServer] {
        get { (try? JSONDecoder().decode([SSHServer].self, from: serversData)) ?? [] }
        nonmutating set { serversData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var body: some View {
        VStack(spacing: 0) {
            if servers.isEmpty {
                ContentUnavailableView {
                    Label("No Servers", systemImage: "server.rack")
                } description: {
                    Text("Add a server to sync your notes over SSH.")
                } actions: {
                    Button("Add Server…") { add() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selection) {
                    ForEach(servers) { server in
                        row(server)
                            .tag(server.id)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { edit(server) }
                            .contextMenu {
                                Button("Edit…") { edit(server) }
                                Button("Remove…", role: .destructive) { serverToDelete = server }
                            }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }

            Divider()
            toolbar
        }
        .alert(
            "Remove “\(serverToDelete?.displayName ?? "")”?",
            isPresented: Binding(get: { serverToDelete != nil }, set: { if !$0 { serverToDelete = nil } }),
            presenting: serverToDelete
        ) { server in
            Button("Remove", role: .destructive) { remove(server) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Notes already synced to this server will not be deleted from it.")
        }
        .sheet(item: $editing) { server in
            SSHServerEditor(server: server, isNew: isNewServer) { saved in
                save(saved)
            }
        }
    }

    private func row(_ server: SSHServer) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "server.rack")
                .foregroundStyle(server.isEnabled ? Color.accentColor : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.displayName)
                Text(server.address)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Label(scopeSummary(server), systemImage: server.syncScope == .tags ? "tag" : "note.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Toggle("Sync", isOn: enabledBinding(for: server))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private func scopeSummary(_ server: SSHServer) -> String {
        switch server.syncScope {
        case .all: SSHServer.SyncScope.all.label
        case .tags: server.tags.joined(separator: ", ")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            Button { add() } label: { Image(systemName: "plus").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .help("Add Server")
            Button { serverToDelete = servers.first { $0.id == selection } } label: { Image(systemName: "minus").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .disabled(selection == nil)
                .help("Remove Server")
            Button("Edit…") {
                if let server = servers.first(where: { $0.id == selection }) { edit(server) }
            }
            .disabled(selection == nil)
            Spacer()
        }
        .buttonStyle(.borderless)
        .padding(8)
    }

    private func enabledBinding(for server: SSHServer) -> Binding<Bool> {
        Binding(
            get: { servers.first(where: { $0.id == server.id })?.isEnabled ?? false },
            set: { newValue in
                var all = servers
                guard let index = all.firstIndex(where: { $0.id == server.id }) else { return }
                all[index].isEnabled = newValue
                servers = all
            }
        )
    }

    private func add() {
        isNewServer = true
        editing = SSHServer()
    }

    private func edit(_ server: SSHServer) {
        isNewServer = false
        editing = server
    }

    private func save(_ server: SSHServer) {
        var all = servers
        if let index = all.firstIndex(where: { $0.id == server.id }) {
            all[index] = server
        } else {
            all.append(server)
        }
        servers = all
        selection = server.id
    }

    private func remove(_ server: SSHServer) {
        SSHCredentialStore.deleteAll(for: server.id)
        servers = servers.filter { $0.id != server.id }
        if selection == server.id { selection = nil }
    }
}
