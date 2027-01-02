# File Browser, Operations & Quick View

## Folder Listing, Sorting, and Live Updates

- **Asynchronous batch listing (`D38`):** `FolderLister` enumerates directories off `@MainActor` using cheap resource keys (deriving kind and icon from type/app caches rather than slow Finder type descriptions). Batches start at **500** entries and grow up to **20,000** entries (or every `50 ms`) so 100k-entry folders render initial rows immediately. Each navigation increments a generation counter, dropping superseded batches.
- **Off-main-actor model work (`D39`, `D50`):** `FolderListing` (`Sendable`) holds sorted entries (`ListingOrder`: name, size, modified, kind; folders on top by default) and applies the hidden-files filter (`⇧⌘.`, `D41`). Past **500 entries** (`FolderListing.mainActorLimit`), sorting, filtering, batch merges, live-update merges, and `ListingSelection` name-remapping run off `@MainActor`; superseded listings and pending read collections are freed off `@MainActor`.
- **Virtual parent row & navigation (`D43`):** Every directory except `/` shows a view-only `".."` row at index `0` (excluded from status counts, selections, `F3`/`F4`, and F5–F8 operations; `Return` or double-click navigates up and selects the child folder). `⌘←` / `⌘→` jump to the first/last row in file-list scope. Packages list as files (`⌥⌘↓` runs `Show Package Contents`), symlinked folders list at their targets, and broken symlinks show warning icons and disable `F4`.
- **Live updates (`D40`):** `FolderWatcher` monitors direct entries via FSEvents (`F_GETPATH` / `realpath`, `0.2 s` latency) on its own queue. The stream starts in the background and replays events from the ID recorded on the listing's background queue before it reads the folder, so changes in between are not missed (a volume that keeps no event log may replay nothing). Up to **100** changed rows update in place (rank-moving updates emit remove + insert so selection follows moved items); **> 1,000** changed names or dropped events trigger a serialized re-list; folder deletion or unmount navigates to the nearest existing ancestor. Names changed during a re-list are read again after the snapshot lands, or covered by a follow-up re-list if the backlog exceeds 1,000 names. Another app unlinking every file of a shown 100k-file folder stays within the main-thread stall gate (smoke-tested).
- **Row and icon caching (`D44`, `D82`):** `IconCache` renders type/app bitmaps on a dedicated queue per scale and Light/Dark appearance (`Mutex`-guarded lookup), probing `com.apple.FinderInfo` custom icons lazily off `@MainActor` (up to `1,024` cached probes). Table cells cache laid-out text lines until text, width, or style changes, and `BrowserItem` observes `EditorPreferences` to apply `BrowserColors` (background, alternating stripes, cell text, and selection) live without reloading the folder or losing selection.
- **Appearance stall gate:** The sandboxed smoke test switches a 100k-row table to Dark Aqua
  and back to Aqua three times from a verified Aqua baseline, then restores the original
  appearance. Each switch checks the effective appearance and visible icons, flushes
  pending display and records a cell draw within the measured interval. Each switch must
  stay within its own main-thread CPU budget between heartbeats.
  The first Dark Aqua switch has a 150 ms base for setup. Both repeats and every Aqua
  switch use 130 ms. Each base scales by the slower of the drawing and table-row reference
  workloads, from 1× to 4×. Shared runners needed up to 137 ms at reference speed on the
  first switch ([#372](https://github.com/edudar-dev/twin-panes/issues/372)).
- **Indigo's file list (`D82`):** Indigo alone restyles the panes as well as coloring them (`AppTheme.restylesPanes`, no separate setting). Names and details are set in the system monospaced font, a point smaller than the other themes' system font, and column headers are small uppercase monospaced labels; folder names, `..` included, take the indigo accent except on the active selection. A selected row has a `2 pt` leading bar over its tint, orange while the list has keyboard focus in the key window and indigo otherwise. Date Modified's default width is `190 pt` (else `150`) and Kind's `100 pt` (else `140`). Switching styles resizes only columns still at their defaults and, in a list that fitted its pane, lets the last column make room; dragged widths, selection and scroll position stay. The other themes keep AppKit's header, the system font and a selection without a bar.

> **Intentional limitations:** Global hidden-files defaults await preferences ([#15](https://github.com/edudar-dev/twin-panes/issues/15)).

## Path Bar, Completion, and Navigation

- **Path bar & history (`D41`, `D43`):** A clickable `NSPathControl` switches to an editable `PathField` on `⇧⌘G`. Per-tab Back/Forward history (`⌘[` / `⌘]`) restores selection. Under Indigo the path bar is the [pane's header](workspace.md#pane-roles): the path, typed or clickable, is monospaced.
- **A path too long for the bar:** the volume (`/`) and the current folder stay, and the folders after the root collapse into an ellipsis, as few as the width requires, so the names nearest the current folder show first. A current folder's name longer than the room left is truncated. Clicking the ellipsis lists the collapsed folders, root-most first; choosing one goes there.
- **Shell-style path completion (`D49`):** `PathCompletion` and `CompletionNames` (bounded `OperationQueue` of `4`) read directory names off `@MainActor` and cache while `PathField` is open:
  - First `Tab` completes the longest case-insensitive prefix (`~` expands to real home; dot-entries appear only when the typed component begins with `.`; ungranted folders return nothing without prompting).
  - Second `Tab` opens `NSTextSuggestionsDelegate` (`PathSuggestions`, capped at **500** entries) aligned to the field's font and text.
  - `Return` on a file navigates to its folder and opens the file in its default app; `⌘↩` opens it in an editor tab.

## Sidebar

The collapsible leading sidebar (`⌃⌘S`, `D48`) displays:

- **Favorites:** Plain paths stored in `UserDefaults`, authorized via `FolderGrants`, drag-reordered, and synchronized across all windows.
- **Locations:** Home, live mounted volumes (`VolumeWatcher` / `MountedVolumes` with sandboxed eject), and Trash (greyed out unless Full Disk Access permits listing `~/.Trash`, rechecked on app activation).

> **Intentional limitation:** `MountedVolumes` hides non-boot internal APFS volumes ([#48](https://github.com/edudar-dev/twin-panes/issues/48)).

## File Operations Queue and Undo

- **Commands (`D51`, `D52`, `D73`):** `F2` (`⌃⌘R`) Rename, `F5` (`⌃⌘C`) Copy to other panel, `F6` (`⌃⌘M`) Move to other panel, `F7` (`⇧⌘N`) New Folder, `⇧F4` (`File › New File…`, which creates exclusively and opens in Text), `F8` (`⌘⌫`) Move to Trash, and `⇧F8` (`⌥⌘⌫`) Permanent Delete (confirmed).
- **Queue & progress (`D53`):** `FileOperationQueue` serializes copies (`copyfile(3)` with `COPYFILE_CLONE`, no symlink following) and moves (same-volume rename; cross-volume copy then verified per-item delete) one at a time, while trash, permanent delete, rename, and new folder run concurrently (pool max `4`). Operations retain source and destination `SecurityScope` tokens until completion or cancellation. Progress throttles to `100 ms` on `@MainActor` in the initiating window's toolbar activity button and popover (`OperationsPopoverViewController`: `4` visible rows, `20` retained, pause/cancel, `3 s` auto-hide linger).
- **Conflicts & iCloud (`D52`, `D55`):** Name conflicts prompt `Replace` (old item trashed), `Skip`, `Keep Both`, or `Merge` (folders) with `Apply to All` per kind. `CloudDownloads` downloads evicted iCloud files before copying (cancellable), while rename, same-volume move, and trash do not download.
- **Undo (`D54`):** `FileOperationHistory` maintains one in-memory app-wide undo/redo stack (`PutBack` restores copies/moves/trash); permanent delete clears prior undoability as a barrier; history is not persisted across launches.

> **Intentional limitations:** F5/F6 destination fields accept a folder only without path completion or inline rename, ungranted F5/F6 targets error rather than prompting inline, and cross-volume undo of `Keep Both` moves fails with `EXDEV` ([#146](https://github.com/edudar-dev/twin-panes/issues/146)).

## Preview Pane and Quick View

- **Collapsible trailing preview pane (`⇧⌘P`, `D58`, `D59`):** Regular `NSSplitViewItem` with a 45/55 vertical split hosting `QuickLookHostView` (`60 ms` coalesced resize refresh) above `PreviewMetadataView` (`FileMetadata`: O(1) stat, permissions, flags, symlink target, and up to **64** xattrs without reading file bytes). Selection changes coalesce over `40 ms`. Returning to a file whose metadata read was invalidated starts a fresh read. Completed targets reuse their preview; multi-selections sum byte totals off `@MainActor`; collapsing suspends loading and releases Quick Look resources.
- **Quick View (`F3`/`⌘Y`/`⌃⌘V` opposite panel, `⇧F3`/`⇧⌃⌘V` same panel, `D56`, `D57`, `D60`):** Non-restorable `QuickViewItem` that tracks cursor moves from its source browser without stealing focus (toggling closed if frontmost, surfacing if buried) or runs detached via `⇧F3` / `Keep` (moving into its source panel or closing its source also detaches it). `F4` (`⌃⌘E`) promotes to an editor tab in Quick View's panel.
- **File name:** the header's control row starts with the file name. Under a [pane header](workspace.md#pane-roles), which names the file, the row leaves it out, and follows a theme switch while open.
- **Narrow panels:** the header's controls wrap onto more lines when they do not fit, so
  Quick View narrows to the panel's minimum width with every action reachable, as
  [editor tabs](editors.md) do. A long file name and the structured notice truncate
  rather than hold the panel wider. Centered placeholders truncate long names in the
  middle and wrap the explanation within the panel.
- **Modes & bounds (`D61`):** `PreviewClassifier` chooses **Pretty | Text | Hex** (JSON, XML, plist, YAML, TOML, CSV/TSV, `.properties`), **Text | Hex** (plain text), **Preview | Hex** (Quick Look documents), or **Hex** only (unknown binaries), with transient or per-extension overrides (`PreviewFormatOverrides`). `StructuredPreviewLoader` formats up to **2 MiB** (`maxPrettyBytes`) off `@MainActor` (XXE-safe XML, order-preserving JSON capped at 2 Mi UTF-16 units / 128 Ki tokens, width-capped RFC 4180 CSV/TSV, muted appearance-adaptive `StructuredSyntaxPalette`) and truncates larger files to **128 KiB** (`maxPrefixBytes`) with a notice.
- **Follow (Text mode):** the header toggle, just left of **Keep**, and `View › Follow` show the end of a file
  another process writes and keep reading it; offered for regular files in Text mode only,
  off by default, per tab, and not restored. Each change reads at most the last `128 KiB`,
  from the start of a line, off the main actor, one read at a time, so the cost does not grow
  with the file; a longer file says it is showing the end. A view scrolled away from the end
  keeps its text until scrolled back
  or `Scroll to End` is clicked ([editors](editors.md#following-a-file));
  resizing is not scrolling. A selection stays while text is only appended and is cleared once
  the shown window slides. A truncated or rotated file is followed at its path
  ([storage](storage.md#following-a-file)); while it is missing, the text read last stays.
  The status line says `Following`. The waiting dots and new-row marks are those of [editors](editors.md#following-a-file); text held while the view is scrolled away is marked once shown, and a sliding tail keeps its marks.
- **Read-only Hex Quick View (`D57`):** Injected via `WorkspaceKit.HexViewerFactory` (`ReadOnlyHexViewController`, `2 MiB` page cache, zero `EditorSession`s created). If `SessionRegistry` already holds a dirty session for the file, Quick View renders `session.snapshot` live with an unsaved-edits banner; dataless iCloud files show a `Download` placeholder.

- **Virtual text surface:** `StructuredTextViewController` hosts the virtual viewer. Text wraps
  to the viewport by default. Pretty starts with horizontal scrolling and bounded long-line
  fragments. Text › Wrap Long Lines changes presentation for the Quick View tab. Reflow
  runs off the main actor, cancels superseded work, and preserves selection and position.
  Colors resolve on draw without re-parsing.
- **Per-tab zoom (`ViewerZoom`):** Quick View tabs in Pretty, Text, or Hex mode respond to
  `View › Zoom In` (`⌘+`/`⌘=`), `Zoom Out` (`⌘-`), and `Actual Size` (`⌘0`), scaling in
  `10%` steps from `30%` to `500%` independently of other panes and carrying the zoom across
  Quick View mode switches (transient, since Quick View is non-restorable). Quick Look
  (`QLPreviewView`) previews and placeholders disable the zoom commands.
