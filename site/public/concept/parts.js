// The parts X-ray tags: where each is on the page, what of the app is behind it and what that
// does. site/blueprint.test.mjs fails when a name is no longer in the app.

/** A function key's tag: the command the key runs, over the key. */
const key = (number, name) => ({ id: `f${number}`, on: `#fk-f${number}`, name, says: '', at: [0.5, 0], above: true, fromDot: true });

/**
 * A part: `on` selects its elements, tagged as one; `name` is the app's `Module.Class`, a
 * command's ID or a script of the repository; `says` is a few words; `at` is where on the part
 * its dot sits, as fractions of its width and height; `above` stands the tag over the dot and
 * `fromDot` runs it on from the dot. The first parts choose their places first.
 */
export const PARTS = [
  { id: 'conflict', on: '#conflict-modal .modal-sheet', name: 'BrowserKit.ConflictSheet', says: 'asks about a taken name', at: [0.5, 0], above: true },
  { id: 'prompt', on: '#prompt-modal .modal-sheet', name: 'BrowserKit.TextSheet', says: 'asks for one line of text', at: [0.5, 0], above: true },
  { id: 'rows', on: '#left-tbody', name: 'BrowserKit.FileListTableView', says: 'big folders list in batches', at: [0.45, 0.85] },
  { id: 'status', on: '#left-pane .pane-footer', name: 'WorkspaceKit.PanelStatusView', says: 'the panel’s status line', at: [0.85, 0], above: true },
  // Right to left, so that the keys' tags step up without their lines crossing.
  key(8, 'browser.trash'),
  key(7, 'browser.newFolder'),
  key(6, 'browser.moveToOtherPanel'),
  key(5, 'browser.copyToOtherPanel'),
  key(4, 'browser.edit'),
  key(3, 'browser.view'),
  key(2, 'browser.rename'),
  { id: 'markdown', on: '#preview-scroll .md-view', name: 'TextEditKit.MarkdownPreviewView', says: 'renders Markdown as a page', at: [0.7, 0.35] },
  { id: 'text', on: '.code-viewer:has(.code-gutter)', name: 'TextEditKit.VirtualTextView', says: 'draws only the lines in view', at: [0.6, 0.4] },
  { id: 'pretty', on: '.code-viewer:not(:has(.code-gutter))', name: 'BrowserKit.StructuredTextViewController', says: 'lays out JSON, YAML, XML, CSV', at: [0.6, 0.4] },
  { id: 'card', on: '.right-scroll .card', name: 'BrowserKit.QuickViewViewController', says: 'shows what’s selected', at: [0.7, 1] },
  { id: 'source', on: '.editor-textarea', name: 'TextEditKit.ComposingTextView', says: 'where you type', at: [0.6, 0.45] },
  { id: 'live', on: '.editor-live-preview', name: 'TextEditKit.MarkdownModeViewController', says: 'previews beside the source', at: [0.5, 0.65] },
  { id: 'lines', on: '.editor-gutter', name: 'TextEditKit.LineNumberRuler', says: 'numbers the lines', at: [0.7, 0.75] },
  { id: 'offsets', on: '.hex-off', name: 'HexViewKit.HexView', says: 'offsets', at: [0.5, 0.15] },
  { id: 'bytes', on: '.hex-bytes', name: 'HexViewKit.HexView', says: 'bytes in hex', at: [0.5, 0.45] },
  { id: 'characters', on: '.hex-ascii', name: 'HexViewKit.HexView', says: 'the same bytes as text', at: [0.5, 0.75] },
  { id: 'inspector', on: '.inspector', name: 'HexViewKit.InspectorView', says: 'reads the bytes at the cursor', at: [0.6, 0], above: true },
  { id: 'target', on: '#right-tbody', name: 'BrowserKit.FileListTableView', says: 'the other panel: F5’s target', at: [0.45, 0.85] },
  { id: 'path', on: '#left-breadcrumbs', name: 'BrowserKit.BrowserViewController', says: 'its path bar: click or type', at: [0.8, 1] },
  { id: 'columns', on: '#left-pane thead', name: 'BrowserKit.FileListTableView', says: 'columns sort the list', at: [0.8, 0.5] },
  { id: 'divider', on: '.divider-pill', name: 'WorkspaceKit.MainFrameViewController', says: 'splits the panels', at: [0.5, 0.5] },
  { id: 'toolbar', on: '.toolbar-right .segmented', name: 'WorkspaceKit.MainToolbar', says: 'the window’s toolbar', at: [0.3, 1] },
  { id: 'build', on: '#btn-copy-build', name: 'scripts/install-local.sh', says: 'builds and installs', at: [0.5, 1] }
];
