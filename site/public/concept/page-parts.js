// The parts of the app that a page is about: those in the README's screenshots, and what is
// behind a topic's heading. X-ray tags them as it tags the window around them (see parts.js).

/** The size of the screenshots, which the boxes of their parts are measured in. */
export const SHOT_SIZE = { width: 1280, height: 765 };
const at = 'TwinPanesKit/Sources/';
/** A tag's place is marked in the page, which scrolls: it has a tag only where there's room. */
const inPage = (id, more) => ({ id, on: `[data-part="${id}"]`, isInPage: true, ...more });

/** A part in the screenshot `shot`, within `box`: its left, top, width and height there. */
const part = (shot, id, box, name, says, dot, details, source, more) =>
  inPage(`${shot}-${id}`, { shot, box, name, says, at: dot, details, source: at + source, ...more });

export const PICTURE_PARTS = [
  part('panels', 'tabs', [0, 55, 640, 30], 'WorkspaceKit.TabBarView', 'tabs in each panel', [0.3, 0.5],
    'Each panel has tabs of its own. Drag one along its bar, or onto the other panel’s.', 'WorkspaceKit/UI/TabBarView.swift'),
  part('panels', 'role', [642, 53, 638, 6], 'WorkspaceKit.PaneStripeView', 'source or destination', [0.5, 0.5],
    'A stripe marks each panel: strong on the one commands act on, faded on the one they copy and move to.', 'WorkspaceKit/UI/PaneStripeView.swift'),
  part('panels', 'list', [0, 150, 640, 312], 'BrowserKit.FileListTableView', 'big folders list in batches', [0.4, 0.6],
    'Folders are read off the main thread in batches, so one with 100,000 items shows its first rows right away.', 'BrowserKit/FileListTable.swift'),
  part('panels', 'status', [0, 744, 640, 21], 'WorkspaceKit.PanelStatusView', 'the panel’s status line', [0.2, 0.3],
    'Each panel has a status line of its own, under its list.', 'WorkspaceKit/UI/PanelStatusView.swift', { above: true }),

  part('quick', 'header', [642, 122, 638, 30], 'BrowserKit.QuickViewViewController', 'follows the other panel’s cursor', [0.5, 0.5],
    'Quick View follows the cursor in the other panel without taking the keyboard from it.', 'BrowserKit/QuickViewViewController.swift'),
  part('quick', 'text', [642, 156, 300, 440], 'BrowserKit.StructuredTextViewController', 'lays out JSON, YAML, XML, CSV', [0.6, 0.75],
    'Formats files up to 2 MiB off the main thread, with syntax colors; larger ones are cut short, with a notice.', 'BrowserKit/StructuredTextViewController.swift'),
  part('quick', 'cursor', [0, 366, 640, 24], 'BrowserKit.FileListTableView', 'the file under the cursor', [0.3, 0.5],
    'The panel keeps the keyboard, so ↑ and ↓ go through the files while the other panel shows each.', 'BrowserKit/FileListTable.swift'),

  part('hex', 'find', [0, 122, 1280, 28], 'EditorKit.FindBarView', 'finds text or bytes', [0.35, 0.5],
    'A search reads the file in 4 MiB chunks. Find All keeps the first 100,000 matches.', 'EditorKit/FindBarView.swift', { above: true }),
  part('hex', 'bytes', [84, 156, 394, 586], 'HexViewKit.HexView', 'draws only the rows in sight', [0.5, 0.4],
    'One view draws the offsets, bytes and characters, only for the rows in sight, so 4 GB files scroll.', 'HexViewKit/HexView.swift'),
  part('hex', 'characters', [486, 156, 134, 586], 'HexViewKit.HexView', 'the same bytes as text', [0.5, 0.75],
    'The bytes of each row again, read as characters, beside their hex.', 'HexViewKit/HexView.swift'),
  part('hex', 'inspector', [1002, 156, 278, 350], 'HexViewKit.InspectorView', 'reads the bytes at the cursor', [0.4, 0.6],
    'Decodes up to 8 bytes as integers, floats, characters and dates, in either byte order.', 'HexViewKit/InspectorView.swift')
];

/** What is behind the headings that read as one of `headings`. Its tag is on the heading's line. */
const topic = (id, headings, name, says, details, source) =>
  inPage(`topic-${id}`, { headings, name, says, at: [1, 0.5], beside: true, details, source });

export const TOPIC_PARTS = [
  topic('file-work', ['File work'], 'TwinPanesCore.FileOperationQueue', 'runs every copy and move', 'Every file operation goes through it. The work is done off the main thread, so the window stays free while one runs or waits for an answer.', at + 'TwinPanesCore/FileOperationQueue.swift'),
  topic('quick-view', ['Quick View'], 'TwinPanesCore.PreviewClassifier', 'picks how a file shows', 'Quick View asks it whether to lay a file out, show it as text or show its bytes.', at + 'TwinPanesCore/PreviewClassifier.swift'),
  topic('editing', ['Editing'], 'EditorKit.EditorItem', 'one tab over text and hex', 'A tab over one file. The file’s session has the bytes, the undo history and what was last saved.', at + 'EditorKit/EditorItem.swift'),
  topic('hex', ['Hex'], 'TwinPanesCore.ByteSource', 'reads only what’s asked for', 'Hands out a file’s bytes by their offset, so opening a file doesn’t mean reading it.', at + 'TwinPanesCore/ByteSource.swift'),
  topic('themes', ['Themes and settings'], 'TwinPanesCore.AppTheme', 'the nine themes', 'Each named theme has a Light and a Dark palette, used by the lists, the editors and the Markdown preview alike.', at + 'TwinPanesCore/AppTheme.swift'),
  topic('large', ['Large files and folders'], 'TwinPanesCore.FolderLister', 'hands rows over in batches', 'Lists a folder off the main thread, in batches, so a big one shows its first rows at once.', at + 'TwinPanesCore/FolderLister.swift'),
  topic('keys', ['Main keys'], 'WorkspaceKit.CommandDispatcher', 'turns keys into commands', 'The window offers it every key first. It finds the command for the key and what has focus, and sends it on.', at + 'WorkspaceKit/Commands/CommandDispatcher.swift'),
  topic('build', ['Build it from source', 'Install'], 'scripts/install-local.sh', 'builds and installs', 'Builds the app from its source and installs it.', 'scripts/install-local.sh'),
  topic('sandbox', ['Folder access and the sandbox'], 'TwinPanesCore.FolderGrants', 'remembers what you allowed', 'Keeps the folders you gave access to as security-scoped bookmarks, so access lasts after a relaunch.', at + 'TwinPanesCore/FolderGrants.swift')
];
