import SwiftUI

struct SSHSyncSettingsView: View {
    @AppStorage("sshSync.host") private var host = ""
    @AppStorage("sshSync.port") private var port = 22
    @AppStorage("sshSync.user") private var user = ""
    @AppStorage("sshSync.remotePath") private var remotePath = ""

    var body: some View {
        Form {
            Section("Server") {
                TextField("Host", text: $host, prompt: Text("example.com"))
                TextField("Port", value: $port, format: .number.grouping(.never))
                TextField("User", text: $user)
                TextField("Remote Folder", text: $remotePath, prompt: Text("~/notes"))
            }

            Section("Status") {
                Label("Not configured yet.", systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
