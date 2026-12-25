import AppKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

/// Replace in the text mode in the running app (D72, docs/spec/editors.md#in-file-find-and-replace): the real find
/// bar's replace row opened with ⌥⌘F, Replace, Replace & Find, then Replace All with a regex
/// template, and one undo for Replace All.
extension SmokeTest {
    func replaceInText(_ check: (Bool, String) -> Void, window: NSWindow) async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-text-replace-\(UUID().uuidString).txt")
        let sample = "cat 1\ncat 2\ncat 3\ncat 4\n"
        guard (try? Data(sample.utf8).write(to: url)) != nil, let item = app.openFile(url)
        else { return check(false, "write and open the text Replace sample") }
        defer {
            try? FileManager.default.removeItem(at: url)
            item.willClose()
            app.controller(containing: item.id)?.layout.remove(item.id)
        }
        await item.finishTextLoad()
        let root = item.viewController.view
        guard item.mode == .text, let textView = item.textView, window.makeFirstResponder(textView)
        else { return check(false, "the sample opens in Text") }
        check(dispatch(KeyChord("f", [.command, .option]), in: window), "⌥⌘F is handled in Text")
        guard let field = Self.view(in: root, id: "findField") as? NSSearchField,
            let replacement = Self.view(in: root, id: "replaceField") as? NSTextField,
            let regex = Self.view(in: root, id: "findRegularExpression") as? NSButton,
            let replace = app.registry.command(.editorReplace),
            let replaceAndFind = app.registry.command(.editorReplaceAndFind),
            let replaceAll = app.registry.command(.editorReplaceAll)
        else {
            return check(false, "the sample opens in Text with a find bar and Replace commands")
        }
        func bytes() -> String? {
            (try? item.read(0..<item.length)).map { String(decoding: $0, as: UTF8.self) }
        }

        check(!replacement.isHidden, "⌥⌘F shows the replace row in Text")
        field.stringValue = "cat"
        replacement.stringValue = "dog"
        check(app.dispatcher.perform(replace, in: window), "Replace runs in Text")
        await waitFor { textView.selectedRange() == NSRange(location: 0, length: 3) }
        check(
            textView.selectedRange() == NSRange(location: 0, length: 3) && bytes() == sample,
            "Replace with no match selected finds the first one")
        check(app.dispatcher.perform(replace, in: window), "Replace runs on the match")
        await waitFor { bytes() != sample }
        let afterReplace = "dog 1\ncat 2\ncat 3\ncat 4\n"
        check(bytes() == afterReplace, "Replace writes the bytes: \(bytes() ?? "unreadable")")

        check(app.dispatcher.perform(replaceAndFind, in: window), "Replace & Find runs")
        await waitFor { textView.selectedRange().location == 6 }
        check(
            textView.selectedRange() == NSRange(location: 6, length: 3),
            "Replace & Find with no match selected finds the next one")
        check(
            app.dispatcher.perform(replaceAndFind, in: window), "Replace & Find runs on the match")
        await waitFor { textView.selectedRange().location == 12 }
        check(
            bytes() == "dog 1\ndog 2\ncat 3\ncat 4\n"
                && textView.selectedRange() == NSRange(location: 12, length: 3),
            "Replace & Find replaces and selects the next match: \(bytes() ?? "unreadable")")

        let beforeAll = "dog 1\ndog 2\ncat 3\ncat 4\n"
        regex.performClick(nil)
        field.stringValue = "(cat) (\\d)"
        replacement.stringValue = "$2 $1"
        check(app.dispatcher.perform(replaceAll, in: window), "Replace All runs in Text")
        let afterAll = "dog 1\ndog 2\n3 cat\n4 cat\n"
        await waitFor { bytes() == afterAll }
        check(bytes() == afterAll, "Replace All with $1 templates writes the bytes")
        await item.finishTextLoad()
        check(textView.string == afterAll, "the text view shows the Replace All result")

        await sendEditMenu(#selector(HexEditorActions.undo(_:)), in: window, item: item)
        check(bytes() == beforeAll, "one undo reverts all of Replace All")
        check(dispatch(.escape, in: window), "Esc closes the find bar")
        await droppingAFileOnText(check, textView: textView, window: window)
    }
}
