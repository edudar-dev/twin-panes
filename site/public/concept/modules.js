// The app's modules as X-ray names them, each after the ones it uses.
// site/blueprint.test.mjs holds the names and what each uses to TwinPanesKit/Package.swift.

export const MODULES = [
  { name: 'TwinPanesCore', does: 'bytes, saving, search and file operations, with no UI', uses: [] },
  { name: 'WorkspaceKit', does: 'the window, its panels and tabs, and commands', uses: ['TwinPanesCore'] },
  { name: 'HexViewKit', does: 'the hex view and data inspector', uses: ['WorkspaceKit', 'TwinPanesCore'] },
  { name: 'TextEditKit', does: 'the text editor and Markdown preview', uses: ['WorkspaceKit', 'TwinPanesCore'] },
  { name: 'EditorKit', does: 'one editor over text and hex', uses: ['HexViewKit', 'TextEditKit', 'WorkspaceKit', 'TwinPanesCore'] },
  { name: 'BrowserKit', does: 'folder panels, file operations and Quick View', uses: ['WorkspaceKit', 'TwinPanesCore'] }
];

/** The map's two columns, one for each side of the window: the features, and what's underneath. */
export function moduleMapHtml() {
  const used = new Set(MODULES.flatMap(module => module.uses));
  const card = ({ name, does, uses }) =>
    `<li><b>${name}</b><span>${does}</span><span class="uses">uses ${uses.join(', ') || 'no other module'}</span></li>`;
  // A feature is what no other module uses. Each column lists a module above what it uses.
  return [['Features', module => !used.has(module.name)], ['Underneath', module => used.has(module.name)]]
    .map(([title, shown]) => `<div><h2>${title}</h2><ul>${MODULES.filter(shown).reverse().map(card).join('')}</ul></div>`)
    .join('');
}
