import AppKit

// No storyboard or nib: the app builds its menu and windows in code. The subclass is
// created first, so `NSApp` is a `TwinPanesApplication` before anything touches it.
guard let application = TwinPanesApplication.shared as? TwinPanesApplication else {
    preconditionFailure("NSApp was created before TwinPanesApplication.shared")
}
application.refusesActivation = AppDelegate.isIsolatedRun
let delegate = AppDelegate()
application.delegate = delegate
application.run()
