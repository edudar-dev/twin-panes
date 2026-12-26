// The spec sheets: the app's architecture, its limits and how it's built, as files of the mock's disk.
// site/blueprint.test.mjs holds what they say to the app's package, constants and settings.
import { BUILD_COMMANDS } from './guides.js';
import { MODULES } from './modules.js';

const md = (...lines) => lines.join('\n');

// Each module stands on the ones it uses.
const ARCHITECTURE_MD = md(
  '# Architecture',
  '',
  'A native app over one local package, `TwinPanesKit`. Each module uses only the ones under it.',
  '',
  '```',
  '┌────────────┬──────────────────────────┐',
  '│            │        EditorKit         │',
  '│ BrowserKit ├────────────┬─────────────┤',
  '│            │ HexViewKit │ TextEditKit │',
  '├────────────┴────────────┴─────────────┤',
  '│              WorkspaceKit             │',
  '├───────────────────────────────────────┤',
  '│             TwinPanesCore             │',
  '└───────────────────────────────────────┘',
  '```',
  '',
  '| Module | What it has |',
  '|---|---|',
  ...MODULES.toReversed().map(({ name, does }) => `| \`${name}\` | ${does} |`),
  '',
  'Views run on the main actor. Blocking disk work runs off it.'
);

const LIMITS_MD = md(
  '# Limits',
  '',
  '| What | Limit |',
  '|---|---|',
  '| Hex | files of 4 GB and more, reading only what it needs |',
  '| Text editing | up to 16 MiB by default (1–64 MiB in Settings), lines up to 64 KiB; past that, read-only |',
  '| Markdown preview | up to 3 MiB |',
  '| Quick View layout | up to 2 MiB; longer files show the first 128 KiB |',
  '| Copy from Hex | up to 16 MiB; a longer selection saves to a file |',
  '| Find All | the first 100,000 matches |',
  '| Folders | 100,000+ items, listed in batches |'
);

const BUILT_MD = md(
  '# How it’s built',
  '',
  '- Swift 6 with strict concurrency, and AppKit',
  '- macOS 15 or later on Apple silicon, in the App Sandbox',
  '- Outside packages: only `swift-markdown` and `swift-cmark`',
  '- Tests in Swift Testing, with XCTest for performance',
  '- CI lints, runs the tests and smoke-tests the sandboxed app; Thread Sanitizer runs on `main`',
  '',
  'With Xcode 16 or later:',
  '',
  BUILD_COMMANDS
);

/** Each sheet's text under its file's name; guides.js links to them. */
export const SPECS = { 'Architecture.md': ARCHITECTURE_MD, 'How it\'s built.md': BUILT_MD, 'Limits.md': LIMITS_MD };
