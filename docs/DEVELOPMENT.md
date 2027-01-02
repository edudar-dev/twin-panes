# Developing Twin Panes

## Requirements

- macOS 15 or later on Apple silicon
- Xcode 16 or later (CI builds with Xcode 27)

## Build and run

Open `TwinPanes.xcworkspace` in Xcode and run the **TwinPanes** scheme; Product > Test
(Cmd-U) runs every `TwinPanesKit` test target through `TwinPanes.xctestplan`. Open the
workspace, not the project or the folder: Xcode exposes a local package's test targets
only when the package is a workspace member, and the folder gives you a Files workspace
without the app's targets and schemes. The workspace also lists the README, `AGENTS.md`,
`docs/`, `scripts/` and `.github/`; a new top-level file needs an entry in
`TwinPanes.xcworkspace/contents.xcworkspacedata`. Add a new test target to
`TwinPanes.xctestplan` as well. Command-line builds keep using `-project`.

From the command line:

```bash
xcodebuild -project TwinPanes.xcodeproj -scheme TwinPanes -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build
```

```bash
open "build/DerivedData/Build/Products/Debug/Twin Panes.app"
```

The app is sandboxed. The browser starts in your home folder and asks for access
the first time; each grant is saved as a security-scoped bookmark.

### Debug vs. Release builds

`Debug` builds (Xcode runs, `xcodebuild` default builds, and `--smoke-test`) use bundle
identifier `io.github.edudar.twinpanes.dev`, display name `Twin Panes Dev`, and
`TwinPanes/AppIconDev.icon` (teal and amber with a `DEV` badge). `Release` builds use
`io.github.edudar.twinpanes`, display name `Twin Panes`, and `TwinPanes/AppIcon.icon`
(navy and orange). Both configurations keep `PRODUCT_NAME = Twin Panes` (`Twin Panes.app`).
This keeps development runs visually distinct in the Dock and Cmd+Tab and isolates their
sandbox container (`~/Library/Containers/io.github.edudar.twinpanes.dev`), `UserDefaults`,
recent files, security-scoped bookmarks, and window state from an installed Release copy.

To build and install a local `Release` copy in `/Applications` for daily use (ad-hoc
"Sign to Run Locally" signed until distribution signing is configured):

```bash
scripts/install-local.sh
```

The script stamps the commit and ref for the About window, builds, and replaces
`Twin Panes.app`. It stops if the installed copy is running. Pass a folder to install
somewhere other than `/Applications`.

### Build information

The About window shows what the build put into Info.plist
([spec](spec/README.md#build-information)). CI runs `scripts/write-build-stamp.sh` before
building, so official builds carry the commit, ref, dirty flag, build date and toolchain.
A local build without that file shows none of them.

To have local builds, including Xcode's Run button, show the commit and ref, opt in to the
repository's git hooks once per clone:

```bash
git config core.hooksPath scripts/hooks
```

This replaces any hooks in `.git/hooks`. The hooks refresh the stamp on checkout, commit,
merge and rebase; they leave out the dirty flag, build date and toolchain, which they cannot
know ahead of a build. Inspect a build with:

```bash
plutil -p "build/DerivedData/Build/Products/Debug/Twin Panes.app/Contents/Info.plist" | grep TP
```

## Test

Logic tests for every library module run with SwiftPM:

```bash
swift test --parallel --package-path TwinPanesKit
```

A test that stops the main run loop ends its test process early with status 0, and
`swift test` still reports success. Each test process (one per target from Xcode 27,
one for all targets with Xcode 16 and 26) prints `Test run with N tests` last.
`scripts/check-test-runs.sh <log> [options]` takes the output of a `swift test` run and
that run's options, and fails unless the log has that line once per expected process.
It asks SwiftPM how many to expect, because the log can lose a `Test run started.` line.

CI also runs the tests under Thread Sanitizer and builds the package for x86_64,
which GitHub's CodeQL uses:

```bash
swift test --sanitize=thread --package-path TwinPanesKit
```

```bash
swift build --package-path TwinPanesKit --triple x86_64-apple-macosx15.0
```

Smoke, benchmark (`--bench`) and relaunch-child (`--smoke-child`, macOS 26+) runs use a
disposable home under the app's temporary directory, including Desktop, Documents and
Downloads. They do not use personal folders, and they cut, copy and paste through a private
pasteboard rather than the system clipboard; protected-folder permission checks remain in
the [sandbox runbook](SANDBOX-SPIKE.md).

The smoke suite ([TwinPanes/SmokeTest.swift](../TwinPanes/SmokeTest.swift) and
`TwinPanes/SmokeTest+*.swift`) drives the built, sandboxed app through real windows,
menus and key events across browsing (including a 100,000-file stall check timed in
main-thread CPU time between 5 ms heartbeats, scaled up to 4× on slower runners), Quick
View, file operations, hex/text/large-text/Markdown editing, saves and crash/window
restoration. For the small-file tab opening checks, smoke reports the first Hex open
separately and discards that tab before applying the stall limit to fresh Hex and
default-mode tabs. Isolated runs never become the active app and keep windows one level below
`.normal` ([docs/spec/workspace.md](spec/workspace.md#state-restoration-vs-crash-recovery)); a run takes roughly one to two and a half minutes. Run it with:

```bash
build/DerivedData/Build/Products/Debug/Twin\ Panes.app/Contents/MacOS/Twin\ Panes --smoke-test
```

Formatting is checked with swift-format:

```bash
swift format lint --strict --recursive TwinPanesKit TwinPanes
```

Manual checks, such as the sandbox spike, are in
[SANDBOX-SPIKE.md](SANDBOX-SPIKE.md). The Debug menu runs the spike.

## Verifying in a sandboxed worker

For worker restrictions and required checks, see
[AGENTS.md](../AGENTS.md#verifying-in-a-sandboxed-worker).
Seatbelt blocks services such as `ScopedBookmarksAgent` and the pasteboard server, and
writes outside the workspace. Use a tool timeout on each build/test command: `swift test`
has no timeout flag. On timeout, stop the process, report the log tail, and do not rerun
unchanged. The reduced commands are:

```bash
swift format lint --strict --recursive TwinPanesKit TwinPanes
swift build --package-path TwinPanesKit --triple x86_64-apple-macosx15.0
mkdir -p build/tmp && TMPDIR="$PWD/build/tmp" CLANG_MODULE_CACHE_PATH="$PWD/build/tmp/ModuleCache" swift test --disable-sandbox --filter TwinPanesCoreTests --package-path TwinPanesKit
```

Replace the filter with each changed module's test target; add `--sanitize=thread` for
the sanitizer run. `--disable-sandbox` is required because SwiftPM's sandbox can't nest
inside Seatbelt.

## Source layout

| Path | What's there |
|---|---|
| `TwinPanes.xcworkspace` | The project, the package and the project's top-level files; open this in Xcode. |
| `TwinPanes.xctestplan` | The package test targets the app scheme runs with Cmd-U. |
| `TwinPanes.xcodeproj` | The thin app target: Info.plist, entitlements, document types, assets and signing. |
| `TwinPanes/` | App sources: entry point, menus, command bindings, window restoration, recent files, smoke tests (`SmokeTest*.swift`, `SmokeChild*.swift`), `AppIcon.icon`, and `AppIconDev.icon`. |
| `Config/` | Build settings (`.xcconfig`), `Info.plist` additions and entitlements. |
| `TwinPanesKit/` | Single Swift package holding every library module (`Sources/`) and its test target (`Tests/`). |
| `scripts/` | Verification wrapper (`verify.sh`), affected-target selector (`verification-selection.py`), docs linter (`check-docs.py`), timeout runner (`run-with-timeout.pl`), CI build decision (`ci-code-changes.py`), test-run check (`check-test-runs.sh`), their Python unit tests, and the [website screenshot](#website-screenshots) capture and publishing (`capture-site-screenshots.sh`, `site-demo-disk.py`, `publish-site-screenshots.mjs`). |
| `docs/` | Active documentation ([spec/](spec/README.md), [DECISIONS.md](DECISIONS.md), [DEVELOPMENT.md](DEVELOPMENT.md), [SANDBOX-SPIKE.md](SANDBOX-SPIKE.md)), visual assets (`assets/`), and frozen historical records ([archive/](archive/README.md)). |
| `site/` | The website Worker, its tests and static files; see [Website](#website). |
| `.github/` | CI workflows (`workflows/ci.yml`, `workflows/codeql.yml`) and issue/PR templates. |

Library targets and their one-way dependency graph are enforced in
[TwinPanesKit/Package.swift](../TwinPanesKit/Package.swift); architecture and
contracts are in [docs/spec/README.md](spec/README.md), design decisions in
[docs/DECISIONS.md](DECISIONS.md), and upcoming work in
[GitHub Milestones](https://github.com/edudar-dev/twin-panes/milestones).

## Quiet local verification

[AGENTS.md](../AGENTS.md#verifying) selects the required checks. The wrapper accepts:

```bash
./scripts/verify.sh [--full | --app | --tests REGEX | --tests-tsan REGEX | --affected BASE]
```

For a baseline, use `--tests REGEX` for package tests or `--app` for running-app
behavior. `--app` builds the app, checks signed entitlements and runs smoke; it does not
run SwiftPM unit tests. `--affected BASE` selects affected modules and their dependents,
with app checks where applicable; unmapped paths and infrastructure changes fall back
to full verification. `--tests-tsan REGEX` runs selected tests under Thread Sanitizer.
With no arguments the wrapper runs `--full`.

Lint runs first, followed by package tests. Thread Sanitizer,
the Intel build and the app build then run concurrently, with separate build
folders. All three must finish successfully before signed-entitlement and smoke
checks run. Every step has a hard 600-second timeout, including smoke-lock waiting;
set `VERIFY_STEP_TIMEOUT_SECONDS` to a positive integer to override it. The smoke test
has its own 540-second hang guard, which the step timeout stays above. Timeouts
kill the step and every process descended from it (`scripts/run-with-timeout.pl`;
test processes lead their own process groups), print the stacks of hung test
processes or the app, return status 124 and print the last 40 log lines. CI runs its
package test steps through the same script with a 900-second limit and unbuffered
output (`NSUnbufferedIO`), so a hung test run names itself in the job log. Full
verification also runs `python3 scripts/test-run-with-timeout.py`,
`python3 scripts/check-docs.py` (also in `--affected`),
`python3 scripts/test-ci-code-changes.py`, and
`python3 scripts/test-check-docs.py`.
Tests don't set `.timeLimit`: it counts the time a test waits behind the rest of the
parallel run, over a minute on a slow runner, so these script limits guard against hangs.
The wrapper prints a PASS line per check and, on failure, a log path and diagnostic tail.
Logs and temporary directories remain under unique `build/verification/run.*` folders.
Build products and module caches persist under `build/verification/cache`, guarded by a
per-worktree lock. Verification in the same worktree queues; separate worktrees can build
concurrently, using more disk and potentially contending for CPU and memory. Smoke runs
queue behind a per-user lock across worktrees.
Python 3 is required for affected-path selection. Run its regression tests with
`python3 scripts/test-verification-selection.py`.
Perl's core POSIX and Fcntl modules provide timeouts and the per-user smoke lock.
Concurrent sessions should use separate worktrees when editing source files.
Sandboxed workers use the [reduced workflow](#verifying-in-a-sandboxed-worker) instead of
this wrapper.

## Continuous integration

[.github/workflows/ci.yml](../.github/workflows/ci.yml) is the source of truth for CI on
pull requests and `main` (running on `xcode-27`, arm64, with parallel `Package tests`,
`App & smoke`, and `Thread Sanitizer` jobs, plus `Publish` on `main` pushes).
`Thread Sanitizer` runs on `main` and on pull requests labelled `run-tsan` (from the next
push after labelling); label a pull request that changes concurrency. Pull requests and
`main` pushes that change only `docs/`, `site/`, root Markdown files, agent instructions
(`.agents/`, `.claude/`, `.gemini/`) or GitHub issue and PR templates run the documentation
check and website tests on Linux and no macOS job, so such a push publishes no report.
[scripts/ci-code-changes.py](../scripts/ci-code-changes.py) decides: for a push, over every
commit since the last successful `main` run; a re-run always builds.
`main` builds from scratch and seeds baseline caches for PRs; PRs run one fuzz seed by
default while `main` sets `ALL_FUZZ_SEEDS=1`. CodeQL analysis for `actions`,
`javascript-typescript`, `python` and `swift` is configured in [.github/workflows/codeql.yml](../.github/workflows/codeql.yml):
it runs daily on `main` (skipping when `main` has not moved since the last successful run)
and on manual dispatch, not on pushes or pull requests.

`Package tests` builds the tests, times them with `covane time` and uses the
[Covane](https://github.com/edudar-dev/covane) report Action, which uploads the
`covane-report` artifact. On `main` pushes, `Publish` adds it to the run history on the
`covane-data` branch and deploys the site to GitHub Pages. The report's hue and icon are
set in [.covane.json](../.covane.json).

When that job fails, it also uploads any macOS crash report from the runner as
`crash-reports-package`: a crash ends the run without naming the test, and the report has
the stack.

To generate a local coverage and JUnit HTML report from the same checkout, install
Covane (`brew install edudar-dev/covane/covane`) and run from the repository root:

```bash
mkdir -p build/report && swift test --parallel --enable-code-coverage --xunit-output build/report/tests.xml --package-path TwinPanesKit
```

```bash
covane --package-path TwinPanesKit --output build/report/site --junit unit=build/report --title "Twin Panes" --summary build/report/summary.md
```

## Website screenshots

The website's captures of the real app are kept in the R2 bucket `twin-panes-site-shots`, not
in git. Each is named `shots/<view>-<theme>-<light|dark>.<hash>.webp`: three views (the two
panels, Quick View and the hex editor) in every theme, High Contrast as `contrast`, and the
hash of the content, so a name never changes what it shows. The Worker serves them at
`/shots/`, and `site/public/shot-names.js` holds each capture's hash. Take them again after a
change to what those views look like, to a theme, or to the themes themselves:

```bash
scripts/capture-site-screenshots.sh
```

The script builds the Debug app, makes the invented disk of `scripts/site-demo-disk.py` as a
disk image at `/Volumes/Lakeside`, opens it with the app (`--capture-screenshots`,
`TwinPanes/SiteCapture.swift`), and writes the captures to `build/site-shots/` with `cwebp`
(`brew install webp`). Opening the disk with the app is what lets the sandboxed app read it.
The window comes to the front and stays there for about three minutes: leave the Mac unlocked
and alone, on a Retina display. It needs `/Volumes/Lakeside` to be free. File icons of types
another app claims are that app's, so look through the captures, then publish them:

```bash
node scripts/publish-site-screenshots.mjs
```

It uploads to R2 (sign in once with `npx wrangler login`) and rewrites `shot-names.js`, which
goes in the commit. Old captures stay in the bucket, for earlier deployments of the site.

## Website

`site/` is the Cloudflare Worker `twin-panes-site` for `twin-panes.edudar.dev`. `page.js`
holds the page's copy, `edition.js` is the layout shared with the other project sites, and
`public/` holds the scripts, styles and images served as static files. There is no build
step, and the page loads nothing from other origins.
Both pages' screenshots of the real app are [website screenshots](#website-screenshots),
which `public/shots.js` keeps in the page's theme.

The page's interactive window is a mock. When the app gains or changes a behavior the page
shows, update `site/` with it; unshipped features are labelled "coming soon".
`public/concept/` is a concept for the next website, served at `/concept/` and linked from
the page's banner by a label that looks like the app's selected file. What visitors read
doesn't call it a concept. Pointing at the label shows that site live in the banner:
`public/pull-back.js` loads `/concept/` in a frame once the page is idle, lays the picture in
its README exactly over the banner, which is the same artwork, and pulls back to the window
around it. Opening the label lets that window fill the screen, and the frame is the page from
then on: only the address changes, nothing loads, and Back returns into the banner. A new site
loaded by itself after that, as by a reload, loads the current site when Back reaches its
address. `public/pull-back-view.js` has the geometry. A change to the banner's picture, or to
where the README shows it, changes both ends of the move, so check it at a phone's, a
laptop's and an ultra-wide size. With reduced motion, or without scripts, the label is a plain
link. The concept has a mock and copy of its own, so check it too: the mock's disk is
`public/concept/disk.js`, its folders' guides are `public/concept/guides.js`, and what
copying and moving do to the disk is `public/concept/transfer.js`. Both panels list that one
disk; the second starts on its `What's next` folder, and `site/second-panel.test.mjs` holds
what it does. The keys it answers are in `public/concept/keys.js`, and how Option, the
button and the window work X-ray is in `public/concept/xray.js`. On a touch screen a round
button takes the place of the bar's, and `public/concept/fade.js` fades it while something
is scrolled down. There
`public/concept/wipe.js` also wipes X-ray across the window with a handle, over a copy of it
that `public/concept/twin.js` keeps in step. On a phone the button is that handle, dragged
sideways at the end of the function keys, in room they leave it; a wider touch screen, a phone
on its side included, has a handle of its own at the window's edge. A rule of X-ray's that
selects by `data-xray` reaches the copy only as `[data-xray]`, not as `:root`.
`site/touch.test.mjs` and `site/wipe.test.mjs` hold what a touch screen gets.
X-ray itself is the window in blueprint colors, set in section 8 of
`public/concept/concept.css`: each part's outline and counterpart are on the part, and
`public/concept/facts.js` holds what it says about the window and the banner. Its tags name
the parts listed in `public/concept/parts.js`, are placed by `public/concept/placement.js` and
drawn by `public/concept/tags.js`, and `public/concept/details.js` opens a part's details.
A part's `phone` says what is otherwise there: a phone's keys show only their numbers, and
their tags stand in lanes over them.
`public/concept/page-parts.js` lists the parts that scroll with a page: those in the README's
screenshots, by their boxes in the picture, and what is behind a topic's heading, by its text.
New captures that move a part, or a new heading, need them changed too.
`public/concept/source-marks.js` marks the text that tags keep off.
A list's row pointed at, or on a phone the selected one, shows what `public/concept/records.js`
says it is on disk. Where a screen is wide enough to have the folder trees beside the window,
`public/concept/overflow.js` puts there in their place what the window has no room for: the
rows' records, a page's bytes block by block, or the rest of another file.
A finger goes through the tags, to scroll what is under them, and
`public/concept/tag-touch.js` hears its taps on them. A Markdown page gives way to its own
source, and a block pointed at or tapped to its bytes: `public/concept/source.js` cuts the
file into a block for each element `markdownPreview` makes of it, so the two change together,
and `public/concept/source-layer.js` draws each over its element, moving nothing.
`public/concept/picture-layer.js` draws the banner and the screenshots with the bytes of
their own files, once each has loaded: `public/concept/picture-bytes.js` writes them and
`public/concept/exposure.js` makes a light capture a dark one, so that every theme reads. On a
touch screen `public/concept/tap.js` stands for pointing at a part. X-ray adds nothing the
page doesn't have. The app's architecture, limits and build are spec sheets, files
of the mock's disk written in `public/concept/specs.js` from the modules in
`public/concept/modules.js`.
`site/blueprint.test.mjs` checks the facts and the placement, and fails when a class, command
or script named in the parts, or its source file, is no longer in the app, or when the
modules, limits or build settings the spec sheets state no longer match it. The concept shares the
formatters in `public/formats.js`, the app's theme colors in `public/themes.css`, and the
sample files and shortcuts in `public/sample-files.js` with the current site.
`public/gutters.js` draws the folder trees
beside both pages, on the concept only on ultra-wide screens, so check both when it changes.
`public/concept/theme.js` lists the themes the concept offers and keeps the visitor's choice.
`site/themes.test.mjs` reads the app's themes from `TwinPanesKit` and fails when the page's
list or colors differ, so a theme change updates `site/public/themes.css` in the same pull
request; it also checks the themes the concept names, that the concept states no window
colors of its own and that its text reaches 4.5:1 in every theme. `site/concept.test.mjs`
holds the concept's keys, its README's table of keys and every key it names to the default
bindings in `TwinPanes/Commands.swift`.

The concept is also a document: the Worker puts the README and the guides, rendered by
`public/concept/document.js` from the same text, into `public/concept/index.html`, so that it
reads without scripts. `wrangler.json` sends `/concept/` to the Worker first for that, and
`public/concept/theme.js` marks the page before its first paint so that scripts show the mock
instead. While it is a concept, the page asks not to be indexed; `site/document.test.mjs`
holds these and the tags a shared link shows.

Each feature folder has an address, such as `/concept/#file-work`, and so does each file that
a text links to; `public/concept/places.js` maps the two. The mock keeps a history entry for
each feature folder it shows, so that Back returns. On a phone, opening something from the
file list is a step of its own, from which Back returns to the list. `site/concept-stub.mjs`
is a small DOM that loads the whole page and script in Node, so that the tests can drive the
mock with clicks and keys; `site/addresses.test.mjs` holds the addresses and
`site/access.test.mjs` what the keyboard and a screen reader get. `site/concept-mock.test.mjs`
drives what the mock does.

```sh
node --test site/*.test.mjs        # tests, also run by CI
cd site && npx wrangler dev        # local preview, screenshots from R2 (needs `wrangler login`)
cd site && npx wrangler dev --local  # without a Cloudflare account, and without screenshots
```

Cloudflare Workers Builds, connected to this repository, deploys the Worker on each push to
`main` that touches `site/`, so merging publishes. The build settings live in the Cloudflare
dashboard: build command `node --test site/*.test.mjs`, which stops the deploy if a test
fails, and deploy command `npx wrangler deploy --config site/wrangler.json`. Workers Builds
does not wait for GitHub Actions; the pull request is what gates a deploy.

## Commits

Project-specific verification gates are in [AGENTS.md](../AGENTS.md#verifying).
