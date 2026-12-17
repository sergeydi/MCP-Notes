import SwiftUI

/// Settings tab: version history on/off, copies per note, disk usage and cleanup.
struct VersioningSettingsView: View {
    @State private var config = VersioningConfig()
    /// What is on disk; `nil` until loaded, so defaults are never saved over the real settings.
    @State private var saved: VersioningConfig?
    @State private var totalSize: Int?
    @State private var excess = 0
    @State private var confirmDeleteAll = false
    @State private var confirmPrune = false

    private let versions = VersionStore.shared

    var body: some View {
        Form {
            Toggle("Keep note versions", isOn: $config.enabled)
            Stepper(value: $config.maxVersions, in: 1...100) {
                LabeledContent("Versions per note") {
                    Text(config.maxVersions, format: .number)
                }
            }
            .disabled(!config.enabled)
            Picker("New version after a pause of", selection: $config.intervalMinutes) {
                ForEach([5, 10, 15, 30, 60, 120], id: \.self) { minutes in
                    Text("\(minutes) min").tag(minutes)
                }
            }
            .disabled(!config.enabled)
            LabeledContent("Space used") {
                if let totalSize {
                    Text(Int64(totalSize), format: .byteCount(style: .file))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            Button("Delete All Versions…", role: .destructive) { confirmDeleteAll = true }
                .disabled(totalSize == 0)
        }
        .formStyle(.grouped)
        .disabled(saved == nil)
        .task {
            if let loaded = try? await versions.perform({ $0.config() }) {
                config = loaded
                saved = loaded
            }
            await refreshSize()
        }
        .onChange(of: config) { _, new in
            guard let old = saved, old != new else { return }
            saved = new
            VersionStore.enqueue { try? $0.save(new) }
            if old.enabled, !new.enabled, (totalSize ?? 0) > 0 {
                confirmDeleteAll = true
            }
        }
        // Waits for the stepper to settle before asking about the versions over the new limit.
        .task(id: saved?.maxVersions) {
            guard let limit = saved?.maxVersions else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            let count = (try? await versions.perform { $0.excessCount(over: limit) }) ?? 0
            guard !Task.isCancelled, config.enabled, count > 0 else { return }
            excess = count
            confirmPrune = true
        }
        .confirmationDialog("Delete all saved versions?", isPresented: $confirmDeleteAll) {
            Button("Delete", role: .destructive) {
                perform { try? $0.deleteAll() }
            }
            Button("Keep", role: .cancel) {}
        } message: {
            Text("This removes the history of every note on all devices and cannot be undone.")
        }
        .confirmationDialog("Delete old versions?", isPresented: $confirmPrune) {
            Button("Delete \(excess)", role: .destructive) {
                let limit = config.maxVersions
                perform { $0.pruneAll(keeping: limit) }
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text("\(excess) versions are over the new limit. If kept, they are removed when their note next gets a new version.")
        }
    }

    private func perform(_ operation: @escaping @Sendable (VersionStore) -> Void) {
        Task {
            try? await versions.perform { operation($0) }
            await refreshSize()
        }
    }

    private func refreshSize() async {
        totalSize = try? await versions.perform { $0.totalSize() }
    }
}
