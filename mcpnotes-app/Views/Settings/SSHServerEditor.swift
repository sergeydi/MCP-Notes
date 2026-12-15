import AppKit
import SwiftUI

struct SSHServerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(NoteStore.self) private var store
    @State var server: SSHServer
    let isNew: Bool
    let onSave: (SSHServer) -> Void

    @State private var password = ""
    @State private var passphrase = ""
    @State private var testState = TestState.idle

    private enum TestState: Equatable {
        case idle, testing, success
        case failure(String)
    }

    private var canSave: Bool {
        server.isValid && !(server.syncScope == .tags && server.tags.isEmpty)
    }

    /// Credentials may be saved later, but sync can't connect without them.
    private var missingCredential: String? {
        switch server.authMethod {
        case .password: password.isEmpty ? String(localized: "Enter a password to be able to connect.") : nil
        case .privateKey: server.keyBookmark == nil ? String(localized: "Choose a key file to be able to connect.") : nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Server") {
                    TextField("Name", text: $server.name, prompt: Text("Home server"))
                    TextField("Host", text: $server.host, prompt: Text("example.com"))
                    TextField("Port", value: $server.port, format: .number.grouping(.never))
                    TextField("User", text: $server.user)
                }

                Section {
                    Picker("Method", selection: $server.authMethod) {
                        ForEach(SSHServer.AuthMethod.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    switch server.authMethod {
                    case .password:
                        SecureField("Password", text: $password)
                    case .privateKey:
                        LabeledContent("Key File") {
                            HStack {
                                Text(server.keyFileName ?? String(localized: "None"))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Button("Choose…") { chooseKey() }
                            }
                        }
                        SecureField("Passphrase", text: $passphrase, prompt: Text("Optional"))
                    }
                } header: {
                    Text("Authentication")
                } footer: {
                    if let missingCredential {
                        Text(missingCredential).foregroundStyle(.orange)
                    }
                }

                Section {
                    Picker("Direction", selection: $server.syncDirection) {
                        ForEach(SSHServer.SyncDirection.allCases) { Text($0.label).tag($0) }
                    }

                    TextField("Remote Directory", text: $server.remotePath, prompt: Text(server.defaultRemotePath))

                    Picker("Sync", selection: $server.syncScope) {
                        ForEach(SSHServer.SyncScope.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if server.syncScope == .tags {
                        tagPicker
                    }
                } header: {
                    Text("Notes")
                } footer: {
                    if server.syncScope == .tags {
                        Text("Notes with at least one of the selected tags are synced to this server.")
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            if testState != .idle && testState != .testing {
                Group {
                    if case .failure(let message) = testState {
                        Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    } else {
                        Label("Connection successful", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                .font(.caption)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            HStack {
                Button("Test Connection") { testConnection() }
                    .disabled(!server.isValid || testState == .testing)
                if testState == .testing {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    SSHCredentialStore.setSecret(
                        server.authMethod == .password ? password : nil, for: server.id, kind: .password)
                    SSHCredentialStore.setSecret(
                        server.authMethod == .privateKey ? passphrase : nil, for: server.id, kind: .passphrase)
                    onSave(server)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .frame(width: 420, height: 520)
        .onAppear {
            password = SSHCredentialStore.secret(for: server.id, kind: .password) ?? ""
            passphrase = SSHCredentialStore.secret(for: server.id, kind: .passphrase) ?? ""
        }
    }

    /// Every existing tag as a toggleable capsule, plus saved tags that no note carries anymore.
    private var tagPicker: some View {
        let options = store.allTags + server.tags.filter { !store.allTags.contains($0) }
        return Group {
            if options.isEmpty {
                Text("No tags yet.").foregroundStyle(.secondary)
            } else {
                FlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(options, id: \.self) { tag in
                        let isSelected = server.tags.contains(tag)
                        Button {
                            if isSelected {
                                server.tags.removeAll { $0 == tag }
                            } else {
                                server.tags.append(tag)
                            }
                        } label: {
                            Text(tag)
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .background(
                                    isSelected ? Color.accentColor : Color.secondary.opacity(0.15),
                                    in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func testConnection() {
        testState = .testing
        let server = server, password = password, passphrase = passphrase
        Task {
            do {
                try await SSHConnectionTester.test(server: server, password: password, passphrase: passphrase)
                testState = .success
            } catch {
                testState = .failure(error.localizedDescription)
            }
        }
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose your SSH private key")
        guard panel.runModal() == .OK, let url = panel.url,
              let bookmark = try? url.bookmarkData(
                  options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        else { return }
        server.keyBookmark = bookmark
        server.keyFileName = url.lastPathComponent
    }
}
