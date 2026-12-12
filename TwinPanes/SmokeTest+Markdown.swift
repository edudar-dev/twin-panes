import AppKit
import EditorKit

extension SmokeTest {
    func markdownSourceEditing(_ check: (Bool, String) -> Void, folder: URL) async {
        let url = folder.appendingPathComponent("Source Sample.md")
        let source = "# Notes\n\nEdit **source** and `code`.\n"
        do {
            try Data(source.utf8).write(to: url, options: .withoutOverwriting)
        } catch {
            return check(false, "write the Markdown source fixture")
        }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let item = app.openFile(url),
            let host = app.controller(containing: item.id), let window = host.window
        else { return check(false, "open the Markdown source fixture in the editor") }
        defer {
            item.willClose()
            host.layout.remove(item.id)
        }
        await item.finishTextLoad()
        window.layoutIfNeeded()
        guard item.mode == .markdown, let text = item.textView,
            window.makeFirstResponder(text)
        else { return check(false, "Markdown opens as a focused editable source view") }
        check(drawsText(text), "Markdown source draws in the editor")
        text.insertText("Edited ", replacementRange: NSRange(location: 2, length: 0))
        let expected = source.replacingOccurrences(of: "Notes", with: "Edited Notes")
        let controlCommand: NSEvent.ModifierFlags = [.control, .command]
        check(press("t", modifiers: controlCommand, in: window), "switch Markdown to Text")
        check(
            item.mode == .text && item.textView === text, "Markdown and Text share the source view")
        check(press("h", modifiers: controlCommand, in: window), "switch Text to Hex")
        check(item.mode == .hex && item.canUndo, "Hex keeps the Markdown edit history")
        check(press("m", modifiers: controlCommand, in: window), "switch Hex to Markdown")
        await item.finishTextLoad()
        check(item.mode == .markdown && text.string == expected, "Markdown keeps the edit")
        do {
            try await item.save()
            await item.finishSaving()
            let saved = try Data(contentsOf: url)
            check(saved == Data(expected.utf8), "Markdown source edits save as bytes")
        } catch {
            check(false, "save Markdown source edits: \(error.localizedDescription)")
        }
    }
}
