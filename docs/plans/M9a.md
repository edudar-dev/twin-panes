# M9a plan: text mode and find/replace

_Status: draft for review 2026-11-30. Nothing implemented; step 0 (the TextKit spike)
runs first and may change D-a, D-g and the threshold._

M9 is three milestones (PLAN.md §6): M9a (this plan), M9b (large-text viewer) and M9c
(Markdown mode). M9b and M9c get their own plans once step 0 has settled which text
system the editor uses; M9c builds on this plan's text view, M9b does not.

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
- **Limits**, measured on the dev Mac and a CI runner: opening time, memory
  (`phys_footprint`) and typing latency (key to drawn) for UTF-8 files of 4, 8, 16 and
  32 MB with 80-byte lines, and opening and scrolling a file whose longest line is
  16 KiB, 64 KiB, 256 KiB and 1 MiB, wrapped and unwrapped.

From the measurements the spike sets, for review:
- **The size threshold** (start: 16 MB, §4.10). Above it Text is disabled with "Too
  large for text editing"; M9b's viewer takes these files.
- **A longest-line limit** (start: 64 KiB). The longest line is found while decoding; a
  file over it opens in Hex by default and Text shows a notice before switching.
  Proposed: allowed with a warning, since the user asked for it.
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
3. Otherwise `NSString.stringEncoding(for:…)` on the first 64 KiB, limited to this list with `suggestedEncodingsKey` and
   `useOnlySuggestedEncodingsKey`. UTF-16 without a BOM is suggested only when
   alternate bytes of the sample are mostly zero.
4. Otherwise CP1252, the superset most files that aren't UTF-8 were written in, with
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
outside the window are kept.

**Invariant**, tested by fuzzing in EditorKit with a real `NSTextView` in a window:
after any sequence of text edits, hex edits, undo, redo, mode switches and saves, the
storage's string equals the decoded snapshot, and the map matches a fresh one.

### D-f: one editor item, two modes (`EditorKit`, app)

- `HexEditorItem` becomes `EditorItem` (review decision 1), hosting a mode controller:
  `HexEditorViewController` as now, or `TextModeViewController` from `TextEditKit`. Each
  is built when first shown and kept while the tab lives. The find bar, header and
  status line belong to the item; the inspector stays in hex.
- **Switcher:** a `Hex | Text` segmented control in the editor header beside the insert
  mode control, and View › Hex and View › Text (commands `editor.mode.hex`,
  `editor.mode.text`) with no default keys, since ⌘1–⌘3 clash with Finder's view modes
  (§9).
- **Switching** keeps the session, undo history and dirty state, and maps the selection:
  bytes to the characters holding them, characters to their bytes. If the tree changed
  since the text view last showed it, D-e's diff brings it up to date before it shows;
  if it changed more than the window D-e handles cheaply (a replace over most of the
  file), the text is decoded again off the main actor with a "Loading…" notice.
- **Default mode** when F4, Return, File › Open or a drop opens a file: Text when its
  `UTType` conforms to `public.text` (Markdown too, until M9c) and it is under the
  threshold and the longest-line limit (D-a); Hex otherwise. An open tab keeps its mode.
- **Restoration:** `EditorState` version 3 adds the mode, the encoding override (D-i)
  and wrapping (D-g). Version 2 states come back in Hex, as they were saved.
- **Insert mode** stays a hex control: text mode always inserts, as text editors do. The
  header shows it only in hex.

### D-g: the text view (`TextEditKit`)

- `NSTextView` on TextKit 2 (per D-a), monospaced system font at the hex view's size,
  editable unless the session is read-only.
- **Off:** continuous spell checking, grammar, smart quotes and dashes, text
  replacement, data and link detection, `usesFindBar`, `usesFindPanel` (our find bar
  handles ⌘F, D-k). These would change bytes the user didn't type.
- **Line numbers** in a ruler that reads text layout fragments from
  `NSTextLayoutManager` for the visible rect, numbered from a `LineStarts` index (UTF-16
  offsets of line starts, kept up to date by edits, about 1.6 MB for 200,000 lines).
- **Wrap lines** (View › Wrap Lines, `editor.text.wrapLines`, per tab, on by default)
  toggles between wrapping to the view and a horizontally scrolling text container.
- **Return** inserts the file's line ending (D-j), not always LF. Tab inserts a tab:
  the registry binds Tab only in the file list (§4.11).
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
  In overwrite mode a replacement of another length is refused with a message, since
  overwrite mode never changes the length (M8 D-h; review decision 4).
- **Text mode:** the kind pop-up gives way to Ignore Case, Whole Word and Regular
  Expression; the bar shows "3 of 120" and Find All highlights every match with a
  TextKit rendering attribute (no storage change). Regex replacement takes `$1`
  templates (`NSRegularExpression`). ⌘E puts the selected text in the field.
- `TextSearch` (`TwinPanesCore`) runs literal, whole-word and regex searches over an
  immutable copy of the text on `Searcher`'s pool, cancellable, capped at
  `Searcher.defaultLimit` highlights; Replace All asks for every match. Regex is limited
  to the text mode (§4.10).
- Every edit drops Find All's highlights, as hex does now.

### D-l: Replace All and other big edits are one undo step (`TwinPanesCore`)

- **Multi-range edit:** `EditBuffer.replace(_ edits: [RangeReplacement])` and the
  matching `EditorSession` call apply sorted, non-overlapping replacements back to front
  as one tree change: one undo step, one journal comparison (M8 D-c records it).
- **Span rewrite:** above a match count (start: 10,000, measured in step 6) the edits
  would add too many pieces (§4.2's bound; §9 asks to revisit past ~100k pieces). Then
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

## Commits

Each at most 250 changed lines, verified alone, stopping for review before each commit.
The order puts hex replace first (usable on its own), then the text mode read-only, then
editing, so each increment can be exercised in the app.

### Part A: the spike

0. **Spike** (not committed): D-a's checks and measurements; results, the chosen text
   system and the limits recorded in this file (a `Plans:` commit) and reviewed before
   step 10.

### Part B: the model (`TwinPanesCore`)

1. **Core: text encodings and detection** (D-b): `TextEncoding`, single-byte tables,
   `EncodingDetector`. Tests: each BOM, valid and invalid UTF-8, BOM-less UTF-16, CP1252
   and Mac Roman samples, empty and one-byte files.
2. **Core: lossless decoding and encoding** (D-c): `TextDecoder` with the placeholder
   map, `TextEncoder` returning the first character it can't encode. Tests: every
   invalid-sequence kind per encoding; decode then re-encode of valid text is exact.
3. **Core: `TextByteMap`** (D-d): queries and edits, fuzzed against a brute-force model.
4. **Core: `LineEndings`** (D-j): counts in code units, the dominant ending, the
   rewrite. Tests: mixed files, CR at a chunk's end before LF, UTF-16 alignment.
5. **Core: multi-range edits** (D-l): `EditBuffer` and `EditorSession`, one undo step,
   journaled. Fuzz against the `[UInt8]` model with undo and redo.
6. **Core: `SpanRewrite`** (D-l): streamed rewrite into the add buffer, progress,
   cancel, free space, stale refusal; the threshold measured (piece count, tree memory,
   time) and recorded in the commit. May split into the scan-and-write pass and the
   session call if it passes 250 lines.
7. **Core: `TextSearch`** (D-k): literal, ignore case, whole word, regex, limits,
   cancellation, template replacement.

### Part C: replace in hex

8. **EditorKit, App: the replace row and Replace** (D-k): the row, ⌥⌘F, Replace and
   Replace & Find in hex, overwrite-mode refusal, Find menu items and commands.
9. **EditorKit: hex Replace All** (D-l): per-match below the threshold, span rewrite
   above, progress and cancel in the bar, one undo step.

### Part D: the text mode

10. **EditorKit: `HexEditorItem` becomes `EditorItem`** (D-f): the rename alone
    (about 100 lines across sources, app and tests).
11. **TextEditKit: read-only text view** (D-g): decoding off the main actor into the
    storage and map, the view's settings, placeholder tint; adds `TextEditKitTests`
    (Package.swift).
12. **EditorKit, App: the mode switcher** (D-f): the header control, View › Hex / Text,
    selection mapping, default mode by type and limits, `EditorState` version 3, the
    text status line. Text is viewable from here on.
13. **TextEditKit: line numbers and wrapping** (D-g): `LineStarts`, the ruler, View ›
    Wrap Lines.
14. **TextEditKit: edits reach the session** (D-e): the delegate path, encoding,
    coalescing, Return's line ending, marked text, undo routed to the session. Text is
    editable from here on.
15. **TextEditKit: the session reaches the text** (D-e): undo, redo, revert, reload and
    hex edits applied by tree diff; the invariant fuzz test.
16. **TextEditKit, App: unencodable input and Convert to UTF-8** (D-h).
17. **TextEditKit, App: Text › Encoding** (D-i), saved with the tab.
18. **TextEditKit, App: line endings** (D-j): indicator and conversion.
19. **EditorKit: find in text mode** (D-k): options, count, highlight all.
20. **EditorKit: replace in text mode** (D-k, D-l): Replace, Replace & Find, Replace
    All with regex templates.

### Part E: proving it

21. **Tests: round trip through modes and saves**: random sequences of text edits (with
    invalid bytes and every encoding), hex edits, mode switches, undo, redo, conversions
    and saves on real temp files, comparing the file to the model after each save.
22. **Smoke: text mode in the running app**: F4 on a text file opens Text; typing,
    marked text committed and cancelled through the real view, paste, Return in a CRLF
    file; switch to Hex mid-edit, edit, back, undo both; save and compare bytes,
    invalid bytes included; an emoji refused in a CP1252 file, then Convert to UTF-8 and
    undo; line-ending conversion; Encoding reinterpretation; text Replace All on a 15 MB
    file is one undo step and stays under the stall gate; hex Replace All over a 256 MiB
    file through the span rewrite; footprint at the threshold within the budget;
    restoration keeps the mode.
23. **Docs**: PLAN.md decisions (D69 on), §4.10 and §4.2 As built, §6 row, §9 (legacy
    multi-byte encodings, converting to other encodings, the shared text storage for
    M11, Quick View source highlighting still open); README; DEVELOPMENT.md (the new test
    target); this file's status.

## Out of scope

- The large-text viewer (M9b) and Markdown mode (M9c). Markdown opens in Text until M9c.
- Legacy multi-byte encodings and converting to encodings other than UTF-8 (D-b, D-i).
- Regex in hex mode; `??` wildcards in hex patterns (§4.5, later).
- Syntax highlighting of source code (deferred from M7b, §9; a candidate for M9c's
  highlighter work).
- Several text views of one session (M11, §4.9): one tab per session, as now, so the
  storage belongs to the tab's controller until then.
- Dirty-range highlighting in text mode.
- Font, threshold and other text preferences (M10).
- Editing in QuickView or the preview pane (D57).

## Review decisions

1. **D-f: rename `HexEditorItem` to `EditorItem`?** Proposed: yes, as its own mechanical
   commit before the text mode lands, so no new code is written against the old name.
2. **D-b: the encoding list** (UTF-8, UTF-16 LE/BE, CP1252, ISO Latin-1, Mac Roman) and
   CP1252 rather than ISO Latin-1 as the fallback?
3. **D-c: placeholders** drawn as a tinted `U+FFFD`, and copying one copies `U+FFFD`
   without its original bytes?
4. **D-k: Replace in overwrite mode** refuses a replacement of another length?
5. **D-a: the limits to measure against**: 16 MB, a 64 KiB longest line, 256 MB of
   footprint growth, 16 ms typing latency. A file over the line limit opens in Hex, and
   switching it to Text warns first rather than refusing?
6. **D-l: the span-rewrite threshold** starts at 10,000 matches, to be measured?
7. **D-f: no default keys** for the mode switcher (§9 conflict with ⌘1–⌘3)?
8. **D-h: Convert to UTF-8** keeps invalid bytes as they are and drops a BOM?
9. **D-g: wrapping on by default**, and Return inserting the file's dominant line
   ending?

## Verification

- **Automated:** after every code commit, the checks in `AGENTS.md` ("Verifying"),
  selective before each local commit and full before pushing, on macOS 15, 26 and 27
  through CI. The invariant fuzz (D-e) and the round trip (step 21) run in the unit
  suite; the smoke test (step 22) proves the behaviour in the sandboxed app.
- **By hand** (not automatable on CI): IME with real input methods (Japanese, Pinyin),
  the spike's measurements on the dev Mac, and a 4 GiB hex Replace All timed for
  responsiveness and disk use.
