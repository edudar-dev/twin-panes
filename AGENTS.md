# Working on Twin Panes

Project rules for contributors and coding agents. `CLAUDE.md` and `.gemini/settings.json`
point here.

Background: [README.md](README.md) (what the app is), [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)
(build, test, layout), [docs/PLAN.md](docs/PLAN.md) (decisions, architecture,
milestones). Check the relevant sections of `PLAN.md` and `DEVELOPMENT.md` before
designing or changing behaviour.

Stop and ask before adding external SwiftPM dependencies, changing entitlements,
weakening the sandbox, or changing behaviour not settled in [docs/PLAN.md](docs/PLAN.md).

## Documentation ownership

- [README.md](README.md) owns current user-facing features.
- [docs/PLAN.md](docs/PLAN.md) owns decisions (§2), constraints (§3), architecture (§4),
  sandbox (§5), milestone context (§6), testing design (§7), and open questions and
  deferrals (§9). Cite decisions by ID or section, such as `D38` or `§4.7`.
- [GitHub issues](https://github.com/edudar-dev/twin-panes/issues) and
  [milestones](https://github.com/edudar-dev/twin-panes/milestones) own active scope,
  acceptance criteria, priority and progress.
- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) owns development commands and operations.
- [docs/archive/](docs/archive/) holds frozen historical delivery plans ([plans/](docs/archive/plans/)) and review evidence ([reviews/](docs/archive/reviews/)).

## Running-app verification

`--smoke-test` must exercise features in the running, sandboxed app with its real layout
(never by forcing view frames). Milestones must deliver something usable end to end on
real files.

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
- **Performance:** Respect the 4 GB and 100k-row constraints (PLAN.md §3): O(1) file open,
  bounded memory, and no work scaling with total file or folder size on the main thread.

## Verifying

For code and verification-infrastructure changes, use the baseline and affected-change
checks in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#quiet-local-verification). The
base must precede all changes in the logical task, including earlier local commits.
Affected checks include downstream module tests and app checks when applicable;
infrastructure and unmapped paths fall back to full verification. Concurrency changes
also require Thread Sanitizer for affected targets, or full verification when scope is
uncertain. Documentation-only changes do not require builds or tests.

Full verification includes lint, verification-script tests, package tests, Thread
Sanitizer, the Intel package build, the app build, signed-entitlement check and smoke
test. For manual runs, smoke passes only if it prints `SMOKE OK`; every Swift test run
must pass the test-process summary check. Changes to `Config/` or the Xcode project
require checking signed entitlements as in CI. See the
[development instructions](docs/DEVELOPMENT.md#quiet-local-verification) for commands.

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
  - Sandbox checks belong in `--smoke-test`, not unsandboxed `swift test`.
  - **Frameworks (D22):** Swift Testing (`import Testing`, `@Test`, `#expect`) for logic
    tests; XCTest (`import XCTest`) for `measure` performance tests and UI tests.

### Verifying in a sandboxed worker

Seatbelt blocks services the full suite needs and writes outside the workspace. Run the
reduced checks for changed modules, including Thread Sanitizer, with the timeouts and
restrictions in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#verifying-in-a-sandboxed-worker).
Leave unfiltered tests, Xcode builds and smoke tests to the unsandboxed coordinator.
Report service-denied test failures instead of working around them.
