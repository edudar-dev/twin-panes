# Editors & Viewers

## Editor Item and Mode Routing

`EditorItem` (`WorkspaceItem`) hosts one `EditorSession` with a uniform two-way toolbar mode switcher (**Text · Hex**; `⌃⌘T`, `⌃⌘H`), an inline find bar, mode-specific header controls, and a per-panel status line (`D69`):

- **Default mode on open:** Recognized Markdown files (`.md`, `.markdown`, or `net.daringfireball.markdown`) open in **Text** (Markdown source highlighting applies up to **3 MiB** with lines within the editable limit; above that they edit as plain text, or in the read-only large-text viewer above its size or line-length limits); other `UTType.text`-conforming files open in **Text** (routing automatically to the read-only large-text viewer above size or line-length limits); all other files open in **Hex**.
- **Shared state across modes:** Switching modes preserves unsaved edits, undo history, dirty state, and selection (mapping between byte offsets and UTF-16 character offsets or `LargeTextPlace`).
- **Restoration:** `EditorState` (version `4`) persists mode, byte selection, scroll position (`topOffset` or `LargeTextPlace`), hex options, insert/overwrite mode, line wrapping, encoding override, `markdownLayout`, and `markdownSplitFraction` (clamped to `0.15...0.85`, default `0.5`); versions `1`–`3` decode cleanly (v3 `"markdown"` modes restore as `.text`, `D63`).

> **Intentional limitation:** Constructing an `EditorItem` tab currently takes ~95 ms main-thread CPU on Debug builds due to eager find-bar/inspector layout ([#149](https://github.com/edudar-dev/twin-panes/issues/149)).

## Hex Mode

- **Virtualized view (`HexView`):** Window-sized custom `NSView` scrolling by `Double` pixel offset over 64-bit offsets with `VirtualScrollers` (`WorkspaceKit`), wheel/momentum support, and automatic horizontal scrolling for wide layouts. Scrollers adopt `NSScroller.preferredScrollerStyle` and update live on `NSScroller.preferredScrollerStyleDidChangeNotification`: `.overlay` overlays the trailing/bottom edges without reserving track space, fades in on wheel, scroller interaction, or track hover, auto-hides when idle, and passes clicks through when hidden; `.legacy` reserves track width/height and stays visible. Pre-shapes printable ASCII, Latin-1, hex digits, and placeholder dots in `HexGlyphTable` on font changes (`CTFontDrawGlyphs`). Drawing reads only prefetched viewport rows and `modifiedRanges` highlights without disk I/O.
- **View options (`D18`):** Per-tab bytes per row (`8`, `16`, `32`, or `autoFit`), offset base (`hex`, `decimal`, `both`), byte grouping (`1`, `2`, `4`, `8`), text-column encoding (`ASCII`, `Latin-1`; `UTF-8`, `UTF-16`, and `EBCDIC` are tracked in [#18](https://github.com/edudar-dev/twin-panes/issues/18)), and `Go to Offset…` (`⌘L`).
- **Insert vs. Overwrite editing (`D62`, `D63`):** Tabs default to insert mode (bar cursor, EOF cursor allowed, `Edit › Insert Mode`, Insert key / `NSHelpFunctionKey`, and header switcher). The first hex nibble inserts a zero-low-nibble byte; the second fills its low nibble. `Backspace`/`Delete` remove bytes in insert mode and write implicit `.zeros` pieces in overwrite mode (`D66`). Selections are half-open (`anchor..<cursor`) in insert mode and endpoint-inclusive in overwrite mode.
- **Bounded clipboard (`D66`):** Cut, Copy (`Copy as Hex`, `Copy as Text`), and Paste parse and format on a serial background queue (`ClipboardWork`) with a **16 MiB decoded limit** (`HexCopy.maxBytes`). Selections exceeding 16 MiB offer `Save Selection…` instead of Copy. Streamed pastes above 16 MiB and Insert from File are tracked in [#22](https://github.com/edudar-dev/twin-panes/issues/22).
- **Data Inspector (`⌥⌘I`):** Toggleable trailing panel decoding up to 8 bytes at the cursor (signed/unsigned 8/16/32/64-bit integers, Float16/32/64, binary, UTF-8/UTF-16 characters, Unix/Mac/FILETIME dates as ISO 8601 UTC) with an endianness toggle and non-superseding `ByteSource.prefetch` reads.

## Editable Text Mode

- **Thresholds:** Available for files `<= 16 MiB` (`TextModeLimits.fileByteCount`) whose longest line is `<= 64 KiB` (`TextModeLimits.lineByteCount`, measured in UTF-8 bytes of decoded text).
- **TextKit 2 surface (`D71`):** Uses `NSTextView` with `NSTextContentStorage`, `NSTextLayoutManager`, an `NSRulerView` line-number gutter backed by incremental `LineStarts`, `Wrap Long Lines` toggle, and file-drop forwarding to the window. Smart substitutions, spell checking, system find bar, and `NSTextView`'s native undo manager are disabled so `EditorSession.UndoStack` remains the sole history.
- **Encodings and lossless invalid bytes (`D70`):** Supports UTF-8, UTF-16 LE/BE, Windows-1252, ISO Latin-1, and Mac Roman. Detection checks BOM and full UTF-8 validity up to the 16 MiB text limit (or a 64 KiB prefix in the large-text viewer), then samples up to 64 KiB in order: BOM-less UTF-16 null-byte heuristic -> mostly valid UTF-8 -> Foundation heuristic -> Windows-1252 fallback. Undecodable bytes display as tinted `U+FFFD` placeholders mapped back to original bytes via `TextByteMap`; untouched invalid bytes survive edits and saves verbatim.
- **Encoding & line-ending commands (`D72`, `D73`):** `Text › Encoding` and the header pop-up reinterpret the same bytes (recorded per version in `RecordedEncodings`). Typing or pasting unrepresentable characters beeps and offers `Convert to UTF-8…`. `Convert to UTF-8…` (refused on UTF-16 files containing placeholders) and `Line Endings` (`LF` / `CRLF` / `CR`) rewrite the file as one undoable edit.
- **Sync invariants:** Marked IME composition stays local until committed; `TextTreeDiff` applies changes `<= 1 MiB` as one storage edit and larger changes or disk reloads as full decodes (invalidating TextKit 2 layout before reuse).

> **Intentional limitations:** Multi-range / >1 MiB neighbourhood re-decoding gaps, IME multiline ruler staleness, and live external-write / initial-load save edge cases are tracked in [#148](https://github.com/edudar-dev/twin-panes/issues/148); per-tab `NSTextContentStorage` rather than cross-view sharing is tracked in [#26](https://github.com/edudar-dev/twin-panes/issues/26).

## Read-Only Large-Text Viewer

Files exceeding `16 MiB` or containing any line over `64 KiB` open inside Text mode in the read-only `LargeTextViewController` (`D75`), displaying a banner explaining the limit and offering **Switch to Hex** for editing:

- **Background sparse line index (`D76`):** `BackgroundLineIndexer` allows at most **2 concurrent indexers app-wide**, scanning code units in the active encoding (aligned for UTF-16 LE/BE), splitting lines above `LargeTextLimits.segmentByteCount` (`4 KiB`) into continuation rows, checkpointing every `64 KiB` (`LargeTextLimits.checkpointByteSpacing`), and throttling snapshot/progress updates to `100 ms`. Unchanged index prefixes are reused after Hex edits.
- **Virtual rendering & bounded commands (`D77`):** `VirtualTextView` renders visible lines using `VirtualTextLineShaper` and a `Mutex`-protected `ShapedLineCache` (`D2`), and shares `VirtualScrollers` (`WorkspaceKit`) with `HexView` to respect `NSScroller.preferredScrollerStyle` (overlay auto-hiding vs legacy track reservation). Scrolling maps to indexed rows within the scanned frontier and by byte offset beyond it. Copy (`⌘C`) runs off `@MainActor` via `readSequential` and refuses selections `> 16 MiB` (`VirtualTextView.maxCopyBytes`). Encoding picks reinterpret and re-index without modifying bytes; line-ending conversion, regex search, and editing are disabled.

- **Wrap Long Lines:** The Text menu toggles viewport-width wrapping per large-text tab,
  starting unwrapped. Reflow measures a bounded window of source segments off the main actor.
  Selections stay in source bytes and the previous top byte stays in view as width changes.
  The vertical scrollbar and global jumps use proportional byte positions, while local
  scrolling follows the measured display rows.

## Markdown Source Editing

- **Routing & budget:** Recognized Markdown files up to **3 MiB** (`EditorMode.markdownByteLimit`) with lines within the editable limit are syntax-highlighted in **Text** mode. Editing past 3 MiB (including on IME commit) turns the highlighting off while Text stays open, and it returns once the file is back under the limit.
- **Shared editable surface:** Reuses the TextKit 2 editor surface, encodings, find/replace, and `EditorSession` undo history; Markdown highlighting does not change the editing state.
- **Live source syntax highlighting:** `MarkdownHighlighting` debounces edits (`160 ms`) and runs `MarkdownSource` on a serial background queue, discarding superseded results. `cmark-gfm` validates syntax nesting depth (`<= 128` ancestors) iteratively before `swift-markdown` walks the AST and converts UTF-8 coordinates to UTF-16 spans (coloring headings, emphasis/strikethrough, code, links/images, HTML, thematic breaks, blockquotes, and list/task markers with `StructuredSyntaxPalette`). Deeply nested documents (`> 128`) safely fall back to uncolored editing. Rendering attributes paint the visible viewport without mutating `NSTextStorage` or obscuring selection/Find backgrounds.

> **Note:** Live rendered Markdown preview, split/toggle layout (`⇧⌘P`), and preview/source find integration are accepted design policy (`D78`, tracked in [#13](https://github.com/edudar-dev/twin-panes/issues/13) and [#14](https://github.com/edudar-dev/twin-panes/issues/14)).

## In-File Find and Replace

- **Inline find bar:** `⌘F` opens the inline find bar (`⌥⌘F` opens replace; `⌘G`/`F3` Find Next; `⇧⌘G`/`⇧F3` Find Previous; `⌘E` Use Selection for Find; `Esc` cancels an active search or closes the bar).
- **Hex & Large-Text Search (`Searcher`):** Streams `EditSnapshot` via `readSequential` in `4 MiB` chunks across an app-wide pool of **2 concurrent searches**, honoring UTF-16 alignment where applicable. Find Next/Previous wraps once; Find All stores up to **100,000** non-overlapping matches (`Searcher.defaultLimit`) and reports truncation. Hex mode supports Replace and Replace All (`SpanRewrite` above `5,000` matches, warning on length changes in overwrite mode); large-text mode supports plain-text Find/Find All and queued `Go to Line` (`⌘L`), without regex or replace (`D77`).
- **Text Find All highlights:** `TextModeViewController` paints Find All matches as `.backgroundColor` (and black `.foregroundColor`) rendering attributes from its `renderingAttributesValidator` (chained after Markdown's), and a highlight change removes them and marks the storage `editedAttributes` so TextKit rebuilds the cached fragments and asks the validator again; adding or removing attributes by hand leaves stale or missing fragments on screen. A highlight change keeps the visible text in place by restoring the scroll position. Rebuilding the fragments costs layout in proportion to the document when Wrap Long Lines is off (about `4`–`5` s at `13M` UTF-16 units), because TextKit measures every line to size the text; wrapped text costs under `1` ms.
- **Done and highlights:** In Text and Markdown source modes, Find All's highlights pair the find color with black text (over Markdown syntax colors too), so matches stay readable in Light and Dark Mode; large-text mode blends the find color into the background instead. The bar's Done button stops a running search and clears every highlight; `Esc` first stops a running search, then closes the bar on the next press.
- **Text & Markdown Find/Replace:** Supports plain text, case-insensitive, whole-word, and regex searches. Replace All applies `<= 5,000` matches as one multi-range edit and `> 5,000` matches as one off-main-actor `SpanRewrite` (`D72`). Text Replace refuses matches containing invalid-byte placeholders.

> **Intentional limitations:** Text Replace All planning rescans `TextByteMap` per match ([#147](https://github.com/edudar-dev/twin-panes/issues/147)).
