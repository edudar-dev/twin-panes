# M9a plan: text mode and find/replace

_Status: reviewed 2026-11-30. Steps 0–22 are done (2026-12-02; the spike kept TextKit 2
and the limits). Step 23 records what was built in PLAN.md (D69–D73, §4.10 As built, §9).
Fixes found by the step 15d fuzz: [M9a-text-sync](../reviews/M9a-text-sync.md)._

M9 is three milestones (PLAN.md §6): M9a (this plan), M9b (large-text viewer) and M9c
(Markdown mode). M9b gets its own plan once step 0 has settled which text system the
editor uses. M9c's plan is a draft ([M9c.md](M9c.md)) whose items that depend on step 0
stay open until it reports; M9c builds on this plan's text view, M9b does not.

## Context

After M8 the editor is a hex editor with insert and delete (D62–D67). D12 promises three
modes over one `EditorSession`; §4.10 describes the text mode, its sync with TextKit, the
encoding rules and in-file find/replace. M9a delivers the text mode and replace in every
mode that exists by then (hex and text).

PLAN.md §6 (M9a) asks for: a mode switcher, encoding detection, lossless invalid-byte
mapping, the TextKit sync layer, a TextKit 2 text mode after the §4.10 spike (the 16 MB
threshold profiled separately), unencodable input with Convert to UTF-8, line endings,
and inline find/replace in hex (any length) and text modes.

What already holds and needs no work:
- **One edit path.** `EditorSession.replace(_:with:selectionBefore:selectionAfter:
  coalescing:)` (D62) handles inserts, deletes and replacements of any length, with undo,
  coalescing and journaling. Text edits become calls to it.
- **Undo is a stack of trees** (D28), so undo across modes needs no inverse operations:
  every mode reads the same tree.
- **Search.** `Searcher` (§4.5) streams any `ByteReading` off the main actor with progress
  and cancel; hex Find, Find All and the find bar exist (`FindBarView`,
  `HexEditorViewController+Find`).
- **Free space and progress** for big writes have patterns to follow (M8 D-e, D-f).
- **The module.** `TextEditKit` exists (empty), imports `WorkspaceKit` and
  `TwinPanesCore`, and `EditorKit` already imports it (§4).

What is missing or assumes hex, found while planning:
- The editor item is `HexEditorItem`, owning one `HexEditorViewController`. Nothing hosts
  a second mode, and the type's name stops being true (code-design rule 2).
- `UndoStack.State.selection` is a byte range. Text mode works in UTF-16 offsets, so every
  edit, undo and mode switch maps between the two.
- `EditorSession` records one range per undo step. Replace All and the whole-file
  conversions need many ranges, or one rewritten span, as one step.
- `Searcher.all` stops at 100,000 matches (`defaultLimit`); Replace All must reach every
  match, and per-match pieces break the piece-count bound (§4.2) long before that.
- `StructuredDocument.decodeText` (M7b) decodes for Quick View but is lossy (it falls
  back to Latin-1 for the whole file) and knows no positions; it is not reused here.
- `TextEditKit` has no test target.
- M7b measured 4.4–4.5 s of main-thread text layout for a 2 MiB single-line file in
  `NSTextView`, with TextKit 1 and 2 alike ([M7b-rendering.md](M7b-rendering.md)). A
  size threshold alone won't keep the text mode responsive: very long lines need their
  own limit (D-a).

**Done when** (PLAN.md §6): switching modes mid-edit loses no data; Replace All on a
15 MB text file is one undo step; text-mode memory stays within its budget at the
threshold. Also: an edit and save in text mode leaves every untouched byte as it was,
invalid ones included; hex Replace All works on a 4 GiB file; all of it proven in the
smoke test on real files in the sandboxed app.

## Decisions

### D-a: a spike gates the text system and sets the limits (step 0)

§4.10 makes TextKit 2 conditional on a spike, with TextKit 1 as the fallback, both in
`NSTextView`. The spike is a throwaway prototype (not committed) whose results go into
this file before step 10. It proves, in the sandboxed app:
- **IME:** marked text that is committed reaches the piece table once, as the committed
  string; marked text that is cancelled never reaches it. Checked with the Japanese and
  Pinyin input methods by hand, and with `setMarkedText` / `unmarkText` /
  `insertText` called on the real view.
- **Byte preservation:** a file with invalid UTF-8, a lone UTF-16 surrogate and an odd
  trailing byte, edited and saved, keeps every untouched byte.
- **Undo across modes:** a text edit, then a hex edit, then undo twice restores the
  opened bytes and shows them in both modes.
- **No silent TextKit 1:** the line-number ruler never touches `layoutManager` (checked
  by observing `NSTextView.willSwitchToNSLayoutManagerNotification`).
- **Routing:** Edit › Undo and Redo in text mode reach the editor's controller (the
  session), not the text view's or the window's undo manager; ⌘F, ⌘G and ⌘E reach the
  editor's commands, not `NSTextFinder`; dragging text within the view arrives as
  edits the session takes (one undo step or two, recorded); dropping a file on the
  text view inserts nothing and opens the file as a drop on the window does (§4.11).
- **Limits**, measured on the dev Mac and a CI runner: opening time, memory
  (`phys_footprint`) and typing latency (key to drawn) for UTF-8 files of 4, 8, 16 and
  32 MB with 80-byte lines, and opening and scrolling a file whose longest line is
  16 KiB, 64 KiB, 256 KiB and 1 MiB, wrapped and unwrapped.
- **Syntax coloring cost**, for M9c's highlighter: at the threshold, the time to
  tokenize a YAML and an XML file with the existing tokenizers, and the main-thread cost
  of applying their colors as rendering attributes (TextKit 2) or temporary attributes
  (TextKit 1) for the visible range and for the whole text, plus the typing latency
  while colored. Recorded for M9c; it doesn't change M9a's scope.

From the measurements the spike sets, for review:
- **The size threshold** (start: 16 MB, §4.10). Above it Text is disabled with "Too
  large for text editing"; M9b's viewer takes these files.
- **A longest-line limit** (start: 64 KiB). The longest line is found while decoding; a
  file over it opens in Hex by default, and switching it to Text is allowed after a
  warning (review decision 5).
- **The memory budget** (start: at most 256 MB of footprint growth for a 16 MB UTF-8
  file, about 2× for UTF-16 storage plus layout and our maps, §3). The threshold comes
  down if the budget doesn't hold.
- **Typing latency:** under 16 ms per key at the threshold, so 60 Hz typing holds
  (120 Hz is the scrolling target, §3).

If TextKit 2 fails any correctness check, the text mode uses TextKit 1 and the ruler
uses its layout manager; the rest of this plan does not change.

### D-b: encodings and how one is picked (`TwinPanesCore`)

`TextEncoding` lists what M9a decodes and encodes losslessly: UTF-8, UTF-16 LE, UTF-16
BE, Windows Latin-1 (CP1252), ISO Latin-1 (8859-1) and Mac Roman. Single-byte encodings
use a 256-entry table built once from Foundation's conversion; a byte the encoding
doesn't define (five in CP1252) decodes as a placeholder (D-c).

Detection on a snapshot, off the main actor, at most the threshold's bytes:
1. A BOM (UTF-8, UTF-16 LE/BE) decides. The BOM bytes stay in the file but outside the
   text: text offset 0 is the byte after the BOM, and edits never touch it.
2. Otherwise valid UTF-8 (the whole file, ASCII included) is UTF-8.
3. Otherwise, mostly-valid UTF-8 is UTF-8 (review decision 15): the first 64 KiB
   holds at least one valid multi-byte sequence and more valid multi-byte sequences
   than invalid bytes. The invalid bytes decode as placeholders (D-c). Text in a
   single-byte encoding rarely forms valid multi-byte sequences, so it falls through.
   The zero-byte UTF-16 check of rule 4 runs before this rule (step 10b): BOM-less
   UTF-16 has zero bytes that are valid UTF-8, and some of its characters pair up as
   valid multi-byte sequences.
4. Otherwise `NSString.stringEncoding(for:…)` on the first 64 KiB, limited with
   `suggestedEncodingsKey` and `useOnlySuggestedEncodingsKey` (option B, decided
   2026-11-30). When alternate bytes of the sample are mostly zero, the only
   suggestion is UTF-16 in that byte order; otherwise the suggestions are CP1252,
   ISO Latin-1, Mac Roman, in that fixed order. Step 1 measured that Foundation
   answers differently with the order and drops UTF-16 when single-byte encodings are
   also suggested, so the two calls stay separate. Its answer is CP1252 or Latin-1,
   never Mac Roman: Mac Roman comes only from Text › Encoding (D-i). A pure-ASCII
   UTF-16 file without a BOM is valid UTF-8 and opens as UTF-8 by rule 2.
5. Otherwise CP1252, the superset most files that aren't UTF-8 were written in, with
   ISO Latin-1 one menu click away (D-i). (§4.10 says Latin-1 last; CP1252 shows the
   curly quotes and dashes Windows files use and keeps the same lossless guarantee.)

Multi-byte legacy encodings (Shift JIS, GB 18030, EUC-KR) are deferred to §9: decoding
them losslessly needs our own validating decoders, one per encoding.

### D-c: invalid bytes survive, untouched text is never re-encoded (`TwinPanesCore`)

`TextDecoder` turns bytes into UTF-16 text plus a **placeholder map**: the positions of
the placeholders in the text and how many bytes each stands for (an invalid UTF-8
sequence byte by byte, an unpaired surrogate as its two bytes, an odd trailing byte in
UTF-16, an undefined single-byte value). Each placeholder is one `U+FFFD` unit, drawn
on a tinted background so it isn't mistaken for a real `U+FFFD` in the file.

Losslessness doesn't come from encoding the whole text back: only the string a text
edit inserts is ever encoded (`TextEncoder`), and the piece table keeps every other
byte (§4.10). The map exists so text offsets translate to byte offsets (D-d) and so an
edit that deletes a placeholder deletes exactly its bytes.

Copying text that contains a placeholder copies `U+FFFD`; its original bytes don't
travel (review decision 3). Copy as Hex in the hex mode is the way to move them.

### D-d: offsets between text and bytes (`TwinPanesCore`)

`TextByteMap` answers "which byte offset is UTF-16 offset u" and "which UTF-16 offset
starts the character holding byte b" (rounding down into a multi-byte character). It
keeps a checkpoint `(unit, byte)` every 4,096 units plus the placeholder map; a query
measures from the nearest checkpoint with the encoding's per-unit byte lengths, so it
costs at most one checkpoint's stretch. An edit shifts the checkpoints and placeholders
after it and rebuilds the ones inside it: O(n / 4,096) per edit, about 4,000 entries at
the 16 MB threshold. Fuzz-tested against a brute-force model over random text with
invalid bytes in every encoding.

### D-e: the sync layer between `NSTextView` and the session (`TextEditKit`)

`NSTextStorage` is a second copy of the text; the piece table stays the source of truth
(§4.10). The text view's own undo manager is off (`allowsUndo = false`), so `undo:` and
`redo:` reach the editor's controller as they do in hex.

**Text to session.** `textView(_:shouldChangeTextInRanges:replacementStrings:)`
encodes each replacement string. If any can't be encoded the edit is refused (D-h).
Otherwise it maps the ranges to bytes (D-d) and calls `session.replace`, one undo step
with selections mapped to bytes; a single range uses the existing call, several (a
multi-selection edit) use the multi-range edit of D-l. Typing that continues at the
cursor within 2 s coalesces, as hex typing does. The map updates after the storage
changes. A refused or throwing session edit returns false, so the storage never
diverges.

**Marked text** (IME) changes the storage but not the session: while
`hasMarkedText()` is true, storage edits inside the marked range are allowed and not
forwarded. On commit, the committed string replaces the range the marked text started
from, as one edit; on cancel, nothing reaches the session. Step 0 proves the hooks.

**Session to text.** Undo, redo, revert, reload after an outside change, and edits made
in hex while the text view exists (D-f) change the tree under the storage. The
controller compares the tree it last showed with the new one (longest common prefix and
suffix of the piece lists by source and offset, as M8 D-c's journal does), widens the
changed bytes to line starts in both versions (a line feed is a character boundary in
every supported encoding, aligned to the code unit in UTF-16), decodes that window and
replaces the matching text range in one storage edit. Scrolling and the selection
outside the window are kept; after undo and redo the selection is the undo step's
(bytes mapped to characters). A reload that leaves the file over the threshold (D-a)
switches the tab to Hex with a status message.

**Undo bursts** don't cross modes: switching modes ends a typing burst in both, so the
next keystroke starts a new undo step.

**Invariant**, tested by fuzzing in EditorKit with a real `NSTextView` in a window:
after any sequence of text edits, hex edits, undo, redo, mode switches and saves, the
storage's string equals the decoded snapshot, and the map matches a fresh one.

### D-f: one editor item, two modes (`EditorKit`, app)

- `HexEditorItem` becomes `EditorItem` (review decision 1), hosting a mode controller:
  `HexEditorViewController` as now, or `TextModeViewController` from `TextEditKit`. Each
  is built when first shown and kept while the tab lives. The find bar, header and
  status line belong to the item; the inspector stays in hex.
- **Switcher:** a `Text | Hex` segmented control, in Quick View's order (D61), first in
  the editor header, before the insert mode control (decided 2026-11-30); and View ›
  Text and View › Hex (commands `editor.mode.text`, `editor.mode.hex`,
  in that order). Keys follow the shortcuts review (docs/reviews/Shortcuts.md): Finder
  has no equivalent, so ⌃⌘ and the mode's letter, in the editor's scope: ⌃⌘T Text,
  ⌃⌘H Hex, leaving ⌃⌘M for M9c's Markdown (⌃⌘M is Move only in the browser).
  This settles the ⌘1–⌘3 conflict in §9 by not using them (review decision 7).
- **Switching** keeps the session, undo history and dirty state, and maps the selection:
  bytes to the characters holding them, characters to their bytes. If the tree changed
  since the text view last showed it, D-e's diff brings it up to date before it shows;
  if it changed more than the window D-e handles cheaply (a replace over most of the
  file), the text is decoded again off the main actor with a "Loading…" notice.
- **Default mode** whenever a new editor tab opens a file (F4, Return, File › Open,
  Open Recent, Finder's Open With, a drop, and a session recovered after a crash with
  no restored tab to claim it): Text when its `UTType` conforms to `public.text`
  (Markdown too, until M9c) and it is under the threshold and the longest-line limit
  (D-a); Hex otherwise. An open tab keeps its mode.
- **Restoration:** `EditorState` version 3 adds the mode, the encoding override (D-i)
  and wrapping (D-g). Version 2 states come back in Hex, as they were saved. A restored
  tab that claims a recovered session keeps its saved mode.
- **Hex-only commands** are disabled in text mode: Copy as Hex, Copy as Text, Save
  Selection, the inspector, Insert Mode (and the Insert key) and the hex view options.
  Text menu commands (D-h, D-i, D-j, D-n) are enabled only in text mode.
- **Go to Line** (review decision 11): in text mode ⌘L (`editor.goToOffset`, the same
  command) is titled Go to Line… and asks for `line` or `line:column`, as Xcode's ⌘L
  does; a number past the end goes to the last line. In hex it stays Go to Offset….
- **Quick View** (review decision 12): ⌃⌘T and ⌃⌘H also switch Quick View's `Text` and
  `Hex` segments (D61) in its scope, where it has them; ⌃⌘M stays free there too.
- **Insert mode** stays a hex control: text mode always inserts, as text editors do. The
  header shows it only in hex.

### D-g: the text view (`TextEditKit`)

- `NSTextView` on TextKit 2 (per D-a), monospaced system font at the hex view's size,
  editable unless the session is read-only.
- **Off:** continuous spell checking, grammar, smart quotes and dashes, text
  replacement, data and link detection, `usesFindBar`, `usesFindPanel` (our find bar
  handles ⌘F, D-k). These would change bytes the user didn't type: a typed `"`, `'`
  or `--` stays exactly that (decided 2026-11-30), and the smoke test checks it.
- **Line numbers** in a ruler that reads text layout fragments from
  `NSTextLayoutManager` for the visible rect, numbered from a `LineStarts` index (UTF-16
  offsets of line starts, kept up to date by edits, about 1.6 MB for 200,000 lines).
- **Wrap lines** (Text › Wrap Lines, `editor.text.wrapLines`, per tab, on by default)
  toggles between wrapping to the view and a horizontally scrolling text container.
- **Return** inserts the file's line ending (D-j), not always LF. Tab inserts a tab:
  the registry binds Tab only in the file list (§4.11).
- **A final line ending** (decided 2026-11-30): when a text-mode edit inserts text at
  the end of the file and the file then doesn't end with a line ending, the file's line
  ending (D-j; LF in an empty file) is appended in the same edit and the same undo
  step, with the cursor before it. Typing on at the end goes before it, so it is added
  once. It applies to typing, pasting, dropping text and committed marked text in the
  text view; Replace, Replace All and the conversions never add it. Nothing else adds
  bytes: opening, saving, edits elsewhere, deleting it again, and hex mode leave the
  end of the file as it is.
- **Status line:** `Line 12, Column 5 · Selected 40 characters · UTF-8 · LF · Size …`
  followed by the save, read-only and file-state parts the hex status already has.
  Columns count characters, not bytes.

### D-h: input the encoding can't hold, and Convert to UTF-8

Typing or pasting a character the file's encoding can't hold is refused with a beep and
the status line says which character and encoding, and that Text › Convert to UTF-8…
would allow it (§4.10). The convert command (`editor.text.convertToUTF8`) asks first
(a sheet naming the encoding and saying undo reverts it), then re-encodes the whole
text as one undo step through D-l's span rewrite: encoding runs off the main actor over
the decoded text; placeholders keep their original bytes, so invalid bytes stay as
they were (review decision 8); a BOM is dropped (UTF-8 files go without one). Enabled
when the encoding isn't UTF-8.

The tab's encoding follows the bytes through undo: the controller remembers each
conversion's trees before and after with their encodings, so undoing a conversion goes
back to reading the old encoding and redo returns to UTF-8. Without this, undo would
show CP1252 bytes decoded as UTF-8.

### D-i: reading as another encoding vs. converting

Text › Encoding lists D-b's encodings with a checkmark on the current one. Picking one
**reinterprets** the bytes: the text is decoded again, nothing in the file changes, no
undo step. The choice is per tab and saved with it (D-f); "Automatic" goes back to
detection. Converting changes bytes and is only D-h's Convert to UTF-8 in M9a; converting
to any listed encoding is deferred (§9).

### D-j: line endings

Detection counts LF, CRLF and CR while decoding; the header and status line show LF,
CRLF, CR or Mixed. The file's line ending is the most common one (LF in a file with
none). Text › Line Endings › LF / CRLF / CR (`editor.text.lineEndings.*`) converts every
line ending as one undo step through D-l, encoded in the file's encoding (two-byte units
in UTF-16). `LineEndings` in `TwinPanesCore` counts and rewrites; the rewrite never
touches other bytes.

### D-k: find and replace in both modes (`EditorKit`)

- **The bar** gains a replace row (§4.10): ⌥⌘F (`editor.showReplace`) shows the bar with
  it, Esc behaves as now. Replace (`editor.replace`), Replace & Find
  (`editor.replaceAndFind`) and Replace All (`editor.replaceAll`) are buttons and Find
  menu items, without default keys.
- **Hex mode:** the replacement is parsed as the find kind says (hex pairs, or text in
  UTF-8 / UTF-16), any length. Replace acts on the current match only if the selection
  is still exactly a match of the pattern (read back to check), else it finds first.
  In overwrite mode a replacement of another length is still made, since Replace is
  an explicit command, but the find bar and status line warn that it changed the
  file's length, which overwrite mode otherwise never does (M8 D-h; decided
  2026-11-30). Replace All warns once.
- **Text mode:** the kind pop-up gives way to Ignore Case, Whole Word and Regular
  Expression; the bar shows "3 of 120" and Find All highlights every match with a
  TextKit rendering attribute (no storage change). Regex replacement takes `$1`
  templates (`NSRegularExpression`). ⌘E puts the selected text in the field.
- `TextSearch` (`TwinPanesCore`) runs literal, whole-word and regex searches over an
  immutable copy of the text on `Searcher`'s pool, cancellable, capped at
  `Searcher.defaultLimit` highlights; Replace All asks for every match. Regex is limited
  to the text mode (§4.10).
- Every edit drops Find All's highlights, as hex does now.
- **Edge cases:** a regex that matches empty text (`^`, `\b`) steps past the empty match
  on Find Next and replaces each position once in Replace All; a replacement the file's
  encoding can't hold refuses the whole Replace All with D-h's message; Replace and
  Replace All are disabled while the session is read-only.
- **Switching modes with the bar open** keeps the field's text and drops results and
  highlights; the hex kind and the text options are kept separately per mode.

### D-l: Replace All and other big edits are one undo step (`TwinPanesCore`)

- **Multi-range edit:** `EditBuffer.replace(_ edits: [RangeReplacement])` and the
  matching `EditorSession` call apply sorted, non-overlapping replacements back to front
  as one tree change: one undo step, one journal comparison (M8 D-c records it).
- **Span rewrite:** above a match count (5,000, set 2026-11-30 from step 6's
  measurement: the per-match edit runs on the main actor at about 4.3 µs a match, 43 ms
  at 10,000) the edits would stall the main actor and add too many pieces (§4.2's bound; §9 asks to revisit past ~100k pieces). Then
  `SpanRewrite` reads the snapshot from the first match to the last on a background
  queue, writes the bytes between matches and the replacements to the add buffer
  (`AddBuffer.append` is thread-safe), and the main actor replaces that span with one
  piece. Hex Replace All scans and writes in one pass (the match list isn't kept), so it
  covers a 4 GiB file with millions of matches. Text-mode Replace All, Convert to UTF-8
  and line-ending conversion produce the new bytes from the decoded text.
- **Around it:** the first-edit protection (clone, session folder) runs before the
  rewrite starts; progress shows in the find bar (or status line) at most every 100 ms;
  Cancel and Esc stop it; free space for the bytes written is checked first, as M8 D-e;
  if the tree changed meanwhile the result is dropped ("The file was edited; Replace All
  stopped") and the add-buffer bytes it wrote are left unused (append-only).

### D-m: New File in the browser (added to scope 2026-11-30)

- File › New File… (`browser.newFile`, browser scope, next to New Folder) asks for a
  name in the same sheet as New Folder, prefilled `untitled.txt` with the stem selected,
  and creates an empty file in the browser's folder. No default key: Finder has no New
  File, and the chords near New Folder are taken (review decision 10).
- It runs as a file operation through `FileOperationSystem` (D52): a `makeFile` request
  created exclusively (`O_CREAT | O_EXCL`), so an existing name is refused with a
  message rather than replaced, and it takes part in operation undo as New Folder does
  (D54: undo moves it to the Trash).
- The new file is selected in the list and opens in an editor tab in the opposite panel
  (as F4, D60), always in Text mode whatever its name. The first typed character then
  adds the final line ending (D-g). It is disabled where New Folder is (a folder the
  app has no access to).
- Untitled editor tabs (File › New without a file) are not part of M9a; the M0
  placeholder behind New Editor Tab stays until they are planned (§9).

### D-n: where the text commands live (App)

The app has no menu for them yet. A new top-level **Text** menu after View holds
Encoding (D-i), Convert to UTF-8… (D-h), Line Endings (D-j) and Wrap Lines (D-g);
its items are disabled outside text mode, like the hex view options in View. The
header mirrors encoding and line endings as small pop-up buttons after the mode
switcher, as editors show them (review decision 13). View › Text and View › Hex
(D-f) stay in View.

## Commits

Each at most 250 changed lines, verified alone, stopping for review before each commit.
Steps likely to pass the limit (6, 12, 14, 15) split along the lines given in their
entries or, where none is given, before they are started, and this list is updated.
The order puts hex replace first (usable on its own), then the text mode read-only, then
editing, so each increment can be exercised in the app.

### Part A: the spike

0. **Spike** (not committed): D-a's checks and measurements; results, the chosen text
   system and the limits recorded in this file (a `Plans:` commit) and reviewed before
   step 10.

Run 2026-11-30 in a throwaway worktree (`build/spike-m9a`, branch `spike/m9a-textkit`,
never merged; deleted once the results are recorded). Measured on the dev Mac only; the
CI runner's numbers come from step 22's smoke test instead (decided 2026-11-30).

- [x] 0a. **Spike: prototype text view.** A TextKit 2 `NSTextView` in an editor tab of
     the sandboxed app, opened by a spike-only menu item and a `--spike` launch flag;
     edits reach the session through `shouldChangeTextInRanges`, with `TextDecoder`,
     `TextEncoder` and `TextByteMap` (steps 2–3); a hex tab of the same session for
     undo across modes.
- [x] 0b. **Spike: correctness checks.** `--spike` runs D-a's checks on the real view and
     prints each result: IME through `setMarkedText` / `unmarkText` / `insertText`,
     byte preservation, undo across modes, no silent TextKit 1, routing.
- [x] 0c. **Spike: limits.** Opening time, `phys_footprint` and typing latency at 4, 8, 16
     and 32 MB; opening and scrolling a 16 KiB, 64 KiB, 256 KiB and 1 MiB line, wrapped
     and unwrapped.
- [x] 0d. **Spike: syntax coloring cost** for M9c (D-a's last bullet).
- [x] 0e. **Spike: IME by hand** (maintainer): Japanese and Pinyin, committed and
     cancelled, in the prototype. Done 2026-12-01 without IME (no input methods on the
     dev Mac): IME stays a hand check (Verification); the drag and mode checks ran.
- [x] 0f. **Plans: spike results**: the numbers, the chosen text system and the limits
     recorded here for review before step 10.

#### Spike results (2026-12-01)

Release build on the dev Mac, the prototype in the sandboxed app's right panel (text
view 623 pt wide), medians of three runs. Debug builds decode about 20× slower (5.3 s
at 16 MiB); the other Debug figures were close to Release.

**Text system: TextKit 2.** All 18 automated checks pass on the real view: marked text
committed once and cancelled never reaching the session (through `setMarkedText` /
`unmarkText` / `insertText`), byte preservation with invalid UTF-8, a lone surrogate
and an odd trailing byte, undo across modes, routing (undo to the session; ⌘F, ⌘G, ⌘E
to our commands; a dropped file opens instead of inserting), and visible, hit-testable
text wrapped and unwrapped. `willSwitchToNSLayoutManagerNotification` never fired in
any run. No fallback to TextKit 1 is needed. By hand: a selection replaced by typing
undoes to the original text and selection; a text, hex, text round trip with undo
restores the file. IME with real input methods was not tested (see Verification).

**Size series** (UTF-8, 80-byte lines, wrapped, ruler off):

| File | Decode (off main) | Open to drawn | Footprint growth | Typing median / p95 |
|---|---:|---:|---:|---:|
| 4 MiB | 75 ms | 151 ms | 32 MiB | 13–20 / 16–25 ms |
| 8 MiB | 147 ms | 220 ms | 58 MiB | 13–15 / 17–21 ms |
| 16 MiB | 289 ms | 339 ms | 109 MiB | 13–16 / 16–22 ms |
| 32 MiB | 567 ms | 631 ms | 202 MiB | 13–16 / 15–19 ms |

- Filling the storage takes 1–5 ms and the first draw about 4 ms on the main actor; the
  rest of the open is decoding, off it.
- Footprint is about 6.5× the file size, ASCII or not, and linear.
- Typing does not grow with size: about half of each key (6–8 ms) is the edit through
  the session and map, the rest display. The 16 ms p95 target sits on this fixed cost,
  so it passes or misses by a few ms from run to run at every size (p95 15.5–22.3 ms at
  16 MiB over separate runs); the worst keys reach about 40 ms.
- The prototype ruler recounts lines on every key (about 650 ms a key at 16 MiB); D-g's
  incremental `LineStarts` is required, and step 13 measures typing with the ruler on.

**Long-line series** (one long line of words between 2,000 short lines; worst
main-thread stall, which is scrolling the line into view):

| Longest line | Wrapped | Unwrapped |
|---|---:|---:|
| 16 KiB | 10 ms | 40 ms |
| 64 KiB | 22 ms | 133 ms |
| 256 KiB | 104 ms | 523 ms |
| 1 MiB | 410 ms | 2.2 s |

**Syntax coloring** (16 MiB, for M9c): the existing tokenizers run off the main actor in
202 ms (YAML, 1.7 M tokens) and 71 ms (XML, 3.1 M tokens). Rendering attributes cost
0.6–1.3 ms for the visible range, but 7.4 s and 13.3 s for the whole text, about 4.3 µs
and 300 bytes a token (+519 MiB and +895 MiB). Whole-text coloring doesn't fit at the
threshold: M9c colors per viewport, off a token index built off the main actor. Typing
p95 while colored is 16.6–18.6 ms (15.0–15.7 ms uncolored). Unexplained: whole-text
coloring in a tab that had been typed in ran about 35× slower per token; M9c rechecks it.

**Findings for the steps ahead:**
- The text view must clip its ruler: since macOS 14 views don't clip to their bounds,
  and the prototype's opaque ruler hid the text (step 13's smoke check looks for drawn
  text, not only layout).
- Unwrapped, TextKit 2 neither widens the view to the longest line nor counts the line
  fragment padding; D-g sizes the view itself and uses a container inset (step 13).
- A drag-move within the view is two undo steps (delete, then insert): undo once leaves
  a duplicate. Step 14 groups it into one undo step.
- Closed prototype tabs kept their controller alive; step 12's tab checks it is freed.

**Limits (D-a, review decision 14, approved):** keep 16 MB (+109 MiB, within the 256 MB budget)
and the 64 KiB longest line. Wrapping is on by default and stays under 25 ms there;
unwrapped, a 64 KiB line stalls 133 ms when scrolled into view. Typing at 16 ms is
borderline at every size, not only at the threshold, so it is a target for step 14's
edit path rather than a reason to lower the threshold.

### Part B: the model (`TwinPanesCore`)

- [x] 1. **Core: text encodings and detection** (D-b): `TextEncoding`, single-byte tables,
     `EncodingDetector`. Tests: each BOM, valid and invalid UTF-8, BOM-less UTF-16 with
     non-ASCII text, CP1252 and Latin-1 samples, a Mac Roman sample detected as CP1252
     and decoded exactly by the Mac Roman table, empty and one-byte files.
- [x] 2. **Core: lossless decoding and encoding** (D-c): `TextDecoder` with the placeholder
     map, `TextEncoder` returning the first character it can't encode. Tests: every
     invalid-sequence kind per encoding; decode then re-encode of valid text is exact.
- [x] 3. **Core: `TextByteMap`** (D-d): queries and edits, fuzzed against a brute-force model.
- [x] 4a. **Core: line-ending counts** (D-j): `LineEnding`, `LineEndingCounts` (the
     dominant ending, mixed), `LineEndingCounter` over chunks in code units. Tests:
     mixed files, CR at a chunk's end before LF, UTF-16 alignment, a seeded fuzz.
- [x] 4b. **Core: line-ending rewrite** (D-j): `LineEndingRewriter` over chunks, leaving
     every other byte as it was. Tests: invalid bytes kept, an odd trailing UTF-16
     byte kept, the fuzz extended to rewrites. (Step 4 split at 325 lines, 2026-11-30.)
- [x] 5. **Core: multi-range edits** (D-l): `EditBuffer` and `EditorSession`, one undo step,
     journaled. Fuzz against the `[UInt8]` model with undo and redo.
- [x] 6a. **Core: `SpanRewrite`** (D-l): the scan-and-write pass into the add buffer,
     progress, cancel, free space, refusal when other bytes land among the new ones;
     the threshold measured (piece count, tree memory, time) and recorded in the commit.
- [x] 6b. **Core: the session's span rewrite** (D-l): `EditorSession.startSpanRewrite`
     (read-only refusal, first-edit protection, free space) and `finishSpanRewrite`
     (stale refusal, one piece, one undo step, journaled). (Step 6 split at 402 lines,
     2026-11-30.)
- [x] 6c. **Core: span-rewrite threshold 5,000** (D-l, review decision 6):
     `SpanRewrite.matchThreshold` lowered from 10,000. Runs after step 7.
- [x] 7a. **Core: `TextSearch`** (D-k): literal, ignore case, whole word, regex, limits,
     cancellation; Find Next steps past an empty match, Find All returns each once.
- [x] 7b. **Core: text replacement** (D-k): `$1` templates for regex, literal templates
     as typed, the replacement for the current match, every replacement for Replace All.
     (Step 7 split, 2026-11-30.)

### Part C: replace in hex

- [x] 8a. **EditorKit, App: the replace row and Replace** (D-k): the row, ⌥⌘F, Replace
     in hex (finds first unless the selection is still a match), Find menu item and
     command, disabled while read-only.
- [x] 8b. **EditorKit, App: Replace & Find and the overwrite warning** (D-k): Replace &
     Find, the length warning in overwrite mode (bar and status line), a test that
     Replace drops Find All's highlights, and Replace in the smoke test. (Step 8 split
     at about 374 lines, 2026-11-30.)
- [x] 9a. **EditorKit, App: hex Replace All up to the threshold** (D-k, D-l): the command,
     button and Find menu item; matches counted off the main actor up to the threshold
     with progress and cancel; one multi-range edit, one undo step; above the threshold
     it refuses for now.
- [x] 9b. **Core, EditorKit: hex Replace All above the threshold** (D-l): one-pass scan
     and write through `SpanWriter`, the span rewrite from the first match to the last,
     progress and cancel, free space, an edit meanwhile refused; tests for Esc and an
     edit during the rewrite, and a smoke check of the large-count path. (Step 9 split
     at about 355 lines, 2026-11-30.)

### Part D: the text mode

- [x] 10. **EditorKit: `HexEditorItem` becomes `EditorItem`** (D-f): the rename alone
      (about 100 lines across sources, app and tests).
- [x] 10b. **Core: mostly-valid UTF-8 is UTF-8** (D-b rule 3, review decision 15): the
       detector change, with tests for one invalid byte in UTF-8 text, CP1252 and Latin-1
       text still detected as before, and a fuzz over valid UTF-8 with bytes corrupted.
- [x] 11. **TextEditKit: read-only text view** (D-g): decoding off the main actor into the
      storage and map, the view's settings, placeholder tint; adds `TextEditKitTests`
      (Package.swift).
- [x] 12a. **EditorKit, App: the mode switcher** (D-f): `EditorItem` hosts
      `TextModeViewController` beside the hex view; the `Text | Hex` header control, View
      › Text / Hex with ⌃⌘T and ⌃⌘H, selection mapping between modes, hex-only commands
      disabled in text. Text is viewable from here on (opened by the switcher).
- [x] 12b. **EditorKit: default mode and restoration** (D-f): Text by default for text
      types under the threshold and the longest-line limit (found while decoding), Hex
      otherwise; `EditorState` version 3 with the mode (version 2 comes back in Hex).
- [x] 12c. **EditorKit, App: text status, Text menu and Quick View** (D-f, D-g, D-n): the
      text status line, the empty Text menu, and ⌃⌘T and ⌃⌘H in Quick View.
- [x] 13a. **TextEditKit: `LineStarts`** (D-g): the index of UTF-16 line starts, kept up
      to date by edits and fuzz-tested against a brute-force model; Line and Column in the
      text status line (12c left them out).
- [x] 13b. **TextEditKit: line-number ruler** (D-g): reads layout fragments from
      `NSTextLayoutManager` for the visible rect, numbered from `LineStarts`; clipped to
      its own strip (spike finding), never touches `layoutManager`.
- [x] 13c. **TextEditKit, App: Text › Wrap Lines** (D-g, D-n): `editor.text.wrapLines`,
      per tab, on by default; unwrapped, the view sizes itself to the longest line with a
      container inset (spike findings).
- [x] 13d. **EditorKit, App: Go to Line** (D-f, review decision 11): ⌘L asks for `line` or
      `line:column` in text mode; in hex it stays Go to Offset….
- [x] 14a. **TextEditKit: the edit translator** (D-e): a pure value that turns a storage
      edit (ranges and replacement strings) into byte edits: encodes the replacement,
      maps ranges through `TextByteMap`, refuses what the encoding can't hold (D-h), and
      applies the edit to the map and `LineStarts` (`replaceRange`, 13a). Fuzz-tested
      against a model in every encoding.
- [x] 14c. **TextEditKit: typing reaches the session** (D-e): the delegate path for a
      single range through `session.replace`, one undo step with selections mapped to
      bytes, coalescing within 2 s, editable unless the session is read-only; after each
      edit re-sizes the unwrapped view (`fitWidthToLaidOutLines()`, 13c), keeps the
      placeholder tint on inserted text, and measures typing with the ruler on, key to
      drawn (16 ms target, D-a).
- [x] 14d. **TextEditKit: multi-selection edits, Return and Tab** (D-e, D-g): several
      ranges as one step through the multi-range edit (D-l); Return inserts the file's
      line ending (D-j), Tab inserts a tab.
- [x] 14e. **TextEditKit: the final line ending** (D-g): typing, pasting or dropping at the
      end of a file that doesn't end with a line ending adds the file's line ending in the
      same step, cursor before it; Replace, Replace All and conversions never add it.
- [x] 14f. **TextEditKit: marked text** (D-e): marked text changes the storage but not
      the session; a commit reaches the session once as one edit, a cancel never does.
- [x] 14g. **EditorKit: undo and redo in text mode** (D-e): Edit › Undo and Redo reach the
      session from the text view; until step 15's tree diff exists the text reloads in
      full after an undo, redo or revert. Found in 14c's smoke test: with the text view
      focused, `undo:` is handled by NSTextView and never reaches the hex controller, so
      Edit › Undo does nothing in Text until this step routes it; add the real-app smoke
      check here.
- [x] 14b. **Core, BrowserKit, App: New File** (D-m): the `makeFile` operation and its undo,
       the menu item and sheet, opening the file in Text. Tests: exclusive creation, a
       taken name, undo to the Trash.
- [x] 15a. **Core: the tree diff** (D-e): a pure function over the piece lists of two
      versions: longest common prefix and suffix by source and offset, widened to line
      starts in both versions (a line feed is a character boundary in every supported
      encoding, aligned to the code unit in UTF-16), giving the byte window to decode
      again. Fuzz-tested against the whole-file decode.
- [x] 15b. **TextEditKit: applying a window** (D-e): decode the window, replace the
      matching text range in one storage edit and update the byte map, `LineStarts`, ruler
      and status; scrolling and the selection outside the window are kept.
- [x] 15c. **EditorKit: the session reaches the text** (D-e): undo, redo, revert, reload
      and hex edits use 15a and 15b instead of 14g's full reload; after undo and redo the
      selection is the step's (bytes mapped to characters); a change larger than the
      window D-e handles cheaply decodes the text again off the main actor with a
      "Loading…" notice; a reload that leaves the file over the threshold switches the
      tab to Hex with a status message.
- [x] 15d. **Tests: the text/session invariant** (D-e): fuzz in EditorKit with a real
      `NSTextView` in a window: after any sequence of text edits, hex edits, undo, redo,
      mode switches and saves, the storage's string equals the decoded snapshot and the map
      and `LineStarts` match fresh ones.
- [x] 16a. **EditorKit: the encoding follows the bytes** (D-h): the item remembers each
      conversion's trees before and after with their encodings, so undoing a conversion
      goes back to reading the old encoding and redo returns to UTF-8; the text reload
      path (15c) reads the encoding of the version it shows.
- [x] 16b. **Core: convert to UTF-8** (D-h, D-l): re-encode the whole text off the main
      actor as one undo step through the span rewrite; placeholders keep their original
      bytes (review decision 8); the BOM is dropped. Fuzz-tested against a model.
- [x] 16c. **TextEditKit: the unencodable-input message** (D-h): typing or pasting what
      the encoding can't hold is refused with a beep, and the status line names the
      character and the encoding and says that Text › Convert to UTF-8… would allow it.
- [x] 16d. **EditorKit, App: Text › Convert to UTF-8…** (D-h, D-n): `editor.text.
      convertToUTF8` in the Text menu, enabled when the encoding isn't UTF-8, with a
      sheet naming the encoding and saying undo reverts it. A UTF-16 file that holds
      placeholders (a lone surrogate or an odd trailing byte) is refused with a message,
      because those bytes would read differently in UTF-8 (user decision). Smoke: an emoji
      refused in a CP1252 file, Convert, undo and redo.
- [x] 17. **TextEditKit, App: Text › Encoding** (D-i), saved with the tab, and the header's
      encoding pop-up (D-n).
- [x] 18. **TextEditKit, App: line endings** (D-j): indicator, header pop-up and conversion.
- [x] 19. **EditorKit: find in text mode** (D-k): options, count, highlight all.
- [x] 20. **EditorKit: replace in text mode** (D-k, D-l): Replace, Replace & Find, Replace
      All with regex templates.

### Part E: proving it

- [x] 21. **Tests: round trip through modes and saves**: random sequences of text edits (with
      invalid bytes and every encoding), hex edits, mode switches, undo, redo, conversions
      and saves on real temp files, comparing the file to the model after each save.
- [x] 22. **Smoke: text mode in the running app**: F4 on a text file opens Text; typing, marked
      text committed and cancelled through the real view, paste, Return in a CRLF file;
      typing at the end of a file without a final line ending adds one, typing elsewhere
      doesn't; switch to Hex mid-edit, edit, back, undo both; save and compare bytes,
      invalid bytes included; an emoji refused in a CP1252 file, then Convert to UTF-8, undo
      (the text reads as CP1252 again) and redo; line-ending conversion; Encoding
      reinterpretation; text Replace All on a 15 MB file is one undo step and stays under
      the stall gate; hex Replace All over a 256 MiB file through the span rewrite;
      footprint at the threshold within the budget, and opening it in Text stays under the
      stall gate; ⌃⌘T and ⌃⌘H switch modes in the editor and in Quick View; ⌘L goes to a
      line in text mode; a file dropped on the text view opens instead of inserting; typed
      `"` and `--` stay as typed; restoration keeps the mode; File › New File… through the
      real menu and sheet creates the file, opens it in Text, and typing and saving write
      it.
- [x] 23. **Docs**: PLAN.md decisions (D69 on); D9 and §4.7 (F4 no longer hex only); §4.10
      and §4.2 As built; §4.11 (the mode keys, New File, the Text menu); §6 row; §9 (the
      ⌘1–⌘4 conflict settled; legacy multi-byte encodings, converting to other
      encodings, untitled editor tabs, the shared text storage for M11, Quick View source
      highlighting still open); README; DEVELOPMENT.md (the new test target); this file's
      status.

## Out of scope

- The large-text viewer (M9b) and Markdown mode (M9c). Markdown opens in Text until M9c.
- Legacy multi-byte encodings and converting to encodings other than UTF-8 (D-b, D-i).
- Regex in hex mode; `??` wildcards in hex patterns (§4.5, later).
- Syntax coloring while editing (decided 2026-11-30): M9c builds one highlighter for
  Markdown and the structured formats Quick View colors (JSON, XML, plist, YAML, TOML,
  CSV, TSV, `.properties`), with colors that are only drawn and recoloring after edits.
  The spike measures its cost (D-a). Source code highlighting stays deferred (§9, from
  M7b).
- Several text views of one session (M11, §4.9): one tab per session, as now, so the
  storage belongs to the tab's controller until then.
- Dirty-range highlighting in text mode.
- Font, threshold and other text preferences (M10).
- Editing in QuickView or the preview pane (D57).

## Review decisions

1. ~~**D-f: rename `HexEditorItem` to `EditorItem`?**~~ Approved 2026-11-30: its own
   mechanical commit before the text mode lands.
2. ~~**D-b: the encoding list**~~ Approved 2026-11-30: UTF-8, UTF-16 LE/BE, CP1252, ISO
   Latin-1 and Mac Roman, with CP1252 as the fallback.
3. ~~**D-c: placeholders**~~ Approved 2026-11-30: drawn as a tinted `U+FFFD`; copying
   one copies a plain `U+FFFD` without its original bytes (Copy as Hex moves those).
4. ~~**D-k: Replace in overwrite mode**~~ Decided 2026-11-30: a replacement of another
   length is made, with a warning rather than a refusal.
5. ~~**D-a: the limits**~~ Approved 2026-11-30: 16 MB, a 64 KiB longest line, 256 MB of
   footprint growth, 16 ms typing latency; over the line limit, Hex by default and a
   warning before Text.
6. ~~**D-l: the span-rewrite threshold**~~ Approved 2026-11-30: starts at 10,000
   matches, measured in step 6. Lowered to 5,000 after the measurement (about 21 ms
   on the main actor).
7. ~~**D-f: mode switcher keys**~~ Decided 2026-11-30: ⌃⌘T Text and ⌃⌘H Hex in the
   editor's scope, ⌃⌘M kept for Markdown.
8. ~~**D-h: Convert to UTF-8**~~ Approved 2026-11-30: invalid bytes kept, BOM dropped.
9. ~~**D-g: wrapping on by default**~~ Approved 2026-11-30, with Return inserting the
   file's dominant line ending.
10. ~~**D-m: New File**~~ Approved 2026-11-30: no default key, prefilled `untitled.txt`.

Found in the final pass:

11. ~~**Go to Line in text mode**~~ Approved 2026-11-30: ⌘L asks for `line` or
    `line:column` in text mode (D-f).
12. ~~**⌃⌘T and ⌃⌘H in Quick View**~~ Approved 2026-11-30: they switch its `Text` and
    `Hex` segments too (D-f, step 12).
13. ~~**D-n: a top-level Text menu**~~ Approved 2026-11-30: after View, with header
    pop-ups for encoding and line endings.

From the spike:

14. ~~**D-a: the limits after the spike**~~ Approved 2026-12-01: 16 MB, 64 KiB and the
    256 MB budget kept; the borderline typing p95 is a target for step 14's edit path,
    and the 133 ms unwrapped stall at 64 KiB is accepted (wrapping is on by default).
15. ~~**D-b: a UTF-8 file with a few invalid bytes**~~ Approved 2026-12-01: opens as
    UTF-8 with the invalid bytes as placeholders (D-b rule 3, step 10b).

## Verification

- **Automated:** after every code commit, the checks in `AGENTS.md` ("Verifying"),
  selective before each local commit and full before pushing, on macOS 15, 26 and 27
  through CI. The invariant fuzz (D-e) and the round trip (step 21) run in the unit
  suite; the smoke test (step 22) proves the behaviour in the sandboxed app.
- **By hand** (not automatable on CI): typing into several selections in a Text tab
  (⌘-drag two ranges, type a character: AppKit may collapse them or edit only the first,
  which the step 14d tests can't show; the multi-range path is reached by paste and
  programmatic edits), IME with real input methods (Japanese, Pinyin;
  not done in the spike, so before step 14 is closed),
  the spike's measurements on the dev Mac, and a 4 GiB hex Replace All timed for
  responsiveness and disk use.
