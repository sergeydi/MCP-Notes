# CLAUDE.md

## Build & Test

Open `mcpnotes-mac.xcodeproj` in Xcode 26+. All commands below use `xcodebuild`. `mcpnotes-app` targets both macOS and iOS (iPhone and iPad — see [iOS support](#ios-support)); `mcpnotes-server`/`mcpnotes-embeddings` remain macOS-only.

> **File system sync**: the project uses `PBXFileSystemSynchronizedRootGroup` (Xcode 16+). Any new Swift file placed inside a target's source folder is automatically included in the build for **both** macOS and iOS — no changes to `project.pbxproj` needed, *unless* the file must be excluded from one platform (see the platform-filter pattern below).

```bash
# Build main app (macOS)
xcodebuild -project mcpnotes-mac.xcodeproj -scheme mcpnotes-app -destination 'platform=macOS' build

# Build main app (iOS Simulator — universal, runs on iPhone and iPad)
xcodebuild -project mcpnotes-mac.xcodeproj -scheme mcpnotes-app -destination 'generic/platform=iOS Simulator' build

# Run unit tests (Swift Testing) — macOS
xcodebuild test -project mcpnotes-mac.xcodeproj -scheme mcpnotes-appTests -destination 'platform=macOS'

# Run unit tests — iOS Simulator (any iPhone/iPad destination works; iPad shown here)
xcodebuild test -project mcpnotes-mac.xcodeproj -scheme mcpnotes-appTests -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M4)'

# Run MCP server tests
xcodebuild test -project mcpnotes-mac.xcodeproj -scheme mcpnotes-serverTests -destination 'platform=macOS'

# Run a single test by name
xcodebuild test -project mcpnotes-mac.xcodeproj -scheme mcpnotes-appTests \
  -destination 'platform=macOS' -only-testing:mcpnotes-appTests/MyTestSuite/myTestMethod

# UI tests: the mcpnotes-appUITests target exists but has no shared scheme — run it from Xcode

# Install + launch on a connected physical iPhone or iPad
# 1. List paired devices — if more than one iOS device shows up, ask the user which one (don't guess)
xcrun devicectl list devices
# 2. Build for that specific device (not generic/platform=iOS — a concrete id signs with the right provisioning profile)
xcodebuild -project mcpnotes-mac.xcodeproj -scheme mcpnotes-app -destination 'id=<device-id>' build
# 3. Install the .app from DerivedData. The glob must NOT be double-quoted (quoting disables
#    shell expansion, so the literal "mcpnotes-mac-*" path segment fails) — resolve it into a
#    variable first, since the DerivedData hash suffix is stable per checkout but unknown upfront.
APP_PATH="$(find "$HOME/Library/Developer/Xcode/DerivedData" -maxdepth 1 -iname 'mcpnotes-mac-*' | head -1)/Build/Products/Debug-iphoneos/MCP Notes.app"
xcrun devicectl device install app --device <device-id> "$APP_PATH"
# 4. Launch by bundle id (not app name)
xcrun devicectl device process launch --device <device-id> mcp-notes
```

## Architecture

MVVM with strict layer separation: **Views → ViewModels → Models/Services**. No reverse dependencies.

### Module structure

The project has three main code targets:

- **`mcpnotes-app`** — main SwiftUI app (target/module name `mcpnotes_app`), builds for **macOS and iOS (iPhone and iPad)**. Contains everything: `Note`, `SidebarMode`, `FileServicing` protocol, `FrontmatterParser`, markdown utilities (`MarkdownToken`, `MarkdownPatterns`, `MarkdownListContinuation`, `SnippetBuilder`), `NoteFilenameValidator`, `EditorViewModel`, `NoteStore`, `FileService`, `NoteIndexer`/`NoteIndexing`/`IndexDatabase`, `MarkdownHighlighter`, `MarkdownTextView`, all Views. There is no separate shared framework — everything lives in this one target. See [iOS support](#ios-support) for what's macOS-only.
- **`mcpnotes-embeddings`** — XPC Service. Runs in a separate process inside `Contents/XPCServices/`. Loads multilingual-e5-small via the `Embeddings` package and exposes `EmbeddingXPCProtocol`. The main app connects on first embed call and disconnects after 60 s of idle (`exit(0)` on invalidation), so CoreML/Metal memory is fully released by the OS between indexing sessions.
- **`mcpnotes-server`** — MCP server executable. Does **not** depend on `mcpnotes-app`; it bundles its own private copies of `Note`, `FrontmatterParser` and `VersionStore`.

### Data flow

`NoteStore` (injected as `@Environment`) is the single source of truth for all notes. Views read from it; `NoteEditorView` writes back through `NoteStore.updateNote(_:)` after a 1-second debounce managed by `EditorViewModel`. Re-indexing (ML embedding) is debounced separately and much longer — see `scheduleIndexing` under [Key types](#key-types).

```
ContentView (NavigationSplitView)
├── SidebarView           ← reads NoteStore, drives selectedNoteID
│   ├── NoteListItemView  ← single row in note list
│   └── IndexingDot       ← macOS-only indexing-progress indicator
└── NoteEditorView        ← owns EditorViewModel, writes to NoteStore on autosave
    ├── WikilinkPickerView ← note picker for inserting a [[wikilink]]
    ├── VersionBanner      ← bar shown above the editor while a stored version is displayed read-only (date, Restore, ✕; spinner while loading)
    └── MarkdownEditorView
        └── MarkdownTextViewRepresentable  ← hosts FrontmatterView as a header (see below)
            └── FrontmatterView   ← editable filename (rename + wikilink cascade), editable tags, read-only uid
                ├── FilenameEditorView ← platform-split (+macOS/+iOS)
                └── TagsEditorView   ← tag capsules + input, wrapped by FlowLayout

SettingsView (macOS only) ← SwiftUI `Settings` scene (⌘,)
├── RAGSettingsView      ← RAG toggle + indexer status (Views/Settings/RAGSettingsView.swift)
├── MCPSettingsView      ← per-client MCP setup snippet + copy button (Views/Settings/MCPSettingsView.swift)
├── StorageSettingsView  ← notes folder picker, iCloud sync status (Views/Settings/StorageSettingsView.swift)
├── VersioningSettingsView ← version history on/off, versions per note, pause interval, space used, cleanup (Views/Settings/VersioningSettingsView.swift)
└── ImportSettingsView   ← Markdown folder import + Apple Notes direct import (Views/Settings/ImportSettingsView.swift)

WikilinkGraphView (macOS only) ← separate Window scene ("wikilink-graph")
└── GraphSKViewRepresentable  ← NSViewRepresentable
    ├── GraphSKView      ← SKView subclass; restarts SpriteKit display link on reopen
    └── GraphSKScene     ← force-directed graph simulation (repulsion + spring + damping)
```

`FrontmatterView` is not a sibling pane next to the markdown body — it's passed into `MarkdownEditorView`/`MarkdownTextViewRepresentable` as a `header: FrontmatterView` parameter and hosted as an `NSHostingView` / `UIHostingController` (added via `addChild`) subview *inside* the text view's document (pinned to its top/leading/width edges). The text container reserves space for it via an exclusion path (`headerHeight`, updated live off the hosting view's frame-change notifications), so the filename/tags header scrolls together with the note body in a single `NSTextView`/`UITextView` scroll view rather than as a separate SwiftUI view above it.

### iOS support

`mcpnotes-app` builds for iOS too (`SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx"`, `TARGETED_DEVICE_FAMILY = "1,2"` — iPhone and iPad). There is no iPhone/iPad idiom branching anywhere yet (no `userInterfaceIdiom`/`horizontalSizeClass` usage) — the same iOS layout runs on both, so a phone-specific compact layout is a known gap to watch for as usage grows. RAG, Embeddings, MCP config, the Settings window, and the Wikilink Graph window are all **macOS-only**; iOS search is title/content match only (no semantic "Related" section — there's no UI to ever enable `ragEnabled` on iOS, so it never activates).

**Platform filtering** is done per-file via `PBXFileSystemSynchronizedBuildFileExceptionSet.platformFiltersByRelativePath` in `project.pbxproj` (`(macos, )` or `(ios, )`), *not* `#if os()` — this keeps the excluded files out of the other platform's build entirely rather than compiling them to nothing. Currently macOS-only: `NoteIndexer/{EmbeddingXPCProtocol,IndexDatabase,NoteEmbedding,NoteIndexer,XPCNoteEmbedder}.swift`, all of `Views/Settings/`, all of `Views/WikilinkGraph/`, `Views/Sidebar/IndexingDot.swift`, `Views/Editor/MarkdownTextViewRepresentable+macOS.swift`, `Views/Editor/FilenameEditorView+macOS.swift`. iOS-only: `Views/Editor/MarkdownTextViewRepresentable+iOS.swift`, `Views/Editor/FilenameEditorView+iOS.swift`. The same exception mechanism is applied to the `mcpnotes-appTests` target for the indexer/embedding test suites that need the real `NoteIndexer`/`MockNoteEmbedder`.

- **`NoOpNoteIndexer`** (`NoteIndexer/NoOpNoteIndexer.swift`, unfiltered — compiles on both platforms) — no-op `NoteIndexing` actor used on iOS in place of the real `NoteIndexer` (constructed conditionally with `#if os(macOS)` in `mcpnotes_App.swift` / `ContentView.swift`'s `#Preview`).
- **`MarkdownTextViewRepresentable`** — two independent implementations sharing the same struct name/public interface (`text`, `onTextChanged`, `onWikilinkTapped`, `notesDirectoryURL`, `formatProxy`, `header: FrontmatterView`, `isReadOnly`) so `MarkdownEditorView` doesn't need to know which platform it's on: `+macOS.swift` (`NSTextView`) and `+iOS.swift` (`UITextView`) — both at full feature parity: syntax highlighting, wikilink/link tap navigation, list auto-continuation/renumbering, toolbar formatting, pasted-image insertion, inline `![[filename]]` embed preview, and a code-block copy button. `MarkdownHighlighter` is genuinely cross-platform (AppKit/UIKit typealiases + a `UIColor` extension shimming the AppKit semantic color names).
- **`FilenameEditorView`** — same pattern: two independent implementations sharing the struct name/public interface (`filename`, `draftFilename`, `isEditingFilename`, `isRenamingInProgress`, `wikilinkRenameCount`, `otherFilenames`, `onApplyRename`), used by `FrontmatterView` on both platforms. Both start editing as soon as the cursor is placed in the field (no separate edit button). `+macOS.swift`: Enter applies the rename, Escape or losing focus without Enter reverts the draft. `+iOS.swift`: touch-first — 44pt-minimum Cancel/Apply tap targets (no hardware Escape to rely on) instead of a keyboard shortcut, and the whole filename is selected on focus so retyping doesn't require manual deletion.
- **Entitlements**: `mcpnotes-app-iOS.entitlements` (iCloud keys only) is used on iOS via `CODE_SIGN_ENTITLEMENTS[sdk=iphoneos*]`/`[sdk=iphonesimulator*]`; macOS keeps the existing `mcpnotes-app-macOS.entitlements` (App Sandbox, Apple Events automation, etc. — none of which apply to iOS).
- **Frameworks**: `Embeddings`/`MCP`/`MLTensorUtils`/`USearch` are excluded from the iOS link via `platformFilters = (macos, );` on their `PBXBuildFile` entries in the Frameworks build phase — confirmed with `otool -L` that they're absent from the iOS binary.
- **Embedded macOS-only products**: the `mcpnotes-embeddings.xpc` (Copy Files build phase) and the `mcpnotes-server` executable (Copy Server Executable build phase) must not land in iOS app bundles — App Store Connect rejects them ("Unexpected CFBundleExecutable Key... does not contain a bundle executable"). Both the `PBXBuildFile` entry in each Copy Files phase *and* the corresponding `PBXTargetDependency` on `mcpnotes-app` carry `platformFilters = (macos, );`; filtering only one is not enough, since the dependency alone still forces the macOS-only target to build. Check with an iOS Simulator build: no `XPCServices` folder and no `mcpnotes-server` in the `.app`.
- **`FileService`**: `.withSecurityScope` bookmark options are macOS-only (unavailable on iOS) — `bookmarkCreationOptions`/`bookmarkResolutionOptions` computed properties branch on `#if os(macOS)`, iOS gets `[]` (plain bookmarks; there's no custom-folder picker UI on iOS anyway, so this path is effectively dead there and always falls through to iCloud Drive/local storage).
- **Watch out**: `NoteStore.load()` runs `fileService.loadAllNotesMetadata()` inside `Task.detached` rather than directly — resolving the notes directory can call `FileManager.url(forUbiquityContainerIdentifier:)`, which can block for a long time on first access. Doing that synchronously on the main actor during app launch trips iOS's scene-creation watchdog (`0x8BADF00D`, `EXC_CRASH`/`SIGKILL` after ~20s) and kills the app before it ever renders. Keep any future main-actor-isolated work in the launch path off the main thread if it touches iCloud/Foundation APIs that can block.

### Embeddings XPC service

`mcpnotes-embeddings` is a sandboxed XPC Service that lives at `Contents/XPCServices/mcpnotes-embeddings.xpc`. It loads multilingual-e5-small (XLM-RoBERTa, 384-dim) using the `Embeddings` Swift package and exposes `EmbeddingXPCProtocol` over `NSXPCConnection`. The main app (`XPCNoteEmbedder`) connects on first embed call; after 60 s of idle it invalidates the connection, which triggers `exit(0)` in the service — the OS fully reclaims all CoreML/Metal memory (~450 MB). On the next embed call the connection is re-established and the model reloads from the CoreML cache (fast, no re-download).

Key files: `mcpnotes-embeddings/mcpnotes_embeddings.swift`, `mcpnotes-embeddings/main.swift`, `mcpnotes-embeddings/mcpnotes_embeddingsProtocol.swift`. The protocol (`EmbeddingXPCProtocol`) is duplicated in three places — the service, `mcpnotes-app/NoteIndexer/EmbeddingXPCProtocol.swift`, and `mcpnotes-server/EmbeddingXPCProtocol.swift` (NSXPCConnection requires `@objc protocol`); keep them in sync.

### MCP server

Separate executable target `mcpnotes-server` in the same Xcode project, embedded in the app bundle. The app itself never launches it — external MCP clients (Claude Desktop, Claude Code, ChatGPT Desktop, Codex, OpenCode) spawn it and talk to it over `StdioTransport` (stdio MCP protocol). The notes directory is passed via the `MCPNOTES_DIR` env var (`NotesService` falls back to its own resolution when it's absent). The server is a stateless reader/writer — it accesses the same notes directory and RAG index that the main app writes. For `rag_search` it embeds the query itself via the same embeddings XPC service (`RAGSearcher`: tries mach service `group.mcp-notes.embeddings`, falls back to service name `mcpnotes-embeddings`). It does **not** depend on `mcpnotes-app`; it bundles its own private copies of `Note`, `FrontmatterParser` and `VersionStore`. `update_note` first saves the note's previous text as an `.mcp` version (see [Version history](#version-history)); `NotesService(versions:)` defaults to `nil` (no snapshots), `MCPNotesServer` passes `VersionStore(root: NotesService.historyDirectoryURL)`, and tests never touch the real iCloud `History`.

Tools exposed: `list_notes`, `list_notes_by_tag`, `list_tags`, `find_note`, `search_notes`, `get_note`, `update_note`, `create_note`, `rag_search`, `get_note_links`.

`MCPSettingsView` generates the setup snippet per client (`MCPClient` enum): JSON for Claude Desktop (`claude_desktop_config.json`) and OpenCode (`opencode.json`, server keyed directly under `mcp`), TOML for ChatGPT Desktop (`~/.codex/config.toml`, shared with Codex), terminal commands for Claude Code (`claude mcp add -s user …`) and Codex (`codex mcp add …`), and a list of form fields to type into LM Studio's "Add Custom MCP" dialog (Name, Command, `MCPNOTES_DIR` env var — no snippet to copy). Paths contain spaces (`MCP Notes.app`), so commands go through `shellQuoted(_:)` (single quotes) and JSON/TOML values through `stringLiteral(_:)` (escaped double quotes) — don't interpolate paths raw.

### Note file format

Every note is a flat `.md` file with a mandatory YAML frontmatter block:

```
---
uid: <UUID>
tags: [tag1, tag2]
bookmarked: true        ← optional; omitted when false
---

Markdown body…
```

`FrontmatterParser` handles parsing and serialization. `FileService` handles all disk I/O for regular note operations; never bypass it in normal app code. Exception: `ImportSettingsView` writes imported files directly to `FileService.notesDirectoryURL` (using `String.write(to:atomically:encoding:)`) because imported notes are new files, not updates to existing ones tracked by the store.

### Version history

Per-note history of full copies, stored **next to `Documents` in the iCloud container** (`<container>/History/`, also when a custom notes folder is chosen; Application Support fallback without iCloud). The server resolves the same folder from `~/Library/Mobile Documents/iCloud~mcp-notes` (else the sandbox container), since it has no iCloud entitlement.

- **Storage** (`VersionStore`, `Services/VersionStore.swift` — **identical copy** in `mcpnotes-server/VersionStore.swift`, keep in sync; app-only root resolution lives in `VersionStore+App.swift`): `History/<uid>/<millis>_<source>_<hash>_<random>.ver`, each file the zlib-compressed full note. Files are never rewritten, so iCloud has nothing to conflict on. The hash ignores the `bookmarked:` line. `source` is `app`, `mcp` or `restore`. Un-downloaded iCloud files (`.<name>.icloud`) are listed under their real name (date and source come from the file name) and downloaded on read: `content(of:)` calls `startDownloadingUbiquitousItem` and polls for the file for up to ~15 s, then throws. Pruning keeps the newest `maxVersions` per note on every new version.
- **Settings** live in `History/config.json` (`enabled`, `maxVersions`, `intervalMinutes`; default on / 10 / 30) so the server and other devices share them; missing keys decode to defaults. Edited in `VersioningSettingsView` (macOS only). Disabling or lowering the limit offers deletion; declining keeps the extra versions until that note next gets a version.
- **When a version is taken** — always the text *before* an overwrite: `FileService.saveNote` takes an `.app` version only if the note had been unedited for `intervalMinutes` (by file mtime — there is **no timer**; a finished editing session is noticed when the next one starts) or the latest version is an `.mcp`/`.restore` one (so an agent's result is kept). An `.app` version is dated by the file's mtime, i.e. when that text was written. `NotesService.updateNote` (`.mcp`) and `NoteStore.restore` (`.restore`) always take one, unless the latest version already holds the same text. `FileService.setBookmarked` **preserves the file's mtime** so a bookmark toggle is neither a version nor an "edit".
- **Threading**: in the app all history I/O (incl. reading `config.json`, which iCloud may need to download) goes through a serial background queue — `VersionStore.enqueue` (fire-and-forget; saving a note never waits) and `perform` (async result, ordered after queued writes). Never call `VersionStore` directly on the main actor. `content(of:)` is `@concurrent` for the same reason. App Intents that write notes (`AppendToNoteIntent`) `await VersionStore.flush()` before returning.
- **UI**: a toolbar menu (`clock.arrow.circlepath`; toolbar order: bookmark, versions, trash, share) lists the note's versions (by date), loaded in `NoteEditorView.reloadVersions()` on open and whenever the note's mtime changes. Choosing one flushes pending autosave and shows that version **in the editor itself, read-only** (`NoteEditorView.preview`: the text/tags bindings are swapped for constants, `isReadOnly` is passed down to `MarkdownTextViewRepresentable` and `FrontmatterView`, format buttons are disabled, a `VersionBanner` with Restore and a close (✕) button sits on top; autosave is not involved because the view model is untouched). The banner shows only the version's date. While the version loads (e.g. downloading from iCloud) the banner appears at once with a spinner over the (hidden but still laid out, so the bar keeps its height) Restore button — `NoteEditorView.loadingVersion`/`versionLoadTask`; ✕ or choosing another version cancels the load, a failure shows the "Version Unavailable" alert. On iOS Restore is an icon-only button. Restore replaces body/tags, versions the current text first and reloads the editor from the returned `Note`.
- Deleting a note leaves its history behind (counted in "space used"; removable via "Delete All Versions"). Existing MCP clients run the server from `/Applications/MCP Notes.app`, so `.mcp` versions only appear after that copy is updated.

### Lazy note loading

`NoteStore.notes: [NoteMetadata]` holds metadata (filename/tags/uid/isBookmarked/dates/`preview`) for every note, always. A note's full `body` is loaded from disk on demand via `NoteStore.loadFullNote(_:)` (→ `FileService.loadNote(at:)`) and is expected to be resident for at most one note at a time — the note open in the editor, or transiently inside a loop that reads/checks/discards one note's body before moving to the next.

- **Editor**: `NoteEditorView` takes a `NoteMetadata` and loads the full `Note` in `.task(id: noteMetadata.id)`; since the view's identity is `.id(note.id)` at both call sites (`ContentView`, the standalone-window `WindowGroup(for: UUID.self)`), switching to a different note tears down the whole view (including its `@State EditorViewModel`) rather than reusing it — the old note's body is released as a side effect of normal SwiftUI view lifecycle, not through any explicit cleanup. Autosave (`viewModel.onSave`) looks up the note fresh from `store.notes` by id at save time rather than closing over a captured value, so a rename that lands between edits is reflected in the saved `fileURL`/`filename`.
- **Indexing worker** (`NoteStore.enqueueNotes`/`indexWorkerTask`): the queue holds `[NoteMetadata]`, not `[Note]` — the worker reads each note's body from disk immediately before calling `indexer.indexNoteIfChanged(_:)` and lets it go out of scope right after, so even a full reindex of a large vault never holds more than one body in memory.
- **Rename wikilink cascade** (`NoteStore.renameNote`): reads/checks/rewrites/saves each candidate note one at a time via `fileService.loadNote(at:)`/`saveNote(_:)` rather than scanning an in-memory array of full notes.
- **Content search** (`SidebarView`'s "Content" section, `NoteStore.searchNoteBodies`): a 300ms-debounced async scan that reads each remaining candidate's body from disk, checks for a match, and discards it — preserves exact substring semantics (rather than switching to the token-based FTS5 index, which would diverge from iOS's plain-scan behavior) while never holding more than one candidate's body at a time.
- **`FileService.loadAllNotes()` is unchanged and still loads every note's full body at once** — kept only for `AppIntents/*` (`SearchNotesIntent`, `NoteEntity`, `AppendToNoteIntent`, ...), which run out-of-process with their own `FileService()` instance, independent of `NoteStore`, and genuinely need every note's body for their own substring search / snippet building.

### Key types

| Type | Role |
|---|---|
| `NoteStore` | `@Observable` class in `mcpnotes-app`. `notes: [NoteMetadata]` — metadata only, always resident for every note; a note's full `body` is loaded from disk on demand (`loadFullNote(_:)`) and expected to be resident for at most one note at a time (see [Lazy note loading](#lazy-note-loading)). Indexing uses `noteIndexQueue: [NoteMetadata]` processed by `indexWorkerTask` via `enqueueNotes(_:)` — the worker reads each note's body from disk immediately before indexing it and discards it right after, so a full reindex never holds more than one body at a time; no concurrent `indexAll`, progressive indexing. Most paths don't enqueue directly but go through `scheduleIndexing(for:)` — a **per-note debounce of `indexDebounceDuration` (default 300 s, injectable in `init` for tests)** that resets on every further change to that note, so ML embedding only runs once edits settle: used by `updateNote`, cold-start `load()`, `renameNote` (renamed note + wikilink-cascade updates) and `reloadExternalChanges`. Only `createNote` calls `indexer.indexNote` directly, and `reindexAll()` (RAG settings button) calls `resetAndClearIndex()` then enqueues everything immediately. `renameNote` reads/rewrites/saves wikilink-cascade candidates one file at a time (never holding more than one other note's body). `reloadExternalChanges` diffs by `modifiedAt`/`filename`/`tags`/`isBookmarked` (metadata only, no body read) to detect external changes. `restore(_:noteID:)` restores a stored version (see [Version history](#version-history)). Browser-style navigation: `canNavigateBack`/`canNavigateForward`. External changes via `scheduleExternalReload`/`reloadExternalChanges`. |
| `SidebarMode` | `enum` in `mcpnotes-app`: `.all`, `.byTag`, `.favorites` (`symbolName`, `label`, `navigationTitle` per case), switched via a toolbar `Menu` in `SidebarView`. Search is **not** a mode — it's native `.searchable(text:)` state (`searchText`) layered on top, independent of `mode`; whenever `searchText` is non-empty, `SidebarView` shows results split into **Title** (filename match), **Content** (body/tag match, via `NoteStore.searchNoteBodies` — debounced, reads each candidate's body from disk one at a time), **Related** (RAG semantic matches with score %) instead of the selected mode's content. |
| `EditorViewModel` | `@Observable` class in `mcpnotes-app`. One instance per `NoteEditorView`. Owns autosave `Task`. |
| `FileService` | `struct` in `mcpnotes-app` conforming to `FileServicing`. Uses iCloud Drive, security-scoped bookmarks for custom directories, falls back to Application Support. `loadAllNotes()` (full body, all notes — used only by `AppIntents/*`'s own `FileService` instance) is kept alongside the metadata-only `loadAllNotesMetadata()` that `NoteStore` uses, plus `loadNote(at:)` for loading one note's body on demand and `setBookmarked(_:at:)` for flipping the bookmark flag without needing a full `Note` in hand (keeps the file's mtime). `saveNote` enqueues a version of the previous text first (see [Version history](#version-history)). |
| `NoteMetadata` | `struct` in `mcpnotes-app` (`Models/NoteMetadata.swift`). Everything about a note except `body`: `id`, `filename`, `tags`, `fileURL`, `isBookmarked`, `modifiedAt`, `createdAt`, plus a bounded `preview` (stripped-markdown snippet of the first ~400 body chars, computed once when read) used for the sidebar row preview. `init(_ note: Note)` derives it from an already-loaded full `Note`. |
| `NoteFilenameValidator` | `struct` in `mcpnotes-app`. Allowlist: Unicode letters, digits, space, hyphen, underscore, period. `maxLength = 200`. Returns `ValidationResult`: `.valid`, `.empty`, `.tooLong`, `.forbiddenCharacter`. |
| `NoteIndexer` | **macOS-only.** `actor` in `mcpnotes-app`. Hybrid search: USearch vectors (multilingual-e5-small, 384-dim cosine) + SQLite FTS5 BM25. MD5-based incremental sync. `pending_removes`: `removeNote()` writes here synchronously; `loadFromDisk()` applies them on cold start + runs integrity checks (returns `true` → full re-index needed); `saveToDisk()` clears them — idempotent across crashes. Embedding is delegated to an injected `any NoteEmbedding` (default: `XPCNoteEmbedder`). Files: `mcpnotes-app/NoteIndexer/`. `stripMarkdown` lives on `MarkdownPatterns` (shared), not here — it's also used by the iOS-visible `NoteListItemView` snippet/preview logic. |
| `NoOpNoteIndexer` | `actor` in `mcpnotes-app` (shared, unfiltered file). No-op `NoteIndexing` conformance used on iOS instead of `NoteIndexer`. |
| `NoteEmbedding` | **macOS-only.** `protocol` in `mcpnotes-app`. Single method `embed(_:) async throws -> [Float]`. Conformances: `XPCNoteEmbedder` (production), `MockNoteEmbedder` (tests). |
| `XPCNoteEmbedder` | **macOS-only.** `actor` in `mcpnotes-app`. Manages `NSXPCConnection` to `mcpnotes-embeddings` service. Cancels idle timer on each call; schedules 60 s close via `scheduleConnectionClose()`. |
| `IndexDatabase` | **macOS-only.** Private SQLite wrapper. Tables: chunk→key mappings, MD5 hashes, FTS5 full-text, tag index, note metadata, `pending_removes`. Used only by `NoteIndexer`. |
| `GraphSKView` | **macOS-only.** `SKView` subclass. Observes `NSWindow.didChangeOcclusionStateNotification` to restart SpriteKit's display link on reopen (SpriteKit stops it without going through `isPaused`). |
| `GraphSKScene` | **macOS-only.** `SKScene` subclass. Force-directed: O(n²) repulsion, spring edges, center gravity, `simAlpha` damping. |
| `NoteListItemView` | Sidebar row (shared, macOS + iOS). `searchSnippet: SnippetBuilder.Match?` — when set (Content/Related search results), replaces the body preview with the precomputed snippet, match bolded; `searchQuery` is still passed by `SidebarView` but currently unused by the row. `score: Float?` — semantic similarity % (RAG results, macOS only — never populated on iOS). `isSelected: Bool` — `SidebarView` paints this itself on iOS only (native inset-List selection tint is a dull gray there); macOS relies on the native accent-colored row selection instead. |
| `SnippetBuilder` | Shared, pure-string `struct` with static API (`Services/SnippetBuilder.swift`). `match(in:query:)` → `Match(before:match:after:)` — ±context snippet around a case-insensitive match in `MarkdownPatterns.stripMarkdown`'d text. Called by `NoteStore.searchNoteBodies` while a candidate's body is transiently loaded, so the sidebar row never needs the body itself. |
| `FlowLayout` | Shared SwiftUI `Layout` (`Views/Editor/FlowLayout.swift`) used by `TagsEditorView`: places subviews at ideal size and wraps to a new row instead of compressing them like `HStack`. `.flowFillsRemainingWidth(minWidth:)` (a `LayoutValueKey`) makes a subview — the "Add tag…" field — stretch to the end of its row, wrapping first if less than `minWidth` is left; it must be the **outermost** modifier on that subview, since `Layout` only reads values off its direct subviews. |
| `FilenameEditorView` | Platform-split (`+macOS.swift`/`+iOS.swift`), used by `FrontmatterView`. See [iOS support](#ios-support). |
| `MarkdownHighlighter` | Cross-platform `struct` (AppKit/UIKit typealiases + a `UIColor` extension shimming AppKit's semantic color names and `.traitItalic`/`.italic` symbolic-trait naming). Applies TextKit 2 attributes for CommonMark + GFM; used by both `MarkdownTextViewRepresentable+macOS.swift` and `+iOS.swift`. |
| `MarkdownTextView` | Two platform-specific subclasses sharing the name (mutually exclusive via platform-filtered files), both hosting `FrontmatterView` as a scrolling header (see Data flow above): `NSTextView` in `MarkdownTextViewRepresentable+macOS.swift` (pointing-hand cursor; single-click `[[wikilink]]`/`[text](url)` navigation; list auto-continuation on Enter; numbered list renumbering; image paste → saves file, inserts `![](filename)`; code-block copy button; see [macOS editor scrolling](#macos-editor-scrolling-textkit-2) for the layout/scroll invariants) and `UITextView` in `+iOS.swift` (tap navigation via `UITapGestureRecognizer`; list auto-continuation/renumbering; image paste; code-block copy button). |
| `TextFormatProxy` | Routes toolbar formatting to the active text view without coupling `NoteEditorView` to `MarkdownTextViewRepresentable`. Plain closure-holder, no AppKit/UIKit types itself — both platform representables register their own handlers. Cursor-aware, handles multi-line selections. |
| `VersionStore` | `nonisolated struct` (`Services/VersionStore.swift`, duplicated in `mcpnotes-server`). History root + `record`/`versions`/`content(of:)`/`pruneAll`/`deleteAll`/`totalSize`/`config`/`save`. See [Version history](#version-history). |
| `VersionBanner` | Shared (`Views/Editor/VersionBanner.swift`): the bar above the editor while a version is shown or loading (`isLoading` swaps the Restore button for a spinner); also defines `VersionPreview`, `NoteVersion.title` (date only, 3-letter month) and `VersionSource.label` (currently unused). |
| `VersioningSettingsView` | **macOS-only.** Settings tab for version history. |
| `ImportSettingsView` | **macOS-only.** Two flows: (1) Markdown folder via `NSOpenPanel`; (2) Apple Notes via `NSAppleScript` (HTML→Markdown via regex). Both write to `FileService.notesDirectoryURL`. |

### macOS editor scrolling (TextKit 2)

`MarkdownTextView` (`+macOS.swift`) is TextKit-2-only; long notes exposed several scroll bugs whose fixes must be preserved:

- **Full layout once per open/resize**: `ensureFullLayout()` enumerates all layout fragments with `.ensuresLayout` so `usageBoundsForTextContainer` (which sizes the scroller thumb) is the real document height, then sets the frame directly (`sizeToFit()` is a no-op without a legacy `NSLayoutManager`). It's triggered from `layout()` only when `bounds.width` changes, and deferred via `DispatchQueue.main.async` — calling it synchronously could lock in a premature one-line width.
- **Height floor**: TextKit 2 later re-estimates `usageBoundsForTextContainer` from the viewport only and NSTextView shrinks its frame (scroll thumb grows while scrolling). `setFrameSize(_:)` clamps to `fullDocumentHeight` (and to `minFrameHeight`, which keeps the last inline image preview from being clipped). Note: `fullDocumentHeight` only ever grows.
- **Viewport-scoped drawing**: `drawBackground(in:)` paints code-block backgrounds only for fragments inside `textViewportLayoutController.viewportRange` — never loop over/force-layout every code block per redraw (caused high CPU while scrolling).
- **Tracking areas**: `updateTrackingAreas()` must remove the previous tracking area before adding a new one — AppKit calls it on every scroll, and accumulating areas caused progressively worse scroll freezes.

### Directory watching

`NoteStore` watches the notes directory via `DispatchSource.makeFileSystemObjectSource` (events: `.write`, `.link`) **plus** a per-file watcher for every note (`watchFiles(_:)`, events: `.write`, `.extend`, `.rename`, `.delete`) — the directory source alone misses in-place edits to existing files. Per-file watchers must be re-opened (`watchFiles([note])`) after every write to a note, since an atomic replace swaps the inode out from under the open fd. Any external change (MCP server write, iCloud sync) triggers a 1 s debounced `reloadExternalChanges()` that diffs the current in-memory notes against fresh disk state, then: removes deleted notes from the index directly (`removeNote`), and schedules only added/changed notes via `scheduleIndexing(for:)`. The per-note queue worker calls `indexNoteIfChanged` — unchanged notes are skipped without ML inference.

### Apple Events from sandbox (macOS 26)

On macOS 26, `automation.apple-events` alone fails without a provisioning profile (error -600). `temporary-exception.apple-events` with `["com.apple.Notes"]` works without a profile and correctly triggers the TCC dialog — both keys are required in `mcpnotes-app-macOS.entitlements`.

`NSAppleScript` must run on the main thread. Target Notes by bundle ID (`tell application id "com.apple.Notes"`), not by name.

## Swift conventions

- No force-unwrap (`!`) outside of tests.
- `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` and `SWIFT_APPROACHABLE_CONCURRENCY = YES` on the app target — all types implicitly `@MainActor`. Most file I/O in `NoteStore` uses `Task { }` (suspends on main actor, fine for quick local disk access). Exception: the initial `fileService.loadAllNotesMetadata()` in `NoteStore.load()` runs inside `Task.detached` — see [iOS support](#ios-support) for why (iCloud container resolution can block long enough to trip iOS's launch watchdog).
- Tests use **Swift Testing** (`import Testing`, `@Test`, `#expect`), not XCTest — except UI tests.
- Use `@Suite` to group tests. One suite per component.
- `NoteIndexerIntegrationTests.swift` uses real ML via XPC; model (~115 MB) is cached after first download. Requires `.timeLimit(.minutes(5))`.
- All other `NoteIndexer*Tests` suites inject `MockNoteEmbedder` — deterministic hash-based unit vectors, no ML, runs in milliseconds. Pass `NoteIndexer(storageDirectory: tmp, embedder: MockNoteEmbedder())`. Exception: `indexNoteIfChangedReindexesChangedBody` in `NoteIndexerIncrementalSyncTests` uses the XPC default (tests semantic ranking between two notes).
- `VersionStoreTests.swift` uses a `VersionStore` rooted in a temp folder and injected dates (`lastModified:`/`now:`) — never the real iCloud `History`. `VersionStore` types are `nonisolated` so they work off the main actor.
- `NoteStoreTests.swift` uses `MockFileService` and `MockNoteIndexer` (same file, no disk I/O). `MockNoteIndexer` tracks calls via `indexNoteCalledWith`, `indexNoteIfChangedCalledWith`, `removeNoteCalledWith`, `indexAllCalledWith`. Tests that assert on indexing construct `NoteStore(..., indexDebounceDuration: .zero)` — with the 300 s default nothing would be enqueued during the test.
