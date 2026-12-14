import AppKit

extension NSWindow.Level {
    /// The level of test windows that get ordered in: one below normal, so they and the
    /// sheets and popovers they host (which take their parent's level) stay under the app
    /// in use during `swift test` (D47, docs/spec/workspace.md#state-restoration-vs-crash-recovery). Matches the
    /// app's `AppDelegate.isolatedWindowLevel`, which tests can't import.
    static let belowOtherApps = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
}
