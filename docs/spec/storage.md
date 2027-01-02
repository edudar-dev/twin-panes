# Storage, Sessions, Saving & Crash Recovery

## Regular-File Scope and Access Modes

The editor opens regular files only (`D14`); directories, packages, sockets, pipes, and block devices are refused (`ByteSourceError.notRegularFile`). Read-only volumes, immutable flags (`uchg` / `schg`), and missing write permission open in read-only mode (`AccessMode`), refusing edits with the reason in the status line while keeping `Save As…` available. Privileged saves are not supported.

## Byte Access and Caching

`ByteSource` provides synchronous, thread-safe random and sequential reads over a 64-bit byte space without memory-mapping (`mmap` would raise `SIGBUS` on external truncation instead of returning a short read):

- **Page cache:** `pread` loads 64 KiB pages into an LRU cache (`256` pages = 16 MiB default for editor sessions; `32` pages = 2 MiB for read-only hex previews), guarded by `Synchronization.Mutex` (`D2`).
- **Non-blocking drawing:** `cachedBytes(_:)` never performs disk I/O and returns either the entire requested range or `nil`. `prefetch(_:)` loads missing pages on a serial background I/O queue; newer viewport prefetches supersede queued older ones so slow volumes do not stall scrolling. Non-superseding cursor reads (used by the Data Inspector) avoid cancelling viewport prefetches.
- **Persistent read errors and truncation:** Truncated or failing ranges emit `.truncated` or `.readFailed`, display placeholders, report the error once, and do not retry that range until the view scrolls or reloads.
- **Uncached sequential reads:** `readSequential(_:)` reads through a second file descriptor opened with `F_NOCACHE`, bypassing the LRU cache so full-file operations (search, save, large-text line indexing, and copies over 256 KiB) do not evict visible viewport pages.

## Piece Tree and Edit Buffer

`EditBuffer` pairs an original `ByteReading` source with an `AddBuffer` and an immutable, structurally shared join-based AVL `PieceTree` (`D26`):

- **Piece sources:** Pieces reference `.original` (the opened file or its APFS clone), `.add` (the append-only add buffer), or implicit `.zeros` (zeroed byte ranges from overwrite-mode deletion without allocating add-buffer storage, `D66`). Adjacent contiguous pieces in the same source merge automatically.
- **O(1) snapshots:** `EditBuffer.snapshot()` returns an immutable `Sendable` `EditSnapshot` (`ByteReading`) used concurrently by background search, saving, line indexing, and live Quick View dirty previews while `@MainActor` edits continue.
- **Append-only add buffer:** `AddBuffer` (`D27`) is created lazily on the first edit inside the session folder. Bytes written to it never mutate; reads use the open tail page plus a 64-page (4 MiB) LRU cache of 64 KiB pages.
- **Bounded piece count:** Bulk replacements above `SpanRewrite.matchThreshold` (`5,000` matches), UTF-8 / line-ending rewrites, `Insert from File…`, and streamed large pastes (`> 256 KiB`) stream a single contiguous byte run into `AddBuffer` off `@MainActor` via `SpanRewrite` and swap the target span in as one piece (`D72`).

> **Intentional limitation:** `AddBuffer` writes do not yet route through the `FileSystem` fault-injection seam ([#144](https://github.com/edudar-dev/twin-panes/issues/144)).

## Sessions, Registry, and First-Edit Protection

- **Session ownership (`D30`):** `EditorSession` (`@MainActor`) owns `EditBuffer`, `UndoStack`, `savedTree`, `FileIdentity`, `AccessMode`, and `SecurityScope`, notifying observers of `.edited`, `.saved`, `.saving`, `.fileChanged`, and `.closed`. Attached views register weakly via `attachView(_:)` / `detachView(_:)`; closing a non-final view unsubscribes it (`unobserve(_:)`) while keeping the session open, dirty, watching, and registered, and closing the last view stops watching and closes the session. Tabs own presentation only.
- **Registry (`SessionRegistry`):** App-wide registry holding weak references to active sessions keyed by device and inode (`FileIdentity.Key`), re-keying automatically when a Strategy A save replaces the inode and removing entries on close. Default open paths focus an existing tab (preferring the target or active window when multiple views share the session); `File › New View of This Editor` (`editor.newView`) opens an additional view over the same session. Shared `NSTextContentStorage` across text views is tracked in [#26](https://github.com/edudar-dev/twin-panes/issues/26).
- **Undo & dirty state:** `UndoStack` stores pre/post `PieceTree` roots and byte selections; typing bursts coalesce within 2 s in the same column, while deletions coalesce separately by direction, column, cursor, and pause. Dirty state compares the current root against `savedTree`; undoing back to `savedTree` clears dirty state.
- **First-edit protection (`D16`, `D34`):** Viewing opens zero session artifacts on disk. Before the first edit mutates the tree:
  1. Read-only files fail with `.readOnly`.
  2. `FileIdentity` is re-checked; if the file changed on disk since open, the session reloads from disk and throws `.reloadedBeforeEdit` so stale edits are discarded.
  3. `CloudDownloads.isDataless` checks for iCloud eviction (`SF_DATALESS`); if evicted, download begins and the edit is refused with `.downloadingBeforeEdit` (`D55`) so the clone never captures a dataless file.
  4. A session folder (`Application Support/Sessions/<session-id>/`) is created containing `manifest.json`, `AddBuffer`, and an APFS `clonefile(2)` (`original.clone`), attaching `EditBuffer` to the clone so external modifications never alter original piece bytes.
- **Narrowed sessions (`D37`):** If cloning fails (such as on non-APFS volumes or cross-volume restrictions), `isNarrowed` becomes `true`: original pieces continue reading the live file, the session folder is marked closed so no crash journal is written, and the UI warns that recovery is limited. This policy awaits external-volume spike data ([#33](https://github.com/edudar-dev/twin-panes/issues/33)).

## Saving Strategies and Concurrency

- **Serialization and concurrency (`D32`, `D67`):** Saves run off `@MainActor` on a background queue over an `EditSnapshot`, serialized per session with at most one additional save queued (`savesPending <= 2`). Edits made while a save runs remain unsaved (`savedTree` updates only to the written version). Quitting awaits `finishSaving()`. Save progress updates throttle to at most every `100 ms` on `@MainActor`, and running saves cannot be cancelled.
- **Minimal diff planning (`D31`, `D64`):** `SavePlan` compares `savedTree` and the target tree to emit only differing ranges plus tail growth or truncation. If an external edit occurred (`fileState == .changed`), the plan writes the whole file.
- **Strategy A — clone, patch, coordinated replace (preferred, `D17`):** For files with `st_nlink <= 1`, `Saver` stages into `itemReplacementDirectory` on the target volume via `clonefile(2)` (or copies after a free-space check if cloning is unavailable), patches planned ranges (or streams rewrites and truncates), calls `F_FULLFSYNC`, and swaps atomically via coordinated `replaceItemAt`. The session updates `FileIdentity`, re-keys `SessionRegistry`, recreates stale file bookmarks, and retains undo history across saves because original pieces still read the clone (`D33`).
- **Strategy B — in-place with durable save journal (hard-link fallback, `D35`, `D65`):** When `st_nlink > 1`, Strategy B requires the session clone and a non-whole-file plan (otherwise failing with `.hardLinked` and directing to `Save As…`). After checking space for backup bytes plus growth, `Saver` writes a TPS2 `SaveJournal` (old file length, target identity, kept old ranges) + `F_FULLFSYNC`, patches and truncates the target file + `F_FULLFSYNC`, appends a commit record + `F_FULLFSYNC`, and deletes the save journal.
- **`Save As…`:** Writes the full snapshot to the destination URL, moves `url`, `scope` (retaining `earlierScopes` for pieces referencing earlier files), `identity`, and `access` to the new file, updates `manifest.json`, and keeps undo history.

> **Intentional limitation:** Strategy B in-place writes are not yet coordinated with `NSFileCoordinator` ([#144](https://github.com/edudar-dev/twin-panes/issues/144)).

## Crash Recovery and External-Change Detection

- **Operation journal (`D15`, `D34`):** Non-narrowed sessions record CRC32C-framed `replace(range, pieces)`, `saved(n)`, and `closed` entries in `journal.bin` immediately via `write()`, issuing `F_FULLFSYNC` on `AddBuffer` and `journal.bin` on a 1 s debounce and on save/close. Zero-piece records use source ID `2`; downgrading to older builds with open zero-piece sessions is unsupported.
- **Launch recovery (`D47`):** Before window restoration, `SessionFolder.sweep` deletes cleanly closed or manifest-less folders and passes remaining folders to `LaunchRecovery`. Reopening rolls back any uncommitted Strategy B `SaveJournal` (restoring old bytes and length), truncates any torn journal tail, replays `journal.bin` over `original.clone` and `AddBuffer`, and restores the tab dirty ("Recovered unsaved changes") with no undo history.
- **External-change watching (`D36`):** `FileWatcher` monitors the file's vnode via `DispatchSource` (catching uncoordinated external writes). Events arriving during a save are deferred until save completion; events matching the session's current `FileIdentity` (own saves or metadata touches) are ignored. Clean sessions reload silently; dirty sessions mark `fileState` (`.changed` or `.deleted`) and prompt `Keep Mine` / `Reload` / `Save As…` once per session (`isHandlingOutsideChange`, preferring the key window when several views exist) while keeping unsaved edits safe on the clone.
- **Save As coordination:** When `Save As…` moves a session to a new URL, every attached view refreshes its URL-dependent state (Markdown location, preview availability, and highlighting) on `.saved`.

> **Intentional limitation:** Pending journal entries are not flushed explicitly on app deactivation beyond the 1 s debounce and save/close ([#144](https://github.com/edudar-dev/twin-panes/issues/144)).

## Following a File

A session can follow its file while another process writes it (`EditorSession.setFollowing`, `D84`), in place of the plain vnode watch:

- **Watching (`FileFollower`):** writes are gathered and reported at most once per `100 ms`. The path is watched again after each report, so a replaced file is picked up, and a missing path is looked for every `500 ms` until it returns (`fileState` is `.deleted` meanwhile).
- **Reading:** one look at a time opens the file off the main actor. A clean session takes what it finds; a dirty or saving one does not, keeps the existing external-change flow (reported once until the file state clears) and follows again once clean.
  The worker publishes the completed read under a per-look mutex before resuming the
  checked continuation. The main actor takes the result under the same lock. This makes
  the handoff visible to Thread Sanitizer ([#396](https://github.com/edudar-dev/twin-panes/issues/396)).
- **Appends:** a file that is the same inode, longer, and unchanged in the first and last `4 KiB` of the loaded version (`AppendProbe`) keeps the buffer's `lineage`: equal places of the two versions hold equal bytes, so views can keep what they know of them. Anything else (truncation, replacement, rewrite) starts a new lineage, and so does the first append after a save, whose pieces would otherwise be read from the file as opened. The buffer's `history` is kept across every append, so views tell an append, which keeps their place, from a replaced file, which they show from its end. A rewrite that keeps both samples and grows the file reads as an append.
