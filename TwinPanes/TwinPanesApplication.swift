import AppKit

/// The app's `NSApplication`. In isolated runs (smoke test, benchmarks, relaunch
/// children) it refuses to become the active app: AppKit asks to activate when it begins
/// an alert sheet, and the system grants that while the terminal that launched the run is
/// frontmost, taking focus from the developer (D47, docs/spec/workspace.md#state-restoration-vs-crash-recovery).
final class TwinPanesApplication: NSApplication {
    /// When true, `activate()` and `activate(ignoringOtherApps:)` do nothing. Set once at
    /// launch, before the run loop starts.
    var refusesActivation = false

    override func activate() {
        guard !refusesActivation else { return }
        super.activate()
    }

    override func activate(ignoringOtherApps flag: Bool) {
        guard !refusesActivation else { return }
        super.activate(ignoringOtherApps: flag)
    }
}
