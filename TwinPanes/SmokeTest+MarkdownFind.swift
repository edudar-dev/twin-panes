import AppKit
import EditorKit
import TextEditKit
import TwinPanesCore
import WorkspaceKit

/// Find and Replace in the Markdown Split layout in the running app
/// (docs/spec/editors.md#in-file-find-and-replace): the Source's inline bar drives the
/// text, a match that scrolls the Source scrolls the preview, Replace All is one undo step
/// and saves the other bytes untouched, and a layout switch keeps the field's text but
/// drops the results.
extension SmokeTest {
    /// The fixture's code block repeats this identifier far below the first screen.
    private static let lowMatchPattern = "my_long_test_variable_name"
    /// The fixture's task list repeats this word, so Replace All has many matches.
    private static let repeatedWord = "Task"
    private static let replacementWord = "Chore"
    /// The preview's offset when the Source is at its top is the page margin, not zero.
    private static let previewTopLimit = 100.0

    func verifyMarkdownSplitFindReplace(
        _ check: (Bool, String) -> Void, tab: MarkdownSmokeTab, preview: MarkdownPreviewView
    ) async {
        let item = tab.item, window = tab.window, text = tab.text
        let root = item.viewController.view
        guard item.markdownLayout == .split, window.makeFirstResponder(text),
            let field = Self.view(in: root, id: "findField") as? NSSearchField,
            let replacement = Self.view(in: root, id: "replaceField") as? NSSearchField,
            let options = Self.view(in: root, id: "findOptions") as? NSSegmentedControl,
            let status = Self.view(in: root, id: "findStatus") as? NSTextField,
            let findNext = app.registry.command(.editorFindNext),
            let findAll = app.registry.command(.editorFindAll),
            let replace = app.registry.command(.editorReplace),
            let replaceAll = app.registry.command(.editorReplaceAll)
        else { return check(false, "Split has a find bar with Find and Replace commands") }

        check(dispatch(KeyChord("f", [.command, .option]), in: window), "⌥⌘F is handled in Split")
        check(!replacement.isHidden, "⌥⌘F shows the replace row in Split")

        // A match below the first screen scrolls the Source, and the preview follows.
        text.scroll(.zero)
        let previewAtTop = await waitUntil {
            await Self.previewScrollY(preview) < Self.previewTopLimit
        }
        check(previewAtTop, "the preview follows the Source to the top before the search")
        let previewBefore = await Self.previewScrollY(preview)
        let sourceBefore = text.visibleRect.minY
        field.stringValue = Self.lowMatchPattern
        check(app.dispatcher.perform(findNext, in: window), "Find Next runs in Split")
        await waitFor { text.selectedRange().length > 0 }
        let selected = (text.string as NSString).substring(with: text.selectedRange())
        check(selected == Self.lowMatchPattern, "Find Next selects the match in the Source")
        let followed = await waitUntil {
            guard text.visibleRect.minY > sourceBefore else { return false }
            return await Self.previewScrollY(preview) > previewBefore
        }
        check(followed, "a match that scrolls the Source scrolls the preview")

        // Replace All is one undo step, shows in the preview, and saves only its matches.
        let before = text.string
        let expected = before.replacingOccurrences(
            of: Self.repeatedWord, with: Self.replacementWord)
        check(expected != before, "the fixture has matches for Replace All")
        let undoStepsBefore = item.session.undoStack.undoCount
        field.stringValue = Self.repeatedWord
        replacement.stringValue = Self.replacementWord
        check(app.dispatcher.perform(replaceAll, in: window), "Replace All runs in Split")
        await waitFor { text.string == expected }
        check(text.string == expected, "Replace All rewrites the Source in Split")
        check(
            item.session.undoStack.undoCount == undoStepsBefore + 1,
            "Replace All in Split is one undo step")
        await item.finishMarkdownPreviewUpdates()
        let rendered = await waitUntil {
            await Self.previewText(preview).contains(Self.replacementWord)
        }
        check(rendered, "the preview shows the Replace All result")
        do {
            try await item.save()
            await item.finishSaving()
            check(
                try Data(contentsOf: item.url) == Data(expected.utf8),
                "saving after Replace All writes the Source with only the matches changed")
        } catch {
            check(false, "save after Replace All in Split: \(error.localizedDescription)")
        }
        await sendEditMenu(#selector(HexEditorActions.undo(_:)), in: window, item: item)
        check(text.string == before, "one undo reverts all of Replace All in Split")

        // Replace finds first, then replaces the selected match.
        text.setSelectedRange(NSRange(location: 0, length: 0))
        check(app.dispatcher.perform(replace, in: window), "Replace runs in Split")
        await waitFor { text.selectedRange().length > 0 }
        let firstMatch = text.selectedRange()
        check(
            (text.string as NSString).substring(with: text.selectedRange()) == Self.repeatedWord
                && text.string == before,
            "Replace with no match selected only finds the first one in Split")
        check(app.dispatcher.perform(replace, in: window), "Replace runs on the match in Split")
        await waitFor { text.string != before }
        var expectedOne = before as NSString
        expectedOne =
            expectedOne.replacingCharacters(in: firstMatch, with: Self.replacementWord)
            as NSString
        check(text.string == expectedOne as String, "Replace replaces the selected match in Split")
        await sendEditMenu(#selector(HexEditorActions.undo(_:)), in: window, item: item)
        check(text.string == before, "one undo reverts Replace in Split")

        // A layout switch keeps the field's text and drops the results.
        check(app.dispatcher.perform(findAll, in: window), "Find All runs in Split")
        await waitFor { !status.stringValue.isEmpty }
        check(!status.stringValue.isEmpty, "Find All reports its matches in Split")
        for layout in [MarkdownLayout.preview, .source, .split] {
            item.setMarkdownLayout(layout)
            await item.finishMarkdownPreviewUpdates()
            check(
                field.stringValue == Self.repeatedWord && status.stringValue.isEmpty
                    && options.segmentCount == (layout == .preview ? 1 : 3),
                "switching to \(layout) keeps the find text and drops the results "
                    + "(\(field.stringValue), \(status.stringValue))")
        }
        _ = window.makeFirstResponder(field)
        check(
            dispatch(.escape, in: window) && field.isHiddenOrHasHiddenAncestor,
            "Esc closes the Split find bar")
    }
}
