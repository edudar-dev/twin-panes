---
name: verify
description: Run Twin Panes verification with concise output and retained failure logs.
---
Read AGENTS.md's Verifying section first; it is the single source of requirements.
Do not edit source, commit, push, or change agent settings during verification.

Follow AGENTS.md's selection and baseline rules: `--tests REGEX` before implementing,
`--affected BASE` afterward, and `--full` before push. For concurrency changes also
use `--tests-tsan REGEX`. No arguments means full verification. Reduced modes report
selective success, never full verification. Unmapped changes fall back to full.
Each step has a hard 300-second timeout (override with the positive integer
`VERIFY_STEP_TIMEOUT_SECONDS`); timed-out process groups are killed, with status
124 and a diagnostic tail. Lint fails fast. After ordinary package and tooling
tests, Thread Sanitizer, Intel build and app build run concurrently; every branch
is reaped before smoke can run. Use a tool timeout sufficient for the suite.
For long checks, request a 30,000 ms blocking wait with `exec_command` and a
60,000 ms wait with an empty `write_stdin`, or the tool's maximum if lower.
A wait ending is not a check timeout: retain the active
session and wait again until it finishes. Avoid short polling and routine log
tails while the check is running. Do not launch a duplicate run.
The wrapper saves separate logs under the gitignored `build/verification/` folder,
prints a PASS line per check, and stops with a failure tail and log path on error.
Read additional relevant log lines only when that tail cannot explain the failure.

Each worktree reuses build and module caches under `build/verification/cache`.
A worktree lock serializes verification sessions sharing those caches. Separate
worktrees can build concurrently. Logs and temporary directories remain unique.
Real-app smoke runs queue behind one per-user lock, including across worktrees.
Perl (with its core Fcntl module) is required for that automatically released lock.
Use separate worktrees when tasks change source concurrently: build isolation
cannot make a shared, changing checkout into a stable verification snapshot.
These separate builds use more disk and may increase CPU and memory contention.
Keep each run directory until its results are reviewed; remove it when no longer needed.

A sandboxed worker must follow AGENTS.md's reduced workflow instead, including
explicit test-target filters, local caches, disabled SwiftPM sandbox and a tool
timeout for each command. Save logs and validate every Swift Testing run with
`scripts/check-test-runs.sh`. Never report reduced checks as full verification.

Report the checks actually completed and any skipped or blocked checks, briefly.
A successful wrapper run verifies this host only; CI covers macOS 15, 26 and 27.
Reuse successful results only under AGENTS.md's unchanged-change rule. Docs-only
changes need no suite. No automatic Stop hooks: they would rerun expensive checks
and defeat that reuse rule.
