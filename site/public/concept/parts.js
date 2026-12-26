// The parts X-ray tags: where each is on the page, what of the app is behind it and what that
// does. site/blueprint.test.mjs fails when a name is no longer in the app.

import { PICTURE_PARTS, TOPIC_PARTS } from './page-parts.js';

/** The tag of a button on the function-key bar: the command it runs, over the button. */
const barKey = (id, name, details, lane) => ({
  id, on: `#fk-${id}`, name, says: '', at: [0.5, 0], above: true, fromDot: true,
  details, source: 'TwinPanes/Commands.swift', phone: { lane }
});
const key = (number, name, details, lane) => barKey(`f${number}`, name, details, lane);

/**
 * A part: `on` selects its elements, tagged as one; `name` is the app's `Module.Class`, a
 * command's ID or a script of the repository; `says` is a few words; `at` is where on the part
 * its dot sits, as fractions of its width and height; `above` stands the tag over the dot and
 * `fromDot` runs it on from the dot. `phone` has what is otherwise on a phone, whose keys are so
 * close that their tags stand in lanes, which never cross (see placement.js). `isInPage` is
 * for a part that scrolls with a page, whose tag gives way to the window's, and `isTagOnly` for
 * one that shows something else where it's pointed at, so its tag alone opens its card. `details` is what more there is to say, and `source` the
 * file in the repository that has what `name` names. The first parts choose their places first.
 */
export const PARTS = [
  { id: 'conflict', on: '#conflict-modal .modal-sheet', name: 'BrowserKit.ConflictSheet', says: 'asks about a taken name', at: [0.5, 0], above: true,
    details: 'Offers Replace, Skip, Keep Both or, for folders, Merge, with Apply to All for the rest.',
    source: 'TwinPanesKit/Sources/BrowserKit/ConflictSheet.swift' },
  { id: 'prompt', on: '#prompt-modal .modal-sheet', name: 'BrowserKit.TextSheet', says: 'asks for one line of text', at: [0.5, 0], above: true,
    details: 'Asks for F5 and F6’s destination, F2’s new name and the name of F7’s folder or ⇧F4’s file. Return confirms, Escape cancels.',
    source: 'TwinPanesKit/Sources/BrowserKit/OperationSheets.swift' },
  { id: 'rows', on: '#left-tbody', name: 'BrowserKit.FileListTableView', says: 'big folders list in batches', at: [0.45, 0.85], isTagOnly: true,
    details: 'Folders are read off the main thread in batches, so one with 100,000 items shows its first rows right away.',
    source: 'TwinPanesKit/Sources/BrowserKit/FileListTable.swift' },
  { id: 'status', on: '#left-pane .pane-footer', name: 'WorkspaceKit.PanelStatusView', says: 'the panel’s status line', at: [0.85, 0], above: true,
    details: 'Each panel has a status line of its own, under its list.',
    source: 'TwinPanesKit/Sources/WorkspaceKit/UI/PanelStatusView.swift' },
  // Right to left, so that the keys' tags step up without their lines crossing.
  key(8, 'browser.trash', 'Moves the selection to the Trash: F8 or ⌘⌫.', { row: 1 }),
  key(7, 'browser.newFolder', 'Makes a new folder: F7 or ⇧⌘N.', { row: 0 }),
  key(6, 'browser.moveToOtherPanel', 'Moves the selection to the other panel: F6 or ⌃⌘M.', { row: 2 }),
  key(5, 'browser.copyToOtherPanel', 'Copies the selection to the other panel: F5 or ⌃⌘C.', { row: 1, back: 79 }),
  barKey('new-file', 'browser.newFile', 'Makes an empty file and opens it in the editor: ⇧F4.', { row: 0, back: 26 }),
  key(4, 'browser.edit', 'Opens the file in the editor: F4 or ⌃⌘E.', { row: 0, back: 31 }),
  key(3, 'browser.view', 'Quick View in the other panel: F3, ⌘Y or ⌃⌘V.', { row: 1 }),
  key(2, 'browser.rename', 'Renames the selected item: F2 or ⌃⌘R.', { row: 0 }),
  { id: 'markdown', on: '#right-pane:has(#preview-scroll .md-view) #right-header .breadcrumbs', name: 'TextEditKit.MarkdownPreviewView', says: 'renders Markdown as a page', at: [1, 0.6],
    phone: { beside: true, isShort: true },
    details: 'A locked-down WebKit view. It renders off the main thread and patches only the blocks that changed.',
    source: 'TwinPanesKit/Sources/TextEditKit/MarkdownPreviewView.swift' },
  { id: 'text', on: '.code-viewer:has(.code-gutter)', name: 'TextEditKit.VirtualTextView', says: 'draws only the lines in view', at: [0.6, 0.4],
    details: 'Read-only and virtualized: the view is only as big as what shows, and draws the rows in sight.',
    source: 'TwinPanesKit/Sources/TextEditKit/VirtualTextView.swift' },
  { id: 'pretty', on: '.code-viewer:not(:has(.code-gutter))', name: 'BrowserKit.StructuredTextViewController', says: 'lays out JSON, YAML, XML, CSV', at: [0.6, 0.4],
    details: 'Formats files up to 2 MiB off the main thread, with syntax colors; larger ones are cut short, with a notice.',
    source: 'TwinPanesKit/Sources/BrowserKit/StructuredTextViewController.swift' },
  { id: 'card', on: '.right-scroll .card', name: 'BrowserKit.QuickViewViewController', says: 'shows what’s selected', at: [0.7, 1],
    details: 'Quick View follows the cursor in the other panel without taking the keyboard from it.',
    source: 'TwinPanesKit/Sources/BrowserKit/QuickViewViewController.swift' },
  { id: 'source', on: '.editor-textarea', name: 'TextEditKit.ComposingTextView', says: 'where you type', at: [0.6, 0.45],
    details: 'An AppKit text view on TextKit 2 that also tells the editor what an input method is composing.',
    source: 'TwinPanesKit/Sources/TextEditKit/ComposingTextView.swift' },
  { id: 'live', on: '.editor-live-preview', name: 'TextEditKit.MarkdownModeViewController', says: 'previews beside the source', at: [0.5, 0.65],
    details: 'Markdown files up to 3 MiB show as Source, Split or Preview.',
    source: 'TwinPanesKit/Sources/TextEditKit/MarkdownModeViewController.swift' },
  { id: 'lines', on: '.editor-gutter', name: 'TextEditKit.LineNumberRuler', says: 'numbers the lines', at: [0.7, 0.75],
    details: 'Numbers come from the lines in sight, so drawing them costs the same however long the file is.',
    source: 'TwinPanesKit/Sources/TextEditKit/LineNumberRuler.swift' },
  { id: 'offsets', on: '.hex-off', name: 'HexViewKit.HexView', says: 'offsets', at: [0.5, 0.15],
    details: 'One view draws the offsets, bytes and characters, only for the rows in sight, so 4 GB files scroll.',
    source: 'TwinPanesKit/Sources/HexViewKit/HexView.swift' },
  { id: 'bytes', on: '.hex-bytes', name: 'HexViewKit.HexView', says: 'bytes in hex', at: [0.5, 0.45],
    details: 'In the editor you can type over bytes or insert them, and copy a selection as hex or text.',
    source: 'TwinPanesKit/Sources/HexViewKit/HexView.swift' },
  { id: 'characters', on: '.hex-ascii', name: 'HexViewKit.HexView', says: 'the same bytes as text', at: [0.5, 0.75],
    details: 'The bytes of each row again, read as characters, beside their hex.',
    source: 'TwinPanesKit/Sources/HexViewKit/HexView.swift' },
  { id: 'inspector', on: '.inspector', name: 'HexViewKit.InspectorView', says: 'reads the bytes at the cursor', at: [0.6, 0], above: true,
    details: 'Decodes up to 8 bytes as integers, floats, characters and dates, in either byte order.',
    source: 'TwinPanesKit/Sources/HexViewKit/InspectorView.swift' },
  { id: 'target', on: '#right-tbody', name: 'BrowserKit.FileListTableView', says: 'the second panel’s list', at: [0.45, 0.85], isTagOnly: true,
    details: 'A panel’s list again. F5 copies and F6 moves from the active panel to the other one.',
    source: 'TwinPanesKit/Sources/BrowserKit/FileListTable.swift' },
  { id: 'path', on: '#left-breadcrumbs', name: 'BrowserKit.BrowserViewController', says: 'its path bar: click or type', at: [0.8, 1],
    details: 'Holds the path bar and the list. Click a folder in the path, or press ⇧⌘G and type one, with completion.',
    source: 'TwinPanesKit/Sources/BrowserKit/BrowserViewController.swift' },
  { id: 'columns', on: '#left-pane thead', name: 'BrowserKit.FileListTableView', says: 'columns sort the list', at: [0.8, 0.5],
    details: 'Sorted by name, size, date or kind, up or down, with folders always on top.',
    source: 'TwinPanesKit/Sources/BrowserKit/FileListTable.swift' },
  { id: 'divider', on: '.divider-pill', name: 'WorkspaceKit.MainFrameViewController', says: 'splits the panels', at: [0.5, 0.5],
    details: 'Lays out the two panels, the sidebar and the preview pane, and each panel’s tabs and status line.',
    source: 'TwinPanesKit/Sources/WorkspaceKit/UI/MainFrameViewController.swift' },
  { id: 'toolbar', on: '.toolbar-right .segmented:not(.mobile-pane-toggle)', name: 'WorkspaceKit.MainToolbar', says: 'the window’s toolbar', at: [0.3, 1],
    details: 'The app’s toolbar has Sidebar, Activity and Preview buttons. The modes here are this page’s own.',
    source: 'TwinPanesKit/Sources/WorkspaceKit/UI/MainWindow.swift' },
  { id: 'build', on: '#btn-copy-build', name: 'scripts/install-local.sh', says: 'builds and installs', at: [0.5, 1],
    phone: { isBare: true },
    details: 'Builds the app from its source and installs it. Copy puts the commands on the clipboard.',
    source: 'scripts/install-local.sh' },
  // Last, so that the window's own parts choose where their tags go first.
  ...PICTURE_PARTS, ...TOPIC_PARTS
];

/** The order Tab goes through the tags: the window from its top, each panel, then the keys. */
export const TAB_ORDER = [
  'toolbar', 'build', 'path', 'columns', 'rows', 'status', 'divider',
  'markdown', ...[...PICTURE_PARTS, ...TOPIC_PARTS].map(({ id }) => id), 'card', 'pretty', 'text', 'lines', 'source', 'live', 'offsets', 'bytes', 'characters', 'inspector', 'target',
  'f2', 'f3', 'f4', 'new-file', 'f5', 'f6', 'f7', 'f8', 'conflict', 'prompt'
];
