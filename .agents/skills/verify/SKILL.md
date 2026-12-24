---
name: verify
description: Run Twin Panes verification with concise output and retained failure logs. Use for baselines, for checking code or verification-script changes before a commit or push, and for full verification. Skip it for documentation-only changes.
---
Read shared Verifying principles and [AGENTS.md](../../../AGENTS.md#verifying) first.
Do not edit source, commit, push, or change agent settings during verification.

Use the commands and runner details in
[DEVELOPMENT.md](../../../docs/DEVELOPMENT.md#quiet-local-verification), including the
[reduced workflow](../../../docs/DEVELOPMENT.md#verifying-in-a-sandboxed-worker) when
applicable. Use a tool timeout sufficient for the suite.

For long checks, wait as long as your tools allow, or run the check in the background
where supported. A wait ending is not a check timeout: wait on the same run until it
finishes. Avoid short polling, routine log tails and duplicate runs. Read additional log
lines only when the failure tail cannot explain the failure. Keep each run directory until
its results are reviewed; remove it when no longer needed.

No automatic Stop hooks: they would rerun expensive checks and defeat result reuse.
