# M7b implementation and test review

_Status: fixes 1–7 and 9–12 complete; issue 8 moves to the full-content viewer redesign
requested by the maintainer. CI corrections are committed; nothing has been pushed._

Review of structured QuickView (D61), its M7 integration, and tests against
[the milestone plan](../plans/M7b.md) and [PLAN.md](../PLAN.md).
Findings below record the reviewed source locations; line numbers may move during fixes.

## Findings and commit sequence

Work top to bottom, one independently verified logical change per commit. Stop after
each fix for maintainer review under AGENTS.md; do not commit without authorization.

1. **P1: TOML lexer can block all structured previews.**
   `TOMLTokenizer.swift:63`: unhandled C0 controls satisfy `isDelim` without advancing
   the cursor, repeatedly emitting empty tokens. A form feed after a value reproduced
   the hang (the probe was killed after 15 seconds). The serial preview queue then
   cannot load subsequent files. Fix cursor progress for unexpected controls and test
   every affected control with exact token ranges for subsequent content.
2. **P1: formatted JSON has no output budget.**
   `JSONFormatter.swift:229`: indentation expanded a valid 20,999-byte document at
   depth 500 to 10,530,998 bytes. The 2 MiB input cap does not bound output allocations
   or subsequent main-thread rendering. Cap output and token counts while formatting;
   fall back to raw text with a notice. Test deep and wide inputs under the input cap.
3. **P1: concurrent QuickView stores overwrite remembered overrides.**
   `PreviewFormatOverrides.swift:45`: each tab caches a dictionary and writes it back
   wholesale. Two live stores reproduced stale reads and loss of another extension's
   setting. Share an app-owned store or refresh and merge persisted values on mutation.
   Test simultaneously existing stores/tabs, including reset and unrelated writes.
4. **P2: generation cancellation discards results but still executes queued work.**
   `StructuredTextViewController.swift:63`: superseded and closed viewers still read,
   parse, and retain scopes on the shared serial queue. Check generation before work
   starts, following the hex viewer. Use a blocked injected loader to verify ordering,
   cancellation, and scope release without timing sleeps.
5. **P2: truncated UTF-16 can fall back to garbled Latin-1.**
   `StructuredDocument.swift:129`: even byte counts can end in an incomplete surrogate
   pair. A split emoji reproduced invalid decoded text. Trim trailing high surrogates
   and test both byte orders at odd-byte and surrogate boundaries.
6. **P2: valid UTF-16 XML is reported as invalid.**
   `XMLFormatter.swift:29`: UTF-8 re-encoding retains the UTF-16 XML declaration.
   A valid UTF-16 fixture reproduced the raw fallback and invalid-XML notice. Parse
   original bytes or normalize encoding consistently; test declared encodings.
7. **P2: CRLF prefixes retain partial lines.**
   `StructuredDocument.swift:145`: Swift treats CRLF as one character, so searching
   for the LF character misses it. The probe returned a partial second line. Handle
   LF, CRLF, and CR, with exact prefix tests.
8. **P2: structured rendering performance is insufficiently exercised.**
   `SmokeTest+Preview.swift:678`: sweep fixtures contain four bytes each. Its completion
   condition checks URL/metadata rather than structured rendering. Keep navigation
   coverage and add representative near-limit structured files with load completion
   inside the calibrated stall gate.
9. **P2: structured viewer lifecycle coverage is incomplete.**
   Add deterministic stale-result ordering, cancellation, read-error presentation,
   scope-release, and appearance-change tests (recolor without another read).
10. **P2: YAML/TOML assertions allow extra or overlapping tokens.**
    `YAMLAndTOMLTokenizerTests.swift:13`: membership checks mostly assert expected pairs
    occur somewhere. Add smaller behavior cases with exact ranges and kinds, including
    malformed lexical boundaries. Preserve loader integration coverage.
11. **P3: raw formatter branches are only used by tests.**
    `JSONFormatterTests.swift:80` and `DelimitedFormatterTests.swift:99` directly test
    raw-mode branches that production bypasses. Remove unused branches and their
    direct assertions; preserve public loader-level raw-mode tests.
12. **P3: external-entity test contains a redundant environment-dependent case.**
    `XMLFormatterTests.swift:95`: remove the `/etc/hosts` portion; retain the controlled
    temporary-file sentinel case. The suite has little outright bloat otherwise.

## Verification

Original read-only review: unrestricted focused M7b tests passed (31 Core tests and
16 BrowserKit tests); `scripts/check-test-runs.sh` confirmed both processes finished.
The restricted attempt encountered sandbox service denials and aborted. Standalone
probes reproduced issues 1, 2, 3, 5, 6, and 7; issue 4 follows from queue/generation code.
Full-suite, TSan, cross-architecture and app smoke checks were not run in that review.

Fix 1: existing interfaces retained. Unexpected C0 controls outside strings are skipped
as uncolored characters, preserving source text and allowing later tokens to be colored.
Before the fix, a bounded standalone reproduction of the existing lexer timed out after
2 seconds and was killed. The new parameterized regression test passed all 29 cases in
both the ordinary package run and TSan run. No new interfaces were needed.

Required checks run for fix 1 (logs in the gitignored `build/review-m7b/` folder):

- `swift format lint --strict --recursive TwinPanesKit TwinPanes Tools/CoverageReport`:
  failed on four formatting diagnostics in the separate panel-layout work. Lint on the
  two changed Swift files passed; `git diff --check` passed.
- `swift test --parallel --package-path TwinPanesKit`: failed. WorkspaceKit and
  BrowserKit processes aborted with a constraint/common-ancestor exception;
  `FolderWatcherTests.createDeleteAndRenameAreReported` failed. The completion checker
  reported only four of six test runs finished. The lexer regression passed.
- `swift test --package-path Tools/CoverageReport`: passed; completion checker passed.
- `swift test --sanitize=thread --package-path TwinPanesKit`: failed. Three WorkspaceKit
  layout tests and the same FolderWatcher test failed. All six process summaries were
  present; completion checker passed. The lexer regression passed.
- `swift build --package-path TwinPanesKit --triple x86_64-apple-macosx15.0`: passed.
- `xcodebuild -project TwinPanes.xcodeproj -scheme TwinPanes -destination
  'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build`: passed.
- Built app executable with `--smoke-test`: failed two QuickView divider-drag checks
  (35% and 65% left width); printed `SMOKE FAIL: 2 check(s)`, not `SMOKE OK`.

Other working-tree files continued changing during verification. These results describe
that combined tree at execution time, not a verified final version of the parallel work.
No Config or project changes belong to this fix; the entitlements check was not needed.

Existing unrelated working-tree changes cover panel layout, smoke tests, tests and docs;
these are preserved and are not part of fix 1.

Before committing fix 1, repeated all required checks after the parallel changes landed.
Lint, parallel package tests, CoverageReport tests, x86_64 build, app build, and smoke
(`SMOKE OK`) passed. All test-process summaries were present. TSan failed only
`FolderWatcherTests.createDeleteAndRenameAreReported`; the lexer regression passed.
The maintainer authorized committing and proceeding after the earlier failure report.

## Fix 2: bounded JSON formatting

Use a 2 Mi UTF-16-unit output budget (4 MiB of UTF-16 payload) and a 128 Ki token
budget, checked while lexing/emitting. No additional public interface is needed.
If indentation or literal output exceeds the budget, return original text with bounded
best-effort coloring and a formatting-limit notice. Token overflow returns original
uncolored text with the same notice. Raw and malformed/truncated behavior otherwise stays
as before. Deep and wide regression tests failed before implementation; boundary tests
cover string delimiters at exactly the output budget and one unit beyond.

The review's 20,999-byte/depth-500 fixture previously generated 10,530,998 output bytes;
after this change it returns the original 20,999 bytes and a limit notice.
Verification (`build/review-m7b/fix2-*.log`): full lint, parallel package tests,
CoverageReport tests, x86_64 build, app build and smoke (`SMOKE OK`) passed.
The test-run completion checker passed for all ordinary, CoverageReport and TSan runs.
TSan failed only the existing `FolderWatcherTests.createDeleteAndRenameAreReported`
test; all JSON regression cases passed. No Config/project changes; entitlements checking
was not required. Diff review and `git diff --check` passed.

The requested named-constants rule was committed separately in `AGENTS.md` (`4a4399c`).
The maintainer approved committing fix 2 and proceeding to issue 3.

## Fix 3: current format override preferences

Remove the store's private cached dictionary. Lookups read the current injected
`UserDefaults`; set/remove take a fresh dictionary and change only the requested
extension. These operations remain serialized on the main actor within the app. There
is no new interface and no preference observation: other existing tabs apply changes
on their next classification, preserving the current mode until then.

Five focused store regressions cover stale reads, unrelated writes, removing a newly
added extension, preserving unrelated entries on removal, and avoiding resurrection of
removed entries. A BrowserKit regression covers two existing tabs remembering and
resetting an override. All failed before the implementation.

Verification (`build/review-m7b/fix3-*.log`): all required checks passed: full lint,
parallel package tests, CoverageReport tests, TSan, x86_64 build, app build and sandboxed
smoke (`SMOKE OK`). All test-process completion checks passed. Diff review and
`git diff --check` passed. No Config/project changes; entitlements checking was not
required. The earlier intermittent FolderWatcher failure did not recur in this run.
No new dependencies or interfaces. The maintainer approved committing fix 3.

## Fix 4: skip superseded structured loads

Use a lock-protected generation, checked before a queued read/parse starts, after it
finishes, and before its result reaches the view. Keep the production serial queue
shared and bounded. A small internal initializer injects a serial queue and synchronous
loader for deterministic tests; the default initializer still uses the bounded loader.
Queued blocks hold scopes until they are skipped; a running read retains its scope
until completion. This does not attempt to interrupt synchronous file reads or parsers.

Tests gate the queue using continuations and semaphores, without sleeps. They cover
superseded queued work, clearing the viewer, deallocated viewers, and a superseded
running load that retains then releases its scope without publishing a stale result.
The interface stub failed first; with the injection seam and original behavior, three
cancellation regressions failed while the existing stale-result behavior passed.
The lifecycle portions of issue 9 covered here are queued cancellation, stale-result
ordering and scope release; error presentation and appearance tests remain pending.
Verification (`build/review-m7b/fix4-*.log`): full lint, parallel package tests,
CoverageReport tests, x86_64 build, app build and sandboxed smoke (`SMOKE OK`) passed.
All test-process completion checks passed. All four new tests passed ordinarily and
under TSan. The full TSan run failed only the existing intermittent
`FolderWatcherTests.createDeleteAndRenameAreReported` test. Diff review and
`git diff --check` passed. No Config/project changes; entitlements checking was not
required. Tests keep weak probes as `weak var` for older Swift compatibility; the local
compiler suggests the newer `weak let` spelling.
The maintainer approved committing fix 4 and proceeding to issue 5.

## Fix 5: complete UTF-16 scalars at prefix boundaries

After aligning a BOM-marked UTF-16 prefix to whole code units, inspect its final unit
using the BOM's byte order. Remove a trailing high surrogate so prefix truncation never
forces valid UTF-16 into Latin-1 fallback. Complete surrogate pairs remain intact;
read limits and subsequent line-boundary trimming are unchanged.

The public loader regression tests both byte orders at ten prefix lengths, including
BOM-only, partial ASCII, partial high/low surrogates, complete emoji, and the first byte
of the following character. It failed at the two split-pair boundaries in both byte
orders before implementation. No new interface was needed.
All required checks ran (`build/review-m7b/fix5-*.log`). Lint, ordinary and CoverageReport
tests, x86_64 build, app build and smoke (`SMOKE OK`) passed. Completion checks passed.
TSan passed the UTF-16 regression but failed the previously reported intermittent
FolderWatcher test. The maintainer authorized continuing and committing each fix.

## CI: sidebar full-height smoke measurement

Run 46191587654 failed only macOS 26's sidebar-bottom smoke assertion. The sidebar
content is inset inside a full-height system split-item wrapper on that OS, as the
existing sidebar-width smoke check already documents. Measure the arranged pane's
bottom edge rather than its inset content. This keeps the full-height assertion and
uses real layout without changing app behavior. Full lint, ordinary/CoverageReport
tests, both builds and smoke passed; TSan failed only the existing FolderWatcher test.
All test-run completion checks passed. macOS 26 rerun requires a future push by the
maintainer; no push was made.

## Fix 6: declared XML encodings

Parse original bytes instead of UTF-8 re-encoded text with an unchanged declaration.
Serialize the parsed document as UTF-8 explicitly. Both UTF-16 byte-order regressions
failed before implementation and check successful formatting and preserved Unicode.
External-entity loading remains disabled. All required checks passed, including TSan
and smoke (`SMOKE OK`); completion checks passed (`fix6-*.log`).

## Fix 7: complete newline characters

Trim at the last newline character, including CRLF grapheme clusters and CR. Public
loader tests failed for CRLF and CR before implementation; LF was already correct.
Read and decode limits stay unchanged. Full lint, ordinary/CoverageReport tests, both
builds and smoke passed. TSan passed this regression and failed only the existing
FolderWatcher test; all process summaries were present (`fix7-*.log`).

## CI: independent filesystem-event scenarios

The combined create/rename/delete test repeatedly lost the rename notification under
TSan (locally and in CI), after first awaiting the newly-created file's notification.
FSEvents coalesces activity; testing three sequential phases of the same new inode made
this an ordering assumption rather than three independent behavior checks. Separate
creation, rename and deletion into fresh watched-folder scenarios, retaining each
notification assertion and the bounded failure deadline. All required checks passed,
including full TSan and smoke (`ci-watcher-*.log`); all process summaries were present.

## CI: navigation cleanup after large deletions

The earlier macOS 26 smoke run recorded 176.6 ms of navigation CPU time while deleting
100k shown files (240.8 ms in the full gap, over its calibrated 170 ms limit). Navigation
already defers the old listing's destruction, but cleared pending event/read collections
on the main actor. Retain these collections in the existing `Garbage` holder and empty
it on the utility queue after reset. The existing real-file 100k deletion stall gate is
the regression check; no threshold is changed. All required checks passed, including
TSan and smoke (`ci-navigation-*.log`). The local deletion check used 39.8 ms CPU
(previous local run: 33.7 ms); both are below the gate, so local runs do not establish
a speedup. The change removes the identified synchronous destruction path; a macOS 26
CI run is still needed to confirm that platform's reported stall is gone.

## CI: stale structured content and readiness

The older macOS 15 run checked a truncation notice with zero displayed bytes. A blocked
loader test reproduced stale text and notice remaining visible after retargeting.
Clear both at load start; the smoke check now waits for nonempty text and the actual
truncation notice, rather than accepting any notice as readiness. The deterministic
regression failed both assertions before implementation. All required checks passed,
including full TSan and smoke (`ci-loading-*.log`); completion checks passed.

## Fix 9: error and appearance coverage

The cancellation, ordering and scope tests landed with fix 4. Add independent tests for
read failures (underlying error visible, text empty) and actual appearance-dependent
syntax colors with unchanged text and no additional loader calls. No production change
is needed. Issue 8's failing performance patch is preserved separately while the
maintainer decides whether to change its full-display contract. All required checks
passed, including full TSan and smoke; completion checks passed (`fix9-*.log`).

## Fix 10: exact tokenizer assertions

Add small pure YAML and TOML cases that compare the entire token sequence, kinds and
UTF-16 ranges, including a quoted emoji key and trailing comment. Extra, overlapping,
misordered or misplaced tokens now fail these cases. Keep broad syntax samples and
loader/raw-mode integration tests for their separate coverage. All required checks
passed, including full TSan and smoke; completion checks passed (`fix10-*.log`).

## Fix 11: remove unreachable raw formatter branches

Remove the private JSON/CSV formatter `pretty` flags and their test-only raw branches.
Keep raw-mode behavior tested through the public loader; preserve TSV delimiter routing
and empty input coverage as separate behaviors. No user-visible change. All required
checks passed, including full TSan and smoke; completion checks passed (`fix11-*.log`). The maintainer chose to retain full display and plan a larger viewer redesign
for issue 8 rather than reduce the display budget.

## Fix 12: controlled external-entity regression

Remove the redundant `/etc/hosts` fixture and its environment-dependent content
assumptions. Keep the temporary-file secret sentinel case: the entity target is readable
in the test process, so expansion would expose the sentinel and fail the assertion.
No production change. All required checks passed, including full TSan and smoke;
completion checks passed (`fix12-*.log`).

## Disposition of issue 8 and final verification

The new real-file rendering gate exposed a P1 stall: 4,522 ms main-thread CPU for
near-limit JSON and 451 ms for token-rich JSON. TextKit 2 and noncontiguous-layout/
wrapping experiments did not meet the calibrated gate. None of those experiments or
the failing gate is committed to the shipping code. The reproduction patch remains
in the gitignored verification folder.

The maintainer explicitly chose full display and a larger viewer plan rather than a
smaller display limit. [M7b-rendering.md](../plans/M7b-rendering.md) records the evidence,
behavior, design, commit sequence and verification. Issue 8 is planned, not fixed; the
native near-limit layout stall remains until that redesign is implemented.

Fixes 1–7 and 9–12 are committed. CI corrections cover the macOS 26 sidebar wrapper,
independent FSEvents scenarios, background navigation cleanup, and structured-preview
readiness. Final code verification (`fix12-*.log`) passed full lint, parallel package
tests, CoverageReport tests, TSan, x86_64 build, app build and sandboxed smoke
(`SMOKE OK`). All process completion checks passed. No Config/project changes were
made, so a new entitlements check was not required. The final plan changes are docs-only.

Local verification uses macOS 27. The macOS 15/26 CI jobs have not been rerun against
these unpushed commits. The sidebar fix follows the existing system-wrapper measurement;
the navigation cleanup removes synchronous destruction but local timing did not show a
speedup. A future CI run is needed to confirm those platform-specific outcomes.
No push was made.
