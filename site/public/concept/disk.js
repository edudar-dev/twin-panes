// The mock's made-up disk: its folders and files.
import { recording, TRAIL } from '../formats.js';
import {
  GUEST_LEDGER_CSV, HOUSEKEEPING_YAML, KEY_CABINET_XML, ROOM_315_TXT, ROOM_SERVICE_JSON, SHELF_LIST_TXT,
  STAFF_ROSTER_CSV, WAKE_UP_CALLS_LOG
} from '../sample-files.js';
import { UTF16 } from './files.js';
import { DESK_MEMO_TXT, EDITING_MD, FILE_WORK_MD, HEX_MD, QUICK_VIEW_MD, README_MD } from './guides.js';

export const HOME = '~/twin-panes.edudar.dev';
export const README = 'README.md';
export const GUIDE = 'Guide.md';
export const TWIN_PANES_APP = 'Twin Panes.app';

/** The file that explains a folder: its guide, or the README at the top. */
export const guideOf = items => items.find(item => item.type !== 'dir' && (item.name === GUIDE || item.name === README));

/** What a folder opens on: its guide, so that the other panel explains it, else its first item. */
export const openingName = items => (guideOf(items) ?? items[0])?.name;

const CHANGELOG_MD = [
  '# Twin Panes changelog',
  '',
  '## Unreleased',
  '- **Themes**: Paper, Graphite, Harbor, Ledger, Lichen and Kiln join System and High Contrast.',
  '- **Follow**: watch a log grow in the editor or Quick View, like `tail -f`.',
  '- **App icon**: two panels with a rail between them.'
].join('\n');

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

const TOKENS_JSON = [
  '{',
  '  "ground": "#10172a",',
  '  "surface": "#161f36",',
  '  "surfaceElevated": "#2a344d",',
  '  "activePaneGinger": "#ff743b",',
  '  "targetPaneIndigo": "#8f9ff7"',
  '}'
].join('\n');

const MODIFIED = 'Dec 23 17:10';
/** The kind and type the list shows for a file, from its extension. */
const KINDS = {
  csv: ['CSV', 'public.comma-separated-values-text'],
  entitlements: ['Entitlements', 'com.apple.xcode.entitlements-property-list'],
  json: ['JSON', 'public.json'],
  log: ['Log', 'com.apple.log'],
  md: ['Markdown', 'net.daringfireball.markdown'],
  swift: ['Swift Source', 'public.swift-source'],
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

/** A fresh copy of the disk, which the mock then changes. The top level lists in this order. */
export const makeDisk = () => ({
  [HOME]: [
    file(README, README_MD),
    folder('File work', [
      guide(FILE_WORK_MD),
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
      file('Trail Notes.md', TRAIL),
      file('Wake-up Calls.log', WAKE_UP_CALLS_LOG)
    ]),
    folder('Hex', [
      guide(HEX_MD),
      file('Tape 0224 1130.wav', undefined, { bytes: recording() })
    ]),
    {
      name: 'architecture', type: 'dir', kind: 'Folder', perms: 'drwxr-xr-x', uti: 'public.folder', size: 128, modified: 'Dec 23 17:02',
      children: [
        { name: 'FunctionKeyBar.swift', type: 'file', kind: 'Swift Source', perms: '-rw-r--r--', uti: 'WorkspaceKit', modified: 'Dec 23 17:01', content: FKEYS_SWIFT },
        { name: 'VirtualTextView.swift', type: 'file', kind: 'Swift Source', perms: '-rw-r--r--', uti: 'TextEditKit', modified: 'Dec 23 16:58', content: VTEXT_SWIFT },
        { name: 'LargeTextLimits.swift', type: 'file', kind: 'Swift Source', perms: '-rw-r--r--', uti: 'TwinPanesCore', modified: 'Dec 23 16:54', content: LIMITS_SWIFT },
        { name: 'ThemeTokens.json', type: 'file', kind: 'JSON', perms: '-rw-r--r--', uti: 'public.json', modified: 'Dec 23 16:50', content: TOKENS_JSON }
      ]
    },
    {
      name: 'build', type: 'dir', kind: 'Folder', perms: 'drwxr-xr-x', uti: 'public.folder', size: 96, modified: 'Dec 23 17:05',
      children: [
        { name: TWIN_PANES_APP, type: 'app', kind: 'Application', perms: 'drwxr-xr-x', uti: 'com.apple.application-bundle', size: 21500000, modified: 'Dec 23 17:05', content: 'A stand-in for the app you build from source. Copy it to /Applications with F5.' }
      ]
    },
    { name: 'CHANGELOG.md', type: 'file', kind: 'Markdown', perms: '-rw-r--r--', uti: 'net.daringfireball.markdown', modified: 'Dec 23 17:08', content: CHANGELOG_MD }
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
