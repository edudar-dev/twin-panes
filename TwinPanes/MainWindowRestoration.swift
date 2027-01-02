import AppKit
import WorkspaceKit

/// Brings main windows back after a relaunch through AppKit restoration
/// (D23, D47, docs/spec/workspace.md#state-restoration-vs-crash-recovery). AppKit decides whether to restore at all, from the system's
/// "Close windows when quitting an app" setting, and calls this class for each saved
/// window before `applicationDidFinishLaunching`.
final class MainWindowRestoration: NSObject, NSWindowRestoration {
    static func restoreWindow(
        withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder,
        completionHandler: @escaping (NSWindow?, (any Error)?) -> Void
    ) {
        MainActor.assumeIsolated {
            guard let app = NSApp.delegate as? AppDelegate else {
                return completionHandler(nil, CocoaError(.featureUnsupported))
            }
            do {
                let saved = try WindowState(restorableStateFrom: state)
                let window = app.openMainWindow(restoring: saved, show: false).window
                // Older builds used one identifier for every window. Keep the new
                // identifier for those windows so they can be saved independently.
                if identifier.rawValue != "mainWindow" { window?.identifier = identifier }
                completionHandler(window, nil)
            } catch {
                // AppKit leaves the window out; with none restored, the app opens a new
                // one as on a first launch.
                completionHandler(nil, error)
            }
        }
    }
}
