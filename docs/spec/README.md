# Twin Panes Architecture & System Specification

This specification describes the current architecture, contracts, invariants, actor boundaries, limits, and failure behavior of Twin Panes on `main`.

- **Rationale & settled choices:** [Decision Ledger](../DECISIONS.md)
- **Active roadmap & open work:** [GitHub Issues](https://github.com/edudar-dev/twin-panes/issues) and [Milestones](https://github.com/edudar-dev/twin-panes/milestones)
- **Build, test & verification commands:** [Development Runbook](../DEVELOPMENT.md)
- **Boot-volume capability evidence:** [Sandbox Spike Runbook](../SANDBOX-SPIKE.md)

## System Constraints

- **4 GB+ file support:** Offsets are 64-bit throughout (`UInt64`). Opening a file is O(1); hex mode and the large-text viewer maintain a tens-of-megabytes memory footprint regardless of file size. Operations whose output scales with file size or match count (the add buffer, piece count, Find All results, clipboard copies, and the sparse line index) are bounded or disk-backed.
- **Editable text memory budget:** `NSTextStorage` holds decoded UTF-16 text in memory (~2× raw bytes before layout, ~6.5× total with layout). Editable Text mode (including Markdown source highlighting) therefore apply explicit file-size and line-length caps rather than the tens-of-megabytes target; files above those caps use the read-only large-text viewer or Hex mode.
- **Virtualized 120 Hz rendering:** Hex and large-text views virtualize visible rows without giant `NSScrollView` document views. Drawing never blocks on disk I/O; missing data renders as placeholders until asynchronous background loads publish.
- **100k-row folder responsiveness:** Directory enumeration, sorting, hidden-entry filtering, selection remapping, and icon decoding run off the main actor beyond small thresholds. Main-thread CPU stall checks gate UI responsiveness.
- **Apple silicon runtime & Intel static analysis:** The app targets Apple silicon (`arm64`) on macOS 15 Sequoia or later (`D2`), while the Swift package must also compile for `x86_64` for GitHub CodeQL analysis (guarding arm64-only APIs such as `Float16`).
- **Swift 6 strict concurrency boundaries:**
  - All AppKit and view state is `@MainActor`.
  - Each `EditorSession`'s mutations serialize on `@MainActor`.
  - Blocking disk I/O, file coordination, saves, directory listing, search, Markdown parsing, and icon rendering run on bounded background queues or dedicated I/O pools.
  - Background workers read immutable `Sendable` snapshots (`EditSnapshot`, `FolderListing`, `PieceTree`) or generation-guarded tokens.
  - Shared caches read during `draw(_:)` (`ByteSource` page cache, `ShapedLineCache`, `IconCache`) use synchronous `Synchronization.Mutex` or lock-protected APIs rather than actors because drawing cannot `await`.
- **App Sandbox:** All builds run sandboxed (`D3`). File access relies on user-granted security-scoped bookmarks and explicit reference-counted `SecurityScope` lifetimes.

## Module Architecture and Dependency Rules

`TwinPanesKit/Package.swift` enforces a strict one-way dependency graph (`D20`):

| Module | Allowed Imports | Responsibility |
|---|---|---|
| `TwinPanesCore` | `Foundation` / Darwin only | UI-free engine: byte access, piece tree, sessions, saving, recovery, search, inspector, folder listing/watching, file operations, grants, text encoding, sparse line indexing, structured preview formatters |
| `WorkspaceKit` | `TwinPanesCore` (+ AppKit) | Single main frame, panel/tab layout, `WorkspaceItem` protocol, cross-kit viewer boundaries, command registry/dispatcher, close coordination, window restoration state |
| `HexViewKit` | `WorkspaceKit`, `TwinPanesCore` | Virtualized `HexView`, hex selection/clipboard, Data Inspector UI, read-only hex preview host |
| `TextEditKit` | `WorkspaceKit`, `TwinPanesCore`, `swift-markdown` / `swift-cmark`, `WebKit`, `ImageIO` | TextKit 2 text editor, line-number ruler, byte-edit translation, Markdown source syntax highlighting, Markdown preview (`MarkdownHTML`, `MarkdownPreviewView`, `MarkdownImageLoader`, `MarkdownModeViewController`), virtualized large-text viewer |
| `BrowserKit` | `WorkspaceKit`, `TwinPanesCore` | Folder browser tabs, sidebar, path bar/completion, file-operation sheets/popover, trailing preview pane, Quick View (`F3`/`⇧F3`) |
| `EditorKit` | `HexViewKit`, `TextEditKit`, `WorkspaceKit`, `TwinPanesCore` | Unified editor item hosting Text, Large-Text, and Hex surfaces over one `EditorSession`, find/replace bar, mode/encoding/line-ending state |
| `SandboxProbe` | `Foundation` only | Diagnostic sandbox capability probes invoked only from the app's Debug menu |
| `TwinPanes` (app target) | All library modules | Entry point, main menu, default command catalog/bindings, recent files, window restoration, cross-kit factory injection, smoke tests (`--smoke-test`) |

Sibling feature modules (`HexViewKit`, `TextEditKit`, `BrowserKit`) never import one another. Cross-kit interactions (such as Quick View embedding a read-only hex view or opening an editor from the browser) cross protocol and factory boundaries defined in `WorkspaceKit` and injected by the `TwinPanes` app target.

Twin Panes intentionally does not use `NSDocument` (`D7`): editor tabs are embedded inside file-manager panes that move between slots, and 4 GB saves require custom crash-safe strategies rather than `NSDocument` safe-save machinery. Finder "Open With" and recent documents use `CFBundleDocumentTypes` (`public.data`, `LSHandlerRank = Alternate`), `application(_:open:)`, and `NSDocumentController.shared.noteNewRecentDocumentURL(_:)`.

## Build Information

`Config/Info.plist` fills `TPGitCommit` (8 characters), `TPGitRef`, `TPGitDirty` (`1` when
tracked files differ from `HEAD`), `TPBuildDate` (UTC ISO 8601), `TPBuildConfiguration` and
`TPToolchain` from build settings. The configuration comes from Xcode; the others come
from `Config/BuildStamp.xcconfig`, which `scripts/write-build-stamp.sh` writes and git
ignores. CI writes it before building. A build without it leaves those values empty, and
Xcode runs no build script. The app never runs git or reads the repository at run time.

`BuildInfo` (`TwinPanesCore`) renders those keys, `CFBundleShortVersionString`,
`CFBundleVersion` and the runtime architecture, macOS version and sandbox state as a
headline and labelled rows; a missing fact has no row. The About command (`app.about`)
opens `AboutWindowController`: icon, name and version above a grid of those rows, with the
project address as a link, and a Copy Build Info button that puts `BuildInfo.plainText` on
the pasteboard. The smoke test checks the substituted configuration, the window's text and
the copied text; CI also checks the stamped commit.

## Subject Specifications

| Specification | Covers |
|---|---|
| [Storage, Sessions, Saving & Recovery](storage.md) | Regular-file scope, `ByteSource` caching, piece tree, add buffer, `EditorSession` lifecycle, Strategy A/B saving, crash journal, vnode outside-change watching |
| [Editors & Viewers](editors.md) | Mode routing, Hex mode, insert/overwrite editing, Data Inspector, TextKit 2 text mode, encodings, large-text virtual viewer, Markdown source highlighting, in-file find/replace |
| [File Browser, Operations & Quick View](browser.md) | Async folder listing, FSEvents live updates, icon/row caching, path completion, sidebar, operations queue/undo, iCloud downloads, preview pane, structured/hex Quick View |
| [Workspace, Commands & Restoration](workspace.md) | Single main frame, dual panels, tabs, Single Pane Mode, focus routing, command registry, responder chain, single close workflow, AppKit restoration vs. crash recovery |
| [Sandbox, Bookmarks & Volumes](sandbox.md) | Sandbox entitlements, app-scoped bookmarks, `SecurityScope` lifetimes, boot-volume capability policy, unmount handling, signing |
