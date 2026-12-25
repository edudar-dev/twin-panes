// The mock's made-up disk: its folders and files.
import { recording, TRAIL } from '../formats.js';
import {
  FRONT_DESK_TOML, GUEST_LEDGER_CSV, HOUSEKEEPING_YAML, KEY_CABINET_XML, ROOM_315_TXT, ROOM_SERVICE_JSON, SHELF_LIST_TXT,
  STAFF_ROSTER_CSV
} from '../sample-files.js';
import { UTF16 } from './files.js';
import {
  DESK_MEMO_TXT, EDITING_MD, FILE_WORK_MD, HEX_MD, INSTALL_MD, PLANNED_MD, QUICK_VIEW_MD, README_MD, THEMES_MD,
  UNDER_THE_HOOD_MD, WHATS_NEXT_MD
} from './guides.js';

export const HOME = '~/twin-panes.edudar.dev';
export const README = 'README.md';
export const GUIDE = 'Guide.md';
export const TWIN_PANES_APP = 'Twin Panes.app';

/** The file that explains a folder: its guide, or the README at the top. */
export const guideOf = items => items.find(item => item.type !== 'dir' && (item.name === GUIDE || item.name === README));

/** What a folder opens on: its guide, so that the other panel explains it, else its first item. */
export const openingName = items => (guideOf(items) ?? items[0])?.name;

/**
 * What a link in a Markdown file leads to, from the folder that holds it: the folder to list,
 * with the name to select there if the link names a file. Null if the disk has no such thing.
 */
export function locate(disk, folder, link) {
  let names;
  try {
    names = link.split('/').filter(Boolean).map(decodeURIComponent);
  } catch (_) {
    return null; // A stray % that an edit left behind.
  }
  let item = { type: 'dir', children: disk[folder[0]] };
  for (const name of [...folder.slice(1), ...names]) {
    item = item.type === 'dir' ? item.children.find(child => child.name === name) : undefined;
    if (!item) return null;
  }
  if (!names.length) return null;
  if (item.type === 'dir') return { path: [...folder, ...names] };
  return { path: [...folder, ...names.slice(0, -1)], name: names.at(-1) };
}

// Where the app keeps the choices made in Settings, under the keys it uses.
const SETTINGS_PLIST_NAME = 'io.github.edudar.twinpanes.plist';
const SETTINGS_PLIST = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>app.appearance</key>
	<string>system</string>
	<key>app.theme</key>
	<string>indigo</string>
	<key>editor.fontSize</key>
	<integer>13</integer>
</dict>
</plist>
`;

// The file the app is signed with, comments and all.
const ENTITLEMENTS = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<!-- Sandbox on in every build from the start (D3, docs/spec/sandbox.md#sandbox-entitlements-and-bookmarks). -->
	<key>com.apple.security.app-sandbox</key>
	<true/>
	<key>com.apple.security.files.user-selected.read-write</key>
	<true/>
	<!-- App-scoped security-scoped bookmarks for recents and restoration (D3, docs/spec/sandbox.md#sandbox-entitlements-and-bookmarks). -->
	<key>com.apple.security.files.bookmarks.app-scope</key>
	<true/>
	<!-- Required by macOS App Sandbox for WKWebView WebContent/GPU XPC services (D3, D78) and future remote/update features. -->
	<key>com.apple.security.network.client</key>
	<true/>
</dict>
</plist>
`;

// Excerpts of the app's own source.
const LIMITS_SWIFT = [
  '/// The large-text viewer\'s sizes.',
  'public enum LargeTextLimits {',
  '    /// The most bytes of one line a visual row holds (4 KiB), which bounds the memory of',
  '    /// a shaped row; a longer line continues on further rows.',
  '    public static let segmentByteCount = 4 * 1024',
  '',
  '    /// The distance between the line index\'s checkpoints (64 KiB): what a lookup scans at',
  '    /// most, traded against the table\'s size.',
  '    public static let checkpointByteSpacing = 64 * 1024',
  '}'
].join('\n');

const VTEXT_SWIFT = [
  '// Excerpt',
  '/// Read-only virtualized text surface.',
  '/// It is window-sized, with scrollers for the whole text. Rows can wrap to the viewport,',
  '/// and rows still loading or shaping draw blank.',
  '@MainActor',
  'final class VirtualTextView: NSView {',
  '    /// While set, a resize keeps the end of the text in view.',
  '    var keepsTextEnd = false',
  '    var showsGutter = true { didSet { fitToBounds() } }',
  '    private(set) var viewport: VirtualTextViewport?',
  '}'
].join('\n');

const FKEYS_SWIFT = [
  '// Excerpt',
  '/// The function-key bar along the bottom of the main window: the F-keys that run',
  '/// something for what has focus.',
  '@MainActor',
  'public final class FunctionKeyBar: NSView {',
  '    public static let keyCount = 10',
  '',
  '    private let dispatcher: CommandDispatcher',
  '    private let buttons: [NSButton]',
  '    /// The command each key runs from the current focus.',
  '    private var commands: [Command?] = Array(repeating: nil, count: keyCount)',
  '}'
].join('\n');

const MODIFIED = 'Dec 23 17:10';
/** The kind and type the list shows for a file, from its extension. */
const KINDS = {
  csv: ['CSV', 'public.comma-separated-values-text'],
  entitlements: ['Entitlements', 'com.apple.xcode.entitlements-property-list'],
  json: ['JSON', 'public.json'],
  md: ['Markdown', 'net.daringfireball.markdown'],
  plist: ['Property List', 'com.apple.property-list'],
  swift: ['Swift Source', 'public.swift-source'],
  toml: ['TOML', 'public.toml'],
  txt: ['Plain Text', 'public.plain-text'],
  wav: ['WAV Audio', 'com.microsoft.waveform-audio'],
  xml: ['XML', 'public.xml'],
  yaml: ['YAML', 'public.yaml']
};

function file(name, content, details) {
  const [kind, uti] = KINDS[name.split('.').pop()];
  return { name, type: 'file', kind, uti, perms: '-rw-r--r--', modified: MODIFIED, content, ...details };
}

const folder = (name, children) => ({ name, type: 'dir', kind: 'Folder', uti: 'public.folder', perms: 'drwxr-xr-x', size: 128, modified: MODIFIED, children });
const guide = text => file(GUIDE, text);

/** A fresh copy of the disk, which the mock then changes. The document without scripts keeps this order. */
export const makeDisk = () => ({
  [HOME]: [
    file(README, README_MD),
    folder('File work', [
      guide(FILE_WORK_MD),
      file('Front Desk.toml', FRONT_DESK_TOML),
      file('Room 315.txt', ROOM_315_TXT),
      file('Shelf List.txt', SHELF_LIST_TXT),
      file('Staff Roster.csv', STAFF_ROSTER_CSV)
    ]),
    folder('Quick View', [
      guide(QUICK_VIEW_MD),
      file('Guest Ledger 1989.csv', GUEST_LEDGER_CSV),
      file('Housekeeping.yaml', HOUSEKEEPING_YAML),
      file('Key Cabinet.xml', KEY_CABINET_XML),
      file('Room Service.json', ROOM_SERVICE_JSON)
    ]),
    folder('Editing', [
      guide(EDITING_MD),
      file('Desk Memo UTF-16.txt', DESK_MEMO_TXT, { encoding: UTF16 }),
      file('Trail Notes.md', TRAIL)
    ]),
    folder('Hex', [
      guide(HEX_MD),
      file('Tape 0224 1130.wav', undefined, { bytes: recording() })
    ]),
    folder('Themes and settings', [
      guide(THEMES_MD),
      file(SETTINGS_PLIST_NAME, SETTINGS_PLIST)
    ]),
    folder('Under the hood', [
      guide(UNDER_THE_HOOD_MD),
      file('FunctionKeyBar.swift', FKEYS_SWIFT, { uti: 'WorkspaceKit' }),
      file('LargeTextLimits.swift', LIMITS_SWIFT, { uti: 'TwinPanesCore' }),
      file('TwinPanes.entitlements', ENTITLEMENTS),
      file('VirtualTextView.swift', VTEXT_SWIFT, { uti: 'TextEditKit' })
    ]),
    folder('Install', [
      guide(INSTALL_MD),
      { name: TWIN_PANES_APP, type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 21500000, modified: MODIFIED, content: 'A stand-in for the app you build from source. Copy it to /Applications with F5.' }
    ]),
    folder('What\'s next', [
      guide(WHATS_NEXT_MD),
      file('Planned features.md', PLANNED_MD)
    ])
  ],
  '/Applications': [
    {
      name: 'Utilities', type: 'dir', kind: 'Folder', perms: 'drwxr-xr-x', uti: 'public.folder', size: 64, modified: 'Dec 10 09:00',
      children: [
        { name: 'Activity Monitor.app', type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 12400000, modified: 'Dec 10 09:00', content: 'macOS Activity Monitor' }
      ]
    },
    { name: 'Safari.app', type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 18400000, modified: 'Dec 10 09:00', content: 'Apple Safari' },
    { name: 'Terminal.app', type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 9200000, modified: 'Dec 10 09:00', content: 'macOS Terminal' },
    { name: 'Xcode.app', type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 3200000000, modified: 'Dec 18 11:20', content: 'Apple Xcode IDE' }
  ]
});
