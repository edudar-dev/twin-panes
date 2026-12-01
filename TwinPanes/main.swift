import AppKit

// No storyboard or nib: the app builds its menu and windows in code. The subclass is
// created first, so `NSApp` is a `TwinPanesApplication` before anything touches it.
guard let application = TwinPanesApplication.shared as? TwinPanesApplication else {
    preconditionFailure("NSApp was created before TwinPanesApplication.shared")
}
application.refusesActivation = AppDelegate.isIsolatedRun
if AppDelegate.isIsolatedRun {
    // Set before `run()`: in `applicationWillFinishLaunching` a relaunch child already
    // showed the regular policy, and a Dock tile, for tens of milliseconds
    // (docs/reviews/SmokeFocus.md, finding 4). Smoke and bench runs need no Dock tile.
    application.setActivationPolicy(.accessory)
}
let delegate = AppDelegate()
application.delegate = delegate
application.run()
