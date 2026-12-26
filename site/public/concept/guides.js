// The text the mock's files explain Twin Panes with, as Markdown: the README at the top
// and a guide for each folder.
import { SHORTCUTS } from '../sample-files.js';

const md = (...lines) => lines.join('\n');

// What the README and a guide both say, written once.
const NO_DOWNLOAD = 'There’s no download yet (signed downloads are coming soon), so for now you build it from source.';
export const BUILD_COMMANDS = md(
  '```',
  'git clone https://github.com/edudar-dev/twin-panes',
  'cd twin-panes',
  'scripts/install-local.sh',
  '```'
);
const THEME_LIST = 'Nine themes, each in light and dark: System, Paper, Graphite, Harbor, Ledger, Lichen, Kiln, Indigo and High Contrast';
const PLANNED_LIST = md(
  '1. **Polish** (coming soon): more text encodings in the hex view, and bookmarks within a file.',
  '2. **Power-user workspace** (coming soon): multiple windows and a built-in terminal.',
  '3. **More file-manager features** (coming soon): dragging files between panels and Finder, remote connections, folder compare and sync, batch rename, archives and Norton Commander-style marking.'
);

/** The app's other main keys, which the current site's table leaves out. */
const MORE_KEYS = [
  ['New file', '', '⇧F4'], ['Open', 'Return'], ['Go up a folder', '⌫'], ['Switch panels', 'Tab'], ['Show as bytes', '⌃⌘H'], ['Show as text', '⌃⌘T'],
  ['New tab', '⌘T'], ['Preview pane', '⇧⌘P'], ['Settings', '⌘,']
];
const key = name => (name ? `\`${name}\`` : '');
const KEY_TABLE = md(
  '| Action | Mac keys | F-key |',
  '|---|---|---|',
  ...[...SHORTCUTS, ...MORE_KEYS].map(([action, mac, fkey]) => `| ${action} | ${key(mac)} | ${key(fkey)} |`)
);

/** The links to the spec sheets, from the README or, with `folder` empty, from beside them. */
const specLinks = folder => md(
  '## Spec sheets',
  '',
  `- [Architecture](${folder}Architecture.md): the app’s modules and what each has`,
  `- [Limits](${folder}Limits.md): the sizes it works up to`,
  `- [How it’s built](${folder}How%20it's%20built.md): the language, packages and tests`
);

/** What the README says about the mock, which the document without scripts leaves out. */
export const MOCK_NOTE = '> This page is a **concept** for the next website. The window you’re in is a small mock of the app with a made-up disk: press **↑ ↓** to pick a file and **F5** to copy it, or follow a link here to open a folder. On a phone, use the tabs at the top.';

export const README_MD = md(
  '# Eight paws. All the speed.',
  '',
  '**Twin Panes** is a fast, keyboard-first file manager for macOS with two folders side by side, tabs in each and a hex editor built in. It also opens what’s inside your files, from Markdown to raw bytes, in the same window.',
  '',
  'It’s for people who know Norton Commander, Total Commander or ForkLift and want that on a modern Mac. You don’t need to have used any of them.',
  '',
  MOCK_NOTE,
  '',
  '## Why two panels',
  '',
  'Most file work goes from one folder to another. With two panels both are already on screen: the panel you’re in is the source and the other one is the destination. Pick a file, press `F5`, confirm, and it’s copied across. There’s no second window to open or arrange, and nothing to drag.',
  '',
  '![Twin Panes with a hotel’s folder in the left panel and the top folder of its volume in the right one](/shots/panels-indigo-dark.webp)',
  '',
  '## What it does today',
  '',
  'Twin Panes is early and changing quickly. This is what works now.',
  '',
  '### File work',
  '',
  'Copy, move, rename, make a folder or a file and trash with one key each, with tabs in each panel, a sidebar of favorites and volumes, and windows that come back after a relaunch. Copies and moves run one at a time and can be paused or cancelled; answer a name conflict once for all of them, and undo.',
  '',
  '[Open File work](File%20work/)',
  '',
  '### Quick View',
  '',
  '`F3` shows the file under your cursor in the other panel and follows it. JSON, XML and property lists are laid out and colored, CSV and TSV columns line up, and YAML and TOML are colored. A preview pane adds permissions, flags and extended attributes.',
  '',
  '![Quick View showing a one-line JSON file laid out and colored, beside the folder that holds it](/shots/quick-indigo-dark.webp)',
  '',
  '[Open Quick View](Quick%20View/)',
  '',
  '### Editing',
  '',
  '`F4` opens text in an editor in the other panel, with line numbers, find and replace, and a live preview for Markdown. It reads UTF-8, UTF-16 and older encodings, and can follow a log as it grows.',
  '',
  '[Open Editing](Editing/), or go straight to [Trail Notes.md](Editing/Trail%20Notes.md)',
  '',
  '### Hex',
  '',
  'Any file opens as bytes, even one of 4 GB and more, because only the part you see is read. Search for hex or text, inspect the values at the cursor, and insert, delete or overwrite: saving patches only what changed.',
  '',
  '![The hex editor with a recording open, a search match highlighted and the data inspector beside it](/shots/hex-indigo-dark.webp)',
  '',
  '[Open Hex](Hex/)',
  '',
  '### Themes and settings',
  '',
  `${THEME_LIST}. Settings also has the editors’ font and size, and lets you reassign any shortcut.`,
  '',
  '[Open Themes and settings](Themes%20and%20settings/)',
  '',
  '### Large files and folders',
  '',
  'A native app in Swift and AppKit. Rows appear as they load, so folders with 100,000+ files stay responsive.',
  '',
  '[Open Under the hood](Under%20the%20hood/)',
  '',
  specLinks('Under%20the%20hood/'),
  '',
  '## Main keys',
  '',
  KEY_TABLE,
  '',
  'These are the app’s default keys, and Settings can change them. On most Mac keyboards, hold `fn` for the F-keys. The app’s function-key bar is optional: turn it on from the View menu.',
  '',
  'The mock answers these keys for what it has: it has no tabs, preview pane, permanent delete or Settings window. `⌃⌘H` and `⌃⌘T` work in the panel that shows the file, so press `Tab` first. Your browser may keep a key for itself (most keep `⇧⌘N`); the F-key or the button does the same.',
  '',
  '## Build it from source',
  '',
  NO_DOWNLOAD,
  '',
  'You need:',
  '',
  '- macOS 15 Sequoia or later',
  '- A Mac with Apple silicon (there is no Intel build)',
  '- Xcode 16 or later',
  '',
  BUILD_COMMANDS,
  '',
  'The script builds a Release copy and puts **Twin Panes.app** in `/Applications`. To update, pull the latest code, quit the app and run it again. The [development guide](https://github.com/edudar-dev/twin-panes/blob/main/docs/DEVELOPMENT.md) covers working on the code.',
  '',
  '[Open Install](Install/) to try the last step here.',
  '',
  '## Folder access and the sandbox',
  '',
  'Twin Panes runs in the macOS App Sandbox. It asks before it first reads your folders and remembers what you allowed. Desktop, Documents, Downloads and iCloud Drive need their own permission even after you grant your home folder, and listing the Trash needs Full Disk Access. The Markdown preview runs with JavaScript off and loads nothing from the network.',
  '',
  '[Read the app’s entitlements](Under%20the%20hood/TwinPanes.entitlements)',
  '',
  '## What’s next',
  '',
  'Coming soon, in rough order. None of this is in the app yet.',
  '',
  PLANNED_LIST,
  '',
  'See [What’s next](What\'s%20next/) on this disk, or the [milestones](https://github.com/edudar-dev/twin-panes/milestones) for what’s being worked on.'
);

export const FILE_WORK_MD = md(
  '# File work',
  '',
  'The panel you’re in is the source and the other one is the destination.',
  '',
  '- **Copy and move**: `F5` copies and `F6` moves to the other panel. `F2` renames, `F7` makes a folder and `⇧F4` a file, which opens in the editor.',
  '- **Name conflicts**: the app asks whether to replace, skip, keep both or merge folders, and can apply the answer to the rest. What’s replaced goes to the Trash.',
  '- **Undo**: `⌘Z` takes back a copy, a move, a rename or a trip to the Trash.',
  '- **Operations queue**: copies and moves run one at a time, and can be paused or cancelled from the toolbar.',
  '- **Very large folders**: rows appear as they load, so folders with 100,000+ files stay responsive.',
  '- **Structured files**: Quick View lays out JSON, XML and property lists, lines up CSV and TSV columns, and colors YAML, TOML and `.properties`.',
  '',
  '## Try it',
  '',
  '1. Pick `Shelf List.txt` and press `F5`. A copy lands in the other panel.',
  '2. Press `F5` again. The name is taken now, so you’re asked what to do, as in the app. On a phone, tap **Files** to get back to this list first.',
  '3. Press `F8` to move the file to the Trash, then press `⌘Z` or **Undo**.',
  '4. Pick `Front Desk.toml` to see it colored, then `Staff Roster.csv` to see its columns line up.',
  '',
  '> This mock is simpler than the app: it has no queue, and what you replace is gone.'
);

export const QUICK_VIEW_MD = md(
  '# Quick View',
  '',
  '`F3` shows the file under your cursor in the other panel, without opening it for editing. Press it again to close Quick View and see that panel’s own folder.',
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
  '1. Pick `Trail Notes.md`, press `F4` and type: the preview changes with you. **Done** goes back to viewing.',
  '2. Pick `Desk Memo UTF-16.txt`, then **Hex** above it: each letter takes two bytes. **Text**, or `⌃⌘T`, shows it as text again.'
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
  `- ${THEME_LIST}.`,
  '- **Editors**: the font and its size, and how many bytes a Hex row holds.',
  '- **Shortcuts**: reassign, remove or reset a command’s keys. The app warns about conflicts before saving.',
  '',
  '## Try it',
  '',
  'Open **Theme** (◐) at the top and pick one: the whole window changes, light or dark as your system is or as you choose. Pick `io.github.edudar.twinpanes.plist` to see where the app keeps your theme.'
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
  specLinks(''),
  '',
  '## Try it',
  '',
  'Read `TwinPanes.entitlements`, everything the app asks macOS for. `LargeTextLimits.swift`, `VirtualTextView.swift` and `FunctionKeyBar.swift` are from its source, and all of it is on [GitHub](https://github.com/edudar-dev/twin-panes).'
);

export const INSTALL_MD = md(
  '# Install',
  '',
  `${NO_DOWNLOAD} You need macOS 15 or later, a Mac with Apple silicon, and Xcode 16 or later.`,
  '',
  BUILD_COMMANDS,
  '',
  '## Try it',
  '',
  '`Twin Panes.app` here is a stand-in for the app the script builds. It copies like any file: pick it and press `F5`.'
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
  PLANNED_LIST
);

export const DESK_MEMO_TXT = 'Front desk memo\nThe pie delivery moved to noon.\n';
