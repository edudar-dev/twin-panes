import AppKit

// No storyboard or nib: the app builds its menu and windows in code. The subclass is
// created first, so `NSApp` is a `TwinPanesApplication` before anything touches it.
guard let application = TwinPanesApplication.shared as? TwinPanesApplication else {
    preconditionFailure("NSApp was created before TwinPanesApplication.shared")
}
application.refusesActivation = AppDelegate.isBackgroundRun
if AppDelegate.isBackgroundRun {
    // Set before `run()`: in `applicationWillFinishLaunching` a relaunch child already
    // showed the regular policy, and a Dock tile, for tens of milliseconds
    // (D47, docs/spec/workspace.md#state-restoration-vs-crash-recovery). Smoke and bench runs need no Dock tile.
    application.setActivationPolicy(.accessory)
}
let delegate = AppDelegate()
application.delegate = delegate
application.run()
