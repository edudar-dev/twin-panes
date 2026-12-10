# M9b plan: large-text viewer

_Status: draft (2026-12-07), settled through design review. Step 0 spike done (see "Step 0
results"), which revised the segment size, checkpoint contents and drawing approach in D-c,
D-d and D-f. Steps 1 to 10 done._

M9 is three milestones (PLAN.md §6): M9a (editable text mode and find/replace, done), M9b
(this plan: virtualized read-only large-text viewer) and M9c (Markdown mode).

## Context

M9a (D69–D73) added TextKit 2 text editing for files up to 16 MiB (`TextModeLimits.
fileByteCount`) whose longest line is at most 64 KiB (`TextModeLimits.lineByteCount`).
Files over 16 MiB currently refuse Text mode ("Too large for text editing") and stay in
Hex; files at or under 16 MiB with a line over 64 KiB open in Hex by default and stall
TextKit 2 if switched to Text (§9). Meanwhile, M7b's deferred follow-up
([M7b-rendering.md](M7b-rendering.md)) documented 4.4–4.5 s main-thread stalls when
rendering near-limit or token-rich structured previews in `NSTextView`.

PLAN.md §6 (M9b) asks for: a virtualized read-only text view over `EditSnapshot`s, a
sparse background line index scanning in code units (UTF-8, single-byte encodings,
UTF-16 LE/BE), and `Searcher`-based find.

What already holds and needs no redesign:
- **Immutable `EditSnapshot` (`ByteReading`)** (D28, §4.1): `readSequential` uses an
  uncached `F_NOCACHE` descriptor so a 4 GiB background line scan will not evict the
  viewport's LRU page cache, and `cachedBytes`/`prefetch` serve visible reads off the
  main actor.
- **Encodings and lossless decoding** (D70): `TextEncoding`, `EncodingDetector`,
  `TextDecoder` (with `TextPlaceholder` for invalid bytes), and `CodeUnitLayout` /
  `CodeUnitStream` in `LineEndings.swift` already define the six supported encodings and
  LF / CRLF / CR code-unit rules.
- **Streaming search** (§4.5): `Searcher` and `SearchPattern` stream any `ByteReading`
  off the main actor with progress, cancellation and capped `all` results (`100_000`).
- **Virtual scroll math and clipboard pattern** (`HexViewKit`): `HexScrollPosition`
  demonstrates `Double` pixel offsets up to 2^53 without drift, and `ClipboardWork`
  demonstrates background copy capped at 16 MiB (D66).
- **Cross-kit preview boundary pattern** (D56): `WorkspaceKit`'s `HexViewerFactory` /
  `HexPreviewing` shows how `BrowserKit` can host a viewer from a sibling kit without
  importing it (§4).
- **Mode persistence** (`EditorState` v3): already stores `mode`, `selectionStart`,
  `selectionEnd`, `topOffset` and `encodingOverride`.

What is missing or needs extension:
- `EncodingDetector.detect` reads up to 16 MiB by default; large-text open must be O(1)
  and sample only the first 64 KiB (`EncodingDetector.sampleByteCount`).
- `SearchPattern` only encodes UTF-8, UTF-16 LE and UTF-16 BE (no Windows-1252, ISO
  Latin-1 or Mac Roman) and `Searcher` does not enforce UTF-16 code-unit alignment.
- `EditorItem` has no fast line-length check before allocating `NSTextStorage` for files
  at or under 16 MiB, and `EditorMode.mayLoadText` / `restoreMode` reject files above
  16 MiB.
- There is no sparse line index, no virtualized CoreText text surface, and no
  `WorkspaceKit` factory for `BrowserKit`'s Quick View (`M7b-rendering.md`) to adopt the
  surface in a follow-up.

**Done when** (PLAN.md §6): open and scroll a 4 GiB log file (and a UTF-16 file, plus a
single-line pathological file) smoothly in the running sandboxed app; line-index memory
stays within tens of MB; find, Go to Line, encoding switching, selection, copy and
mode-switching to/from Hex work end to end without stalling the main thread.

## Decisions

### D-a: a measurement spike gates the renderer and indexer (step 0)

Before production commits begin, a throwaway spike (not committed; results recorded here)
validates the two performance- and threading-critical bets on real hardware:
- **Off-main-actor CoreText shaping:** creating immutable `CTLine`s from
  `NSAttributedString`s on a bounded background queue and drawing them on `@MainActor`
  with `CTLineDraw` (including CJK, emoji, combining marks, RTL/bidi, tabs, tinted
  `U+FFFD` placeholders and syntax-colored runs). Verify under Thread Sanitizer and check
  that appearance changes invalidate and re-shape visible rows in < 5 ms with zero file
  re-reads.
- **Hit-testing and selection geometry:** `CTLineGetStringIndexForPosition` and
  `CTLineGetOffsetForStringIndex` over wrapped/split UTF-16 runs, surrogate pairs,
  combining marks and bidi runs.
- **4 GiB sparse line index throughput and memory:** scanning a 4 GiB real-data log file
  and a 4 GiB UTF-16 LE file via `readSequential` (`F_NOCACHE`), measuring scan rate
  (GB/s), checkpoint table size at 64 KiB spacing (target: < 10 MB for 4 GiB, well within
  the tens-of-MB budget in §3), and single-line lookup latency from the nearest
  checkpoint.
- **Visible-viewport draw time:** main-thread CPU time per frame while scrolling 50–80
  visible rows (normal 120-char lines and 16 KiB segmented lines) targeting 120 Hz
  (< 4 ms main-thread CPU per frame).

### D-b: transparent inside Text mode; activation and default mode (`EditorKit`, `TwinPanesCore`)

The mode switcher stays two segments (**Text · Hex**, ⌃⌘T / ⌃⌘H, D69). The large-text
viewer is an internal presentation under `.text`, chosen automatically whenever the
current snapshot exceeds editable TextKit limits:
- `snapshot.length > TextModeLimits.fileByteCount` (16 MiB), **or**
- any line exceeds `TextModeLimits.lineByteCount` (64 KiB).

Routing rules:
- **Opening a text-typed file** (`isTextType`, F4 / Return / double-click / File › Open):
  - Above 16 MiB: opens directly in `.text` using the large-text viewer in O(1) without
    building `TextModeViewController`.
  - At or under 16 MiB: runs a fast off-main-actor scan for encoding and longest line
    length before creating `NSTextStorage`. Within 64 KiB → editable TextKit 2; over
    64 KiB → large-text viewer directly, never allocating `NSTextStorage`.
- **Explicit switch to Text** (from Hex on any file, including non-text-typed files):
  applies the exact same size and line-length routing. Resolves M9a's deferred long-line
  warning item (§9): long-line files open safely in the large-text viewer instead of
  stalling TextKit 2.
- **Size/line transitions after Hex edits:** if a file grows past 16 MiB (or joins a line
  past 64 KiB) in Hex and the user returns to Text, it switches to the large-text viewer;
  if a file shrinks back within both limits, returning to Text uses editable TextKit 2.
- **State restoration (`EditorState` v3):** restoring a tab saved in `.text` no longer
  checks `mayLoadText`; it restores into `.text` (large-text or TextKit as appropriate)
  with its saved `topOffset`, byte selection and `encodingOverride`.

### D-c: unwrapped horizontal scrolling with hard-split pathological lines (`TwinPanesCore`, `TextEditKit`)

Dynamic viewport soft-wrap over 50M lines cannot know total visual row count without
laying out the whole file. Large-text mode is **unwrapped with horizontal scrolling**, and
`Text › Wrap Lines` is disabled while the large-text viewer is active.

To keep memory, layout and horizontal extent strictly bounded even on a 4 GiB file with
zero newlines:
- Every logical line longer than `LargeTextLimits.segmentByteCount` (default **4 KiB**,
  lowered from 16 KiB by step 0 to bound shaped-line memory) is split into continuation
  **visual rows** (segments).
- Splits align to encoding boundaries (never mid-UTF-8 sequence, never mid-UTF-16 code
  unit or surrogate pair; prefer splitting before a code-unit boundary within the segment
  budget).
- Normal lines (≤ 4 KiB) are 1:1 logical line to visual row. Continuation segments render
  a subtle continuation marker (e.g. `↪`) in the line-number gutter instead of repeating
  the line number.
- Horizontal scroll extent tracks the maximum measured pixel width of currently cached /
  visible segments (growing monotonically for the current view width or shrinking on
  retarget), never scanning the whole file.

### D-d: sparse background line index in code units (`TwinPanesCore`)

`SparseLineIndex` indexes a `ByteReading` snapshot off the main actor in chunks via
`readSequential` (`F_NOCACHE`):
- **Code-unit scanning:** scans in the active `TextEncoding`'s code units starting at
  `byteOrderMarkLength`, matching `LineStarts` / `LineEndings` (LF, CR, CRLF = one break;
  a CRLF split across chunk boundaries counts once; a trailing CR without LF is CR).
  Single-byte/UTF-8 encodings use `memchr` for `0x0A` / `0x0D` fast scanning; UTF-16
  also uses `memchr`, then keeps only hits that form a 2-byte aligned LF / CR unit in the
  encoding's byte order (a unit-by-unit loop is six times slower in Debug builds).
- **Checkpoints:** stores one `Checkpoint` roughly every **64 KiB** (`byteOffset: UInt64`,
  `logicalLine: UInt64`, `visualRow: UInt64`), always at a visual-row start, so it needs no
  mid-row or pending-CR state; spacing is at most 64 KiB plus one segment. It also keeps
  `lineStartByte` (a long line begins any distance back) and the CR LF and CR counts before
  it (for resuming).
  - For a 4 GiB file: ~65,500 checkpoints × 48 bytes ≈ **3 MiB**.
- **Exact lookups:**
  - `visualRow → byteRange` and `logicalLine → visualRow`: binary search checkpoints in
    O(log C), then scan forward at most one checkpoint span (≤ 64 KiB +
    `segmentByteCount`) from `ByteReading` (through cached reads, off the main actor).
  - `byteOffset → (logicalLine, visualRow, lineStartByte)`: binary search checkpoints by
    `byteOffset`, then scan forward at most one checkpoint span.
  - Until the index is complete, the last row found and all after it have no answer, as its
    end is unknown (the start of its line is known). A text that got shorter throws.
- **Line-ending counts:** tallied during the same pass (`LineEndingCounts`) at zero extra
  I/O cost, updating the read-only line-ending indicator progressively and on completion.
- **Progressive publishing & cancellation:** publishes immutable checkpoint-table snapshots
  (or progress batches) to `@MainActor` throttled at ~100 ms; cancels immediately on tab
  close, mode switch, encoding change or newer snapshot.
- **Incremental prefix reuse on Hex edits:** when the session's snapshot changes within
  the same `EditBuffer` (and no outside live rewrite occurred), find the first differing
  byte offset between the previous and new `PieceTree` (reusing the tree-diff prefix walk).
  Keep the checkpoints up to the last whose offset plus the row rule's 4-byte lookahead is
  not past `firstChangedByte` and resume background scanning from it. Disk reloads and
  any change of encoding or BOM length restart from `bomLength`.

### D-e: O(1) open and immediate full-file scrolling while indexing (`TextEditKit`)

Opening a 4 GiB file never waits for the sparse line index:
- **Indexed prefix mode:** when scrolling inside the already-indexed prefix (or after
  indexing completes), the vertical scroller operates in exact visual-row space (same
  `Double`-offset virtual scrolling as `HexScrollPosition`), displaying exact line numbers
  in the gutter.
- **Beyond-frontier jump while indexing:** dragging the scrollbar past the indexed
  frontier or pressing End / `⌘↓` immediately switches the viewport anchor to a
  proportional **byte offset** in `bomLength..<snapshot.length`. The prefetch worker
  scans backward from that offset (bounded to `segmentByteCount`, aligned to code-unit /
  UTF-8 lead boundaries) to locate the nearest line or segment start, decodes visible
  rows forward from there, and draws immediately.
  - While anchored past the frontier, the gutter shows `~` (pending line numbers) and the
    status line shows `Indexing lines… NN%`.
- **Seamless lock-in:** once the indexer passes the viewport's anchored byte offset (or
  finishes), the view resolves the current top visible byte offset to its exact
  `visualRow` and locks onto exact row scrolling without shifting the visible text on
  screen. Past the frontier the real cuts of a line longer than a segment are not known,
  so the view must keep its anchored offset as the top row's start to hold that promise.

### D-f: virtualized CoreText surface and `WorkspaceKit` factory for Quick View (`TextEditKit`, `WorkspaceKit`)

`VirtualTextView` (`TextEditKit`) is a custom AppKit virtualized read-only text surface
following `HexView`'s architecture:
- **Data source abstraction:** `VirtualTextContent` (or provider protocol) supplies
  row count / frontier state, line-number labels, raw decoded row text plus styled runs
  (semantic token attributes or `U+FFFD` placeholder spans) and highlight ranges. Two
  implementations are planned:
  1. `LargeTextContent` (M9b): backed by `EditSnapshot` + `SparseLineIndex` +
     `TextDecoder`, emitting placeholder tint runs and `Searcher` find highlights.
  2. `StructuredVirtualTextContent` (M9b factory boundary, ready for `M7b-rendering`
     adoption): backed by `StructuredDocument` + `StructuredSyntaxPalette` colors.
- **Shaping and caching:** visible rows ± prefetch margin are fetched and shaped into
  immutable `CTLine`s on one serial background queue (parallel shaping was no faster).
  `CTLine` is not `Sendable`, so a small immutable `@unchecked Sendable` value carries it
  with its runs' x extents and color roles. Shaped lines live in a byte-budgeted LRU cache
  (**32 MiB**) guarded by `Synchronization.Mutex` so `draw(_:)` never awaits or blocks on
  I/O or shaping. Visible rows are never evicted: a viewport whose rows and prefetch margin
  exceed the budget (a tall window of long colored rows) grows the cache to hold them.
  Pending rows draw blank/placeholder until prefetch lands.
- **Drawing:** never `CTLineDraw` a whole row. `draw(_:)` binary-searches the runs, then
  the glyphs, for the visible x range plus a 64 pt margin (combining marks sit outside
  their run order position) and draws those with `CTRunDraw`.
- **Colors and appearance changes:** lines are shaped with
  `kCTForegroundColorFromContextAttributeName` and a role attribute per colored range;
  `draw(_:)` sets the fill color per run from semantic `NSColor`s. Switching Light ↔ Dark
  is a redraw: no re-shape, no cache invalidation and no file re-reads.
- **Cross-kit factory (`WorkspaceKit`):** defines `VirtualTextPreviewing` and
  `VirtualTextViewerFactory` (paralleling `HexPreviewing` / `HexViewerFactory`, D56) so
  `BrowserKit` can instantiate a `TextEditKit`-backed virtualized viewer for
  `StructuredDocument` via dependency injection from the `TwinPanes` app target, without
  `BrowserKit` importing `TextEditKit` (§4). Switching `QuickView`'s
  `StructuredTextViewController` over to it stays a separate follow-up PR (`M7b-rendering`)
  so M9b stays focused and within PR size limits.

### D-g: read-only UX, encoding switching, header and Text menu (`EditorKit`, `TextEditKit`)

- **Top info banner:** a slim, non-dismissible banner at the top of the large-text view
  states why the file is read-only:
  - Over 16 MiB: *"Read-only viewer (file exceeds 16 MiB text-editing limit)"*
  - Line over 64 KiB: *"Read-only viewer (line exceeds 64 KiB text-editing limit)"*
  - Includes a trailing button: **"Edit in Hex"** when `item.canSave` is true, or
    **"Switch to Hex"** when the file itself is filesystem read-only.
- **Encoding detection and switching:**
  - Opening a large-text file detects encoding from a **64 KiB sample**
    (`EncodingDetector.detect(snapshot, limit: EncodingDetector.sampleByteCount)`),
    preserving BOM and all six encodings (D70) in O(1).
  - `Text › Encoding` and the header Encoding pop-up stay **enabled**. Picking another
    encoding saves `encodingOverride`, invalidates decoded/shaped lines, and restarts
    `SparseLineIndex` if the code-unit layout or BOM length changed.
- **Disabled mutating commands:** while the large-text viewer is active:
  - `Text › Convert to UTF-8…`, `Text › Line Endings` conversion, `Text › Wrap Lines`,
    `Edit › Replace…` / Replace actions, `Edit › Undo` and `Edit › Redo` are disabled
    (Undo/Redo remain available in Hex mode).
  - The header Line Endings pop-up is disabled (displaying the detected/indexed dominant
    line ending read-only, or `—` until known).
  - Typing, Paste and Cut beep without mutating the session.
- **Status line:** shows `Line N, Column C` (or `~` while past the indexed frontier, with
  `Indexing lines… NN%`), selection length when non-empty (bytes / capped character count),
  encoding name and line-ending kind (matching `TextStatus` conventions).

### D-h: byte-offset selection, bounded Copy, and Go to Line (`TextEditKit`, `EditorKit`)

- **Selection model:** represented as anchor + head **file byte offsets**
  (`Range<UInt64>` in `bomLength..<snapshot.length`), mapped to/from UTF-16 offsets inside
  each visible decoded segment via `TextByteMap` (or per-segment byte-offset array, ≤ 4
  KiB per segment so mapping is O(1) and negligible).
  - Selection and highlight rects are the union of per-grapheme caret offsets, so bidi
    ranges draw as several rects (step 0).
  - Switching Text ↔ Hex carries the exact byte selection in O(1).
  - Supports click, drag (including autoscroll), Shift-click, double-click word selection,
    triple-click visual/logical line selection, keyboard caret/scroll movement (arrows,
    Option/Cmd arrows, Home/End, PageUp/PageDown, Shift extensions), `⌘A` Select All
    (O(1): `bomLength..<snapshot.length`) and `⌘E` Use Selection for Find (capped at
    `SearchPattern.maxLength`).
- **Copy (`⌘C`):** decodes the selected byte range on a background queue (reusing the
  `ClipboardWork` pattern, D66) with a **16 MiB source-byte limit** matching Hex. A
  selection larger than 16 MiB is refused with a beep and a clear status message (never
  truncated silently or read on the main actor). Invalid bytes copy as plain `U+FFFD`,
  matching M9a.
- **Go to Line (`⌘L`):** reuses `LineColumn.parse` (`line` or `line:column`).
  - If the target line is within the indexed prefix: resolves immediately via
    `SparseLineIndex`, places the caret (clamping column with `LineColumn.scanLimit`),
    scrolls the line into view and focuses the view.
  - If the target line is past the current indexed frontier: queues a pending jump and
    shows `Going to line N… (indexing NN%)` in the status line; jumps automatically as
    soon as the indexer reaches line `N` (or clamps to the final line at EOF). Any manual
    scroll, click, Escape, encoding change or mode switch cancels the pending jump.

### D-i: `Searcher`-based Find in large-text mode (`TwinPanesCore`, `EditorKit`)

- **Encoding support and UTF-16 alignment (`TwinPanesCore`):**
  - Extend `SearchPattern.text(_:encoding:ignoringCase:)` to accept `TextEncoding` (all
    six encodings: UTF-8, UTF-16 LE/BE, Windows-1252, ISO Latin-1, Mac Roman), throwing a
    clear `ParseError.unencodable` when the query contains a character the file's active
    encoding cannot represent.
  - Add optional code-unit alignment (`alignment: Int` + `alignmentOffset: UInt64`, i.e.
    stride 2 starting at `bomLength` for UTF-16 LE/BE) to `Searcher` so UTF-16 searches
    never match across misaligned half-units.
- **Find bar UX (`EditorKit`):**
  - In large-text mode, `FindBarView` hides `kindPopUp`, `Whole Word`, `Regular
    Expression` and the Replace row (`⌥⌘F` beeps/is disabled); keeps Find field,
    `Ignore Case`, Previous/Next, `Find All`, status label, progress bar and Cancel (Esc).
  - Searches run via `Searcher` on the existing search pool over `snapshot` in the
    viewer's active `TextEncoding`, with progress, cancel, wrap-around and stale-result
    handling identical to Hex find.
  - `Find All` (capped at `Searcher.defaultLimit` = 100,000) stores sorted byte ranges
    `[Range<UInt64>]`; `VirtualTextView` binary-searches the highlights intersecting each
    visible segment's byte range in O(log n) and draws highlight rects behind `CTLine`.
  - Jumping to a match selects its byte range and reveals it immediately (using the
    indexed row if within the frontier, or byte-offset jump per D-e if past the frontier).

### D-j: file drops and responder routing (`TextEditKit`, `EditorKit`)

- Dropping a file onto `VirtualTextView` forwards to the main window to open the file,
  matching `ComposingTextView+FileDrops` (§4.11).
- Standard responder actions (`copy:`, `selectAll:`, `editorFind:`, `editorFindNext:`,
  `editorFindPrevious:`, `editorFindAll:`, `editorUseSelectionForFind:`, `goToOffset:`,
  `showHexMode:`, `readTextAsEncoding:`) route through `HexEditorViewController` and the
  command registry (D21).

## Commit sequence

Each commit is one logical change targeting ≤250 changed lines (hard limit 350), written
interface → failing tests → implementation, verified with `scripts/verify.sh --affected`
(and `--tests-tsan` for concurrency steps).

### Part A: spike and Core foundations (`TwinPanesCore`)

- [x] 0. **Spike (uncommitted measurements):** validate off-main-actor CoreText `CTLine`
      shaping under TSan, `CTLine` hit-testing on Unicode/CJK/bidi/tabs, 4 GiB sparse
      line-index throughput/memory (UTF-8 and UTF-16 LE) and 120 Hz draw budget. Record
      results in this file and confirm `segmentByteCount` (16 KiB) and checkpoint spacing
      (64 KiB). Done: spacing confirmed, segment size revised to 4 KiB.
- [x] 1. **Core: `EncodingDetector` bounded sample & fast longest-line scan** (D-b, D-g):
      expose O(1) 64 KiB sample detection helper and a fast streaming `TextLineScanner`
      (code-unit max line length over ≤ 16 MiB snapshots without decoding to `String`).
      Unit tests for BOM, UTF-8, UTF-16 LE/BE, single-byte encodings and CRLF boundaries.
- [x] 2. **Core: `SearchPattern` all six encodings & `Searcher` code-unit alignment**
      (D-i): encode patterns for all `TextEncoding` cases with `unencodable` error, and
      enforce `(offset - bomLength) % stride == 0` in `Searcher` (forward, backward, all,
      chunk boundaries). Unit tests including misaligned UTF-16 false-positive traps.
- [x] 3. **Core: `SparseLineIndex` data model & code-unit scanner** (D-c, D-d):
      checkpoint table, LF / CR / CRLF scanning in code units (`memchr`, keeping only
      aligned hits for UTF-16), hard-splitting lines past `segmentByteCount`
      without splitting UTF-8 sequences or UTF-16 surrogate pairs, and `LineEndingCounts`.
      Unit tests across chunk boundaries, empty files, trailing CR/LF, pathological
      newline-free runs, and UTF-16 LE/BE.
- [x] 4. **Core: `SparseLineIndex` lookups & incremental prefix reuse** (D-d, D-e):
      `visualRow ↔ byteRange`, `logicalLine → visualRow`, `byteOffset → line/row`,
      bounded backward alignment for beyond-frontier byte jumps, and `PieceTree`
      first-changed-byte prefix reuse. Unit + fuzz tests comparing indexed lookups against
      a reference line model across random chunk sizes and edits.
- [x] 5. **Core: `BackgroundLineIndexer`** (D-d): cancellable background indexer on a
      bounded queue streaming via `readSequential`, publishing throttled immutable index
      snapshots and progress, with deterministic test doubles (no sleeps) + TSan tests.

### Part B: virtualized text surface & cross-kit boundary (`WorkspaceKit`, `TextEditKit`)

- [x] 6. **WorkspaceKit: `VirtualTextPreviewing` & `VirtualTextViewerFactory`** (D-f):
      protocol contract for `StructuredDocument`-backed virtualized text previews
      (paralleling `HexViewerFactory`, D56), with unit tests for the boundary types.
      As built: two protocols with no behaviour of their own, so no unit tests here (they
      could not fail); step 10 tests the implementation.
- [x] 7. **TextEditKit: `VirtualTextLineShaper` & bounded `CTLine` cache** (D-f):
      background shaping of `VirtualTextRow` (decoded text + placeholder/syntax color
      spans) into immutable `CTLine`s with color roles resolved at draw time,
      `Mutex`-guarded byte-budgeted LRU cache and TSan tests.
      As built: tabs stop every 28 pt along the whole row (the default stops end after
      twelve); a line's cost is estimated from step 0's heap figures; the cache has no
      invalidation, so changed content takes a new one.
- [x] 8. **TextEditKit: `VirtualTextScrollState` & `VirtualTextView` drawing** (D-c,
      D-e, D-f): dual-anchor virtual scroll state (exact row mode + beyond-frontier byte
      jump + seamless lock-in), horizontal scroll extent, line-number gutter (with
      continuation `↪` and pending `~`), highlight rects, visible-glyph `CTRunDraw`
      rendering with draw-time colors,
      file-drop forwarding. Unit tests for scroll math and lock-in stability.
      As built: past the exact rows the state holds the top by byte and scrolls within the
      rows the content cut around it. Lock-in waits until the index also fills the view,
      and an anchor inside an exact row stays the top row's start until that row leaves
      the top. The viewport has one content request out at a time, loads a view of rows
      each side, and fetches the exact rows before locking in so none blank. A failed or
      short answer is not asked again until more is indexed or the view's height changes.
      The view's horizontal extent is the widest row loaded since its content was set, so it
      never shrinks while scrolling. Placeholders get the editable text mode's tinted
      background, and `StructuredSyntaxPalette` moved to `WorkspaceKit` so both kits use it.
      A palette color is made on each request, so `draw(_:)` resolves each role once a
      frame: 80 rows of 4 KiB with a color span every 24 characters, drawn into a bitmap
      context (Debug, 1400 pt, Retina), took 5.2 ms median of main-thread CPU, against
      7.1 ms resolving per run; plain rows take 2.5 ms.
      Each row carries its gutter label, outside its cached shaped line, so a `~` row and
      the numbered row at the same byte share it; a pinned row keeps its exact row's label.
      The gutter fits the lines found so far (the extent's `lineCount`), so it can widen
      while indexing. Its labels are CoreText lines: 80 of them take 0.6 ms of main-thread
      CPU a frame, against 1.8 ms with `NSString.draw` (same conditions).
      A row also brings its highlights in UTF-16 units, so the content maps byte ranges off
      the main actor (D-i's search of the sorted byte ranges is thus the content's); when
      they change it says so and the rows shown are asked for again. Their x extents are
      measured on the shaping queue and cached with the line, which is not shaped again
      (about 1 ms for a highlighted 4 KiB row, Debug), so `draw(_:)` only fills those in
      view: 80 such rows with 171 highlights each drew in 4.1 ms, against 3.4 ms with none
      (Debug, 1400 pt, Retina bitmap). All backgrounds are filled before any glyph. The
      highlight is `findHighlightColor` at 40% over the text background, opaque over a
      placeholder's tint; in full, white text is unreadable on it in Dark.
      Drops need no code: the view registers no dragged types, so AppKit hands a file drag
      to the window (D-j). Step 13 must check that in the running app.
- [x] 9. **TextEditKit: selection, hit-testing, keyboard navigation & bounded Copy**
      (D-h): byte-offset selection, `CTLine` hit-testing, drag/shift/double/triple-click,
      arrow/Page/Home/End navigation, O(1) `⌘A`, background `⌘C` capped at 16 MiB with
      refusal callback. Unit tests for selection mapping over Unicode/placeholders and
      copy cap enforcement.
      Delivered in four parts (selection model and painting; pointer; keyboard and reveal;
      Copy). Part 1 as built: a row carries `byteOffsets` (one file byte per UTF-16
      boundary, a placeholder's one `U+FFFD` spanning all its bytes), so mapping is a
      binary search per row, off no I/O; the selection is `VirtualTextSelection` (anchor
      and head in bytes), set by `select(_:)` or `⌘A`, which just takes `extent.textBytes`.
      Selected rows paint one rectangle each and the caret a bar in the first responder;
      `VirtualTextWords` holds the word boundaries the later parts use.
      Part 2 as built: the pointer finds its row among the rows loaded and their cached
      `CTLine`s, so a drag never refetches. A double-click takes a run of letters/digits, of
      other characters, or of spaces; a triple-click or a click in the gutter selects the
      visual row (a logical line may reach rows not loaded), and a drag from either goes by
      rows. Shift-click keeps the anchor. Holding the pointer beyond the text autoscrolls
      at 30 Hz (`autoscrollStep()`), and the view accepts first responder so the caret and
      the emphasized selection colour show.
      Part 3 as built: keys reach the standard commands through `interpretKeyEvents`, and
      motions use only loaded rows (far from the caret, page keys take it along and others
      that need its row reveal it first). Left, right and word motion are logical, not
      visual: a byte offset cannot say which side of a direction change a caret is on.
      Home, End and page keys move the caret too. Paragraph and `moveForward:`/
      `moveBackward:` are not handled.
      Part 4 as built: `⌘C` refuses a selection over `maxCopyBytes` before any read, then
      asks `VirtualTextContent.copyText(of:)`; refusals and failures beep and reach
      `onCopyRefusal`. Only the newest Copy's answer is written, and none after a change of
      content. A reveal that jumps to rows not loaded scrolls sideways once its row is.
      Step 10 implements `copyText` (off the main actor, one read at a time, D66; plain
      `U+FFFD` for what does not decode), tests it and shows refusals in the status line.
- [x] 10. **TextEditKit: `LargeTextViewController` & `StructuredVirtualTextAdapter`**
      (D-f, D-g): controller hosting the slim non-dismissible read-only info banner +
      `VirtualTextView`, wired to `EditSnapshot`, `BackgroundLineIndexer`, encoding
      re-read, pending `⌘L` Go to Line queue, and the `VirtualTextViewerFactory`
      implementation for `StructuredDocument` (verified in unit tests; QuickView switch
      deferred to M7b follow-up).
      Deferred from step 8: an already indexed text must open on exact rows, so that `~`
      never appears (now it shows for one locate-and-fetch round trip).
      Step 10, part a as built: `VirtualTextRow(decoding:from:as:label:)` makes a row from
      one segment's bytes, line ending included, with `TextDecoder`'s placeholders as spans
      and `byteOffsets` from `TextByteMap.boundaryByteOffsets(in:)`. Its `id` is the start
      shifted 16 bits over the byte count; highlights are left to the content. A 4 KiB row
      takes 0.05 to 0.09 ms in Release and up to 4 ms in Debug.
      Step 10, part b as built (the Core lookups the file-backed content uses):
      `SparseLineIndex.rows(_:in:)` reads a range of exact rows at once, and
      `rows(around:before:after:in:)` cuts byte ranges past the frontier. The latter
      replaces D-e's backward scan from the offset (`approximateRowStart`), whose cuts moved
      with the offset asked: the text is divided into blocks of the checkpoint spacing, each
      anchored at its first line start, or at its own start where one line covers it, and
      the row rule cuts from anchor to anchor. So cuts depend on the text alone, and lines
      of at most 64 KiB are cut as the index cuts them.
      Step 10, part c as built: `LargeTextContent` is the file-backed content. Rows and
      lookups run on a queue of its own and Copy on one app-wide serial queue (D66), each
      over an `IndexedText` value of the source and the index at the time of the request.
      `update(_:)` takes a later index of the same reading of the file; another encoding or
      snapshot takes a new content. Running the indexer and re-reading remain.
      Step 10, part d as built: `LargeTextReader` picks the encoding (the 64 KiB sample or
      the override) off the main actor, makes a new content for every reading and indexes
      into it; a later `read` or `stop()` supersedes it. A `LargeTextVersion` carries the
      buffer and outside-rewrite count, so an index is reused up to the first changed byte
      only where the trees compare, and an unchanged text's content starts complete. The
      view still opens any content by byte (`VirtualTextViewport.init`), so `~` remains to
      be fixed there.
      Step 10, part e as built: a viewport over a complete content opens on exact rows.
      `LargeTextViewController` puts the banner over a `VirtualTextView` and a
      `LargeTextReader`; the host gives it the reason, whether the file can be saved, the
      button's action and each `LargeTextVersion`. `read` blanks the surface until the new
      content is made, then restores the selection and the top byte (`place`, which Hex and
      a saved tab can also set); `stop()` ends the reading. A top other than the start is
      restored by byte, so `~` shows until it locks in.
      Step 10, part f as built: the controller's `status` (`LargeTextStatus`, with
      `onStatusChange`) holds values for the host to word. The position is the selection's
      start, as in editable text mode; it and the character count are looked up off the main
      actor, one lookup at a time, reading at most `LineColumn.scanLimit` code units each.
      Step 10, part g as built: `goToLine(_:)` looks the caret up off the main actor, from
      the line's start and at most `LineColumn.scanLimit` code units along it, and asks
      again as the index moves on until the caret's row is exact. `status.awaitedLine` is
      set only while the line itself is not found. It focuses the text at once, and a
      click, scroll, key move, Select All, Escape (which still goes on up the responder
      chain), `read`, `stop` or setting `place` drops the wait; so does indexing that
      fails short of the line. A target out of view opens by byte, so `~` shows until it
      locks in, near the frontier until the index also fills the view.
      Step 10, part h as built: `StructuredVirtualTextViewerFactory` makes a
      `StructuredVirtualTextAdapter`, which shows a `StructuredVirtualTextContent` made off
      the main actor; no app code uses it yet. The content's byte offsets are those of the
      text in UTF-16 LE, so the file-backed line index and row decoding serve it unchanged,
      a long line is cut every 2,048 units and the whole text has exact rows from the start.
      Tokens only color: `.header` is not bold as in Quick View, plain text does not wrap
      and the gutter numbers lines. The `M7b-rendering` follow-up settles those three.
      Known edge for step 11, which first carries a selection over from Hex: a caret inside
      a character, or between CR and LF, reports a column one higher than where it is
      drawn, as the count decodes the line only up to that byte.

### Part C: editor integration, Find & verification (`EditorKit`, `TwinPanes`)

- [ ] 11. **EditorKit: route large & long-line files to `LargeTextViewController` in
      Text mode** (D-b, D-g): wire `EditorItem` / `HexEditorViewController` to choose
      large-text vs. TextKit 2 transparently under `.text` (default mode, manual mode
      switch, state restoration, Hex-edit sync with prefix reuse, menu validation
      disabling mutating Text commands and Undo/Redo, status line updates, and the
      banner's "Edit in Hex" / "Switch to Hex" button). User-facing controls are live and
      manually testable on real 4 GiB files from this commit onward.
      Delivered in four pull requests: (1) files over 16 MiB show in the viewer on a switch
      to Text and on session changes, with the banner button and the commands off; (2) lines
      over 64 KiB (measured off the main actor) route likewise, and large text files open
      in Text by default; (3) the status line (position, selection, indexing progress,
      encoding, line endings), and a saved tab back in the viewer at its place; (4)
      Text › Encoding and the header pop-ups in the viewer, routing again on a new
      encoding.
      Part 1 as built: the length alone picks the surface, so nothing is read first. The
      editable view, if built, stays hidden behind the viewer, and no command sees it. The
      viewer stops on leaving Text and reads again on return; a selection made in Hex goes
      to the top row, without a sideways scroll. Find and Go to Line are off until step 12,
      and the status line reports only a read failure or a refused Copy. Until part 2,
      long-line files are treated as before and files over 16 MiB still open in Hex; a saved
      tab of one comes back in Hex.
- [ ] 12. **EditorKit: `Searcher`-based Find, Find All & `⌘L` Go to Line in large-text
      mode** (D-h, D-i): `FindBarView` large-text mode state (hiding Whole Word / Regex /
      Replace), `Searcher` dispatch in active `TextEncoding` with UTF-16 alignment,
      `Find All` visible-line highlighting, `⌘E` selection-to-find, and `⌘L` queued jump.
      Integration tests covering UTF-8, UTF-16, CP1252, wrap-around, cancel and stale
      results after Hex edits.
- [ ] 13. **Smoke: real-app large-text verification** (PLAN.md §6, §7): sandboxed smoke
      checks on:
      - a sparse 4 GiB log file (O(1) open in Text by default, immediate beyond-frontier
        jump to tail before/during indexing, lock-in, smooth scrolling under the stall
        gate, memory footprint within tens of MB, `⌘L` Go to Line, `Searcher` Find & Find
        All, switch to Hex and back preserving selection);
      - a real-data multi-MB UTF-16 LE/BE file (BOM, code-unit line counting, aligned
        Find, encoding re-interpretation);
      - a ≤ 16 MiB single-line file > 64 KiB (routes directly to large-text viewer with
        continuation gutter markers, no TextKit stall);
      - Copy cap refusal (> 16 MiB selection) and valid copy across uncached lines;
      - Hex edit + return to Text verifying incremental re-index and updated text;
      - state restoration returning a large-text tab in `.text` at its saved position.
- [ ] 14. **Docs:** update `docs/PLAN.md` (new decisions D74+, §4 architecture tables,
      §4.10 As built, §6 M9b row, §9 resolved long-line warning and any new deferred
      items), `README.md`, `docs/DEVELOPMENT.md` if layout changed, and freeze this plan's
      status.

## Step 0 results

Measured 2026-12-07 on an M1 Max (64 GB, macOS 27.2, Swift 6.4, built-in 120 Hz display)
with throwaway code outside the repository, unsandboxed, on a desktop in normal use. Test
files were 4 GiB non-sparse files made by repeating the system's install log (about 157
bytes a line), converted to UTF-16 LE for the second, with newlines replaced by spaces for
the third, and written with `F_NOCACHE`. UTF-16 BE and a slow volume were not measured.

**Line index** (`ByteSource.readSequential`, 4 MiB chunks, 64 KiB checkpoints):

| 4 GiB file | Release | Debug | Checkpoint table | Peak footprint |
|---|---|---|---|---|
| UTF-8, 27.4M lines | 2.7 GB/s (1.6 s) | 1.2 GB/s | 1.50 MiB (2 MiB reserved) | 18 MiB |
| UTF-16 LE, 13.7M lines | 3.0 GB/s (1.4 s) | 1.6 GB/s | 1.49 MiB | 18 MiB |
| UTF-8, no newlines | 3.5 GB/s (1.2 s) | 3.5 GB/s | 1.50 MiB | 18 MiB |

- The UTF-8 line count matches `wc -l`. These runs split rows at 16 KiB; the table size
  follows the checkpoint spacing, not the segment size.
- Row lookup (binary search, cached read, forward scan): p50 0.27 ms, p99 0.40 ms, worst
  0.8 ms in Release. 16 KiB spacing gives p50 0.13 ms for a 6 MiB table; 256 KiB gives
  0.40 ms for 0.4 MiB. **64 KiB spacing is confirmed.**
- A UTF-16 unit-by-unit scan reached only 1.3 GB/s in Release and 0.25 GB/s in Debug.
- 1 MiB chunks scan at 2.2 GB/s; 16 MiB chunks at 3.2 GB/s but with a 57 MiB footprint.

**Shaping and drawing** (11 pt monospaced, 80 visible rows, 1400 pt wide, Retina). "Plain"
is the large-text case; "colored" has a color span every 24 characters, as structured
previews do. Draw times are p95 main-thread CPU per frame: on screen while scrolling, and
into a bitmap context, which includes all rasterization; each is the worse of two runs.

| Row bytes | Shape per row, plain / colored | Heap per row, plain / colored | On screen | Bitmap |
|---|---|---|---|---|
| 120 | 0.01 / 0.02 ms | 6 / 11 KiB | 0.8 / 1.6 ms | 2.0 / 2.8 ms |
| 1 KiB | 0.02 / 0.15 ms | 41 / 88 KiB | 1.1 / 2.8 ms | 3.2 / 4.7 ms |
| 4 KiB | 0.09 / 0.6 ms | 161 / 347 KiB | 1.1 / 3.0 ms | 3.2 / 4.7 ms |
| 16 KiB | 0.25 / 2.3 ms | 609 KiB / 1.3 MiB | 1.2 / 2.9 ms | 3.3 / 4.7 ms |

- With visible-glyph drawing (D-f) on-screen frames stay within the 4 ms budget at every
  size. Colored rows of 1 KiB and more can exceed it by up to 0.7 ms in a bitmap context.
- The display link delivered 87–120 fps over two runs on the busy desktop, so sustained
  120 Hz is not proven; check it with Instruments on the real view (Verification).
- `CTLineDraw` of whole rows fails: at 1 KiB colored 9 ms a frame; at 16 KiB 126 ms
  colored, and 5 fps even for plain rows.
- Re-shaping 80 rows after an appearance change with colors baked into the lines took
  1.3 ms at 120 bytes, but 7 ms at 1 KiB, 26 ms at 4 KiB and 98 ms at 16 KiB, over the 5 ms
  target. With draw-time colors the switch costs one redraw (the table above).
- **Segment size is revised to 4 KiB.** Speed allows 16 KiB, but 80 visible 16 KiB rows
  hold 48 MiB of shaped lines (105 MiB colored), far past the planned 8 MiB cache. At
  4 KiB they hold 13 MiB (27 MiB colored), hence the 32 MiB budget. Keeping 16 KiB would
  need a budget of 64 MiB for plain rows alone.
- Clipped drawing matched `CTLineDraw` pixel for pixel on 4,000-unit lines of ASCII, tabs,
  CJK, supplementary-plane, Hebrew, Arabic, combining-mark and placeholder text once the
  margin was added. Lines with color emoji differ in emoji edge pixels; magnified they
  look the same, and the cause was not found.
- Off-main shaping with main-thread drawing across 20 theme flips ran clean under Thread
  Sanitizer. It instruments the spike's code, not CoreText's internals.

**Hit-testing and selection geometry** (ASCII, tabs, CJK, emoji sequences, combining
marks, surrogate pairs, Hebrew, Arabic, placeholders):

- `CTLineGetStringIndexForPosition` never returned an index inside a surrogate pair or a
  grapheme cluster.
- In bidi lines, offsets are not monotonic in string order, a direction boundary has two
  caret offsets, and one index per sample did not survive offset → index. Selection must
  not be one rectangle from the start offset to the end offset: take the union of the
  caret offsets from `CTLineEnumerateCaretOffsets` per grapheme cluster (a lookup per
  UTF-16 unit leaves gaps in emoji and combining sequences).
- Cost on a 4 KiB row: index or offset query under 0.04 ms, caret enumeration 0.3 ms
  (1.6 ms at 16 KiB), so enumerate only the partly selected rows.

## Out of scope

- Editing inside the large-text viewer (read-only per PLAN.md §4.10; editing huge files
  stays in Hex mode for now).
- Dynamic viewport soft-wrapping (`Wrap Lines`) in large-text mode (D-c).
- Regular-expression or Whole Word search in large-text mode (D-i; plain-text `Searcher`
  per PLAN.md §4.10).
- Switching `BrowserKit`'s `StructuredTextViewController` over to
  `VirtualTextViewerFactory` (the factory and colored-span surface land in M9b; the
  QuickView switchover and M7b fixture smoke gates land in the `M7b-rendering` follow-up).
- Markdown mode (M9c) and user-configurable threshold/font preferences (M10).

## Review decisions

All settled during design review (2026-12-07):

1. **Activation & mode switcher (D-b):** transparent inside Text mode (`Text | Hex`
   stays 2 segments); files > 16 MiB or with any line > 64 KiB use the large-text viewer
   under Text, and large text-typed files default to Text on open/F4.
2. **Line wrapping & pathological lines (D-c):** unwrapped with horizontal scroll +
   hard-split lines past 4 KiB (16 KiB before step 0) into continuation segments (`↪`
   gutter); `Wrap Lines` disabled in large-text mode.
3. **Scrolling during indexing (D-e):** immediate full-file jump past the indexed frontier
   by byte offset (pending `~` gutter + indexing % in status), locking cleanly to exact
   row scrolling at the same visible byte once indexed.
4. **Relationship to `M7b-rendering` (D-f):** design `VirtualTextView` to accept
   syntax-colored spans and expose a `WorkspaceKit` factory so QuickView can adopt it in
   a follow-up, without mixing QuickView's switchover into M9b.
5. **Find capabilities (D-i):** plain-text `Searcher` in the active encoding (all 6
   encodings + UTF-16 code-unit alignment), Ignore Case, Next/Prev, Find All (capped,
   visible-line highlights), progress & cancel; disable/hide Whole Word, Regex and
   Replace.
6. **Read-only UX & header/menu (D-g):** slim non-dismissible top banner stating why
   read-only with an "Edit in Hex" ("Switch to Hex" if filesystem read-only) button;
   Encoding switching enabled (64 KiB sample on open); mutating Text commands disabled.
7. **Selection, Copy & Go to Line (D-h):** byte-offset selection (carries across Text ↔
   Hex, O(1) Select All), background Copy capped at 16 MiB (refuses over-limit with status
   message), `⌘L` queues a pending jump if the target line isn't indexed yet.
8. **Hex edits & Undo/Redo (D-d, D-g):** incremental checkpoint prefix reuse on Hex edits;
   Undo/Redo disabled while in the read-only large-text viewer.
9. **Execution strategy (D-a):** start with a short step 0 measurement spike before
   production commits.

## Verification

- **Automated:** run `scripts/verify.sh --affected` before each local commit,
  `scripts/verify.sh --tests-tsan` on every concurrency step (indexers, shaping cache,
  searcher), and `scripts/verify.sh --full` before pushing, verified across macOS 15, 26
  and 27 in CI. Every `swift test` run must pass `scripts/check-test-runs.sh`, and smoke
  must print `SMOKE OK`.
- **Large-file hygiene:** use sparse 4 GiB files (`truncate -s 4G` with patterned header,
  mid-file and tail blocks) in CI smoke tests so runner disk usage stays tiny, and real
  non-sparse patterned files in step 0 and local performance measurements (PLAN.md §7).
- **By hand:** real 4 GiB log file scrolling on ProMotion (120 Hz Instruments Time
  Profiler + Allocations check), slow USB volume beyond-frontier tail jump, Light/Dark
  switching mid-scroll, and CJK/emoji/bidi selection visual check.
