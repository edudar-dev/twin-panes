// The app's modules as the spec sheets name them, each after the ones it uses.
// site/blueprint.test.mjs holds the names and what each uses to TwinPanesKit/Package.swift.

export const MODULES = [
  { name: 'TwinPanesCore', does: 'bytes, saving, search and file operations, with no UI', uses: [] },
  { name: 'WorkspaceKit', does: 'the window, its panels and tabs, and commands', uses: ['TwinPanesCore'] },
  { name: 'HexViewKit', does: 'the hex view and data inspector', uses: ['WorkspaceKit', 'TwinPanesCore'] },
  { name: 'TextEditKit', does: 'the text editor and Markdown preview', uses: ['WorkspaceKit', 'TwinPanesCore'] },
  { name: 'EditorKit', does: 'one editor over text and hex', uses: ['HexViewKit', 'TextEditKit', 'WorkspaceKit', 'TwinPanesCore'] },
  { name: 'BrowserKit', does: 'folder panels, file operations and Quick View', uses: ['WorkspaceKit', 'TwinPanesCore'] }
];
