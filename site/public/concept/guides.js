// The text the mock's files explain Twin Panes with, as Markdown: the README at the top
// and a guide for each folder.

const md = (...lines) => lines.join('\n');

export const README_MD = md(
  '# Two panels. Native macOS speed.',
  '',
  '**Twin Panes** is a file manager for macOS with two folders side by side and a key for everything. It also opens what’s inside your files, from Markdown to raw bytes, in the same window.',
  '',
  '> This page is a **concept** for the next website: a small mock of the app with a made-up disk. Press **Tab** to switch panels, **↑ ↓** to pick a file and **F5** to copy it. **Esc**, then **Tab**, reaches the buttons. On a phone, use the tabs at the top.',
  '',
  '## Look around',
  '',
  'Each folder here is one part of the app, with a short guide and something to try. Open one with **Return**, a double-click, or a tap on a phone.',
  '',
  '## Why two panels',
  '',
  'The panel you’re in is the source and the other one is the destination. Copying or moving takes one key, with no second window to arrange. If you know Norton Commander, Total Commander or ForkLift, you already know how it works.',
  '',
  '## What it does today',
  '',
  '- **File work from the keyboard**: `F2` Rename, `F5` Copy, `F6` Move, `F7` New Folder and `F8` Trash. Long copies can be paused, name conflicts ask first, and you can undo.',
  '- **Quick View**: `F3` shows the file under your cursor in the other panel. JSON, XML and property lists are laid out and colored, and CSV columns line up.',
  '- **Editing in place**: `F4` opens text and Markdown beside the folder they came from, with a live preview for Markdown.',
  '- **Any file as bytes**: the hex editor opens files of 4 GB and more, reads only the part you see, and saves only what you changed.',
  '- **Very large folders**: rows appear as they load, so folders with 100,000+ files stay responsive.',
  '- **A real Mac app**: built in Swift and AppKit, with tabs, eight themes in light and dark, and the macOS App Sandbox.',
  '',
  '## Coming soon',
  '',
  'Dragging files between panels and Finder, a built-in terminal, remote connections, folder compare and sync, batch rename and archives. The [milestones](https://github.com/edudar-dev/twin-panes/milestones) show what’s being worked on.',
  '',
  '## Get it',
  '',
  'Twin Panes is early and changing quickly. There’s no download yet, so for now you build it from source. You need macOS 15 or later, a Mac with Apple silicon, and Xcode 16 or later.'
);

export const FILE_WORK_MD = md(
  '# File work',
  '',
  'The panel you’re in is the source and the other one is the destination.',
  '',
  '- **Copy and move**: `F5` copies and `F6` moves to the other panel. `F2` renames and `F7` makes a folder.',
  '- **Name conflicts**: the app asks whether to replace, skip, keep both or merge folders, and can apply the answer to the rest.',
  '- **Undo**: `⌘Z` takes back a copy, a move, a rename or a trip to the Trash.',
  '- **Operations queue**: copies and moves run one at a time, and can be paused or cancelled from the toolbar.',
  '- **Very large folders**: rows appear as they load, so folders with 100,000+ files stay responsive.',
  '',
  '## Try it',
  '',
  '1. Pick `Shelf List.txt` and press `F5`. A copy lands in the other panel.',
  '2. Back in this list, press `F8` to move the file to the Trash, then press **Undo**.',
  '',
  '> This mock is simpler than the app: it replaces a file of the same name without asking, and has no queue.'
);

export const QUICK_VIEW_MD = md(
  '# Quick View',
  '',
  '`F3` shows the file under your cursor in the other panel, without opening it for editing.',
  '',
  '- JSON, XML and property lists are laid out and colored.',
  '- CSV and TSV columns line up.',
  '- YAML, TOML and `.properties` files are colored.',
  '- A file can also be read as another format, as text or as bytes.',
  '',
  '## Try it',
  '',
  'Pick `Room Service.json`, then `Guest Ledger 1989.csv`, `Housekeeping.yaml` and `Key Cabinet.xml`, and watch the other panel follow. `F4` shows a file as it’s saved. On a phone, tap a file and then **Preview & Edit**.'
);

export const EDITING_MD = md(
  '# Editing',
  '',
  '`F4` opens a file in an editor in the other panel.',
  '',
  '- Text has line numbers and optional wrapping. Markdown has a live preview beside its source.',
  '- The app reads UTF-8, UTF-16, Windows-1252, ISO Latin-1 and Mac Roman, and converts between LF, CRLF and CR line endings.',
  '- **Follow** shows new lines as another program writes them, like `tail -f`.',
  '',
  '## Try it',
  '',
  '1. Pick `Trail Notes.md`, press `F4` and type: the preview changes with you. `F3` goes back to viewing.',
  '2. Pick `Desk Memo UTF-16.txt`, then **Hex** above it: each letter takes two bytes. `F3` shows it as text again.',
  '3. `Wake-up Calls.log` is the kind of file you’d follow. The mock doesn’t add lines to it.'
);

export const HEX_MD = md(
  '# Hex',
  '',
  '`Tape 0224 1130.wav` is a two-second recording, made on this page.',
  '',
  '- Files of 4 GB and more open almost at once: the app reads only the part you see.',
  '- **Search** looks for bytes or text across the whole file and marks every match.',
  '- The **data inspector** reads the bytes at the cursor as numbers, dates and characters.',
  '- Editing inserts, deletes and overwrites, with undo, and saving writes only what changed.',
  '',
  '## Try it',
  '',
  '1. Pick the recording. Its first bytes spell `RIFF`, then `WAVE`.',
  '2. Click the byte at offset 0x18. The inspector reads **UInt32** as 44100, the sample rate.',
  '',
  '> This mock shows the first 1,024 bytes, and has no search or editing.'
);

export const THEMES_MD = md(
  '# Themes and settings',
  '',
  '`⌘,` opens Settings.',
  '',
  '- **Eight themes**, each in light and dark: System, Paper, Graphite, Harbor, Ledger, Lichen, Kiln and High Contrast.',
  '- **Editors**: the font and its size, and how many bytes a Hex row holds.',
  '- **Shortcuts**: reassign, remove or reset a command’s keys. The app warns about conflicts before saving.',
  '',
  '## Try it',
  '',
  'Pick `Shortcuts.csv` for the main keys. This mock has one look: to try the themes, follow **Current site** at the top of the page.'
);

export const UNDER_THE_HOOD_MD = md(
  '# Under the hood',
  '',
  'Twin Panes is written in Swift and AppKit.',
  '',
  '- **Large files**: the app reads only what it shows. Large text is indexed in the background, with a checkpoint every 64 KiB, so going to a line doesn’t read the whole file again.',
  '- **Long lines**: in the large-text viewer, a line longer than 4 KiB continues on further rows.',
  '- **Sandbox**: the app runs in the macOS App Sandbox and remembers the folders you grant it. The network entry in its entitlements is for the web view that draws Markdown, with JavaScript off.',
  '',
  '## Try it',
  '',
  'Read `TwinPanes.entitlements`, everything the app asks macOS for. `LargeTextLimits.swift`, `VirtualTextView.swift` and `FunctionKeyBar.swift` are from its source, and all of it is on [GitHub](https://github.com/edudar-dev/twin-panes).'
);

export const INSTALL_MD = md(
  '# Install',
  '',
  'There’s no download yet (signed downloads are coming soon), so for now you build it from source. You need macOS 15 or later, a Mac with Apple silicon, and Xcode 16 or later.',
  '',
  '```',
  'git clone https://github.com/edudar-dev/twin-panes',
  'cd twin-panes',
  'scripts/install-local.sh',
  '```',
  '',
  '## Try it',
  '',
  '`Twin Panes.app` here is a stand-in. Pick it and press `F5` to copy it to Applications, as the script does with the real one.'
);

export const WHATS_NEXT_MD = md(
  '# What’s next',
  '',
  'Nothing in this folder is in the app yet. All of it is coming soon.',
  '',
  '## Try it',
  '',
  'Open `Planned features.md`, or see the [milestones](https://github.com/edudar-dev/twin-panes/milestones) for what’s being worked on.'
);

export const PLANNED_MD = md(
  '# Coming soon',
  '',
  'In rough order:',
  '',
  '1. **Polish** (coming soon): more text encodings in the hex view, and bookmarks within a file.',
  '2. **Power-user workspace** (coming soon): multiple windows and a built-in terminal.',
  '3. **More file-manager features** (coming soon): dragging files between panels and Finder, remote connections, folder compare and sync, batch rename, archives and Norton Commander-style marking.'
);

export const DESK_MEMO_TXT = 'Front desk memo\nThe pie delivery moved to noon.\n';
