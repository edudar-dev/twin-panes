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

## Test

Logic tests for every library module run with SwiftPM:

```bash
swift test --parallel --package-path TwinPanesKit
```

A test that stops the main run loop ends its test process early with status 0, and
`swift test` still reports success. Each test process (one per target from Xcode 27,
one for all targets with Xcode 16 and 26) prints `Test run started.` first and
`Test run with N tests` last; `scripts/check-test-runs.sh <log>` fails unless every
run that started also finished, given the output of a `swift test` run.

CI also runs the tests under Thread Sanitizer and builds the package for x86_64,
which GitHub's CodeQL uses:

```bash
swift test --sanitize=thread --package-path TwinPanesKit
```

```bash
swift build --package-path TwinPanesKit --triple x86_64-apple-macosx15.0
```

Smoke, benchmark and relaunch-child runs use a disposable home under the app’s temporary
directory, including Desktop, Documents and Downloads. They do not use personal folders;
protected-folder permission checks remain in the [sandbox runbook](SANDBOX-SPIKE.md).

The smoke test drives the built app. It opens two windows, browses a real
folder, and opens a 4 GiB sparse file to check open time, frame time and memory.
It clicks, tabs and moves tabs between both panels, uses the sidebar and Tab
completion in the path field with real key events, tests multi-selection and the
function-key bar, drags the panel divider with Pretty and Text Quick View open,
exercises the preview pane (`⇧⌘P`, preserving the panel split ratio)
and panel drop routing, F3/`⇧F3` Quick View, opposite-panel and QuickView F4, live
dirty-session sync and a 1,000-file cursor sweep with zero editor sessions and no
`/dev/fd` leak, runs file operations with real keys, sheets, conflicts and undo, tests
a 10,000-file copy with cancel, and starts the app again as a sandboxed child process to check that a
window comes back after a relaunch and that edits come back after a crash
(`--smoke-child`; on macOS 26 and later, since macOS 15 can't start a sandboxed child).

M8 smoke also exercises insert/delete, Cut/Paste and undo/redo through real commands,
saves the result against a byte model, checks changed-length Quick View updates,
appends and truncates a sparse 4 GiB file with bounded save plans, and inserts at the
start of a 256 MiB file with save progress visible.

M9a smoke covers the text mode: F4 on a text file, marked text and paste through the
real view, switching to Hex and back with undo and a byte-for-byte save, encodings,
Convert to UTF-8, line endings, find and replace, Go to Line, a file dropped on the text
view, New File, a file at the 16 MiB limit (footprint, stall gate, Replace All) and a hex
Replace All over 256 MiB.

M9b smoke opens a sparse 4 GiB text file and UTF-16 LE and BE files in the large-text
viewer. It checks scrolling, search, line navigation, selection transfer, Copy, encoding
picks, Hex edits and restoration through the running app.

It also creates a 100,000-file folder and fails if listing, sorting, filtering,
scrolling, live-updating, completing a name or permanently deleting a shown
100,000-file folder ever keeps the main thread busy for longer than its limit
between two 5 ms heartbeats. It counts the main thread's CPU time in each gap,
not the gap itself: on a shared CI machine the thread can wait for a core for
longer than any stall the app causes. Each step prints its longest gap and its
busiest one, and what ran during a busiest gap over the limit. The limit is
130 ms on the dev Mac (50 ms until M5; see PLAN.md §9), scaled to the machine:
before each check the smoke test times two fixed workloads in main-thread CPU
time, drawing and sorting names, and building a screenful of table rows. A Mac
that runs either slower gets a proportionally longer limit, set by the slower of
the two, up to 4 times (520 ms). It prints the times and the limit for each
check. The run takes one to two and a half minutes.

Smoke, bench and relaunch-child runs never become the active app and keep their
windows one level below normal, so you can keep working while they run: their
windows show only where nothing else covers them (PLAN.md §7). The smoke test fails
if the app ever became active. Unit tests that show sheets keep their windows at the
same level. Run the smoke test with:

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
| `TwinPanes/` | App sources: entry point, menus, command bindings, window restoration, recent files, the smoke test and its child launches, and `AppIcon.icon`, the Icon Composer app icon. |
| `Config/` | Build settings (`.xcconfig`), `Info.plist` additions and entitlements. |
| `TwinPanesKit/` | One Swift package with every library module (`Sources/`) and its test target (`Tests/`). |
| `scripts/` | `check-test-runs.sh`: checks that every Swift Testing run in a `swift test` log finished. |
| `docs/` | Design, runbooks, images, historical delivery plans and review evidence. |

Modules in `TwinPanesKit/Sources/` are sibling folders, and their dependencies
point one way only, enforced by `Package.swift`:

| Module | Purpose | Depends on |
|---|---|---|
| `TwinPanesCore` | Byte source and page cache, search, the edit model (piece tree, add buffer, undo), editor sessions and saving, crash recovery at launch, directory listing, folder grants, security scopes, favorites and mounted volumes, path completion, file operations (copy, move, trash, delete, rename, conflicts, the queue and undo history), O(1) file metadata and preview classification, stall/gap timing. Foundation only. | none |
| `WorkspaceKit` | The main window, both panels, tabs and tab dragging, window state for restoration, the hosted sidebar, trailing preview pane host, hex-viewer and text-viewer boundaries, syntax colors, bottom strip, function-key bar, command registry and close workflow. | TwinPanesCore |
| `HexViewKit` | The virtualized hex view, layout, selection, copy, and the read-only hex preview controller and factory. | WorkspaceKit, TwinPanesCore |
| `TextEditKit` | The text mode: text view, line numbers, byte-edit translation and input methods; the hosted large-text viewer, its reader, line shaping, cache, scroll state and row loading; Markdown source highlighting uses Swift Markdown, with an iterative depth check through its cmark dependency. | WorkspaceKit, TwinPanesCore |
| `BrowserKit` | The folder browser tab and file list, path completion, the sidebar, file operations' commands, sheets and progress strip, the preview pane and Quick View. | WorkspaceKit, TwinPanesCore |
| `EditorKit` | The editor tab that hosts the hex and text modes. | HexViewKit, TextEditKit, WorkspaceKit, TwinPanesCore |
| `SandboxProbe` | The sandbox capability spike (M0). | none |

Architecture, decisions and milestones are in [PLAN.md](PLAN.md).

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
checks run. Every step has a hard 480-second timeout, including smoke-lock waiting;
set `VERIFY_STEP_TIMEOUT_SECONDS` to a positive integer to override it. The smoke test
has its own 420-second hang guard, which the step timeout stays above. Timeouts
kill the step and every process descended from it (`scripts/run-with-timeout.pl`;
test processes lead their own process groups), print the stacks of hung test
processes or the app, return status 124 and print the last 40 log lines. CI runs its
package test steps through the same script with a 900-second limit and unbuffered
output (`NSUnbufferedIO`), so a hung test run names itself in the job log. Full
verification first runs `python3 scripts/test-run-with-timeout.py`.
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
Sandboxed workers still use the reduced workflow in `AGENTS.md`.

## Continuous integration

`.github/workflows/ci.yml` runs one job, on macOS 27, for pull requests and `main`. It
lints, runs the package tests, builds the app, checks the signed entitlements, runs the
smoke test and runs the package tests again under Thread Sanitizer. There the editor
round-trip fuzz test uses one seed, except on `main` (`ALL_FUZZ_SEEDS=1`). A pull request
reuses the build from its own earlier commits; `main` builds from scratch. Package runs
fail if a test process ends without its summary line
(`scripts/check-test-runs.sh`). A failed smoke check shows as an annotation on the
run page.

The macOS 27 job also records coverage and JUnit XML in the package run, and builds
an HTML report with [Covane](https://github.com/edudar/covane) (a module index with
sorting and a filter, a page per source file, a grouped test results page, and a
history chart across runs). CI installs the pinned release with
`edudar/covane/setup@v0.7.0`; locally, run `covane` (installed via Homebrew or another
channel in [Covane's README](https://github.com/edudar/covane#installing)).
The job summary shows test counts and per-module coverage; the report is uploaded as
run artifacts and, on pushes to `main`, published to the `gh-pages` branch via
`covane publish` (https://edudar.github.io/twin-panes/). Line totals count each line
once, so they differ slightly from `llvm-cov report`, which counts per function. To
build the report locally:

```bash
mkdir -p build/report && swift test --parallel --enable-code-coverage --xunit-output build/report/tests.xml --package-path TwinPanesKit
```

```bash
(cd TwinPanesKit && covane --output ../build/report/site --junit unit=../build/report --title "Twin Panes" --summary ../build/report/summary.md)
```

The export and the sources must come from the same checkout: Covane fails if a source
file is shorter than its coverage reaches.

## Commits

Project-specific verification gates are in [AGENTS.md](../AGENTS.md#verifying).
