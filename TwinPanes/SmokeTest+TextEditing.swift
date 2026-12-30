import AppKit
import EditorKit
import WorkspaceKit

/// Editing in the text mode in the running app (D71, docs/spec/editors.md#editable-text-mode): the calls an
/// input method makes on the real view, Paste from the menu, punctuation as typed, and an
/// undo history shared with Hex down to the saved bytes.
extension SmokeTest {
    /// F4 on a text file in a browser (D-f).
    func editOpensTextFileInText(
        _ check: (Bool, String) -> Void, in controller: MainWindowController, window: NSWindow
    ) async {
        check(dispatch(.function(4), in: window), "F4 dispatched on a text file")
        guard
            let item = controller.layout.allItems.compactMap({ $0 as? EditorItem })
                .first(where: { $0.url.lastPathComponent == "hello.txt" })
        else { return check(false, "F4 opens the text file in an editor tab") }
        await item.finishTextLoad()
        check(item.mode == .text && item.textView != nil, "F4 on a text file opens Text")
        item.willClose()
        controller.layout.remove(item.id)
    }

    func composingAndPastingInText(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-compose-\(UUID().uuidString).txt")
        guard (try? Data("ab\ncd".utf8).write(to: url)) != nil, let item = app.openFile(url)
        else { return check(false, "write and open the composition sample") }
        defer {
            try? FileManager.default.removeItem(at: url)
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        await item.finishTextLoad()
        guard item.mode == .text, let textView = item.textView, window.makeFirstResponder(textView)
        else { return check(false, "the composition sample opens in Text") }
        func bytes() -> String? {
            (try? item.read(0..<item.length)).map { String(decoding: $0, as: UTF8.self) }
        }

        textView.setSelectedRange(NSRange(location: 0, length: 0))
        let punctuation = "\"q\" -- 'r' "
        for character in punctuation { sendKey(String(character), to: window) }
        check(
            textView.string == punctuation + "ab\ncd" && bytes() == punctuation + "ab\ncd",
            "typed quotes and dashes stay as typed, and typing elsewhere adds no line ending: "
                + String(reflecting: bytes()))

        let atCaret = NSRange(location: NSNotFound, length: 0)
        func compose(_ marked: String) {
            textView.setMarkedText(
                marked, selectedRange: NSRange(location: marked.utf16.count, length: 0),
                replacementRange: atCaret)
        }
        let beforeComposing = punctuation + "ab\ncd"
        // Away from the typing burst, so the commit is an undo step of its own.
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        compose("にほん")
        check(
            textView.hasMarkedText() && bytes() == beforeComposing,
            "marked text shows in the view without reaching the file")
        textView.insertText("日本", replacementRange: atCaret)
        let committed = "日本" + beforeComposing
        check(
            !textView.hasMarkedText() && textView.string == committed && bytes() == committed,
            "committed marked text reaches the file once: \(String(reflecting: bytes()))")
        await sendEditMenu(#selector(HexEditorActions.undo(_:)), in: window, item: item)
        check(bytes() == beforeComposing, "one undo takes back the committed text")

        textView.setSelectedRange(NSRange(location: 0, length: 0))
        let canRedo = item.session.undoStack.canRedo
        compose("zz")
        compose("")
        check(
            !textView.hasMarkedText() && textView.string == beforeComposing
                && bytes() == beforeComposing && item.session.undoStack.canRedo == canRedo,
            "cancelled marked text never reaches the file: \(String(reflecting: bytes()))")

        app.editingPasteboard.clearContents()
        app.editingPasteboard.setString("PQ", forType: .string)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        check(menu(#selector(NSText.paste(_:)), key: "v", in: window), "Paste reaches Text")
        let pasted = "PQ" + beforeComposing
        check(
            textView.string == pasted && bytes() == pasted,
            "Paste in Text inserts into the file: \(String(reflecting: bytes()))")
    }

    func undoAcrossModesAndSave(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-across-modes-\(UUID().uuidString).txt")
        // Valid multi-byte characters outnumber the two stray bytes: read as UTF-8 (D-b).
        let invalid: [UInt8] = [0x80, 0xFF]
        let head = Data("né né né\n".utf8)
        let original = head + invalid + Data(" tail\n".utf8)
        guard (try? original.write(to: url)) != nil, let item = app.openFile(url)
        else { return check(false, "write and open the sample with invalid bytes") }
        defer {
            try? FileManager.default.removeItem(at: url)
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        await item.finishTextLoad()
        guard item.mode == .text, let textView = item.textView, window.makeFirstResponder(textView)
        else { return check(false, "the sample with invalid bytes opens in Text") }
        let shown = textView.string
        check(shown.contains("\u{FFFD}\u{FFFD}"), "the invalid bytes show as placeholders")
        func bytes() -> Data? { try? item.read(0..<item.length) }

        guard let toggle = app.registry.command(.toggleByteBookmark),
            let next = app.registry.command(.nextByteBookmark),
            let previous = app.registry.command(.previousByteBookmark)
        else { return check(false, "bookmark commands are registered") }
        textView.setSelectedRange(NSRange(location: 2, length: 0))
        check(app.dispatcher.perform(toggle, in: window), "mark after é")
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        check(
            app.dispatcher.perform(next, in: window)
                && textView.selectedRange.location == 2, "jump by byte offset in Text")
        if let list = NSApp.mainMenu?.item(withTitle: "View")?.submenu?
            .item(withTitle: "Bookmarks")?.submenu
        {
            // Isolated runs have no key window. Use the same responder chain explicitly.
            let populate = #selector(HexEditorActions.listByteBookmarks(_:))
            let target = CommandDispatcher.target(for: populate, in: window)
            check(NSApp.sendAction(populate, to: target, from: list), "populate Bookmarks")
            check(list.items.map(\.title) == ["0x3  (3)"], "list the marked byte in View")
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            if let entry = list.items.first, let action = entry.action {
                NSApp.sendAction(
                    action, to: CommandDispatcher.target(for: action, in: window), from: entry)
            }
            check(textView.selectedRange.location == 2, "choose a bookmark from the menu")
        } else {
            check(false, "View contains the Bookmarks submenu")
        }
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        sendKey("A", to: window)
        let typed = Data("A".utf8) + original
        check(press("h", modifiers: [.control, .command], in: window), "⌃⌘H leaves Text mid-edit")
        let markedByte: UInt64 = 4
        check(
            app.dispatcher.perform(previous, in: window)
                && item.hexView.selection.cursor == markedByte, "wrap to the shifted mark in Hex")
        check(
            app.dispatcher.perform(toggle, in: window)
                && item.session.byteBookmarks.isEmpty, "remove the mark in Hex")
        item.isInsertMode = false
        let tailOffset = typed.count - " tail\n".utf8.count + 1
        item.hexView.go(to: UInt64(tailOffset))
        type("54", in: window)
        var edited = typed
        edited[tailOffset] = UInt8(ascii: "T")
        check(bytes() == edited, "the text edit and the hex edit are both in the file")
        check(press("t", modifiers: [.control, .command], in: window), "⌃⌘T returns to Text")
        await item.finishTextLoad()
        let editedText = "A" + shown.replacingOccurrences(of: "tail", with: "Tail")
        check(textView.string == editedText, "Text shows the hex edit")

        window.makeFirstResponder(textView)
        let undo = #selector(HexEditorActions.undo(_:))
        await sendEditMenu(undo, in: window, item: item)
        await sendEditMenu(undo, in: window, item: item)
        check(
            bytes() == original && textView.string == shown && !item.isDirty,
            "undo in Text takes back the hex edit and then the text edit")
        let redo = #selector(HexEditorActions.redo(_:))
        await sendEditMenu(redo, in: window, item: item)
        await sendEditMenu(redo, in: window, item: item)
        check(menu(#selector(HexEditorActions.editorSave(_:)), key: "s", in: window), "⌘S in Text")
        await waitFor { !item.isDirty && !item.isSaving }
        let saved = try? Data(contentsOf: url)
        check(
            saved == edited,
            "saving writes both edits and keeps the invalid bytes: \(saved.map(Array.init) ?? [])")
    }

    /// A key-down into the focused view through the window, as typing sends it.
    private func sendKey(_ characters: String, to window: NSWindow) {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0)
        else { return }
        window.sendEvent(event)
    }
}
