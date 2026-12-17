import SwiftUI

extension VersionSource {
    var label: LocalizedStringKey {
        switch self {
        case .app: "Before an edit"
        case .mcp: "Before an MCP change"
        case .restore: "Before a restore"
        }
    }
}

extension NoteVersion {
    /// "17 дек 2026 г., 07:56": the usual localized date with a 3-letter month and no period.
    var title: String {
        let full = date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
        let month = date.formatted(.dateTime.month(.abbreviated))
        return full.replacingOccurrences(of: month, with: String(month.prefix(3)))
    }
}

/// A stored version shown read-only in the editor in place of the note's own text.
struct VersionPreview {
    let version: NoteVersion
    let body: String
    let tags: [String]
}

/// Bar above the editor while a stored version is displayed.
struct VersionBanner: View {
    let version: NoteVersion
    var isLoading = false
    let onClose: () -> Void
    let onRestore: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
            Text(version.title)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 8)
            // The button stays in the layout while loading so the bar keeps its height.
            restoreButton
                .opacity(isLoading ? 0 : 1)
                .disabled(isLoading)
                .overlay { if isLoading { ProgressView().controlSize(.small) } }
            Spacer().frame(width: 8)
            Button("Close", systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Close")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder
    private var restoreButton: some View {
        #if os(iOS)
        Button("Restore", systemImage: "arrow.uturn.backward", action: onRestore)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderedProminent)
        #else
        Button("Restore", action: onRestore)
            .buttonStyle(.borderedProminent)
        #endif
    }
}
