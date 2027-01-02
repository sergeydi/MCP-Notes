import SwiftUI

/// Sheet content for creating a new server or editing an existing one.
/// Calls `onSave` with the edited copy; the caller owns the stored list.
struct SSHServerEditorView: View {
    @State private var server: SSHServer
    let onSave: (SSHServer) -> Void
    @Environment(\.dismiss) private var dismiss

    init(server: SSHServer, onSave: @escaping (SSHServer) -> Void) {
        _server = State(initialValue: server)
        self.onSave = onSave
    }

    private var isValid: Bool {
        !server.host.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Host", text: $server.host, prompt: Text("example.com"))
                TextField("Port", value: $server.port, format: .number.grouping(.never))
                TextField("User", text: $server.user)
                TextField("Remote folder", text: $server.remotePath, prompt: Text("~/mcp-notes"))
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { onSave(server); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
            .padding([.horizontal, .bottom])
        }
        .frame(width: 360)
    }
}
