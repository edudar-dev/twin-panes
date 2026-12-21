import AppKit
import EditorKit
import HexViewKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    /// Exercises the native Settings window in the running sandboxed app: font, bytes per row,
    /// colors, editable-text size threshold, live application without discarding open files,
    /// edits or undo history, persistence in isolated `UserDefaults`, and Restore Defaults.
    func settingsPreferencesFlow(
        _ check: (Bool, String) -> Void, in controller: MainWindowController
    ) async {
        guard let mainWindow = controller.window else {
            check(false, "main window exists for settings check")
            return
        }
        let chain = FocusChain.scopes(in: mainWindow)
        check(
            app.registry.candidates(for: KeyChord(",", .command), chain: chain).first?.id
                == .settings,
            "⌘, resolves to app.settings in command registry")

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-settings-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let smallURL = dir.appendingPathComponent("settings-note.txt")
        try? Data("alpha beta\n".utf8).write(to: smallURL)
        let mediumLine = String(repeating: "x", count: 63) + "\n"
        let mediumURL = dir.appendingPathComponent("settings-medium.txt")
        try? Data(String(repeating: mediumLine, count: 24 * 1024).utf8).write(to: mediumURL)

        let editor = app.openFile(smallURL, in: controller, slot: .rightPanel)
        defer {
            if let editor {
                editor.willClose()
                controller.layout.remove(editor.id)
            }
            app.editorPreferences.resetToDefaults()
            app.hexViewPreferences.options = HexViewOptions()
            app.settingsWindow?.window?.close()
        }
        guard let editor else {
            check(false, "opened temp text file for settings check")
            return
        }
        await editor.finishTextLoad()
        guard let textView = editor.textView else {
            check(false, "settings check text file loaded in editable Text mode")
            return
        }
        textView.setSelectedRange(NSRange(location: 0, length: 5))
        textView.insertText("gamma", replacementRange: NSRange(location: 0, length: 5))
        check(
            editor.isDirty && editor.canUndo && textView.string == "gamma beta\n",
            "temp editor has unsaved edit and undo history before changing settings")

        app.showSettings(nil)
        guard let settingsController = app.settingsWindow,
            let settingsWindow = settingsController.window
        else {
            check(false, "Settings window opened")
            return
        }
        check(
            settingsWindow.isVisible && settingsWindow.title == "Settings"
                && settingsWindow.level == AppDelegate.isolatedWindowLevel,
            "Settings window is visible at isolated level")
        check(
            settingsController.fontSizeField.stringValue == "13"
                && settingsController.editableLimitField.stringValue == "16"
                && !settingsController.restoreDefaultsButton.isEnabled,
            "Settings window opens with default values")

        // Font size change via stepper applies live without discarding edits or undo.
        settingsController.fontSizeStepper.doubleValue = 16
        settingsController.fontSizeStepper.sendAction(
            settingsController.fontSizeStepper.action, to: settingsController.fontSizeStepper.target
        )
        let appliedFont =
            textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        check(
            app.editorPreferences.settings.fontSize == 16
                && editor.hexView.font.pointSize == 16
                && appliedFont?.pointSize == 16
                && editor.isDirty && editor.canUndo && textView.string == "gamma beta\n",
            "Settings font size change applies live across Hex and Text preserving edits and undo")

        // Bytes per row change via pop-up syncs live with HexViewPreferences and open hex view.
        if let index32 = settingsController.bytesPerRowPopUp.itemArray.firstIndex(where: {
            ($0.representedObject as? Int) == 32
        }) {
            settingsController.bytesPerRowPopUp.selectItem(at: index32)
            settingsController.bytesPerRowPopUp.sendAction(
                settingsController.bytesPerRowPopUp.action,
                to: settingsController.bytesPerRowPopUp.target)
        }
        check(
            app.hexViewPreferences.options.bytesPerRow == .fixed(32)
                && editor.hexView.options.bytesPerRow == .fixed(32),
            "Settings bytes per row updates HexViewPreferences and open editor live")

        // Custom color override applies live and enables its Default reset button.
        if let bgWell = settingsController.colorWells[.background] {
            bgWell.color = NSColor(srgbRed: 0.96, green: 0.95, blue: 0.90, alpha: 1)
            bgWell.sendAction(bgWell.action, to: bgWell.target)
        }
        check(
            app.editorPreferences.settings.colors.background != nil
                && settingsController.colorResetButtons[.background]?.isEnabled == true
                && EditorAppearance.rgbColor(from: textView.backgroundColor)
                    == app.editorPreferences.settings.colors.background,
            "Settings color override applies live to open editor and enables reset button")

        // Lower editable-text limit to 1 MiB: open dirty tab stays editable; 1.5 MiB file opens read-only.
        settingsController.editableLimitStepper.integerValue = 1
        settingsController.editableLimitStepper.sendAction(
            settingsController.editableLimitStepper.action,
            to: settingsController.editableLimitStepper.target)
        check(
            app.editorPreferences.settings.editableTextLimitMiB == 1
                && editor.isDirty && editor.canUndo && textView.string == "gamma beta\n",
            "Lowering editable-text limit preserves open dirty tab")

        let mediumEditor = app.openFile(mediumURL, in: controller, slot: .rightPanel)
        defer {
            if let mediumEditor {
                mediumEditor.willClose()
                controller.layout.remove(mediumEditor.id)
            }
        }
        await mediumEditor?.finishTextLoad()
        let mediumLabels = settingsTextFields(in: mediumEditor?.viewController.view).map(
            \.stringValue)
        check(
            mediumEditor?.mode == .text && mediumEditor?.textView == nil
                && mediumLabels.contains { $0.contains("1 MiB") },
            "1.5 MiB text file routes to read-only viewer when editable limit is 1 MiB")

        // Verify persistence in isolated UserDefaults.
        let reloadedEditorPrefs = EditorPreferences(defaults: app.preferences)
        let reloadedHexPrefs = HexViewPreferences(defaults: app.preferences)
        check(
            reloadedEditorPrefs.settings == app.editorPreferences.settings
                && reloadedHexPrefs.options.bytesPerRow == .fixed(32),
            "Settings persist cleanly to isolated UserDefaults")

        // Restore Defaults resets all preferences without losing the open tab's edits or undo.
        settingsController.restoreDefaultsButton.performClick(nil)
        check(
            app.editorPreferences.settings == .default
                && app.hexViewPreferences.options.bytesPerRow == .fixed(16)
                && editor.hexView.font.pointSize == CGFloat(EditorSettings.defaultFontSize)
                && editor.isDirty && editor.canUndo,
            "Restore Defaults resets preferences live without discarding open edits or undo")
    }

    private func settingsTextFields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        let own = (view as? NSTextField).map { [$0] } ?? []
        return own + view.subviews.flatMap { settingsTextFields(in: $0) }
    }
}
