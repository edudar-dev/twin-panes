import AppKit

/// Opens and reuses the native Settings window (`Settings…`, `⌘,`).
extension AppDelegate {
    @objc func showSettings(_ sender: Any?) {
        let controller =
            settingsWindow
            ?? SettingsWindowController(
                editorPreferences: editorPreferences,
                hexViewPreferences: hexViewPreferences,
                keyBindingPreferences: keyBindingPreferences)
        settingsWindow = controller
        if Self.isIsolatedRun { controller.window?.level = Self.isolatedWindowLevel }
        controller.showWindow(sender)
        controller.window?.makeKeyAndOrderFront(sender)
        if !Self.isIsolatedRun { NSApp.activate() }
    }
}
