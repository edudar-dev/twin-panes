import AppKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

/// Find in the text mode in the running app (docs/spec/editors.md#in-file-find-and-replace): the real find bar
/// opened with ⌘F, Find Next, Find All's count and highlights, and the option checkboxes.
extension SmokeTest {
    func findInText(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-text-find-\(UUID().uuidString).txt")
        let sample = "One fish, two fish.\nBLUE FISH\nfishing\n"
        guard (try? Data(sample.utf8).write(to: url)) != nil, let item = app.openFile(url)
        else { return check(false, "write and open the text Find sample") }
        defer {
            try? FileManager.default.removeItem(at: url)
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        await item.finishTextLoad()
        let root = item.viewController.view
        guard item.mode == .text, let textView = item.textView, window.makeFirstResponder(textView)
        else { return check(false, "the sample opens in Text") }
        check(dispatch(KeyChord("f", .command), in: window), "⌘F opens the find bar in Text")
        guard let field = Self.view(in: root, id: "findField") as? NSSearchField,
            let status = Self.view(in: root, id: "findStatus") as? NSTextField,
            let ignoreCase = Self.view(in: root, id: "findIgnoreCase") as? NSButton,
            let wholeWord = Self.view(in: root, id: "findWholeWord") as? NSButton,
            let regex = Self.view(in: root, id: "findRegularExpression") as? NSButton
        else { return check(false, "the sample opens in Text with a find bar") }

        check(
            !wholeWord.isHidden && !regex.isHidden && !ignoreCase.isHidden,
            "Text shows Ignore Case, Whole Word and Regular Expression")
        field.stringValue = "fish"
        field.sendAction(field.action, to: field.target)
        for _ in 0..<50 where textView.selectedRange().length == 0 {
            await settle(milliseconds: 20)
        }
        check(
            textView.selectedRange() == NSRange(location: 4, length: 4),
            "Return in the field selects the first match in the text view")

        if let findAll = app.registry.command(.editorFindAll) {
            check(app.dispatcher.perform(findAll, in: window), "Find All runs in Text")
        }
        for _ in 0..<50 where !status.stringValue.contains("of") { await settle(milliseconds: 20) }
        check(status.stringValue == "1 of 3", "Find All counts the matches: \(status.stringValue)")
        let highlights = item.textHighlightCount
        check(highlights == 3, "Find All highlights every match: \(highlights)")

        ignoreCase.performClick(nil)
        check(
            item.textHighlightCount == 0,
            "changing an option drops the highlights")
        if let findAll = app.registry.command(.editorFindAll) {
            _ = app.dispatcher.perform(findAll, in: window)
        }
        for _ in 0..<50 where !status.stringValue.contains("of") { await settle(milliseconds: 20) }
        check(
            status.stringValue == "1 of 4", "Ignore Case finds BLUE FISH too: \(status.stringValue)"
        )

        wholeWord.performClick(nil)
        if let findAll = app.registry.command(.editorFindAll) {
            _ = app.dispatcher.perform(findAll, in: window)
        }
        for _ in 0..<50 where !status.stringValue.contains("of") { await settle(milliseconds: 20) }
        check(
            status.stringValue == "1 of 3", "Whole Word leaves out fishing: \(status.stringValue)")
        check(dispatch(.escape, in: window), "Esc in the find field is handled")
        check(
            item.textHighlightCount == 0
                && window.firstResponder === textView,
            "closing the bar drops the highlights and returns focus to the text")
    }
}
