# macOS 15 CI: deterministic popover linger test

_Status: verified; committing under the existing CI-fix batch authorization. Not pushed._

## Finding and fix sequence

**P2: real timer races with observation of a completed operation.**
`OperationsPopoverTests.swift:192` in CI run
[46212047945](https://github.com/edudar/twin-panes/actions/runs/46212047945)
asserted auto-hide was still scheduled after awaiting `operation.finished()`.
The real 30 ms timer had already completed; this is a valid product state, not a failure
to schedule. That run's only macOS 15 failure was this expectation.

One logical fix: inject the cancellable sleep through an internal popover initializer,
reusing `AutoHide.Sleep` and the existing held-sleep test double. Keep the public
initializer's real sleep and three-second default unchanged. The integration test holds
the linger until it has checked scheduling and zero hides, then releases it and checks
the requested duration, exactly one hide, and cleared scheduling state. This removes the
wall-clock race without increasing timeouts or removing assertions.

The injection interface was stubbed first; the updated regression failed against that
stub before implementation. No new public API, dependency or user-visible behavior.

## Verification

All required checks passed after the final code edit: full recursive lint, parallel
package tests, CoverageReport tests, TSan, x86_64 package build, arm64 app build and
sandboxed smoke (`SMOKE OK`). All Swift Testing process-completion checks passed.
Logs: `build/review-m7b/ci15-popover-*.log`. Diff review and `git diff --check` passed.
No Config/project changes; a new signed-entitlements check was not required.

Local machine is macOS 27; macOS 15 CI validation requires a future run of the updated
commit. No push was made. The production timer and public API are unchanged.
