import AppKit

extension NSWindow.Level {
    /// The level of test windows that get ordered in: one below normal, so they and the
    /// sheets and popovers they host (which take their parent's level) stay under the app
    /// in use during `swift test` (docs/reviews/SmokeFocus.md, finding 3). Matches the
    /// app's `AppDelegate.isolatedWindowLevel`, which tests can't import.
    static let belowOtherApps = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
}
