// The keys the mock answers: the app's default bindings (TwinPanes/Commands.swift), listed under
// the app's command names. site/concept.test.mjs fails when a command's list differs.

export const KEYS = {
  browserView: ['⌘Y', '⌃⌘V', 'F3'],
  browserEdit: ['⌃⌘E', 'F4'],
  browserRename: ['⌃⌘R', 'F2'],
  browserCopyToOtherPanel: ['⌃⌘C', 'F5'],
  browserMoveToOtherPanel: ['⌃⌘M', 'F6'],
  browserNewFolder: ['⇧⌘N', 'F7'],
  browserNewFile: ['⇧F4'],
  browserTrash: ['⌘⌫', 'F8'],
  browserOpen: ['Return', '⌘↓'],
  browserParent: ['⌫', '⌘↑'],
  switchPanel: ['Tab', '⇧Tab'],
  editorModeText: ['⌃⌘T'],
  editorModeHex: ['⌃⌘H']
};

const KEY_NAMES = { Enter: 'Return', Backspace: '⌫', ArrowUp: '↑', ArrowDown: '↓' };

/** A key press written as `KEYS` writes a chord. */
function chordOf({ key, ctrlKey, altKey, shiftKey, metaKey }) {
  const name = KEY_NAMES[key] ?? (key.length === 1 ? key.toUpperCase() : key);
  return (ctrlKey ? '⌃' : '') + (altKey ? '⌥' : '') + (shiftKey ? '⇧' : '') + (metaKey ? '⌘' : '') + name;
}

/** The command a key press is bound to, or undefined. */
export function commandFor(event) {
  const chord = chordOf(event);
  return Object.keys(KEYS).find((command) => KEYS[command].includes(chord));
}
