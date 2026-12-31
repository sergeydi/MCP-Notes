import SwiftUI

struct SidebarView: View {
    @Environment(NoteStore.self) private var store
#if os(macOS)
    @Environment(\.openWindow) private var openWindow
#endif
    @AppStorage("ragEnabled") private var ragEnabled = false

#if os(macOS)
    /// macOS has a single window-wide toolbar, so the sidebar's toolbar items migrate over the
    /// detail column when the sidebar is collapsed (iOS/iPadOS drop them with the column's own
    /// navigation bar). The macOS toolbar uses this to hide them instead, matching iPad.
    var isSidebarVisible: Bool = true
#endif

    @State private var mode: SidebarMode = .all
    @State private var searchText: String = ""
    @State private var semanticResults: [(id: UUID, score: Float)] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var bodyMatches: [BodySearchMatch] = []
    @State private var contentSearchTask: Task<Void, Never>?
    @State private var expandedTags: Set<String> = []
    @State private var noTagsExpanded: Bool = false

    private var isRAGReady: Bool {
        if case .ready = store.indexingState { return true }
        return false
    }

    private var semanticScores: [UUID: Float] {
        Dictionary(uniqueKeysWithValues: semanticResults.map { ($0.id, $0.score) })
    }

    private var visibleNotes: [NoteMetadata] {
        switch mode {
        case .all:
            return store.notes
        case .byTag:
            return store.notes
        case .favorites:
            return store.bookmarkedNotes
        }
    }

    var body: some View {
        @Bindable var store = store

            ScrollViewReader { proxy in
                List(selection: $store.selectedNoteID) {
                    if !searchText.isEmpty {
                        textSearchContent
                    } else if mode == .byTag {
                        tagGroupedContent
                    } else {
                        flatContent
                    }
                }
                // New List identity per mode, so switching modes always starts at the top
                // instead of inheriting the previous mode's scroll offset.
                .id(mode)
#if os(macOS)
                .environment(\.controlActiveState, .active)
#endif
                .onChange(of: mode) {
                    searchText = ""
                }
                .onChange(of: searchText) {
                    proxy.scrollTo("search-top", anchor: .top)
                }
                .onChange(of: searchText) { _, newValue in
                    triggerContentSearch(newValue)
                }
                .onChange(of: store.bookmarkedNotes.map(\.id)) { oldIDs, newIDs in
                    // Bookmarked notes stay in the same alphabetical order as the main list,
                    // so a newly-bookmarked note can land anywhere in it — scroll to reveal it
                    // rather than leaving the list wherever it happened to be scrolled.
                    guard mode == .favorites, newIDs.count > oldIDs.count, let first = newIDs.first else { return }
                    withAnimation {
                        proxy.scrollTo(first, anchor: .top)
                    }
                }
            }
        .navigationTitle(mode.navigationTitle)
#if !os(macOS)
        .searchable(text: $searchText, prompt: "Search")
#else
        .searchable(text: $searchText, placement: .sidebar, prompt: "Search")
#endif
        .toolbar { sidebarToolbar }
    }

    // MARK: - Semantic search

    private func triggerSemanticSearch() {
        searchTask?.cancel()
        guard ragEnabled && isRAGReady && !searchText.isEmpty else {
            semanticResults = []
            return
        }
        let query = searchText
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            semanticResults = (try? await store.searchRanked(query: query)) ?? []
        }
    }

    /// Debounced "Content" search: reads candidate notes' bodies from disk asynchronously
    /// (see `NoteStore.searchNoteBodies`) instead of scanning `store.notes` in memory, since
    /// notes no longer carry a body once loaded. Mirrors `triggerSemanticSearch`'s 300ms
    /// debounce so a fast typist doesn't trigger a disk read per keystroke.
    private func triggerContentSearch(_ query: String) {
        contentSearchTask?.cancel()
        guard !query.isEmpty else { bodyMatches = []; return }
        let titleIDs = Set(textSearchTitleMatches.map(\.id))
        let candidates = store.notes.filter { !titleIDs.contains($0.id) }
        contentSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let result = await store.searchNoteBodies(query: query, in: candidates)
            guard !Task.isCancelled else { return }
            bodyMatches = result
        }
    }

    // MARK: - List content

    /// The separator line between two rows is shared: hiding it only on the selected
    /// row's own edge leaves the neighbor's edge still drawing it. Hide it from both sides.
    private func rowSeparatorEdges(for id: UUID, in ids: [UUID]) -> (top: Visibility, bottom: Visibility) {
        guard let idx = ids.firstIndex(of: id) else { return (.visible, .visible) }
        let selected = store.selectedNoteID
        let isSelected = id == selected
        let prevSelected = idx > 0 && ids[idx - 1] == selected
        let nextSelected = idx < ids.count - 1 && ids[idx + 1] == selected
        return (
            top: (isSelected || prevSelected) ? .hidden : .visible,
            bottom: (isSelected || nextSelected) ? .hidden : .visible
        )
    }

    /// macOS renders the accent-colored selection natively (see `.controlActiveState` above);
    /// iOS's plain/inset List selection is a dull gray, so paint it ourselves there.
    private func isRowSelected(_ id: UUID) -> Bool {
#if !os(macOS)
        id == store.selectedNoteID
#else
        false
#endif
    }

    @ViewBuilder
    private func rowBackground(for id: UUID) -> some View {
        if isRowSelected(id) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.accentColor)
        } else {
            Color.clear
        }
    }

    /// Explicit `LocalizedStringKey` — a ternary of string literals would otherwise infer `String` and skip localization.
    private func favoriteTitle(_ isBookmarked: Bool) -> LocalizedStringKey {
        isBookmarked ? "Remove from Favorites" : "Add to Favorites"
    }

    /// Common list-row chrome: selection tag, shared-separator hiding and selection background.
    /// `ids` is the ordered list of rows in the same section, used to hide separators next to the selection.
    private func listRow<Row: View>(_ row: Row, id: UUID, in ids: [UUID]) -> some View {
        let edges = rowSeparatorEdges(for: id, in: ids)
        let base = row
            .tag(id)
            .listRowSeparator(edges.top, edges: .top)
            .listRowSeparator(edges.bottom, edges: .bottom)
            .listRowBackground(rowBackground(for: id))
#if !os(macOS)
        let isBookmarked = store.notes.first { $0.id == id }?.isBookmarked ?? false
        return base.swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                store.toggleBookmark(for: id)
            } label: {
                Label(favoriteTitle(isBookmarked),
                      systemImage: isBookmarked ? "bookmark.slash" : "bookmark")
            }
            .tint(.orange)
        }
#else
        let note = store.notes.first { $0.id == id }
        return base.contextMenu {
            if let note {
                Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                    openWindow(value: note.id)
                }
                Button(favoriteTitle(note.isBookmarked),
                       systemImage: note.isBookmarked ? "bookmark.slash" : "bookmark") {
                    store.toggleBookmark(for: note.id)
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    store.deleteNote(note)
                }
            }
        }
#endif
    }

    private var textSearchTitleMatches: [NoteMetadata] {
        let q = searchText.lowercased()
        return store.notes.filter { $0.filename.lowercased().contains(q) }
    }

    @ViewBuilder
    private var flatContent: some View {
        let ids = visibleNotes.map(\.id)
        ForEach(visibleNotes) { note in
            listRow(NoteListItemView(note: note, isSelected: isRowSelected(note.id)), id: note.id, in: ids)
        }
        .onDelete { offsets in
            offsets.forEach { store.deleteNote(visibleNotes[$0]) }
        }
    }

    @ViewBuilder
    private var textSearchContent: some View {
        let titleMatches = textSearchTitleMatches
        let shownIDs = Set(titleMatches.map { $0.id } + bodyMatches.map { $0.id })
        let semanticMatches = semanticResults
            .filter { !shownIDs.contains($0.id) }
            .compactMap { r in store.notes.first { $0.id == r.id }.map { ($0, r.score) } }

        let titleIDs = titleMatches.map(\.id)
        let bodyIDs = bodyMatches.map(\.id)
        let semanticIDs = semanticMatches.map(\.0.id)

        if !titleMatches.isEmpty {
            Section {
                ForEach(titleMatches) { note in
                    listRow(NoteListItemView(note: note, searchQuery: searchText, isSelected: isRowSelected(note.id)), id: note.id, in: titleIDs)
                }
            } header: {
                Text("Title").id("search-top")
            }
            if !bodyMatches.isEmpty {
                Section("Content") {
                    ForEach(bodyMatches) { match in
                        listRow(NoteListItemView(note: match.metadata, searchQuery: searchText, searchSnippet: match.match, isSelected: isRowSelected(match.id)), id: match.id, in: bodyIDs)
                    }
                }
            }
        } else if !bodyMatches.isEmpty {
            Section {
                ForEach(bodyMatches) { match in
                    listRow(NoteListItemView(note: match.metadata, searchQuery: searchText, searchSnippet: match.match, isSelected: isRowSelected(match.id)), id: match.id, in: bodyIDs)
                }
            } header: {
                Text("Content").id("search-top")
            }
        }

        if !semanticMatches.isEmpty {
            Section("Related") {
                ForEach(semanticMatches, id: \.0.id) { note, score in
                    listRow(NoteListItemView(note: note, score: score, isSelected: isRowSelected(note.id)), id: note.id, in: semanticIDs)
                }
            }
        }
    }

    private func tagDisclosureBinding(for tag: String) -> Binding<Bool> {
        Binding(
            get: { expandedTags.contains(tag) },
            set: { isExpanded in
                if isExpanded { expandedTags.insert(tag) }
                else { expandedTags.remove(tag) }
            }
        )
    }

    @ViewBuilder
    private func tagDisclosureLabel(_ title: String, count: Int) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer()
            Text("\(count)")
                .foregroundStyle(.tertiary)
                .font(.caption)
        }
    }

    @ViewBuilder
    private var tagGroupedContent: some View {
        let untagged = store.notes.filter { $0.tags.isEmpty }

        ForEach(store.allTags, id: \.self) { tag in
            let tagNotes = store.notes.filter { $0.tags.contains(tag) }
            let ids = tagNotes.map(\.id)
            DisclosureGroup(isExpanded: tagDisclosureBinding(for: tag)) {
                ForEach(tagNotes) { note in
                    listRow(NoteListItemView(note: note, isSelected: isRowSelected(note.id)), id: note.id, in: ids)
                }
            } label: {
                tagDisclosureLabel(tag, count: tagNotes.count)
            }
        }

        if !untagged.isEmpty {
            let ids = untagged.map(\.id)
            DisclosureGroup(isExpanded: $noTagsExpanded) {
                ForEach(untagged) { note in
                    listRow(NoteListItemView(note: note, isSelected: isRowSelected(note.id)), id: note.id, in: ids)
                }
            } label: {
                tagDisclosureLabel("No Tags", count: untagged.count)
            }
        }
    }

    // MARK: - Toolbar
#if !os(macOS)
    @ToolbarContentBuilder
    private var sidebarToolbar: some ToolbarContent {
        if store.isLoading {
            ToolbarItem(placement: .topBarLeading) {
                ProgressView()
                    .accessibilityLabel("Loading notes")
            }
        }

#if os(visionOS)
        // ControlGroup collapses into an empty circle on visionOS; a Menu whose label shows the
        // current mode's icon keeps the active mode visible.
        ToolbarItem {
            Menu {
                Picker("Mode", selection: $mode) {
                    ForEach(SidebarMode.allCases, id: \.self) { m in
                        Label(m.label, systemImage: m.symbolName).tag(m)
                    }
                }
            } label: {
                Label(mode.label, systemImage: mode.symbolName)
            }
        }
#else
        ToolbarItem {
            ControlGroup {
                ForEach(SidebarMode.allCases, id: \.self) { m in
                    Button {
                        mode = m
                    } label: {
                        // Explicit ".fill" name: ControlGroup in the iOS toolbar ignores `.symbolVariant`.
                        Label(m.label, systemImage: mode == m ? m.symbolName + ".fill" : m.symbolName)
                    }
                    .tint(mode == m ? Color.accentColor : nil)
                }
            }
        }
#endif

        DefaultToolbarItem(kind: .search, placement: .bottomBar)

#if !os(visionOS)
        ToolbarSpacer(placement: .bottomBar)
#endif

        ToolbarItem(placement: .bottomBar) {
            Button("New Note", systemImage: "square.and.pencil") {
                Task { await store.createNote() }
            }
            .accessibilityLabel("Create new note")
        }
    }
#else
    @ToolbarContentBuilder
    private var sidebarToolbar: some ToolbarContent {
        if isSidebarVisible {
            macSidebarToolbarItems
        }
    }

    @ToolbarContentBuilder
    private var macSidebarToolbarItems: some ToolbarContent {
        if store.isLoading {
            ToolbarItem(placement: .navigation) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Loading notes")
            }
        }

        ToolbarItem {
            Picker("Mode", selection: $mode) {
                ForEach(SidebarMode.allCases, id: \.self) { m in
                    Label(m.label, systemImage: m.symbolName)
                        .labelStyle(.iconOnly)
                        .symbolVariant(mode == m ? .fill : .none)
                        .help(m.label)
                        .tag(m)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel(mode.label)
        }

        ToolbarItem {
            Button {
                openWindow(id: "wikilink-graph")
            } label: {
                Image(systemName: "point.3.connected.trianglepath.dotted")
            }
            .help("Show Wikilink Graph")
        }

        ToolbarSpacer(.fixed)

        ToolbarItem {
            Button("New Note", systemImage: "square.and.pencil") {
                Task { await store.createNote() }
            }
            .accessibilityLabel("Create new note")
        }
    }
#endif
}
