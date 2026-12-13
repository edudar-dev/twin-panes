import AppKit
import EditorKit

extension SmokeTest {
    func markdownSourceEditing(_ check: (Bool, String) -> Void, folder: URL) async {
        let url = folder.appendingPathComponent("Source Sample.md")
        let itemCount = 80
        let numberedList = (1...itemCount).map { "\($0). **Task**\n" }.joined()
        let codeBlock = String(repeating: "let my_long_test_variable_name = 0\n", count: itemCount)
        let source = """
            # Notes

            > A short project update

            Edit **source** and `code`.
            See [the guide](https://example.com).

            - [x] First draft
            - Review edits

            """ + "\n" + numberedList + "\n```\n" + codeBlock + "```\n"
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
        guard
            let switcher = Self.view(in: item.viewController.view, id: "editorMode")
                as? NSSegmentedControl,
            let markdownSegment = (0..<switcher.segmentCount).first(where: {
                switcher.label(forSegment: $0) == "Markdown"
            })
        else { return check(false, "the editor switcher offers Markdown") }
        check(switcher.selectedSegment == markdownSegment, "the switcher shows Markdown selected")
        for _ in 0..<100 where !markdownHeadingIsColored(text) {
            await settle(milliseconds: 20)
        }
        check(markdownHeadingIsColored(text), "Markdown draws its source colors")
        let savedAppearance = window.appearance
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: appearance)
            window.layoutIfNeeded()
            check(markdownHeadingIsColored(text), "Markdown draws in \(appearance.rawValue)")
        }
        window.appearance = savedAppearance
        text.insertText("Edited ", replacementRange: NSRange(location: 2, length: 0))
        let expected = source.replacingOccurrences(of: "Notes", with: "Edited Notes")
        let controlCommand: NSEvent.ModifierFlags = [.control, .command]
        check(press("t", modifiers: controlCommand, in: window), "switch Markdown to Text")
        check(
            item.mode == .text && item.textView === text, "Markdown and Text share the source view")
        check(press("h", modifiers: controlCommand, in: window), "switch Text to Hex")
        check(item.mode == .hex && item.canUndo, "Hex keeps the Markdown edit history")
        switcher.selectedSegment = markdownSegment
        switcher.sendAction(switcher.action, to: switcher.target)
        check(item.mode == .markdown, "the editor switcher enters Markdown from Hex")
        await item.finishTextLoad()
        check(item.mode == .markdown && text.string == expected, "Markdown keeps the edit")
        check(press("t", modifiers: controlCommand, in: window), "return to Text")
        check(press("m", modifiers: controlCommand, in: window), "⌃⌘M returns to Markdown")
        do {
            try await item.save()
            await item.finishSaving()
            let saved = try Data(contentsOf: url)
            check(saved == Data(expected.utf8), "Markdown source edits save as bytes")
        } catch {
            check(false, "save Markdown source edits: \(error.localizedDescription)")
        }
    }

    private func markdownHeadingIsColored(_ textView: NSTextView) -> Bool {
        guard drawsText(textView), let layout = textView.textLayoutManager else { return false }
        var isColored = false
        layout.enumerateRenderingAttributes(from: layout.documentRange.location, reverse: false) {
            _, attributes, range in
            isColored =
                attributes[.foregroundColor] != nil
                && range.location.compare(layout.documentRange.location) == .orderedSame
            return false
        }
        return isColored
    }
}
