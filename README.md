# Twin Panes

[![coverage](https://edudar-dev.github.io/twin-panes/badge.svg)](https://edudar-dev.github.io/twin-panes/)

**A fast, keyboard-first, two-panel file manager for macOS, with a hex editor
built in.**

[twin-panes.edudar.dev](https://twin-panes.edudar.dev) introduces the app, with a mock you
can try in the browser.

Twin Panes is for people who live in Norton Commander, Total Commander or
ForkLift and want that on a modern Mac. It has two panels side by side, tabs in
each, and F-keys for everything. Viewing and editing files happens in a tab of
the same window, so you never juggle a pile of separate windows.

![Two panels side by side: a hotel folder on the left, a volume's top folder on the right
with a second tab, the sidebar of favorites and the function-key bar](docs/assets/screenshot-panels.png)

The screenshots show a made-up disk; no real files were harmed.

## What it does today

Twin Panes is early and changing quickly. Right now it offers:

- **Two-panel, tabbed workspace:** Side-by-side browser panels with a draggable
  split that keeps its position with Quick View open, moves in 5% steps (`⌃⌘←`,
  `⌃⌘→`), returns to 50/50 (`⌃⌘=` or a double-click) and shows its percentages while
  resizing; keyboard focus switching; and Safari-style tabs in each panel that you can
  reorder or move between sides.
- **Sidebar, restore and path completion:** A Finder-style sidebar of favorites
  and mounted volumes (with eject), and Tab completion in the path field, like a shell's.
  When macOS reopens windows, each comes back with its own panels, tabs and zoom.
  Views of the same file share edits across windows, including recovered edits.
- **File operations, Norton Commander style:** Copy and move to the other panel (F5,
  F6), rename (F2), new folder (F7), new file (⇧F4), trash (F8) and delete (⇧F8)
  with an optional function-key bar. Copies and moves queue and run one at a time, with a
  toolbar activity popover where they can be paused or cancelled, conflict handling
  (replace, skip, keep both or merge, for one item or all) and undo, also across volumes
  and for iCloud files.
- **Preview pane, Quick View, and F4 editing:** A collapsible right preview pane (`⇧⌘P`)
  with Quick Look and file metadata (permissions, flags, extended attributes). F3 Quick
  View follows the cursor in the opposite panel (`⇧F3` opens one in the same panel), can
  be kept with `Keep`, and shows unsaved edits live, all without opening the file for
  editing. It pretty-prints JSON, XML and property lists, aligns CSV and TSV columns, and
  colors YAML, TOML and `.properties` with a muted palette for light and dark appearances;
  other text shows as text, other documents in Quick Look, and anything as read-only hex.
  Text wraps to the pane and Pretty starts with horizontal scrolling. Use **Text › Wrap
  Long Lines** in either Quick View text mode and in the read-only large-text viewer.
  Text previews show files up to
  2 MiB in full and a bounded prefix of larger files.
  A format menu reads a file as another format, once or for every file with its
  extension. `F4` (or Return / double-click) opens a file in the editor in the opposite
  panel.
- **Responsive folder browsing:** Handles folders with 100,000+ files without
  stalling the UI, streaming rows as they load, tracking external changes live,
  and supporting sorting, history, type-to-select, jumping to the first or last item
  (`⌘←` / `⌘→`), and package inspection. A status
  bar within each panel shows its selection's size and folder totals.
- **Multi-gigabyte hex viewer:** Opens 4 GB+ files near-instantly with smooth
  scrolling and low memory use, reading only the visible slice of the file.
- **Search and data inspection:** Searches hex or text (UTF-8, UTF-16 LE/BE)
  across huge files with progress and cancel, highlights all matches, and
  decodes bytes under the cursor in a live data inspector. Select bytes in Hex mode
  and click Calculate CRC-32C to check the selection, including unsaved edits.
- **Fast, safe hex editing:** Inserts, deletes and overwrites hex or text with unlimited
  undo/redo, patches only changed ranges on save, protects against concurrent
  external edits, and recovers unsaved changes after a crash. Backspace and forward
  Delete remove bytes in the default insert mode; overwrite mode zeroes them. Cut and
  Paste support hex and text selections. Bytes can be grouped in 2, 4 or 8 and shown in
  little-endian order (**View › Byte Order**) without changing the file. Edit › Insert
  Mode, the Insert key or the editor header switcher changes the mode; saves show
  percentage progress.
- **Text editing:** Text mode has line numbers and optional wrapping. Files over the
  configurable editable-text limit (default 16 MiB, adjustable from 1 to 64 MiB in
  **Settings…**, `⌘,`) or with very long lines open in the read-only large-text viewer.
  `⌃⌘T` and `⌃⌘H` switch between Text and Hex over the same edits and undo history.
  **File › New View of This Editor** opens another view in Hex. Only one view of a
  file can use Text at a time. Switch that view to Hex or close it to use Text elsewhere.
  Reads UTF-8, UTF-16, Windows-1252, ISO Latin-1 and Mac Roman, keeps bytes that aren't
  valid text exactly as they were, converts to UTF-8 and between LF, CRLF and CR line
  endings, and goes to a line with `⌘L`.
- **Bookmarks:** use **View › Toggle Bookmark** to mark or unmark a position. Jump
  through the current file with **Next Bookmark**, **Previous Bookmark** or the
  **Bookmarks** submenu. Marks follow edits across Text and Hex until you close,
  reload or revert the file.
- **Following logs:** the **Follow** button in the editor or Quick View header (or
  **View › Follow**)
  shows new lines as another process writes them, like `tail -f`, marked until you have
  seen them; scroll up to pause
  and click **Scroll to End** to resume.
- **Per-pane zoom:** When an editor or Quick View text/hex viewer has focus, `⌘+` (or
  `⌘=`), `⌘-`, and `⌘0` (**View › Zoom In / Zoom Out / Actual Size**) zoom that pane in
  10% steps (30%–500%) or reset to 100%, leaving other panes and global font settings
  untouched. In Markdown Split layout, zoom follows whichever half (source or preview) has
  focus.
- **Appearance, themes, editor settings, and key bindings:** **Twin Panes › Settings…** (`⌘,`)
  lets you choose **System**, **Light**, or **Dark** appearance and a coherent color theme
  (**System**, **Paper**, **Graphite**, **Harbor**, **Ledger**, **Lichen**, **Kiln**,
  **Indigo**, or **High Contrast**) applied live across the file browser, Hex/Text editors,
  syntax highlighting, selections, and previews (**Indigo** also sets file lists in a
  monospaced font, with a marker bar on selected rows, adds path headers to editors and Quick
  View, restyles footers and progress bars, and draws the function-key bar as
  keycaps), alongside editor font and size, default Hex bytes per row, optional editor color
  overrides, and the editable-text file-size limit—without discarding open files, edits, or
  undo history. Every theme marks the active and target panels with a stripe along
  their top edge. The
  **Shortcuts** tab lists commands by readable name and context, detects overlapping-scope
  conflicts before saving, and lets you reassign, remove, or reset shortcuts with live menu and
  function-key bar updates.
- **Markdown editing and live preview:** Recognized Markdown files up to 3 MiB open in
  Text mode with syntax-colored source and a three-icon **Source · Split · Preview** control
  (`⇧⌘P`), with layout names in the hover tooltips.
  Split and Preview render GitHub-flavored Markdown in a sandboxed, JS-disabled web view
  with Light/Dark styling, bidirectional scroll sync, block-level live updates, in-page
  Find, confined local raster images (with explicit parent-folder grants), and safe link
  routing, sharing the file's edits, selection and undo history with Text and Hex. Larger
  Markdown files edit as plain text without the preview.
- **Find and replace in the editor:** Replace, Replace & Find and Replace All (one undo
  step) in Hex and Text, with whole word and regular expression searches in Text.
- **Build details for bug reports:** The About window lists the build number, git
  commit (marked when the tree had uncommitted changes), ref, build date, configuration,
  Xcode and Swift versions, architecture, macOS version and sandbox state, plus the
  project link; its **Copy Build Info** button copies the same text.
- **Native and sandboxed:** Built in AppKit with light/dark appearance support,
  custom file icons, arrows marking symbolic links, and macOS App Sandbox protection
  with remembered folder grants.

## A closer look

F3 Quick View in the opposite panel, pretty-printing a one-line JSON file as the cursor
moves:

![Quick View showing a room-service order as pretty-printed, colored JSON beside the
folder that holds it](docs/assets/screenshot-quick-view.png)

The hex editor in Single Pane Mode, filling the whole window, with 32 bytes per row, a text search for a WAV
file's `data` chunk and the data inspector decoding the bytes after it:

![Hex editor showing a WAV file with the data chunk found and the data inspector
open](docs/assets/screenshot-hex-editor.png)

Text mode beside the folder it came from, with line numbers, encoding and line-ending
menus, and find and replace:

![Text editor showing a dictation transcript with a find and replace bar searching for
cherry pie](docs/assets/screenshot-text-editor.png)

Text files over 16 MiB or with a line over 64 KiB open in a read-only large-text viewer.
It indexes in the background, supports UTF-16, Find and Go to Line, and carries selections
and saved positions between Text and Hex. Encoding choices reinterpret the same bytes.

## Where it's going

In rough order:

1. **Polish:** More text encodings in the hex view.
2. **Power-user workspace:** A built-in terminal.
3. **More file-manager features:** Dragging files between panels and Finder, remote
   connections, folder compare and sync, batch rename, archives, and Norton
   Commander-style marking.

The active roadmap and upcoming work live in
[GitHub Milestones](https://github.com/edudar-dev/twin-panes/milestones). Current
architecture contracts and design decisions are documented in
[docs/spec/README.md](docs/spec/README.md) and
[docs/DECISIONS.md](docs/DECISIONS.md).

## Requirements

- macOS 15 Sequoia or later
- A Mac with Apple silicon (there is no Intel build)

There are no downloadable releases yet. To try it, build it from source; see
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Contributing

Issues and ideas are welcome. To work on the code, start with
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md), which covers building, testing and
how the source is organized.

## Credits

The Paper theme is based on [Flexoki](https://stephango.com/flexoki), and the Graphite theme on
[Squirrelsong Light](https://github.com/sapegin/squirrelsong) and
[Kanagawa Dragon](https://github.com/rebelot/kanagawa.nvim). All three are MIT licensed.

## License

Apache-2.0. See [LICENSE](LICENSE).
