import AppKit
import BrowserKit
import EditorKit
import WorkspaceKit

extension SmokeTest {
    /// The browser's file commands answer to ⌃⌘ and their letter, View also to Finder's
    /// ⌘Y, and the menus show those keys (D21, docs/spec/workspace.md#command-registry-and-responder-chain). The file list has
    /// focus.
    func fileCommandShortcuts(_ check: (Bool, String) -> Void, in window: NSWindow) {
        let chain = FocusChain.scopes(in: window)
        let controlCommand: KeyChord.Modifiers = [.control, .command]
        let keys: [(KeyChord, CommandID, String)] = [
            (KeyChord("c", controlCommand), .browserCopyToOtherPanel, "⌃⌘C"),
            (KeyChord("m", controlCommand), .browserMoveToOtherPanel, "⌃⌘M"),
            (KeyChord("v", controlCommand), .browserView, "⌃⌘V"),
            (KeyChord("e", controlCommand), .browserEdit, "⌃⌘E"),
            (KeyChord("r", controlCommand), .browserRename, "⌃⌘R"),
            (KeyChord("y", .command), .browserView, "⌘Y"),
            (.function(4, .shift), .browserNewFile, "⇧F4"),
        ]
        for (chord, command, label) in keys {
            check(
                app.registry.candidates(for: chord, chain: chain).first?.id == command,
                "\(label) in a browser runs \(command)")
        }
        let retired = [KeyChord("c", [.shift, .command]), KeyChord("m", [.shift, .command])]
        check(
            (retired + [KeyChord("r", .command)]).allSatisfy {
                app.registry.candidates(for: $0, chain: chain).isEmpty
            },
            "⇧⌘C, ⇧⌘M and ⌘R are free for Finder's meanings")

        let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        let menuControlCommand: NSEvent.ModifierFlags = [.control, .command]
        func shows(_ action: Selector, _ key: String, _ mask: NSEvent.ModifierFlags) -> Bool {
            let item = items.first { $0.action == action }
            return item?.keyEquivalent == key && item?.keyEquivalentModifierMask == mask
        }
        check(
            shows(
                #selector(FileCommandActions.browserCopyToOtherPanel(_:)), "c", menuControlCommand)
                && shows(#selector(FileCommandActions.browserRename(_:)), "r", menuControlCommand),
            "the File menu shows ⌃⌘C on Copy… and ⌃⌘R on Rename…")
        check(
            shows(#selector(BrowserActions.browserView(_:)), "y", .command)
                && shows(#selector(BrowserActions.browserEdit(_:)), "e", menuControlCommand),
            "the View menu shows ⌘Y on View and ⌃⌘E on Edit")
        check(
            shows(
                #selector(FileCommandActions.browserNewFile(_:)), KeyChord.function(4).key, .shift),
            "the File menu shows ⇧F4 on New File…")
    }

    /// The Go menu takes Finder's keys and opens its places in the active panel.
    /// Applications stands in for the rest, which need grants the smoke test doesn't have.
    func goMenu(
        _ check: (Bool, String) -> Void, browser: BrowserItem, in window: NSWindow
    )
        async
    {
        let chain = FocusChain.scopes(in: window)
        let keys: [(KeyChord, CommandID, String)] = [
            (KeyChord("h", [.command, .shift]), .goHome, "⇧⌘H"),
            (KeyChord("d", [.command, .shift]), .goDesktop, "⇧⌘D"),
            (KeyChord("o", [.command, .shift]), .goDocuments, "⇧⌘O"),
            (KeyChord("l", [.command, .option]), .goDownloads, "⌥⌘L"),
            (KeyChord("a", [.command, .shift]), .goApplications, "⇧⌘A"),
            (KeyChord("u", [.command, .shift]), .goUtilities, "⇧⌘U"),
        ]
        check(
            keys.allSatisfy { app.registry.candidates(for: $0.0, chain: chain).first?.id == $0.1 },
            "Finder's Go keys run the Go menu's places")
        let titles = NSApp.mainMenu?.item(withTitle: "Go")?.submenu?.items.map(\.title) ?? []
        check(
            titles == [
                "Home", "Desktop", "Documents", "Downloads", "Applications", "Utilities", "",
                "Enclosing Folder", "Go to Folder…",
            ],
            "the Go menu lists Finder's places: \(titles)")
        let goToFolder = NSApp.mainMenu?.item(withTitle: "Go")?.submenu?.items.first {
            $0.action == #selector(BrowserActions.browserGoToFolder(_:))
        }
        check(
            goToFolder?.keyEquivalent == "g"
                && goToFolder?.keyEquivalentModifierMask == [.command, .shift],
            "Go › Go to Folder… shows ⇧⌘G")
        let folder = browser.folder
        check(dispatch(KeyChord("a", [.command, .shift]), in: window), "⇧⌘A dispatched")
        await browser.listed()
        check(
            browser.folder.path == "/Applications",
            "⇧⌘A shows Applications in the active panel: \(browser.folder.path)")
        browser.go(to: folder)
        await browser.listed()
    }

    /// Exercises Settings › Shortcuts in the running sandboxed app (#17): command discovery
    /// by readable name and context, conflict detection and explanation before saving,
    /// text-input safety, browser/editor/find-field focus, menu equivalents, F-key bar labels
    /// after reassignment, isolated UserDefaults persistence, and Reset to Defaults.
    func keyBindingSettingsFlow(
        _ check: (Bool, String) -> Void, in controller: MainWindowController
    ) async {
        guard let mainWindow = controller.window else {
            check(false, "main window exists for key-binding settings check")
            return
        }
        let leftBrowser = controller.layout.selectedItem(in: .leftPanel) as? BrowserItem
        let browserScope = BindingScope.item(.browser)
        let editorScope = BindingScope.item(.editor)
        let fileListScope = BindingScope.item(.browser, part: "fileList")

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-keybindings-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sampleURL = dir.appendingPathComponent("shortcuts-sample.txt")
        try? Data("alpha beta alpha\n".utf8).write(to: sampleURL)
        let editor = app.openFile(sampleURL, in: controller, slot: .rightPanel)
        let wasFKeyShown = controller.frameController.isFunctionKeyBarShown
        defer {
            if let editor {
                editor.willClose()
                controller.layout.remove(editor.id)
            }
            app.keyBindingPreferences.resetAllToDefaults()
            controller.frameController.isFunctionKeyBarShown = wasFKeyShown
            app.settingsWindow?.selectTab(.general)
            app.settingsWindow?.window?.close()
            if let table = leftBrowser?.preferredFirstResponder {
                _ = mainWindow.makeFirstResponder(table)
            }
        }
        guard let editor else {
            check(false, "opened temp text file for key-binding check")
            return
        }
        await editor.finishTextLoad()
        guard let textView = editor.textView else {
            check(false, "key-binding check file loaded in editable Text mode")
            return
        }

        // Verify settled §9 default shortcut interactions across browser, editor, and find field.
        if let table = leftBrowser?.preferredFirstResponder {
            _ = mainWindow.makeFirstResponder(table)
        }
        let browserChain = FocusChain.scopes(in: mainWindow)
        check(
            app.registry.candidates(for: .function(3), chain: browserChain).first?.id
                == .browserView
                && app.registry.candidates(for: .tab, chain: browserChain).first?.id
                    == .switchPanel
                && app.registry.candidates(for: KeyChord("l", .command), chain: browserChain)
                    .isEmpty
                && app.registry.candidates(for: KeyChord("f", .command), chain: browserChain)
                    .isEmpty
                && app.registry.candidates(
                    for: KeyChord("f", [.command, .option]), chain: browserChain
                ).isEmpty
                && app.registry.candidates(for: KeyChord("o", .control), chain: browserChain)
                    .isEmpty,
            "§9 defaults in browser: F3=View, Tab=Switch Panel, ⌘L/⌘F/⌥⌘F/⌃O free")

        _ = mainWindow.makeFirstResponder(textView)
        let editorChain = FocusChain.scopes(in: mainWindow)
        check(
            app.registry.candidates(for: .function(3), chain: editorChain).first?.id
                == .editorFindNext
                && app.registry.candidates(for: KeyChord("l", .command), chain: editorChain).first?
                    .id == .goToOffset
                && app.registry.candidates(for: KeyChord("f", .command), chain: editorChain).first?
                    .id == .editorFind
                && app.registry.candidates(
                    for: KeyChord("f", [.command, .option]), chain: editorChain
                ).first?.id == .editorShowReplace
                && app.registry.candidates(for: .tab, chain: editorChain).isEmpty
                && app.registry.candidates(for: KeyChord("o", .control), chain: editorChain).isEmpty,
            "§9 defaults in editor: F3=Find Next, ⌘L=Go to Offset, ⌘F/⌥⌘F=Find/Replace, Tab/⌃O free for text"
        )

        // Open Settings › Shortcuts tab and verify command discovery.
        app.showSettings(nil)
        guard let settingsController = app.settingsWindow else {
            check(false, "Settings window opened for Shortcuts tab")
            return
        }
        settingsController.selectTab(.shortcuts)
        let shortcuts = settingsController.shortcutsController
        check(
            shortcuts.filteredEntries.count >= 50
                && !shortcuts.filteredEntries.contains { $0.commandID.rawValue.hasPrefix("debug.") }
                && shortcuts.filteredEntries.contains {
                    $0.commandID == .browserCopyToOtherPanel && $0.scope == browserScope
                }
                && shortcuts.filteredEntries.contains {
                    $0.commandID == .switchPanel && $0.scope == fileListScope
                }
                && shortcuts.filteredEntries.contains {
                    $0.commandID == .browserNewFile && $0.scope == browserScope
                        && $0.chords == [.function(4, .shift)]
                },
            "Settings › Shortcuts lists configurable commands with readable contexts")

        // Text-input safety: bare printable key is rejected before saving.
        check(
            shortcuts.selectEntry(commandID: .editorFindNext, scope: editorScope),
            "selected editor.findNext in Shortcuts table")
        shortcuts.handleRecordedChord(KeyChord("a"))
        check(
            !shortcuts.bannerBox.isHidden
                && shortcuts.bannerLabel.stringValue.contains("⌘")
                && app.registry.bindings(for: .editorFindNext, in: editorScope)
                    == [KeyChord("g", .command), .function(3)],
            "bare printable key is rejected with explanation and does not mutate bindings")

        // Standard AppKit menu shortcuts are registered from MainMenu and warn before shadowing.
        let standardChords: [KeyChord] = [
            KeyChord("h", .command),
            KeyChord("h", [.command, .option]),
            KeyChord("z", .command),
            KeyChord("z", [.command, .shift]),
            KeyChord("c", .command),
            KeyChord("v", .command),
            KeyChord("a", .command),
            KeyChord("m", .command),
        ]
        check(
            standardChords.allSatisfy { app.registry.standardMenuShortcuts[$0] != nil },
            "all standard AppKit menu shortcuts are registered for conflict detection")
        shortcuts.handleRecordedChord(KeyChord("c", .command))
        check(
            !shortcuts.bannerBox.isHidden
                && !shortcuts.confirmConflictButton.isHidden
                && shortcuts.confirmConflictButton.title == "Assign Anyway"
                && shortcuts.bannerLabel.stringValue.contains("Copy")
                && shortcuts.bannerLabel.stringValue.contains("shadow")
                && app.registry.bindings(for: .editorFindNext, in: editorScope)
                    == [KeyChord("g", .command), .function(3)],
            "assigning standard menu shortcut ⌘C warns before shadowing Copy")
        shortcuts.cancelConflictButton.performClick(nil)
        check(
            shortcuts.bannerBox.isHidden
                && app.registry.bindings(for: .editorFindNext, in: editorScope)
                    == [KeyChord("g", .command), .function(3)],
            "cancelling standard menu shortcut conflict leaves bindings untouched")

        // Overlapping conflict detection: assigning F3 to browser.copy explains conflict with browser.view
        // BEFORE saving, and Cancel leaves both untouched.
        check(
            shortcuts.selectEntry(commandID: .browserCopyToOtherPanel, scope: browserScope),
            "selected browser.copyToOtherPanel in Shortcuts table")
        shortcuts.handleRecordedChord(.function(3))
        check(
            !shortcuts.bannerBox.isHidden
                && !shortcuts.confirmConflictButton.isHidden
                && shortcuts.bannerLabel.stringValue.contains("View")
                && app.registry.bindings(for: .browserCopyToOtherPanel, in: browserScope)
                    == [KeyChord("c", [.control, .command]), .function(5)],
            "overlapping conflict explains resolution before saving")

        shortcuts.cancelConflictButton.performClick(nil)
        check(
            shortcuts.bannerBox.isHidden
                && app.registry.bindings(for: .browserCopyToOtherPanel, in: browserScope)
                    == [KeyChord("c", [.control, .command]), .function(5)],
            "cancelling conflict preserves existing bindings")

        // Confirm Replace: F3 moves to browser.copyToOtherPanel; F-key bar and File menu update live.
        controller.frameController.isFunctionKeyBarShown = true
        if let table = leftBrowser?.preferredFirstResponder {
            _ = mainWindow.makeFirstResponder(table)
        }
        controller.frameController.functionKeyBar?.update(for: mainWindow)
        shortcuts.handleRecordedChord(.function(3))
        shortcuts.confirmConflictButton.performClick(nil)
        let fKeyBar = controller.frameController.functionKeyBar
        let fKeyButtons = shortcutButtons(in: fKeyBar)
        let f3Label = fKeyButtons.first { $0.tag == 3 }?.attributedTitle.string ?? ""
        let f5Hidden = fKeyButtons.first { $0.tag == 5 }?.isHidden ?? false
        let fileItems = NSApp.mainMenu?.item(withTitle: "File")?.submenu?.items ?? []
        let copyMenuItem = fileItems.first {
            $0.action == #selector(FileCommandActions.browserCopyToOtherPanel(_:))
        }
        check(
            app.registry.bindings(for: .browserCopyToOtherPanel, in: browserScope) == [.function(3)]
                && app.registry.bindings(for: .browserView, in: browserScope)
                    == [KeyChord("y", .command), KeyChord("v", [.control, .command])]
                && f3Label.contains("Copy")
                && f5Hidden
                && copyMenuItem?.keyEquivalent == KeyChord.function(3).key,
            "confirming conflict updates registry, File menu equivalent, and F-key bar labels live")

        // Reassign editor.findNext to ⌘K, verify menu equivalent, editor/find-field focus & text input.
        check(
            shortcuts.selectEntry(commandID: .editorFindNext, scope: editorScope),
            "selected editor.findNext for reassignment")
        shortcuts.handleRecordedChord(KeyChord("k", .command))
        _ = mainWindow.makeFirstResponder(textView)
        if let menu = NSApp.mainMenu { app.menuUpdater.refresh(menu, for: mainWindow) }
        let findSubmenu =
            NSApp.mainMenu?.item(withTitle: "Edit")?.submenu?.item(withTitle: "Find")?.submenu?
            .items ?? []
        let findNextItem = findSubmenu.first {
            $0.action == #selector(HexEditorActions.editorFindNext(_:))
        }
        check(
            findNextItem?.keyEquivalent == "k"
                && findNextItem?.keyEquivalentModifierMask == .command,
            "Find › Find Next menu equivalent updates to ⌘K after reassignment")

        // Open find bar via ⌘F, focus find field, verify plain typing still works and ⌘K dispatches Find Next.
        check(dispatch(KeyChord("f", .command), in: mainWindow), "⌘F opens find bar in editor")
        let findSearchField = Self.firstSubview(
            ofType: NSSearchField.self, in: editor.viewController.view)
        if let findSearchField {
            _ = mainWindow.makeFirstResponder(findSearchField)
            let findFieldChain = FocusChain.scopes(in: mainWindow)
            let plainA = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: mainWindow.windowNumber, context: nil, characters: "a",
                charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)
            let plainIntercepted = plainA.map { app.dispatcher.handle($0, in: mainWindow) } ?? true
            check(
                !plainIntercepted
                    && app.registry.candidates(for: KeyChord("k", .command), chain: findFieldChain)
                        .first?.id == .editorFindNext
                    && app.registry.candidates(for: .escape, chain: findFieldChain).first?.id
                        == .editorCloseFind,
                "find-field focus keeps plain text input while routing reassigned ⌘K and Esc")
            _ = dispatch(.escape, in: mainWindow)
        } else {
            check(false, "find bar search field found in editor")
        }

        // Verify persistence in isolated UserDefaults.
        let freshRegistry = DefaultCommands.makeRegistry()
        _ = KeyBindingPreferences(registry: freshRegistry, defaults: app.preferences)
        check(
            freshRegistry.bindings(for: .browserCopyToOtherPanel, in: browserScope)
                == [.function(3)]
                && freshRegistry.bindings(for: .editorFindNext, in: editorScope)
                    == [KeyChord("k", .command)],
            "reassigned key bindings persist cleanly in isolated UserDefaults")

        // Remove binding and verify removal persists.
        check(
            shortcuts.selectEntry(commandID: .editorFindNext, scope: editorScope),
            "re-selected editor.findNext for removal")
        shortcuts.removeButton.performClick(nil)
        check(
            app.registry.bindings(for: .editorFindNext, in: editorScope).isEmpty,
            "Remove clears selected command's bindings")

        // Per-command Reset on a built-in cross-scope default pair (⇧⌘P) preserves the untouched sibling.
        let markdownScope = BindingScope.item(.editor, part: "markdown")
        let shiftCmdP = KeyChord("p", [.command, .shift])
        check(
            shortcuts.selectEntry(commandID: .markdownTogglePreview, scope: markdownScope),
            "selected editor.markdown.togglePreview in Shortcuts table")
        shortcuts.removeButton.performClick(nil)
        shortcuts.resetButton.performClick(nil)
        check(
            shortcuts.bannerBox.isHidden
                && app.registry.bindings(for: .markdownTogglePreview, in: markdownScope)
                    == [shiftCmdP]
                && app.registry.bindings(for: .togglePreviewPane, in: .app) == [shiftCmdP],
            "per-command Reset on Markdown Preview preserves Show Preview's built-in ⇧⌘P default")

        // Closing Settings while recording stops the local key monitor cleanly.
        shortcuts.startRecording()
        check(shortcuts.isRecording, "shortcut recording started")
        settingsController.window?.close()
        check(!shortcuts.isRecording, "closing Settings window stops shortcut recording")
        app.showSettings(nil)
        settingsController.selectTab(.shortcuts)

        // Reset All Shortcuts restores defaults across registry, menu, and F-key bar.
        shortcuts.resetAllButton.performClick(nil)
        if let table = leftBrowser?.preferredFirstResponder {
            _ = mainWindow.makeFirstResponder(table)
        }
        if let menu = NSApp.mainMenu { app.menuUpdater.refresh(menu, for: mainWindow) }
        fKeyBar?.update(for: mainWindow)
        let restoredF5Label =
            shortcutButtons(in: fKeyBar).first { $0.tag == 5 }?.attributedTitle
            .string ?? ""
        check(
            !app.keyBindingPreferences.hasCustomBindings
                && app.registry.bindings(for: .browserCopyToOtherPanel, in: browserScope)
                    == [KeyChord("c", [.control, .command]), .function(5)]
                && restoredF5Label.contains("Copy")
                && copyMenuItem?.keyEquivalent == "c"
                && copyMenuItem?.keyEquivalentModifierMask == [.control, .command],
            "Reset All Shortcuts restores default bindings, menus, and F-key bar labels")
    }

    private func shortcutButtons(in view: NSView?) -> [NSButton] {
        guard let view else { return [] }
        let own = (view as? NSButton).map { [$0] } ?? []
        return own + view.subviews.flatMap { shortcutButtons(in: $0) }
    }
}
