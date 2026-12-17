import SwiftUI

struct NoteEditorView: View {
    @Environment(NoteStore.self) private var store
    let noteMetadata: NoteMetadata

    @State private var viewModel = EditorViewModel()
    @State private var showDeleteConfirmation = false
    @State private var formatProxy = TextFormatProxy()
    @State private var showWikilinkPicker = false
    @State private var versions: [NoteVersion] = []
    @State private var isVersioningEnabled = true
    @State private var preview: VersionPreview?
    @State private var loadingVersion: NoteVersion?
    @State private var versionLoadTask: Task<Void, Never>?
    @State private var showRestoreConfirmation = false
    @State private var versionError: String?
    @State private var draftFilename: String = ""
    @State private var isEditingFilename = false
    @State private var isRenamingInProgress = false
    @State private var wikilinkRenameCount: Int? = nil
    @State private var renameMessageTask: Task<Void, Never>? = nil

    private var bodyBinding: Binding<String> {
        preview.map { .constant($0.body) } ?? $viewModel.body
    }

    private var tagsBinding: Binding<[String]> {
        preview.map { .constant($0.tags) } ?? $viewModel.tags
    }

    var body: some View {
        VStack(spacing: 0) {
            if let shown = loadingVersion ?? preview?.version {
                VersionBanner(
                    version: shown,
                    isLoading: loadingVersion != nil,
                    onClose: closeVersion,
                    onRestore: { showRestoreConfirmation = true }
                )
            }
            editor
        }
        .toolbar { editorToolbar }
        .confirmationDialog("Restore this version?", isPresented: $showRestoreConfirmation) {
            Button("Restore") { restorePreviewedVersion() }
        } message: {
            if isVersioningEnabled {
                Text("The current text will be saved as a new version.")
            } else {
                Text("Versioning is off: the current text will be lost.")
            }
        }
        .alert(
            "Version Unavailable",
            isPresented: Binding(get: { versionError != nil }, set: { if !$0 { versionError = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(versionError ?? "")
        }
        // A save may have added a version (queued before the note was written), so the menu
        // is refreshed whenever the note changes on disk.
        .task(id: noteMetadata.id) { await reloadVersions() }
        .task(id: noteMetadata.modifiedAt) { await reloadVersions() }
        .task(id: noteMetadata.id) { await loadNote() }
        .onChange(of: noteMetadata) { oldValue, newValue in
            noteMetadataChanged(from: oldValue, to: newValue)
        }
        .onDisappear {
            viewModel.flushAutosave()
        }
    }

    private var editor: some View {
        MarkdownEditorView(
            text: bodyBinding,
            onTextChanged: viewModel.scheduleAutosave,
            onWikilinkTapped: { name in
                if let target = store.notes.first(where: { $0.filename == name }) {
                    store.selectedNoteID = target.id
                }
            },
            notesDirectoryURL: FileService.notesDirectoryURL,
            formatProxy: formatProxy,
            header: FrontmatterView(
                filename: noteMetadata.filename,
                draftFilename: $draftFilename,
                isEditingFilename: $isEditingFilename,
                isRenamingInProgress: isRenamingInProgress,
                wikilinkRenameCount: wikilinkRenameCount,
                otherFilenames: store.notes.filter { $0.id != noteMetadata.id }.map(\.filename),
                tags: tagsBinding,
                allTags: store.allTags,
                onTagsChanged: viewModel.scheduleAutosave,
                onApplyRename: {
                    let oldName = noteMetadata.filename
                    let newName = draftFilename.trimmingCharacters(in: .whitespaces)
                    viewModel.flushAutosave()
                    renameMessageTask?.cancel()
                    renameMessageTask = nil
                    isRenamingInProgress = true
                    wikilinkRenameCount = nil
                    store.renameNote(noteMetadata, to: newName) { updatedFilenames in
                        isRenamingInProgress = false
                        wikilinkRenameCount = updatedFilenames.count
                        renameMessageTask = Task {
                            try? await Task.sleep(for: .seconds(4))
                            guard !Task.isCancelled else { return }
                            wikilinkRenameCount = nil
                            isEditingFilename = false
                        }
                    }
                },
                isReadOnly: preview != nil
            ),
            isReadOnly: preview != nil
        )
    }

    private func loadNote() async {
        let noteID = noteMetadata.id
        guard let full = try? await store.loadFullNote(noteMetadata) else { return }
        viewModel.load(note: full)
        draftFilename = full.filename
        // Looks up the note fresh from the store by id at save time (rather than closing
        // over `noteMetadata`/`full`) so a rename that lands between now and the next
        // autosave is reflected in the fileURL/filename we save to.
        viewModel.onSave = { [weak store] body, tags in
            guard let store, let current = store.notes.first(where: { $0.id == noteID }) else { return }
            let updated = Note(
                id: current.id,
                filename: current.filename,
                tags: tags,
                body: body,
                fileURL: current.fileURL,
                isBookmarked: current.isBookmarked,
                modifiedAt: current.modifiedAt,
                createdAt: current.createdAt
            )
            store.updateNote(updated)
        }
    }

    private func noteMetadataChanged(from oldValue: NoteMetadata, to newValue: NoteMetadata) {
        // View identity is `.id(note.id)` upstream, so a different note always gets a
        // fresh NoteEditorView instance — this only ever fires for the same note changed
        // externally (e.g. iCloud sync from another device, or the MCP server writing to
        // it). Only pull in fresh content if the user has no unsaved local edits —
        // otherwise we'd clobber what they're currently typing.
        guard !viewModel.isDirty else { return }
        guard newValue.modifiedAt != oldValue.modifiedAt || newValue.filename != oldValue.filename else { return }
        Task {
            guard let full = try? await store.loadFullNote(newValue) else { return }
            viewModel.load(note: full)
        }
        if !isEditingFilename {
            draftFilename = newValue.filename
        }
    }

    // MARK: - Versions

    private func showVersion(_ version: NoteVersion) {
        // Write pending edits first, so a restore versions them instead of losing them.
        viewModel.flushAutosave()
        versionLoadTask?.cancel()
        loadingVersion = version
        versionLoadTask = Task {
            do {
                let text = try await VersionStore.shared.content(of: version)
                try Task.checkCancellation()
                let parsed = FrontmatterParser.parse(text)
                preview = VersionPreview(version: version, body: parsed?.body ?? text, tags: parsed?.tags ?? [])
                loadingVersion = nil
            } catch is CancellationError {
                // Closed or replaced by another choice: that path resets the loading state.
            } catch {
                loadingVersion = nil
                versionError = error.localizedDescription
            }
        }
    }

    private func closeVersion() {
        versionLoadTask?.cancel()
        loadingVersion = nil
        preview = nil
    }

    private func restorePreviewedVersion() {
        guard let version = preview?.version else { return }
        Task {
            do {
                viewModel.load(note: try await store.restore(version, noteID: noteMetadata.id))
                preview = nil
            } catch {
                versionError = error.localizedDescription
            }
        }
    }

    private func reloadVersions() async {
        let noteID = noteMetadata.id
        guard let history = try? await VersionStore.shared.perform({ ($0.versions(for: noteID), $0.config().enabled) })
        else { return }
        (versions, isVersioningEnabled) = history
    }

    // MARK: - Toolbar

    private var navigationPlacement: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    @ToolbarContentBuilder
    private var editorToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: navigationPlacement) {
            Button { store.navigateBack() } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!store.canNavigateBack)
            .help("Back")

            Button { store.navigateForward() } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!store.canNavigateForward)
            .help("Forward")
        }

        ToolbarItemGroup {
            ControlGroup("Format", systemImage: "textformat") {
                Button { formatProxy.applyWrap("**", "**") } label: {
                    Label("Bold", systemImage: "bold")
                }
                .help("Bold")
                Button { formatProxy.applyWrap("_", "_") } label: {
                    Label("Italic", systemImage: "italic")
                }
                .help("Italic")
                Button { formatProxy.applyWrap("~~", "~~") } label: {
                    Label("Strikethrough", systemImage: "strikethrough")
                }
                .help("Strikethrough")
                Button { formatProxy.applyCode() } label: {
                    Label("Code", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .help("Code")
                Button { formatProxy.applyPrefix("- ") } label: {
                    Label("Bullet List", systemImage: "list.bullet")
                }
                .help("Bullet list")
                Button { formatProxy.applyPrefix("1. ") } label: {
                    Label("Numbered List", systemImage: "list.number")
                }
                .help("Numbered list")
                Button { showWikilinkPicker = true } label: {
                    Label("Insert Link", systemImage: "link.badge.plus")
                }
                .help("Insert wikilink")
                .popover(isPresented: $showWikilinkPicker, arrowEdge: .bottom) {
                    WikilinkPickerView(notes: store.notes.filter { $0.id != noteMetadata.id }) { wikilink in
                        formatProxy.insertText(wikilink)
                        showWikilinkPicker = false
                    }
                }
            }
            .disabled(preview != nil)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                store.toggleBookmark(for: noteMetadata.id)
            } label: {
                Label(
                    noteMetadata.isBookmarked ? "Remove Bookmark" : "Add Bookmark",
                    systemImage: noteMetadata.isBookmarked ? "bookmark.fill" : "bookmark"
                )
                .foregroundStyle(noteMetadata.isBookmarked ? Color.accentColor : Color.primary)
            }
            .accessibilityLabel(noteMetadata.isBookmarked ? "Remove bookmark" : "Add bookmark")
            .help(noteMetadata.isBookmarked ? "Remove bookmark" : "Add bookmark")

            Menu {
                if versions.isEmpty {
                    Text("No Versions")
                }
                ForEach(versions) { version in
                    Button {
                        showVersion(version)
                    } label: {
                        Label {
                            Text(version.title)
                        } icon: {
                            if preview?.version == version { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                Label("Versions", systemImage: "clock.arrow.circlepath")
            }
            .menuIndicator(.hidden)
            .disabled(versions.isEmpty)
            .help("Version history")

            Button("Delete Note", systemImage: "trash", role: .destructive) {
                showDeleteConfirmation = true
            }
            .help("Delete note")
            .confirmationDialog("Delete \"\(noteMetadata.filename)\"?", isPresented: $showDeleteConfirmation) {
                Button("Delete", role: .destructive) {
                    viewModel.cancelAutosave()
                    store.deleteNote(noteMetadata)
                }
            } message: {
                Text("This note will be permanently deleted.")
            }

            ShareLink(item: preview?.body ?? viewModel.body) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .help("Share note")
        }
    }
}
