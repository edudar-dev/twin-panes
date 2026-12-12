import AppKit
import EditorKit
import TwinPanesCore

/// The large-text viewer in the running app (docs/plans/M9b.md, D-b, D-g): ⌃⌘T on a file
/// over the size limit shows it, laid out and drawn, and the banner's button leads back.
extension SmokeTest {
    func largeTextViewer(_ check: (Bool, String) -> Void, window: NSWindow) async {
        // Numbered lines of one length, just over the 16 MiB limit in all.
        let lineCount = 220_000
        let filler = " the quick brown fox jumps over the lazy dog, again and again and again\n"
        let line = { @Sendable (number: Int) in String(format: "%07d", number) + filler }
        let lineByteCount = UInt64(line(0).utf8.count)
        let shownLine = 150_000
        let start = UInt64(shownLine) * lineByteCount
        let selected = start..<(start + lineByteCount - 1)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-large-text-\(UUID().uuidString).log")
        let written = await Task.detached {
            (try? Data((0..<lineCount).map(line).joined().utf8).write(to: url)) != nil
        }.value
        defer { try? FileManager.default.removeItem(at: url) }
        guard written, let item = app.openFile(url) else {
            return check(false, "write and open a file over the text-editing limit")
        }
        defer { discardLargeText(item) }
        await item.finishTextLoad()
        check(item.mode == .text && item.textView == nil, "a large text file opens in the viewer")
        item.setMode(.hex)
        window.layoutIfNeeded()
        item.hexView.select(selected)
        let controlCommand: NSEvent.ModifierFlags = [.control, .command]
        check(press("t", modifiers: controlCommand, in: window), "⌃⌘T is handled on a large file")
        await item.finishTextLoad()
        window.layoutIfNeeded()
        guard item.mode == .text, let surface = window.firstResponder as? NSView,
            surface !== item.hexView, item.textView == nil
        else { return check(false, "a file over the limit shows the large-text viewer") }
        let root = item.viewController.view
        let centre = surface.convert(
            NSPoint(x: surface.bounds.midX, y: surface.bounds.midY), to: nil)
        check(
            item.hexView.isHidden && surface.frame.height > root.frame.height / 2
                && window.contentView?.hitTest(centre) === surface,
            "the viewer fills the editor and receives clicks")
        check(
            Self.label("Read-only viewer (file exceeds 16 MiB text-editing limit)", in: root)
                && Self.button("Edit in Hex", in: root) != nil,
            "the banner says why the file is read-only and offers Edit in Hex")
        let copied = await copiedText(from: surface, expecting: String(line(shownLine).dropLast()))
        check(copied, "the viewer reads the file and Copy takes the selection made in Hex")
        if let state = item.restorableState, let saved = EditorItem.editorState(from: state) {
            let restored = EditorItem(session: item.session)
            restored.restoreView(saved)
            await restored.finishTextLoad()
            check(
                restored.mode == .text && restored.textView == nil,
                "a large-text tab restores in the viewer")
            restored.setMode(.hex)
            check(
                restored.hexView.selection.range == selected,
                "a restored large-text selection carries to Hex")
            restored.willClose()
        } else {
            check(false, "capture the large-text tab for restoration")
        }
        check(drawsText(surface), "the viewer draws glyphs")
        check(press("f", modifiers: .command, in: window), "Find opens in the viewer")
        if let field = Self.view(in: root, id: "findField") as? NSSearchField,
            let status = Self.view(in: root, id: "findStatus") as? NSTextField
        {
            field.stringValue = String(format: "%07d", shownLine)
            field.sendAction(field.action, to: field.target)
            for _ in 0..<200 where !status.stringValue.hasPrefix("Found") {
                await settle(milliseconds: 20)
            }
            check(status.stringValue.hasPrefix("Found"), "Find searches the large-text snapshot")

        } else {
            check(false, "the viewer has a find field and status")
        }
        check(press("\u{1b}", modifiers: [], in: window), "Escape closes Find")
        check(!press("z", modifiers: .command, in: window), "Undo is off in the viewer")
        Self.button("Edit in Hex", in: root)?.performClick(nil)
        check(
            item.mode == .hex && window.firstResponder === item.hexView
                && item.hexView.selection.range == start..<(start + 7),
            "Edit in Hex returns to Hex with the found selection")
        item.hexView.go(to: start)
        item.hexView.insertText("21")
        item.hexView.select(start..<(start + lineByteCount))
        check(press("t", modifiers: controlCommand, in: window), "⌃⌘T returns to the viewer")
        await item.finishTextLoad()
        let edited = await copiedText(from: surface, expecting: "!" + line(shownLine).dropLast())
        check(edited, "the viewer shows a byte typed in Hex")
        await longLineViewer(check)
    }

    private func longLineViewer(_ check: (Bool, String) -> Void) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-long-line-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        guard
            (try? Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount + 1).write(
                to: url)) != nil,
            let item = app.openFile(url)
        else { return check(false, "write and open a long-line file") }
        defer { discardLargeText(item) }
        await item.finishTextLoad()
        check(
            item.mode == .text && item.textView == nil
                && Self.label(
                    "Read-only viewer (line exceeds 64 KiB text-editing limit)",
                    in: item.viewController.view),
            "a long-line text file opens in the viewer")
    }

    /// Whether Copy puts `expected` on the pasteboard, asked until the viewer has the text.
    private func copiedText(from surface: NSView, expecting expected: String) async -> Bool {
        for _ in 0..<200 {
            NSPasteboard.general.clearContents()
            NSApp.sendAction(#selector(NSText.copy(_:)), to: surface, from: nil)
            await settle(milliseconds: 20)
            if NSPasteboard.general.string(forType: .string) == expected { return true }
        }
        return false
    }

    private static func label(_ text: String, in view: NSView) -> Bool {
        (view as? NSTextField)?.stringValue == text && !view.isHiddenOrHasHiddenAncestor
            || view.subviews.contains { label(text, in: $0) }
    }

    private func discardLargeText(_ item: EditorItem) {
        item.discardChanges()
        item.willClose()
        app.controller(containing: item.id)?.layout.remove(item.id)
    }
}
