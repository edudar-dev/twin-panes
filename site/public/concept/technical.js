// What X-ray shows in place of the README's sections: short technical versions of them.
// site/blueprint.test.mjs holds what they say to the app's package, constants and settings.
import { BUILD_COMMANDS } from './guides.js';
import { MODULES } from './modules.js';

const md = (...lines) => lines.join('\n');

const ARCHITECTURE_MD = md(
  '## Architecture',
  '',
  'A native app over one local package, `TwinPanesKit`, whose modules depend on each other one way only:',
  '',
  ...MODULES.map(({ name, does }) => `- \`${name}\`: ${does}`),
  '',
  'Views run on the main actor. Blocking disk work runs off it.'
);

const LIMITS_MD = md(
  '## Limits',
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
  '## How it’s built',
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

/** The versions, each with the README heading it takes over at; the first starts at the top. */
export const VERSIONS = [
  { heading: '', technical: ARCHITECTURE_MD },
  { heading: 'What it does today', technical: LIMITS_MD },
  { heading: 'Main keys', technical: BUILT_MD }
];

/** The README cut where another version takes over, each piece with the version that replaces it. */
export function readmeParts(readme) {
  // An edited README may have lost a heading; the version before then stays on.
  const starts = VERSIONS
    .map(({ heading, technical }) => ({ at: heading ? readme.search(new RegExp(`^## ${heading}$`, 'm')) : 0, technical }))
    .filter(({ at }) => at >= 0)
    .sort((a, b) => a.at - b.at);
  return starts.map(({ at, technical }, i) => ({ readme: readme.slice(at, starts[i + 1]?.at), technical }));
}
