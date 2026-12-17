import SwiftUI

/// List of a note's stored versions with a preview and a restore action.
struct VersionHistoryView: View {
    @Environment(NoteStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let noteID: UUID
    let onRestore: (Note) -> Void

    @State private var versions: [NoteVersion] = []
    @State private var selection: NoteVersion?
    @State private var preview: String?
    @State private var errorMessage: String?
    @State private var showRestoreConfirmation = false
    @State private var isVersioningEnabled = true

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Versions")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Restore") { showRestoreConfirmation = true }
                            .disabled(preview == nil)
                    }
                }
                .confirmationDialog("Restore this version?", isPresented: $showRestoreConfirmation) {
                    Button("Restore") { restore() }
                } message: {
                    if isVersioningEnabled {
                        Text("The current text will be saved as a new version.")
                    } else {
                        Text("Versioning is off: the current text will be lost.")
                    }
                }
        }
        #if os(macOS)
        .frame(width: 720, height: 480)
        #endif
        .task {
            let noteID = noteID
            let history = try? await VersionStore.shared.perform { ($0.versions(for: noteID), $0.config().enabled) }
            (versions, isVersioningEnabled) = history ?? ([], true)
            selection = versions.first
        }
        .task(id: selection) {
            preview = nil
            errorMessage = nil
            guard let selection else { return }
            do {
                let text = try await VersionStore.shared.content(of: selection)
                guard !Task.isCancelled else { return }
                preview = FrontmatterParser.parse(text)?.body ?? text
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if versions.isEmpty {
            ContentUnavailableView(
                "No Versions",
                systemImage: "clock.arrow.circlepath",
                description: Text("Versions appear after the note is edited.")
            )
        } else {
            #if os(macOS)
            HStack(spacing: 0) {
                list.frame(width: 220)
                Divider()
                previewPane
            }
            #else
            VStack(spacing: 0) {
                list.frame(maxHeight: 220)
                Divider()
                previewPane
            }
            #endif
        }
    }

    private var list: some View {
        List(versions, selection: $selection) { version in
            VStack(alignment: .leading) {
                Text(version.date, format: .dateTime.day().month().year().hour().minute().second())
                Text(label(for: version.source))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .tag(version)
            #if os(iOS)
            .contentShape(Rectangle())
            .onTapGesture { selection = version }
            .listRowBackground(selection == version ? Color.accentColor.opacity(0.2) : nil)
            #endif
        }
    }

    private var previewPane: some View {
        ScrollView {
            Text(errorMessage ?? preview ?? "")
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func label(for source: VersionSource) -> LocalizedStringKey {
        switch source {
        case .app: "Before an edit"
        case .mcp: "Before an MCP change"
        case .restore: "Before a restore"
        }
    }

    private func restore() {
        guard let selection else { return }
        Task {
            do {
                onRestore(try await store.restore(selection, noteID: noteID))
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
