import AppKit
import Foundation
import Testing

@testable import WorkspaceKit

@MainActor
@Suite struct KeyBindingPreferencesTests {
    private let browser = BindingScope.item("browser")
    private let fileList = BindingScope.item("browser", part: "fileList")
    private let pathField = BindingScope.item("browser", part: "pathField")
    private let editor = BindingScope.item("editor")
    private let markdown = BindingScope.item("editor", part: "markdown")
    private let findBar = BindingScope.item("editor", part: "findBar")

    private func makeDefaults() -> (UserDefaults, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("keybindings-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suitePath = dir.appendingPathComponent("prefs.plist").path
        let defaults = UserDefaults(suiteName: suitePath)!
        return (defaults, dir)
    }

    private func makeSampleRegistry() -> CommandRegistry {
        let registry = CommandRegistry()
        registry.register(
            Command(
                "app.settings", title: "Settings…",
                action: #selector(ReassignmentTarget.settings(_:)), defaultScope: .app))
        registry.register(
            Command(
                "browser.view", title: "View", action: #selector(ReassignmentTarget.view(_:)),
                defaultScope: browser))
        registry.register(
            Command(
                "browser.copy", title: "Copy…", action: #selector(ReassignmentTarget.copyItem(_:)),
                defaultScope: browser))
        registry.register(
            Command(
                "panel.switch", title: "Switch Panel",
                action: #selector(ReassignmentTarget.switchPanel(_:)), defaultScope: fileList))
        registry.register(
            Command(
                "editor.find", title: "Find…", action: #selector(ReassignmentTarget.find(_:)),
                defaultScope: editor))
        registry.register(
            Command(
                "editor.findNext", title: "Find Next",
                action: #selector(ReassignmentTarget.findNext(_:)), defaultScope: editor))
        registry.register(
            Command(
                "editor.closeFind", title: "Close Find Bar",
                action: #selector(ReassignmentTarget.closeFind(_:)), defaultScope: findBar))
        registry.register(
            Command(
                "editor.replace", title: "Replace",
                action: #selector(ReassignmentTarget.replace(_:)), defaultScope: editor))
        registry.register(
            Command(
                "debug.probe", title: "Probe", action: #selector(ReassignmentTarget.settings(_:)),
                defaultScope: .app, isUserConfigurable: false))

        registry.bind(KeyChord(",", .command), to: "app.settings")
        registry.bind(KeyChord("y", .command), to: "browser.view", in: browser)
        registry.bind(.function(3), to: "browser.view", in: browser)
        registry.bind(KeyChord("c", [.control, .command]), to: "browser.copy", in: browser)
        registry.bind(.function(5), to: "browser.copy", in: browser)
        registry.bind(.tab, to: "panel.switch", in: fileList)
        registry.bind(KeyChord("f", .command), to: "editor.find", in: editor)
        registry.bind(KeyChord("g", .command), to: "editor.findNext", in: editor)
        registry.bind(.function(3), to: "editor.findNext", in: editor)
        registry.bind(.escape, to: "editor.closeFind", in: findBar)
        return registry
    }

    @Test func listsConfigurableCommandsWithReadableContextsAndDefaults() {
        let registry = makeSampleRegistry()
        let prefs = KeyBindingPreferences(registry: registry)
        let entries = prefs.allEntries()

        #expect(!entries.contains { $0.commandID == "debug.probe" })
        #expect(entries.contains { $0.commandID == "editor.replace" && $0.chords.isEmpty })

        let viewEntry = entries.first { $0.commandID == "browser.view" }
        #expect(viewEntry?.title == "View")
        #expect(viewEntry?.scope == browser)
        #expect(viewEntry?.scope.displayName == "Browser")
        #expect(viewEntry?.chords == [KeyChord("y", .command), .function(3)])
        #expect(viewEntry?.isCustomized == false)

        #expect(BindingScope.app.displayName == "Global")
        #expect(BindingScope.mainFrame.displayName == "Window")
        #expect(fileList.displayName == "Browser (File List)")
        #expect(pathField.displayName == "Browser (Path Field)")
        #expect(editor.displayName == "Editor")
        #expect(markdown.displayName == "Editor (Markdown)")
        #expect(findBar.displayName == "Editor (Find Bar)")
        #expect(BindingScope.item("quickView").displayName == "Quick View")
    }

    @Test func detectsOverlappingScopeConflictsAndAllowsDisjointScopes() {
        let registry = makeSampleRegistry()
        let prefs = KeyBindingPreferences(registry: registry)

        // Same scope conflict: assigning F3 to browser.copy conflicts with browser.view.
        let sameScope = prefs.conflicts(assigning: .function(3), to: "browser.copy", in: browser)
        #expect(sameScope.count == 1)
        #expect(sameScope.first?.conflictingCommandID == "browser.view")
        #expect(sameScope.first?.relationship == .same)
        #expect(
            sameScope.first?.explanation(assigningTo: "Copy…", in: browser)
                .contains("View") == true)

        // Overlapping ancestor/descendant: assigning ⌘, in editor overlaps .app (app.settings).
        let ancestor = prefs.conflicts(
            assigning: KeyChord(",", .command), to: "editor.replace", in: editor)
        #expect(ancestor.count == 1)
        #expect(ancestor.first?.conflictingCommandID == "app.settings")
        #expect(ancestor.first?.relationship == .narrower)

        // Overlapping descendant from broader scope: assigning ⌘F in .app overlaps editor.find.
        let descendant = prefs.conflicts(
            assigning: KeyChord("f", .command), to: "app.settings", in: .app)
        #expect(descendant.count == 1)
        #expect(descendant.first?.conflictingCommandID == "editor.find")
        #expect(descendant.first?.relationship == .broader)

        // Disjoint sibling items: assigning ⌘Y in editor does NOT conflict with browser.view.
        #expect(
            prefs.conflicts(assigning: KeyChord("y", .command), to: "editor.replace", in: editor)
                .isEmpty)

        // Disjoint browser parts: fileList and pathField do NOT overlap.
        #expect(fileList.relationship(to: pathField) == .disjoint)
        // Coexisting editor parts: findBar and markdown DO overlap.
        #expect(findBar.relationship(to: markdown) == .overlappingSibling)
    }

    @Test func validatesTextInputSafeChordsPerScope() {
        #expect(KeyChord("a").validationError(in: editor) != nil)
        #expect(KeyChord("a", .shift).validationError(in: .app) != nil)
        #expect(KeyChord("a", .option).validationError(in: editor) != nil)
        #expect(KeyChord("a", .command).validationError(in: editor) == nil)
        #expect(KeyChord("a", .control).validationError(in: editor) == nil)
        #expect(KeyChord.function(9).validationError(in: editor) == nil)
        #expect(KeyChord.escape.validationError(in: findBar) == nil)
        #expect(KeyChord.tab.validationError(in: editor) != nil)
        #expect(KeyChord.tab.validationError(in: fileList) == nil)
        #expect(KeyChord("\u{7f}").validationError(in: editor) != nil)
        #expect(KeyChord("\u{7f}").validationError(in: fileList) == nil)
        #expect(KeyChord("\u{7f}", .command).validationError(in: editor) == nil)
    }

    @Test func persistsAssignmentsRemovalsSwapsAndResetAcrossReload() {
        let (defaults, dir) = makeDefaults()
        defer { try? FileManager.default.removeItem(at: dir) }

        let registry1 = makeSampleRegistry()
        let prefs1 = KeyBindingPreferences(registry: registry1, defaults: defaults)
        #expect(!prefs1.hasCustomBindings)

        // Assign previously unbound command, reassign an existing command with conflict resolution,
        // and remove a default binding.
        #expect(
            prefs1.assign(KeyChord("r", [.command, .option]), to: "editor.replace", in: editor)
                == nil)
        #expect(
            prefs1.assign(.function(3), to: "browser.copy", in: browser, resolvingConflicts: true)
                == nil)
        prefs1.removeBindings(for: "editor.find", in: editor)

        #expect(prefs1.hasCustomBindings)
        // Conflict resolution removed F3 from browser.view while keeping ⌘Y.
        #expect(registry1.bindings(for: "browser.view", in: browser) == [KeyChord("y", .command)])
        #expect(registry1.bindings(for: "browser.copy", in: browser) == [.function(3)])
        #expect(registry1.bindings(for: "editor.find", in: editor).isEmpty)

        // Reload into a fresh registry backed by the same UserDefaults.
        let registry2 = makeSampleRegistry()
        let prefs2 = KeyBindingPreferences(registry: registry2, defaults: defaults)
        #expect(prefs2.hasCustomBindings)
        #expect(
            registry2.bindings(for: "editor.replace", in: editor)
                == [KeyChord("r", [.command, .option])])
        #expect(registry2.bindings(for: "browser.view", in: browser) == [KeyChord("y", .command)])
        #expect(registry2.bindings(for: "browser.copy", in: browser) == [.function(3)])
        #expect(registry2.bindings(for: "editor.find", in: editor).isEmpty)

        // Reset a single command restores its defaults and resolves conflicts.
        prefs2.resetBindings(for: "browser.view", in: browser, resolvingConflicts: true)
        #expect(
            registry2.bindings(for: "browser.view", in: browser)
                == [KeyChord("y", .command), .function(3)])
        #expect(registry2.bindings(for: "browser.copy", in: browser).isEmpty)

        // Reset all restores every binding and removes the UserDefaults key.
        prefs2.resetAllToDefaults()
        #expect(!prefs2.hasCustomBindings)
        #expect(defaults.data(forKey: KeyBindingPreferences.storageKey) == nil)
        #expect(
            registry2.bindings(for: "browser.copy", in: browser)
                == [KeyChord("c", [.control, .command]), .function(5)])
        #expect(registry2.bindings(for: "editor.find", in: editor) == [KeyChord("f", .command)])
    }

    @Test func ignoresUnknownCommandIDsAndCorruptEntriesOnLoad() throws {
        let (defaults, dir) = makeDefaults()
        defer { try? FileManager.default.removeItem(at: dir) }

        let overrides = [
            KeyBindingOverride(
                commandID: "unknown.futureCommand", scope: "app",
                chords: [KeyChord("k", .command)]),
            KeyBindingOverride(
                commandID: "editor.find", scope: editor.rawValue,
                chords: [KeyChord("a")]),  // invalid bare printable chord -> ignored
            KeyBindingOverride(
                commandID: "editor.replace", scope: editor.rawValue,
                chords: [KeyChord("h", [.command, .option])]),
        ]
        defaults.set(try JSONEncoder().encode(overrides), forKey: KeyBindingPreferences.storageKey)

        let registry = makeSampleRegistry()
        _ = KeyBindingPreferences(registry: registry, defaults: defaults)
        // Invalid override did not wipe default ⌘F on editor.find.
        #expect(registry.bindings(for: "editor.find", in: editor) == [KeyChord("f", .command)])
        // Valid override applied cleanly.
        #expect(
            registry.bindings(for: "editor.replace", in: editor)
                == [KeyChord("h", [.command, .option])])
    }

    @Test func updatesFocusDispatchMenuEquivalentsAndFKeyBarAfterReassignment() throws {
        let registry = makeSampleRegistry()
        let prefs = KeyBindingPreferences(registry: registry)
        let dispatcher = CommandDispatcher(registry: registry)
        let updater = MenuBindingUpdater(registry: registry)

        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 320),
            styleMask: [.titled, .closable], backing: .buffered, defer: true)
        let browserView = ReassignmentTarget(scopes: [fileList, browser])
        let editorView = ReassignmentTarget(scopes: [editor])
        let findBarView = FindBarTarget(scopes: [findBar])
        let findField = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
        findBarView.addSubview(findField)
        editorView.addSubview(findBarView)

        let bar = FunctionKeyBar(dispatcher: dispatcher)
        bar.isHidden = false
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 320))
        root.addSubview(browserView)
        root.addSubview(editorView)
        root.addSubview(bar)
        window.contentView = root

        let menu = NSMenu()
        let copyItem = updater.menuItem(for: "browser.copy")
        let findNextItem = updater.menuItem(for: "editor.findNext")
        menu.addItem(copyItem)
        menu.addItem(findNextItem)

        // Browser focus: F5 is Copy…, menu shows ⌃⌘C.
        _ = window.makeFirstResponder(browserView)
        bar.update(for: window)
        updater.refresh(menu, for: window)
        #expect(bar.title(ofKey: 5) == "Copy…")
        #expect(copyItem.keyEquivalent == "c")
        #expect(copyItem.keyEquivalentModifierMask == [.control, .command])

        // Reassign browser.copy to F9: F-key bar updates automatically, menu shows F9, F5 is gone.
        #expect(prefs.assign(.function(9), to: "browser.copy", in: browser) == nil)
        updater.refresh(menu, for: window)
        #expect(!bar.isShown(key: 5))
        #expect(bar.title(ofKey: 9) == "Copy…")
        #expect(copyItem.keyEquivalent == KeyChord.function(9).key)
        #expect(copyItem.keyEquivalentModifierMask.isEmpty)

        // Dispatch F9 in browser hits copyItem; F5 does nothing.
        let f9 = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function], timestamp: 1,
                windowNumber: window.windowNumber, context: nil,
                characters: KeyChord.function(9).key,
                charactersIgnoringModifiers: KeyChord.function(9).key, isARepeat: false, keyCode: 0)
        )
        let f5 = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function], timestamp: 2,
                windowNumber: window.windowNumber, context: nil,
                characters: KeyChord.function(5).key,
                charactersIgnoringModifiers: KeyChord.function(5).key, isARepeat: false, keyCode: 0)
        )
        #expect(dispatcher.handle(f9, in: window))
        #expect(!dispatcher.handle(f5, in: window))
        #expect(browserView.calls == ["copyItem"])

        // Switch focus to find field inside editor: plain typing ("a") falls through, Esc closes find bar,
        // and reassigned editor.findNext (⌘K) dispatches from find field.
        #expect(prefs.assign(KeyChord("k", .command), to: "editor.findNext", in: editor) == nil)
        _ = window.makeFirstResponder(findField)
        updater.refresh(menu, for: window)
        #expect(findNextItem.keyEquivalent == "k")
        #expect(findNextItem.keyEquivalentModifierMask == .command)

        let plainA = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 3,
                windowNumber: window.windowNumber, context: nil, characters: "a",
                charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        #expect(!dispatcher.handle(plainA, in: window))

        let cmdK = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 4,
                windowNumber: window.windowNumber, context: nil, characters: "k",
                charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 0))
        #expect(dispatcher.handle(cmdK, in: window))
        #expect(editorView.calls == ["findNext"])

        let esc = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 5,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        #expect(dispatcher.handle(esc, in: window))
        #expect(findBarView.calls == ["closeFind"])
    }

    @Test func formatsArrowDeleteAndSpaceKeyNames() {
        let up = String(Character(UnicodeScalar(UInt32(NSUpArrowFunctionKey))!))
        let down = String(Character(UnicodeScalar(UInt32(NSDownArrowFunctionKey))!))
        let left = String(Character(UnicodeScalar(UInt32(NSLeftArrowFunctionKey))!))
        let right = String(Character(UnicodeScalar(UInt32(NSRightArrowFunctionKey))!))
        #expect(KeyChord(up, .command).description == "⌘↑")
        #expect(KeyChord(down, [.command, .option]).description == "⌥⌘↓")
        #expect(KeyChord(left, .command).description == "⌘←")
        #expect(KeyChord(right, .command).description == "⌘→")
        #expect(KeyChord("\u{7f}", .command).description == "⌘⌫")
        #expect(KeyChord(" ", .command).description == "⌘Space")
    }

    @Test func resetBindingsPreservesBuiltInCrossScopeDefaultPairs() {
        let registry = CommandRegistry()
        registry.register(
            Command(
                "view.togglePreviewPane", title: "Show Preview",
                action: #selector(ReassignmentTarget.view(_:)), defaultScope: .app))
        registry.register(
            Command(
                "editor.markdown.togglePreview", title: "Show Markdown Preview",
                action: #selector(ReassignmentTarget.find(_:)), defaultScope: markdown))
        registry.register(
            Command(
                "editor.replace", title: "Replace",
                action: #selector(ReassignmentTarget.replace(_:)), defaultScope: editor))
        let shiftCmdP = KeyChord("p", [.command, .shift])
        registry.bind(shiftCmdP, to: "view.togglePreviewPane", in: .app)
        registry.bind(shiftCmdP, to: "editor.markdown.togglePreview", in: markdown)
        let prefs = KeyBindingPreferences(registry: registry)

        // Customize markdown toggle, then reset it: untouched .app default must not conflict or be unbound.
        #expect(
            prefs.assign(
                KeyChord("m", [.command, .option]), to: "editor.markdown.togglePreview",
                in: markdown) == nil)
        #expect(prefs.conflicts(restoring: "editor.markdown.togglePreview", in: markdown).isEmpty)
        prefs.resetBindings(for: "editor.markdown.togglePreview", in: markdown)
        #expect(
            registry.bindings(for: "editor.markdown.togglePreview", in: markdown) == [shiftCmdP])
        #expect(registry.bindings(for: "view.togglePreviewPane", in: .app) == [shiftCmdP])

        // If another command was user-reassigned to ⇧⌘P in an overlapping scope, restoring DOES flag & resolve it.
        #expect(
            prefs.assign(shiftCmdP, to: "editor.replace", in: editor, resolvingConflicts: false)
                == nil)
        prefs.removeBindings(for: "editor.markdown.togglePreview", in: markdown)
        let restoreConflicts = prefs.conflicts(
            restoring: "editor.markdown.togglePreview", in: markdown)
        #expect(restoreConflicts.map(\.conflictingCommandID) == ["editor.replace"])
        prefs.resetBindings(
            for: "editor.markdown.togglePreview", in: markdown, resolvingConflicts: true)
        #expect(registry.bindings(for: "editor.replace", in: editor).isEmpty)
        #expect(
            registry.bindings(for: "editor.markdown.togglePreview", in: markdown) == [shiftCmdP])
        #expect(registry.bindings(for: "view.togglePreviewPane", in: .app) == [shiftCmdP])
    }

    @Test func setBindingsPreservesExactChordOrderWhenReclaimingChordFromAnotherCommand() {
        let registry = makeSampleRegistry()
        let prefs = KeyBindingPreferences(registry: registry)

        // Reassign F3 to browser.copy (so F3 sits before ⌘Y or stays in bindingOrder for browser.copy).
        #expect(
            prefs.assign(.function(3), to: "browser.copy", in: browser, resolvingConflicts: true)
                == nil)
        #expect(registry.bindings(for: "browser.view", in: browser) == [KeyChord("y", .command)])

        // Restoring browser.view's defaults [⌘Y, F3] must preserve ⌘Y first, F3 second.
        registry.setBindings(
            [KeyChord("y", .command), .function(3)], for: "browser.view", in: browser)
        #expect(
            registry.bindings(for: "browser.view", in: browser)
                == [KeyChord("y", .command), .function(3)])
        #expect(registry.binding(for: "browser.view", chain: [browser]) == KeyChord("y", .command))
        #expect(!registry.isCustomized(commandID: "browser.view", in: browser))
    }

    @Test func detectsStandardMenuShortcutConflictsFromAttachedMenu() {
        let registry = makeSampleRegistry()
        let prefs = KeyBindingPreferences(registry: registry)
        let updater = MenuBindingUpdater(registry: registry)

        let main = NSMenu()
        let editMenu = NSMenu(title: "Edit")
        let copyItem = NSMenuItem(
            title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        copyItem.keyEquivalentModifierMask = .command
        let redoItem = NSMenuItem(title: "Redo", action: nil, keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = .command
        let zoomItem = NSMenuItem(title: "Zoom", action: nil, keyEquivalent: "")
        editMenu.addItem(copyItem)
        editMenu.addItem(redoItem)
        editMenu.addItem(zoomItem)
        editMenu.addItem(updater.menuItem(for: "app.settings"))

        let editHolder = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editHolder.submenu = editMenu
        main.addItem(editHolder)
        updater.attach(to: main)

        // Non-catalog items with key equivalents are registered; empty & catalog items are not.
        #expect(registry.standardMenuShortcuts[KeyChord("c", .command)] == "Copy")
        #expect(registry.standardMenuShortcuts[KeyChord("z", [.command, .shift])] == "Redo")
        #expect(registry.standardMenuShortcuts[KeyChord(",", .command)] == nil)
        #expect(registry.standardMenuShortcuts.count == 2)

        // Narrower scope (Editor) detects standard menu shortcut and explains shadowing in scope.
        let editorConflicts = prefs.conflicts(
            assigning: KeyChord("c", .command), to: "editor.replace", in: editor)
        #expect(editorConflicts.count == 1)
        #expect(editorConflicts.first?.isStandardMenuShortcut == true)
        #expect(editorConflicts.first?.conflictingCommandID == nil)
        #expect(editorConflicts.first?.conflictingCommandTitle == "Copy")
        #expect(editorConflicts.first?.conflictingScope == .app)
        #expect(editorConflicts.first?.relationship == .narrower)
        let editorExplanation =
            editorConflicts.first?.explanation(assigningTo: "Replace", in: editor) ?? ""
        #expect(editorExplanation.contains("Copy"))
        #expect(editorExplanation.contains("shadow"))
        #expect(editorExplanation.contains("Editor"))

        // Global scope (.app) detects standard menu shortcut and explains app-wide shadowing.
        let globalConflicts = prefs.conflicts(
            assigning: KeyChord("z", [.command, .shift]), to: "app.settings", in: .app)
        #expect(globalConflicts.count == 1)
        #expect(globalConflicts.first?.isStandardMenuShortcut == true)
        #expect(globalConflicts.first?.relationship == .same)
        let globalExplanation =
            globalConflicts.first?.explanation(assigningTo: "Settings…", in: .app) ?? ""
        #expect(globalExplanation.contains("Redo"))
        #expect(globalExplanation.contains("across the app"))

        // Confirming assignment shadows the standard shortcut without erasing it from the registry.
        #expect(
            prefs.assign(
                KeyChord("c", .command), to: "editor.replace", in: editor, resolvingConflicts: true)
                == nil)
        #expect(registry.bindings(for: "editor.replace", in: editor) == [KeyChord("c", .command)])
        #expect(registry.standardMenuShortcuts[KeyChord("c", .command)] == "Copy")

        // A later assignment to another editor command reports both Copy and Replace.
        let combinedConflicts = prefs.conflicts(
            assigning: KeyChord("c", .command), to: "editor.findNext", in: editor)
        #expect(combinedConflicts.count == 2)
        #expect(
            combinedConflicts.contains {
                $0.isStandardMenuShortcut && $0.conflictingCommandTitle == "Copy"
            })
        #expect(
            combinedConflicts.contains {
                !$0.isStandardMenuShortcut && $0.conflictingCommandID == "editor.replace"
            })
    }
}

@MainActor
private final class ReassignmentTarget: NSView, CommandScopeProviding {
    let commandScopes: [BindingScope]
    var calls: [String] = []

    init(scopes: [BindingScope]) {
        commandScopes = scopes
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }

    @objc func settings(_ sender: Any?) { calls.append("settings") }
    @objc func view(_ sender: Any?) { calls.append("view") }
    @objc func copyItem(_ sender: Any?) { calls.append("copyItem") }
    @objc func switchPanel(_ sender: Any?) { calls.append("switchPanel") }
    @objc func find(_ sender: Any?) { calls.append("find") }
    @objc func findNext(_ sender: Any?) { calls.append("findNext") }
    @objc func closeFind(_ sender: Any?) { calls.append("closeFind") }
    @objc func replace(_ sender: Any?) { calls.append("replace") }
}

@MainActor
private final class FindBarTarget: NSView, CommandScopeProviding {
    let commandScopes: [BindingScope]
    var calls: [String] = []

    init(scopes: [BindingScope]) {
        commandScopes = scopes
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc func closeFind(_ sender: Any?) { calls.append("closeFind") }
}
