# Smoke and unit test runs taking focus

_Status: all four fixes committed 2026-11-30 (95e58cc, d95bea9, 441a90f, 89c98d9);
the watcher before/after measurements are still to be run and recorded here._

Smoke runs (`--smoke-test`, `--bench`, `--smoke-child`) and SwiftPM unit tests interrupt
work on the same Mac: windows animate in above the app in use, and the smoke app
becomes the active app and takes keyboard focus. Commit 4b236b5 switched isolated runs
to the accessory activation policy. That hides the Dock tile but, as measured below,
does not stop either effect. This review records what was measured, the causes, and the
commit sequence that fixes them.

## How it was measured

- A watcher process logged, every 20 ms: app activations
  (`NSWorkspace.didActivateApplicationNotification`), each Twin Panes process and its
  activation policy, and the owner of the frontmost normal-layer window
  (`CGWindowListCopyWindowInfo`). Two full smoke runs were timestamped on the same clock
  as the smoke output, so each event maps to a smoke step.
- Standalone AppKit programs reproduced each cause in isolation and tried mitigations:
  activation policy, window level, `orderBack`, and an `NSApplication` subclass that
  logs and refuses `activate` calls.

## Findings

1. **The smoke app becomes active during alert sheets.** In both runs the smoke process
   was activated twice: during "Return on a package" (`SmokeTest.swift`,
   `packageContents`, which ends in `AppDelegate.presentOpenError` and
   `NSAlert.beginSheetModal`), and during the F5 copy checks (operation and conflict
   sheets). `beginSheetModal` calls `NSApp.requestUserAttention` and
   `NSApp.activate(ignoringOtherApps: false)`. Under cooperative activation the system
   grants that request when the app that launched the process (the terminal or agent
   host running `scripts/verify.sh`) is frontmost, so focus is taken exactly when the
   developer works there; with another app in front the same request was refused. In
   the repro, `.accessory`, `.prohibited` and a below-normal window level were all
   activated. Activation mid-run also changes `NSApp.keyWindow`, which
   `AppDelegate.activeController` and `CommandDispatcher` fall back to. The second
   measured run reported 11 failures (stall gate, insert-mode editing checks) with the
   binary that passed the first; that cause is not confirmed.
2. **Windows of the inactive smoke app open above the app in use.** No activation is
   needed. Each new main window, alert sheet, custom sheet and operations popover
   animates in on top; during the file-operation checks the frontmost window flipped to
   Twin Panes about twice a second for 30 s. Measured in the repro: sheets, alerts and
   popovers take their parent window's level, so a below-normal parent keeps all of
   them below other apps' windows; a new top-level window needs its own level.
3. **Unit tests show sheets on screen.** `swiftpm-testing-helper` windows came to the
   front during the run. Tests such as `ConflictSheetTests` and `OperationSheetsTests`
   begin sheets on a fresh `NSWindow`, and AppKit orders that window in to show the
   sheet.
4. **Relaunch children start with the regular policy.** Two of five `--smoke-child`
   processes were seen with the regular policy for about 60 ms before
   `applicationWillFinishLaunching` switched them to accessory, enough for a Dock tile
   to flicker.

## Commit sequence

Work top to bottom, one verified logical change per commit, stopping for review after
each under AGENTS.md.

- [x] 1. **P1: refuse activation in isolated runs.** Add a `TwinPanesApplication`
   subclass of `NSApplication` in the app target whose `activate()` and
   `activate(ignoringOtherApps:)` do nothing when the run is isolated (the flag passed
   in, not read from `CommandLine` inside the subclass). `main.swift` creates it via
   `TwinPanesApplication.shared` before anything touches `NSApp`;
   `INFOPLIST_KEY_NSPrincipalClass` in `Config/TwinPanes.xcconfig` names it too, so
   CI's entitlements check applies. Normal launches keep `NSApp.activate()` in
   `applicationDidFinishLaunching`. Smoke check: the run observes
   `NSApplication.didBecomeActiveNotification` from launch and fails if the app ever
   became active. Verification: a full smoke run with the watcher while the launching
   terminal or agent host is frontmost, which reproduces the steal today; record
   before and after activation counts here.
- [x] 2. **P2: keep smoke windows below other apps.** In isolated runs give every
   top-level window one level below normal: `openMainWindow` (which relaunch children
   use too) and the stall gate's reference window. Sheets, alerts and popovers follow
   their parent. Smoke check: at the end of the run every visible window of the app
   has a level below `.normal`. Verification: the watcher reports no Twin Panes window
   as frontmost during a full run; the smoke test still passes with its windows
   covered (the first measured run already passed while covered).
- [x] 3. **P2: unit-test windows stay below other apps.** Windows that host sheets or
   are ordered in by tests get the same below-normal level. Start with the sheet tests
   in `BrowserKitTests`; extract a shared helper only if a third target needs it (code
   design rule 5). Verification: the watcher reports no `swiftpm-testing-helper`
   window as frontmost during `swift test --parallel`.
- [x] 4. **P3: no Dock flicker for relaunch children.** Set the accessory policy in
   `main.swift` before `run()` for isolated runs, instead of in
   `applicationWillFinishLaunching`. Verification: the watcher never sees a child with
   the regular policy over several relaunch runs.

## Out of scope

Running tests on a virtual display or in another login session would hide the windows
entirely but needs private API or system setup. The level approach keeps real layout
(AGENTS.md "Prove it in the real app") and leaves the windows visible only where
nothing covers them.

After the fixes, record the isolated-run behaviour in [PLAN.md](../PLAN.md) §7 and the
smoke notes in [DEVELOPMENT.md](../DEVELOPMENT.md).
