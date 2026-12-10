# Working on Twin Panes

Single source of working rules for every coding agent and contributor (pointed to by
`CLAUDE.md` and `.gemini/settings.json`; link here instead of copying). Follow them
without being asked again.

Background: [README.md](README.md) (what the app is), [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)
(build, test, layout), [docs/PLAN.md](docs/PLAN.md) (decisions, architecture,
milestones). Check the relevant sections of `PLAN.md` and `DEVELOPMENT.md` before
designing or changing behaviour.

Precedence on conflict: the maintainer's instruction in the current task > this file >
[docs/PLAN.md](docs/PLAN.md) > patterns in existing code.

## Task modes and scope

- **Modes:**
  - *Implement or fix:* follow the full workflow below (design, test-first, verify, then
    stop for approval on `main` or commit on a development branch).
  - *Review:* read-only unless asked to edit. Verify claims against the code and by
    running tests instead of speculating.
  - *Question or explain:* read-only; make no edits.
  - *Docs-only:* edit documentation only; skip builds and tests.
- **Scope control:** touch only what the task requires. Don't reformat untouched files or
  refactor nearby code; note pre-existing issues in your handoff summary (or `PLAN.md §9`
  if worth scheduling).
- **Stop and ask** when instructions conflict, scope is unclear, or a change adds external
  SwiftPM dependencies, changes entitlements, weakens the sandbox, or alters behaviour not
  settled in [docs/PLAN.md](docs/PLAN.md). For minor implementation choices within the
  plan, pick the plain option and state the assumption in your handoff.

## How to write code

1. **Interface first, then tests, then implementation.** Define types, protocols and
   signatures with doc comments and minimal compiling stubs. Write real tests asserting
   the intended behaviour and watch them fail because the implementation is missing. Never
   use `fatalError("Implementation incoming")`, an unconditional failure, or a placeholder
   assertion to manufacture a failing test. Implement until the tests pass. This is the
   order of work, not of commits: never commit a stub.
2. **Bugs: one commit each.** Each bug gets its own failing test → fix → verify, and its
   own commit. Order fixes so each commit is safe on its own (a fix that surfaces new
   errors lands after the fix that handles them).
3. **Plan before big work.** For multi-part work, write a plan with severity or priority,
   get it reviewed, then implement.
   - Put user-facing controls needed for real-app verification early in the commit
     sequence (toggles, menu items, buttons) as soon as the underlying path can safely
     run, so the maintainer can enable, disable and exercise each increment. Unit tests
     and smoke-only entry points don't replace manual verification.
   - Save milestone plans as `docs/plans/<milestone>.md` (for example `docs/plans/M3a.md`:
     context, decisions, behaviour, commit sequence, verification) and review fix lists as
     `docs/reviews/<topic>.md` (findings, P0–P3 severity, commit sequence). Don't create
     other side documents for decisions; fold them into [docs/PLAN.md](docs/PLAN.md).
   - Keep the file true while in progress (status line, changed steps). Once done, freeze
     it (`PLAN.md`'s "As built" notes are the record); the only later edit allowed is
     adding a link to a review in `docs/reviews/` that fixes something the plan delivered.
4. **Prove it in the real app.** A feature isn't done because unit tests pass:
   `--smoke-test` must exercise it in the running, sandboxed app with its real layout
   (never by forcing view frames). Milestones must deliver something usable end to end on
   real files.

## Code design

Applies to code you write or change: don't copy existing violations into new code. Where
rules conflict, the earlier one wins. Language, framework and stdlib conventions win over
these rules: overrides and protocol conformances keep framework signatures (e.g.
`animated: Bool`, delegate methods), and stdlib-modelled APIs may follow its shape (e.g.
`popFirst()` mutates and returns a value).

1. **Correct and readable before clever.** Prefer the plain version unless a measurement
   says otherwise.
2. **Names say what things mean.** Name after the problem domain, not type or code role
   (`unsavedRanges`, not `list2`; no `Manager`, `Helper`, `Util`, `Data`, `Info`).
   Booleans read as facts (`isDirty`, `canSave`).
3. **One responsibility per unit.** A type or module has one reason to change; split if
   describing it takes "and" or its parts don't share state. A function does one thing at
   one level of abstraction (decides or does the detail, not both). Extract when a block
   needs a comment to say what it does, not to hit a line count.
4. **Dependencies point inward.** Domain logic doesn't depend on UI, frameworks, storage
   or the OS; business rules must be testable without a window, disk or network. Pass
   dependencies via initialiser parameters; don't reach for globals or singletons. Cross
   outer boundaries for test doubles with a small protocol owned by the inner side.
5. **No speculative abstraction.** Add a protocol, generic, layer or extension point only
   for a second implementation or a test double needed now. Duplicate twice before
   extracting a shared helper (rule of three), and only merge code that changes for the
   same reason. (Extracting a block inside one unit to name it per rule 3 needs no second
   use.)
6. **No hidden effects.** A function either answers a question or changes state, not both,
   and its name says which. Don't mutate arguments or shared state invisibly. Prefer
   values and immutability; keep mutable state in one owner.
7. **Errors are explicit.** Handle or propagate every error; never swallow one silently or
   turn it into a default without saying why. Validate at the boundary, then trust the
   data inside. No force-unwraps or `fatalError` for runtime conditions.
8. **Small, honest interfaces.** Keep declarations as private as possible. Few parameters
   (group related ones into a type past ~3); no Boolean flag switching between two
   behaviours—write two functions.
9. **Tests are code too.** Each unit test checks one specific operation (or closely
   related chain), has a name stating it, and is fast, independent and repeatable. Split
   independent operations so failures pinpoint the break; keep broader scenarios in
   integration or smoke tests. Test through public behaviour, not private details.
10. **Every comment has a reason to exist.** Delete comments that restate the code (or
    improve names instead): if deleting it loses nothing a reader can't see in a few
    seconds, delete it. Keep comments only for what code can't say—why, a constraint or
    invariant, a trade-off or rejected alternative, a workaround and what it works around,
    or a reference (plan section, bug, spec). Add doc comments to `public` declarations
    whose contract isn't obvious (promises, expectations, errors, thread/actor; `public`
    marks a module boundary, not an external library API). No commented-out code,
    changelogs/author notes, or untracked `TODO`s.
11. **Meaningful numbers have names.** Replace magic numbers in source and tests with
    named constants describing what they represent (limits, sizes, durations, offsets,
    fixture dimensions), placed close to the behaviour they govern and shared when they
    represent the same contract. Ordinary counting and indexing literals need no names.

Before handing back a change, check its diff against this list and fix what it breaks, or
say why you didn't.

## Concurrency, UI and performance

- **Concurrency (Swift 6 strict, PLAN.md §3):** all AppKit and view state is `@MainActor`.
  Keep blocking I/O (file reads, coordination, saves, directory listing, icon rendering)
  and large-collection work off the main actor on bounded background queues or I/O pools.
  Pass immutable `Sendable` snapshots or values across actor boundaries. Shared caches
  read during `draw(_:)` use synchronous lock-protected APIs (e.g. `Mutex`), not actors,
  because drawing cannot `await`.
- **UI:** follow existing app UI patterns first; introduce a new pattern only when none
  fits. AppKit-native single main frame (D7). Route user actions through the command
  registry and responder chain (D21). Support Light and Dark Mode with semantic `NSColor`s
  and redraw on appearance change. Never block the main actor in drawing or layout.
  Accessibility (VoiceOver) and localization are out of scope for now (D19), but keep view
  state separable so they can be added later.
- **Performance:** record before/after numbers in the plan or commit message when
  optimizing. Respect the 4 GB and 100k-row constraints (PLAN.md §3): O(1) file open,
  bounded memory, and no work scaling with total file or folder size on the main thread.

## Code review

Judge changes against "Code design", [docs/PLAN.md](docs/PLAN.md) constraints,
concurrency and sandbox safety, and test coverage.

- **Severity scale** (also used in `docs/reviews/<topic>.md` and fix plans):
  - **P0 (Critical):** data loss, crash, security or sandbox breach, or data
    race/corruption. Blocks commit/merge.
  - **P1 (High):** broken behaviour, main-thread stall, leak, or missing error handling on
    a real path. Blocks commit/merge.
  - **P2 (Medium):** edge-case bug, missing test for non-trivial logic, or clear
    design-rule violation in new code. Fix before closing the milestone.
  - **P3 (Low):** clarity, naming, minor cleanup, or non-blocking polish.
- **Findings format:** cite `file:line`, severity, what fails (or which rule is broken),
  and a concrete fix. Separate pre-existing issues from issues introduced by the diff.

## Verifying

- **Failing baseline (before implementing):** run the smallest relevant check—`scripts/verify.sh --tests REGEX`
  for logic, or `scripts/verify.sh --app` for running-app behaviour (app build + smoke
  test does not run SwiftPM unit tests). Never run the full suite just for a baseline.
- **After implementing:** run `scripts/verify.sh --affected BASE`, where `BASE` precedes
  all changes in the logical task, including earlier local commits (not `HEAD` if earlier
  task commits exist). This runs lint, affected and downstream module tests, and app
  checks when app or library source changes; infrastructure and unmapped paths fall back
  to `--full`. For concurrency changes, also run `scripts/verify.sh --tests-tsan REGEX`
  for affected targets (or `--full` when scope is uncertain).
- **Selective vs full:** selective verification is sufficient before a commit. Before
  pushing `main`, run `scripts/verify.sh --full` (also the default with no arguments)
  against the complete outgoing change set. Development branches need only `--affected`
  before commits and pushes; CI on the PR is the gate.
- **What `--full` runs:** `scripts/verify.sh` (individual commands in
  [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)) runs `swift format lint --strict`, Python
  verification-script tests, `swift test --parallel`, `swift test --sanitize=thread`,
  `swift build --triple x86_64-apple-macosx15.0`, `xcodebuild` (arm64 Debug), signed
  entitlements check, and `--smoke-test`. When running commands manually outside
  `verify.sh`, smoke passes only if it prints `SMOKE OK`, every `swift test` run must pass
  `scripts/check-test-runs.sh <log>` (every test process printed `Test run with N tests`),
  and `Config/` or Xcode project changes require checking signed entitlements as in CI.
- **Result reuse:** reuse passing results if code, tests, build settings, dependencies and
  relevant environment conditions are unchanged. Approval to commit and docs-only edits do
  not require a rerun or invalidate earlier results—just stage the approved files, check
  the staged diff and commit.
- **CI & platform compatibility:**
  - CI runs on **macOS 27** (Xcode 27) and must pass. The deployment target stays
    macOS 15 (D2), so guard newer APIs with availability checks. In tests, don't
    capture `Atomic` or other non-copyable locals in `Task` / task-group
    closures (share a `Sendable` class instead).
  - CI lints with Xcode 27's `swift-format`; if your local version disagrees, CI wins.
  - The package must build for `x86_64` (GitHub CodeQL); guard arm64-only APIs such as
    `Float16` with `#if arch(arm64)`.
- **Test hygiene:**
  - Leave nothing behind: no files in `~/Library/Preferences` (use an absolute-path
    `UserDefaults` suite in a temp folder), nothing in the Trash, temp folders removed.
  - Don't keep tests that can't fail (constants checked against themselves, sandbox checks
    under unsandboxed `swift test`); move those into `--smoke-test`.
  - **Frameworks (D22):** Swift Testing (`import Testing`, `@Test`, `#expect`) for logic
    tests; XCTest (`import XCTest`) for `measure` performance tests and UI tests.
  - **No flaky timing tests:** avoid wall-clock sleeps and fixed wall-time thresholds; use
    deterministic synchronization (signals, continuations, injected seams) or
    calibrated/CPU-time gates for stall checks.
- **Honest reporting:** never claim a check passed unless you ran it after your final edit
  and saw it pass, and never describe selective results as full verification. State any
  skipped, filtered or blocked check and why (e.g. sandbox limits, no GUI, docs-only).

### Verifying in a sandboxed worker

Seatbelt blocks services the full suite needs (`ScopedBookmarksAgent`, pasteboard server)
and writes outside the workspace, causing unfiltered runs to fail or hang. Workers run
this reduced set instead (with a tool timeout on every build/test command—`swift test` has
no timeout flag; on timeout, stop the process, report the log tail, and don't rerun
unchanged):

```bash
swift format lint --strict --recursive TwinPanesKit TwinPanes
swift build --package-path TwinPanesKit --triple x86_64-apple-macosx15.0
mkdir -p build/tmp && TMPDIR="$PWD/build/tmp" CLANG_MODULE_CACHE_PATH="$PWD/build/tmp/ModuleCache" swift test --disable-sandbox --filter TwinPanesCoreTests --package-path TwinPanesKit
```

Run the filtered `swift test` command (and with `--sanitize=thread`) for changed modules'
test targets; `--disable-sandbox` is required because SwiftPM's sandbox can't nest inside
Seatbelt. Leave unfiltered `swift test --parallel`, `xcodebuild` and `--smoke-test` to the
unsandboxed coordinator. Report service-denied test failures instead of working around
them.

## Commits and pushing

| | On `main` | On a development branch (branch → PR → merge) |
|---|---|---|
| **Commits** | Only when maintainer says "commit" | Without asking once `--affected` passes |
| **Cadence** | Stop after each logical change for review (batches only when told; stop if a fix grows or changes) | Carry on to the next logical change without pausing |
| **Pushing / PR** | Push only when maintainer says "push" ("commit and push" = both; "push when the check passes" = wait for CI green) | Push branch and open PR without asking |
| **Verification** | Selective before commit; `--full` before push | `--affected BASE` before commit/push; CI gates the PR |
| **Merging** | — | Only after maintainer approval and green CI (never while failing or running) |

- **Commit quality & size:** each commit is one logical change, builds, passes its
  applicable checks, and contains no stubs or failing/disabled tests. Counting tests and
  docs (excluding generated files like `project.pbxproj` and asset catalog JSON): aim for
  **≤250 changed lines** per commit (**350** hard limit; exceed 250 only to keep one
  logical change together) and **<400 changed lines** per PR (**600** hard limit). Split
  larger work into a sequence.
- **Commit messages:** short imperative subject or `<Area>: <subject>` (e.g. `Core:`,
  `BrowserKit:`, `Smoke:`, `Tests:`, `Docs:`, `Plans:`), plain text without emoji, plus a
  body saying what changed and why.
- **Git safety:** work on `main` unless asked to use a branch or already on a development
  branch. Work happens in one place only: once work moves to a branch or PR, never leave
  staged or unstaged copies of it behind on `main` or in another worktree. Never
  force-push, rewrite or amend pushed history, or run destructive commands
  (`git reset --hard`, `git checkout -- .`, `git clean -fd`) without explicit approval.
  Stage only files belonging to your change (`git add <paths>`); never use `git add -A` or
  `git commit -a`.
- **Handoff summary:** when handing back a change or stopping for approval, briefly
  report: (1) what changed and why, (2) verification results (per Honest reporting),
  (3) assumptions made or deviations from these rules, and (4) pre-existing issues noticed
  outside scope.

## Documentation

- **When to update docs:**
  - [docs/PLAN.md](docs/PLAN.md) — in the same piece of work whenever code changes
    structure, decisions or behaviour: keep architecture tables accurate, record "As
    built" notes, and log deferred items in §9 with where they land.
  - [README.md](README.md) — for user-facing changes (what works today, roadmap).
  - [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) — when build commands, test workflows, CI
    or module/source layout change.
- **Public repository hygiene:** never include personal file names or other private
  details in docs or commits (describe test files by folder, not by name).
- **Style:** keep prose concise and plain (no emoji), wrap Markdown lines at ~90–95
  characters, and cite [docs/PLAN.md](docs/PLAN.md) decisions by ID or section (e.g.
  `D38`, `§4.7`).
