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
    let onClose: () -> Void
    let onRestore: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
            VStack(alignment: .leading, spacing: 2) {
                Text("Viewing version from \(version.title)")
                    .font(.callout.weight(.semibold))
                Text(version.source.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Button("Close", action: onClose)
            Button("Restore", action: onRestore)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }
}
