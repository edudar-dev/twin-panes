import AppKit
import EditorKit
import WorkspaceKit

/// Text › Convert to UTF-8… in the running app (D70, D72, docs/spec/editors.md#editable-text-mode): the real menu item
/// and sheet, the emoji a CP1252 file refuses, undo and redo.
extension SmokeTest {
    private static let emoji = "\u{1F600}"
    private static let convertTitle = "Convert to UTF-8…"
    private static let keyA: UInt16 = 0

    func convertToUTF8(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-convert-\(UUID().uuidString).txt")
        // "café ’\n" in Windows-1252
        let original = Data([0x63, 0x61, 0x66, 0xE9, 0x20, 0x92, 0x0A])
        guard (try? original.write(to: url)) != nil, let item = app.openFile(url)
        else { return check(false, "write and open the Windows-1252 sample") }
        defer {
            try? FileManager.default.removeItem(at: url)
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        await item.finishTextLoad()
        guard item.mode == .text, let textView = item.textView, window.makeFirstResponder(textView),
            let menu = NSApp.mainMenu?.items.first(where: { $0.title == "Text" })?.submenu,
            let command = menu.items.first(where: { $0.title == Self.convertTitle })
        else { return check(false, "the sample opens in Text and the Text menu has Convert") }
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        let shown = "caf\u{E9} \u{2019}\n"

        type(Self.emoji, in: window)
        check(
            textView.string == shown && !item.isDirty,
            "an emoji is refused in a Windows-1252 file")

        check(
            isEnabledAsMenuItem(command, in: window),
            "Convert to UTF-8… is enabled for Windows-1252")
        sendAsMenuItem(command, in: window)
        let sheet = await attachedSheet(of: window)
        let convert = Self.button("Convert", in: sheet?.contentView)
        check(
            sheet?.defaultButtonCell?.title == "Convert"
                && Self.button("Cancel", in: sheet?.contentView) != nil
                && Self.alertText(in: sheet).contains("Windows-1252")
                && Self.alertText(in: sheet).contains("Undo"),
            "the sheet names the encoding, says undo reverts, and has Convert and Cancel")
        convert?.performClick(nil)
        for _ in 0..<100 where window.attachedSheet != nil { await settle(milliseconds: 20) }
        await item.finishTextLoad()
        let converted = Data(shown.utf8)
        check(
            (try? item.read(0..<item.length)) == converted && textView.string == shown
                && item.statusText.contains("UTF-8"),
            "Convert rewrites the file as UTF-8 and the text stays: \(item.statusText)")
        check(
            !isEnabledAsMenuItem(command, in: window), "Convert to UTF-8… is disabled for UTF-8")

        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        type(Self.emoji, in: window)
        check(textView.string.hasPrefix(Self.emoji), "the emoji is accepted after converting")

        await sendEditMenu(#selector(HexEditorActions.undo(_:)), in: window, item: item)
        await sendEditMenu(#selector(HexEditorActions.undo(_:)), in: window, item: item)
        check(
            (try? item.read(0..<item.length)) == original && textView.string == shown
                && item.statusText.contains("Windows-1252") && !item.isDirty,
            "Undo twice takes back the emoji and the conversion: \(item.statusText)")
        await sendEditMenu(#selector(HexEditorActions.redo(_:)), in: window, item: item)
        check(
            (try? item.read(0..<item.length)) == converted && item.statusText.contains("UTF-8"),
            "Redo converts again")
    }

    /// The item as the menu validates it: by the first responder chain's target.
    func isEnabledAsMenuItem(_ menuItem: NSMenuItem, in window: NSWindow) -> Bool {
        guard let action = menuItem.action,
            let target = CommandDispatcher.target(for: action, in: window)
        else { return false }
        return (target as? NSMenuItemValidation)?.validateMenuItem(menuItem) ?? true
    }

    func sendAsMenuItem(_ menuItem: NSMenuItem, in window: NSWindow) {
        guard let action = menuItem.action else { return }
        NSApp.sendAction(
            action, to: CommandDispatcher.target(for: action, in: window), from: menuItem)
    }

    private func type(_ characters: String, in window: NSWindow) {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: Self.keyA)
        else { return }
        window.sendEvent(event)
    }

    private func attachedSheet(of window: NSWindow) async -> NSWindow? {
        for _ in 0..<50 where window.attachedSheet == nil { await settle(milliseconds: 20) }
        return window.attachedSheet
    }

    private static func alertText(in sheet: NSWindow?) -> String {
        func texts(_ view: NSView) -> [String] {
            ((view as? NSTextField)?.stringValue).map { [$0] } ?? view.subviews.flatMap(texts)
        }
        return sheet?.contentView.map { texts($0).joined(separator: "\n") } ?? ""
    }

    /// Sends an Edit menu action as the menu does: validated, then down the responder chain.
    func sendEditMenu(_ action: Selector, in window: NSWindow, item: EditorItem) async {
        let menuItem = NSMenuItem(title: "", action: action, keyEquivalent: "")
        let target = CommandDispatcher.target(for: action, in: window)
        if (target as? NSMenuItemValidation)?.validateMenuItem(menuItem) == true {
            NSApp.sendAction(action, to: target, from: nil)
        }
        await item.finishTextLoad()
    }
}
