import AppKit
import EditorKit
import WorkspaceKit

/// The Text | Hex switcher in the running app (D69, docs/spec/editors.md#editor-item-and-mode-routing): the keys reach the
/// editor, the text is laid out, drawn and hit-testable, and Hex comes back.
extension SmokeTest {
    func modeSwitching(
        _ check: (Bool, String) -> Void, hex: EditorItem, window: NSWindow
    ) async {
        let controlCommand: NSEvent.ModifierFlags = [.control, .command]
        let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        func shows(_ action: Selector, _ key: String) -> Bool {
            let item = items.first { $0.action == action }
            return item?.keyEquivalent == key && item?.keyEquivalentModifierMask == controlCommand
        }
        check(
            shows(#selector(HexEditorActions.showTextMode(_:)), "t")
                && shows(#selector(HexEditorActions.showHexMode(_:)), "h"),
            "the View menu shows ⌃⌘T on Text and ⌃⌘H on Hex")

        let menuTitles = NSApp.mainMenu?.items.map(\.title) ?? []
        let textMenu = NSApp.mainMenu?.items.first { $0.title == "Text" }?.submenu
        check(
            menuTitles.firstIndex(of: "Text") == menuTitles.firstIndex(of: "View").map { $0 + 1 }
                && textMenu?.items.first?.title == "Encoding",
            "the Text menu follows View and starts with Encoding")

        window.makeFirstResponder(hex.hexView)
        check(press("t", modifiers: controlCommand, in: window), "⌃⌘T is handled in the editor")
        await hex.finishTextLoad()
        window.layoutIfNeeded()
        guard hex.mode == .text, let textView = hex.textView else {
            check(false, "⌃⌘T shows the text view")
            return
        }
        check(hex.hexView.isHidden && window.firstResponder === textView, "Text takes focus")
        check(!textView.string.isEmpty && textView.frame.size != .zero, "the text is loaded")
        let centre = textView.convert(
            NSPoint(x: textView.visibleRect.midX, y: textView.visibleRect.midY), to: nil)
        check(
            window.contentView?.hitTest(centre)?.isDescendant(of: textView) == true,
            "the text view receives clicks over the hex view's old area")
        check(drawsText(textView), "the text view draws glyphs")
        if let scrollView = textView.enclosingScrollView, let ruler = scrollView.verticalRulerView {
            let besideRuler = scrollView.convert(
                NSPoint(x: ruler.frame.maxX + 10, y: ruler.frame.minY + 10), to: nil)
            check(
                scrollView.rulersVisible && ruler.clipsToBounds && ruler.frame.width > 0
                    && window.contentView?.hitTest(besideRuler)?.isDescendant(of: textView) == true,
                "Text shows a clipped line-number ruler with the text hit-testable beside it")
        } else {
            check(false, "Text shows a line-number ruler")
        }
        check(!press("i", modifiers: [.command, .option], in: window), "the inspector is off")
        check(press("h", modifiers: controlCommand, in: window), "⌃⌘H is handled in the editor")
        check(
            hex.mode == .hex && !hex.hexView.isHidden && textView.isHiddenOrHasHiddenAncestor
                && window.firstResponder === hex.hexView,
            "⌃⌘H returns to the hex view")
        await textStatusLine(check, hex: hex, window: window, textView: textView)
    }

    /// D-g: Text > Wrap Lines through the real menu toggles the open tab's text view.
    private func wrapLinesMenuItem(
        _ check: (Bool, String) -> Void, hex: EditorItem, textView: NSTextView, textMenu: NSMenu?
    ) {
        guard let textMenu, let scrollView = textView.enclosingScrollView else {
            return check(false, "the Text menu and the text view's scroll view exist")
        }
        textMenu.update()
        check(
            textMenu.items.first?.state == .on && textMenu.items.first?.isEnabled == true,
            "Wrap Lines is enabled and checked in Text")
        textMenu.performActionForItem(at: 0)
        textMenu.update()
        check(
            !hex.wrapsLines && textMenu.items.first?.state == .off
                && scrollView.hasHorizontalScroller
                && textView.textContainer?.widthTracksTextView == true
                && textView.frame.width >= scrollView.contentView.bounds.width,
            "the Wrap Lines menu item unwraps the view: no checkmark, a horizontal scroller")
        textMenu.performActionForItem(at: 0)
        check(
            hex.wrapsLines && !scrollView.hasHorizontalScroller,
            "the Wrap Lines menu item wraps the view again")
    }

    /// D-g: the status line in Text names the selection in characters, the encoding and the
    /// line ending.
    private func textStatusLine(
        _ check: (Bool, String) -> Void, hex: EditorItem, window: NSWindow, textView: NSTextView
    ) async {
        let controlCommand: NSEvent.ModifierFlags = [.control, .command]
        check(press("t", modifiers: controlCommand, in: window), "⌃⌘T shows Text again")
        await hex.finishTextLoad()
        textView.setSelectedRange(NSRange(location: 0, length: 1))
        let status = hex.statusText
        check(
            status.hasPrefix("Line 1, Column 1 · Selected 1 character · ")
                && !status.contains("Offset"),
            "the Text status line shows the line and column and counts the selection in characters: \(status)"
        )
        await goToLine(check, hex: hex, window: window, textView: textView)
        await typeInText(check, hex: hex, window: window, textView: textView)
        check(press("h", modifiers: controlCommand, in: window), "⌃⌘H leaves Text")
    }

    /// D-e: a key typed in Text reaches the session through the real key path, shows in the
    /// status line and is the byte Hex shows.
    private func typeInText(
        _ check: (Bool, String) -> Void, hex: EditorItem, window: NSWindow, textView: NSTextView
    ) async {
        let typed = "x"
        let lengthBefore = hex.length
        let original = try? hex.read(0..<lengthBefore)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: typed,
                charactersIgnoringModifiers: typed, isARepeat: false, keyCode: 0)
        else { return check(false, "make a key event") }
        window.sendEvent(event)
        check(
            textView.string.hasPrefix(typed) && hex.isDirty && hex.length == lengthBefore + 1
                && hex.statusText.hasPrefix("Line 1, Column 2 · ")
                && hex.statusText.hasSuffix("Modified"),
            "a key typed in Text edits the file and shows in the status line: \(hex.statusText)")
        hex.setMode(.hex)
        check(
            (try? hex.read(0..<1)) == Data(typed.utf8),
            "Hex shows the byte typed in Text")
        hex.setMode(.text)
        await hex.finishTextLoad()
        await undoAndRedoInText(check, hex: hex, window: window, typed: typed, original: original)
    }

    /// D-e: Edit > Undo and Redo as the menu sends them (validated, then sent down the
    /// responder chain from the focused text view) take back and bring back what was typed
    /// in Text.
    private func undoAndRedoInText(
        _ check: (Bool, String) -> Void, hex: EditorItem, window: NSWindow, typed: String,
        original: Data?
    ) async {
        guard let textView = hex.textView, window.makeFirstResponder(textView) else {
            return check(false, "the text view takes focus")
        }
        let undo = #selector(HexEditorActions.undo(_:))
        let redo = #selector(HexEditorActions.redo(_:))
        func sendAsMenu(_ action: Selector, title: String) -> String? {
            let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
            let target = CommandDispatcher.target(for: action, in: window)
            guard target === textView,
                (target as? NSMenuItemValidation)?.validateMenuItem(menuItem) == true
            else { return nil }
            NSApp.sendAction(action, to: target, from: nil)
            return menuItem.title
        }
        let undoTitle = sendAsMenu(undo, title: "Undo")
        await hex.finishTextLoad()
        check(
            undoTitle == "Undo Typing" && !textView.string.hasPrefix(typed) && !hex.isDirty
                && !hex.statusText.hasSuffix("Modified")
                && (try? hex.read(0..<hex.length)) == original
                && textView.selectedRange == NSRange(location: 0, length: 0),
            "Edit > Undo in Text restores the text and bytes, not Modified: \(hex.statusText)")
        let redoTitle = sendAsMenu(redo, title: "Redo")
        await hex.finishTextLoad()
        check(
            redoTitle == "Redo Typing" && textView.string.hasPrefix(typed) && hex.isDirty
                && textView.selectedRange == NSRange(location: typed.utf16.count, length: 0),
            "Edit > Redo in Text brings the typed key back with the caret after it")
        check(
            sendAsMenu(redo, title: "Redo") == nil, "Edit > Redo is disabled with nothing to redo")
        _ = sendAsMenu(undo, title: "Undo")
        await hex.finishTextLoad()
        check(
            !textView.string.hasPrefix(typed) && !hex.isDirty,
            "the file is put back for the checks that follow")
    }

    /// D-f: ⌘L in Text asks for a line and column in the real sheet and puts the caret there.
    private func goToLine(
        _ check: (Bool, String) -> Void, hex: EditorItem, window: NSWindow, textView: NSTextView
    ) async {
        check(press("l", modifiers: .command, in: window), "⌘L is handled in Text")
        var sheet: NSWindow?
        for _ in 0..<50 where sheet == nil {
            await settle(milliseconds: 20)
            sheet = window.attachedSheet
        }
        let field = sheet?.contentView.flatMap { Self.textField(in: $0) }
        check(
            field?.placeholderString == "1"
                && Self.button("Go", in: sheet?.contentView) != nil,
            "⌘L in Text opens the Go to Line sheet")
        field?.stringValue = " 1 : 2 "
        Self.button("Go", in: sheet?.contentView)?.performClick(nil)
        for _ in 0..<100 where window.attachedSheet != nil { await settle(milliseconds: 20) }
        check(
            textView.selectedRange == NSRange(location: 1, length: 0)
                && window.firstResponder === textView
                && hex.statusText.hasPrefix("Line 1, Column 2 · "),
            "Go to Line puts the caret on the line and column: \(hex.statusText)")
    }

    private static func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { textField(in: $0) }.first
    }

    /// D-g, D-j: Return in a CRLF file inserts CRLF and Tab a tab, through the real key path
    /// into the focused text view; Hex shows the bytes.
    func returnAndTabInText(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-return-\(UUID().uuidString).txt")
        guard (try? Data("ab\r\ncd\r\n".utf8).write(to: url)) != nil,
            let item = app.openFile(url)
        else { return check(false, "write and open the CRLF sample") }
        defer {
            try? FileManager.default.removeItem(at: url)
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        await item.finishTextLoad()
        guard item.mode == .text, let textView = item.textView, window.makeFirstResponder(textView)
        else { return check(false, "the CRLF sample opens in Text with the text view focused") }
        textView.setSelectedRange(NSRange(location: 1, length: 0))
        func send(_ key: String, keyCode: UInt16) {
            guard
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: key,
                    charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode)
            else { return check(false, "make a key event") }
            window.sendEvent(event)
        }
        send("\r", keyCode: 36)
        send("\t", keyCode: 48)
        item.setMode(.hex)
        let bytes = try? item.read(0..<item.length)
        check(
            bytes == Data("a\r\n\tb\r\ncd\r\n".utf8),
            "Return in a CRLF file inserts CRLF and Tab a tab: \(String(describing: bytes))")
    }

    /// D-g: a key typed at the end of a file without a final line ending brings the file's
    /// line ending along, through the real key path; Hex shows the bytes.
    func finalLineEndingInText(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-final-ending-\(UUID().uuidString).txt")
        guard (try? Data("ab\r\ncd".utf8).write(to: url)) != nil, let item = app.openFile(url)
        else { return check(false, "write and open the sample without a final line ending") }
        defer {
            try? FileManager.default.removeItem(at: url)
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        await item.finishTextLoad()
        guard item.mode == .text, let textView = item.textView, window.makeFirstResponder(textView)
        else { return check(false, "the sample opens in Text with the text view focused") }
        textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
        let keyX: UInt16 = 7
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "x",
                charactersIgnoringModifiers: "x", isARepeat: false, keyCode: keyX)
        else { return check(false, "make a key event") }
        window.sendEvent(event)
        let cursorBeforeEnding = NSRange(location: "ab\r\ncdx".utf16.count, length: 0)
        check(
            textView.string == "ab\r\ncdx\r\n" && textView.selectedRange == cursorBeforeEnding,
            "typing at the end adds the line ending with the cursor before it")
        item.setMode(.hex)
        let bytes = try? item.read(0..<item.length)
        check(
            bytes == Data("ab\r\ncdx\r\n".utf8),
            "the file got the typed character and its CRLF: \(String(describing: bytes))")
    }

    /// D-f: a new tab opens in Text for a text file and Hex for a binary one, and a
    /// restored tab keeps its mode.
    func defaultModes(_ check: (Bool, String) -> Void) async {
        let folder = FileManager.default.temporaryDirectory
        let suffix = UUID().uuidString
        await markdownSourceEditing(check, folder: folder)
        await structuredTextHighlighting(check, folder: folder)
        let textURL = folder.appendingPathComponent("smoke-mode-\(suffix).txt")
        let binaryURL = folder.appendingPathComponent("smoke-mode-\(suffix).bin")
        let sample = Data("hello\n".utf8)
        guard (try? sample.write(to: textURL)) != nil, (try? sample.write(to: binaryURL)) != nil
        else { return check(false, "write the default mode samples") }
        defer {
            try? FileManager.default.removeItem(at: textURL)
            try? FileManager.default.removeItem(at: binaryURL)
        }
        guard let text = app.openFile(textURL), let binary = app.openFile(binaryURL) else {
            return check(false, "the default mode samples open")
        }
        defer {
            for item in [text, binary] {
                item.willClose()
                app.controller(containing: item.id)?.layout.remove(item.id)
            }
        }
        await text.finishTextLoad()
        check(text.mode == .text && text.textView?.string == "hello\n", "a text file opens in Text")
        check(binary.mode == .hex, "a binary file opens in Hex")
        guard let state = text.restorableState, let saved = EditorItem.editorState(from: state)
        else { return check(false, "capture the text tab's state") }
        text.setMode(.hex)
        let restored = EditorItem(session: text.session)
        restored.restoreView(saved)
        await restored.finishTextLoad()
        check(restored.mode == .text, "a restored tab keeps Text")
    }

    func press(
        _ key: String, modifiers: NSEvent.ModifierFlags, in window: NSWindow
    )
        -> Bool
    {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0)
        else { return false }
        return app.dispatcher.handle(event, in: window)
    }

    /// Whether the visible text view has more than one colour: a laid-out but undrawn
    /// view is one flat background.
    func drawsText(_ view: NSView) -> Bool {
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.visibleRect) else {
            return false
        }
        view.cacheDisplay(in: view.visibleRect, to: image)
        guard let first = image.colorAt(x: 0, y: 0) else { return false }
        return (0..<image.pixelsHigh).contains { y in
            (0..<image.pixelsWide).contains { x in image.colorAt(x: x, y: y) != first }
        }
    }
}
