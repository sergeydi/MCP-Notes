import SwiftUI
import UniformTypeIdentifiers

/// Sheet content for creating a new server or editing an existing one.
/// Calls `onSave` with the edited copy; the caller owns the stored list.
/// Secrets go straight to the Keychain (`SSHCredentialStore`), never into the server record.
struct SSHServerEditorView: View {
    @State private var server: SSHServer
    @State private var password = ""
    @State private var passphrase = ""
    @State private var choosingKey = false
    @State private var keyError: String?
    @State private var testing = false
    @State private var testOutcome: SSHConnectionTester.Outcome?
    @State private var testTask: Task<Void, Never>?
    let onSave: (SSHServer) -> Void
    @Environment(\.dismiss) private var dismiss

    init(server: SSHServer, onSave: @escaping (SSHServer) -> Void) {
        _server = State(initialValue: server)
        self.onSave = onSave
    }

    private var isValid: Bool {
        guard !server.host.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return server.auth == .password || server.keyBookmark != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Host", text: $server.host, prompt: Text("example.com"))
                    TextField("Port", value: $server.port, format: .number.grouping(.never))
                    TextField("User", text: $server.user)
                    TextField("Remote folder", text: $server.remotePath, prompt: Text("~/mcp-notes"))
                }
                Section("Authentication") {
                    Picker("Method", selection: $server.auth) {
                        ForEach(SSHAuthMethod.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    switch server.auth {
                    case .password:
                        SecureField("Password", text: $password)
                    case .key:
                        LabeledContent("Private key") {
                            HStack {
                                Text(server.keyName.isEmpty ? "None selected" : server.keyName)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Button("Choose…") { choosingKey = true }
                            }
                        }
                        SecureField("Passphrase", text: $passphrase, prompt: Text("Optional"))
                        if let keyError {
                            Text(keyError).font(.caption).foregroundStyle(.red)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)

            if let testOutcome {
                Label(testOutcome.message, systemImage: testOutcome.symbol)
                    .font(.caption)
                    .foregroundStyle(testOutcome.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }

            HStack {
                Button("Test Connection") { testConnection() }
                    .disabled(!isValid || testing)
                if testing { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
            .padding([.horizontal, .bottom])
        }
        .frame(width: 400)
        .onChange(of: server) { testOutcome = nil }
        .onChange(of: password) { testOutcome = nil }
        .onChange(of: passphrase) { testOutcome = nil }
        .onDisappear { testTask?.cancel() }
        .task {
            password = SSHCredentialStore.get(.password, for: server.id) ?? ""
            passphrase = SSHCredentialStore.get(.passphrase, for: server.id) ?? ""
        }
        .fileImporter(isPresented: $choosingKey, allowedContentTypes: [.item]) { result in
            chooseKey(result)
        }
        .fileDialogDefaultDirectory(Self.sshDirectory)
    }

    /// The real `~/.ssh` (`homeDirectoryForCurrentUser` would point into the sandbox container).
    private static var sshDirectory: URL? {
        guard let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: dir)).appending(path: ".ssh", directoryHint: .isDirectory)
    }

    private func chooseKey(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            server.keyBookmark = try url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
            )
            server.keyName = url.lastPathComponent
            keyError = nil
        } catch {
            keyError = error.localizedDescription
        }
    }

    private func testConnection() {
        testing = true
        testOutcome = nil
        let request = SSHConnectionTester.Request(
            host: server.host, port: server.port, user: server.user, remotePath: server.remotePath,
            auth: server.auth, keyBookmark: server.keyBookmark,
            secret: server.auth == .password ? password : passphrase
        )
        testTask = Task {
            let outcome = await SSHConnectionTester.test(request)
            guard !Task.isCancelled else { return }
            testOutcome = outcome
            testing = false
        }
    }

    private func save() {
        switch server.auth {
        case .password:
            SSHCredentialStore.set(password, .password, for: server.id)
            SSHCredentialStore.set(nil, .passphrase, for: server.id)
        case .key:
            SSHCredentialStore.set(passphrase, .passphrase, for: server.id)
            SSHCredentialStore.set(nil, .password, for: server.id)
        }
        onSave(server)
        dismiss()
    }
}

private extension SSHConnectionTester.Outcome {
    var message: String {
        switch self {
        case .success(let text), .failure(let text): text
        }
    }

    var symbol: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .success: .green
        case .failure: .red
        }
    }
}
