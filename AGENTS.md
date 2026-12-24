# Working on Twin Panes

Project rules for contributors and coding agents. `CLAUDE.md` and `.gemini/settings.json`
point here.

Background: [README.md](README.md) (what the app is), [docs/spec/README.md](docs/spec/README.md)
(current architecture and contracts), [docs/DECISIONS.md](docs/DECISIONS.md) (design
rationale), and [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) (build, test, layout).

Stop and ask before adding external SwiftPM dependencies, changing entitlements,
weakening the sandbox, or changing behaviour not settled in [docs/spec/](docs/spec/README.md)
or [docs/DECISIONS.md](docs/DECISIONS.md).

## Documentation ownership

| Kind of information | Authoritative home |
|---|---|
| User-facing features and requirements | [README.md](README.md) |
| Current contracts, invariants, actor boundaries, limits, failure behavior | Subject specs in [docs/spec/](docs/spec/README.md) (`storage.md`, `editors.md`, `browser.md`, `workspace.md`, `sandbox.md`) |
| Settled, provisional, and superseded choices (numbered `D1` onward) | [docs/DECISIONS.md](docs/DECISIONS.md) |
| Active roadmap, scope, acceptance criteria, spikes, deferrals | [GitHub issues](https://github.com/edudar-dev/twin-panes/issues) and [milestones](https://github.com/edudar-dev/twin-panes/milestones) |
| Build, test, CI, and verification operations | [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) |
| Sandbox spike runbook and boot-volume capability evidence | [docs/SANDBOX-SPIKE.md](docs/SANDBOX-SPIKE.md) |
| Frozen historical plans and reviews (non-authoritative) | [docs/archive/](docs/archive/README.md) ([plans/](docs/archive/plans/), [reviews/](docs/archive/reviews/)) |

## Reading order & conflict resolution

Before designing or changing behavior, read what covers it:

- [docs/spec/README.md](docs/spec/README.md) and the affected subject specification(s) in `docs/spec/` for current `main` behavior, invariants, limits, and concurrency boundaries.
- The target GitHub issue/milestone for requested scope.
- [docs/DECISIONS.md](docs/DECISIONS.md) (and [docs/SANDBOX-SPIKE.md](docs/SANDBOX-SPIKE.md) for volume/grant evidence) when rationale or supersession matters.
- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for operational commands.

Treat `docs/archive/` as frozen history only.

**Conflict resolution:**

- Shipped code on `main` is ground truth for current behavior. If `docs/spec/` disagrees with `main` code, reconcile `docs/spec/` in the same PR (or file/link a bug issue if the code behavior is an unintended defect).
- Active GitHub issues/milestones govern planned work; `docs/spec/` describes current truth only (`check-docs.py` rejects temporal drift markers such as `As built`, `To come in M...`, and unlinked `TODO`s); `docs/archive/` never overrides active docs or code.

## Reviewer doc-sync gate

Every PR that changes user-visible behavior, public contracts, invariants, actor/concurrency boundaries, size/stall limits, or failure/recovery semantics must update the affected `docs/spec/*.md` (and `docs/DECISIONS.md` / `README.md` where applicable) in the same PR and pass `python3 scripts/check-docs.py`. Reviewers must block approval when code behavior diverges from `docs/spec/`.

## Running-app verification

`--smoke-test` must exercise features in the running, sandboxed app with its real layout
(never by forcing view frames). Milestones must deliver something usable end to end on
real files.

## Concurrency, UI and performance

- **Concurrency (Swift 6 strict, [docs/spec/README.md](docs/spec/README.md#system-constraints)):** all AppKit and view state is `@MainActor`.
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
- **Performance:** Respect the 4 GB and 100k-row constraints ([docs/spec/README.md](docs/spec/README.md#system-constraints)): O(1) file open,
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
  - CI runs on **macOS 27** (Xcode 27) and must pass. The CodeQL workflow builds the app on
    macOS 26, and local builds support Xcode 16 or later. The deployment target stays
    macOS 15 (D2), so guard newer APIs with availability checks, and wrap APIs that need a
    newer SDK in `#if compiler(>=...)` as well. In tests, don't capture `Atomic` or other
    non-copyable locals in `Task` / task-group closures (share a `Sendable` class instead):
    Xcode 16 and 26 reject it.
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
reduced checks for changed modules, including Thread Sanitizer, with the commands and
timeouts in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#verifying-in-a-sandboxed-worker).
Leave unfiltered tests, Xcode builds and smoke tests to the unsandboxed coordinator.
Report service-denied test failures instead of working around them.
