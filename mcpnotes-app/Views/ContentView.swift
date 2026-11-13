import SwiftUI

struct ContentView: View {
    @Environment(NoteStore.self) private var store
    @State private var showRecoveryAlert = false
#if os(macOS)
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
#endif

    var body: some View {
        splitView
        .task {
            await store.load()
        }
        .onChange(of: store.indexWasRecovered) { _, recovered in
            if recovered { showRecoveryAlert = true }
        }
        .alert("Search Index Rebuilt", isPresented: $showRecoveryAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The search index was corrupted and has been reset. Your notes are being re-indexed now.")
        }
    }

    @ViewBuilder
    private var splitView: some View {
#if os(macOS)
        // Track the column visibility so the sidebar can hide its toolbar items when collapsed:
        // macOS has one window-wide toolbar, so they'd otherwise migrate over the detail column.
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(isSidebarVisible: columnVisibility != .detailOnly)
                .navigationSplitViewColumnWidth(min: 350, ideal: 370)
        } detail: {
            detailContent
        }
#else
        NavigationSplitView {
            SidebarView()
        } detail: {
            detailContent
        }
#endif
    }

    @ViewBuilder
    private var detailContent: some View {
        if let note = store.selectedNote {
            NoteEditorView(noteMetadata: note)
                .id(note.id)
        } else {
            ContentUnavailableView(
                "No Note Selected",
                systemImage: "note.text",
                description: Text("Select a note from the sidebar or create a new one.")
            )
        }
    }
}

#Preview {
#if os(macOS)
    ContentView()
        .environment(NoteStore(indexer: NoteIndexer()))
#else
    ContentView()
        .environment(NoteStore(indexer: NoOpNoteIndexer()))
#endif
}
