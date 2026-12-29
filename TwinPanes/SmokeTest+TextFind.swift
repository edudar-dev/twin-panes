import AppKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

/// Find in the text mode in the running app (docs/spec/editors.md#in-file-find-and-replace): the real find bar
/// opened with ⌘F, Find Next, Find All's count and highlights, and the option segments.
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
            let options = Self.view(in: root, id: "findOptions") as? NSSegmentedControl,
            let close = Self.view(in: root, id: "closeFindBar") as? NSButton,
            let findAllButton = Self.button("Find All", in: root)
        else { return check(false, "the sample opens in Text with a find bar") }

        check(
            options.segmentCount == 3 && !options.isHidden,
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
        await findHighlightReachesTheScreen(
            check, textView: textView, sample: sample, match: "fish", occurrence: 2,
            expected: true, when: "after Find All (wrapped)")

        options.setSelected(true, forSegment: 0)
        options.sendAction(options.action, to: options.target)
        check(
            item.textHighlightCount == 0,
            "changing an option drops the highlights")
        await findHighlightReachesTheScreen(
            check, textView: textView, sample: sample, match: "fish", occurrence: 2,
            expected: false, when: "after clearing highlights (wrapped)")

        item.wrapsLines = false
        window.layoutIfNeeded()
        if let findAll = app.registry.command(.editorFindAll) {
            _ = app.dispatcher.perform(findAll, in: window)
        }
        for _ in 0..<50 where !status.stringValue.contains("of") { await settle(milliseconds: 20) }
        check(
            status.stringValue == "1 of 4", "Ignore Case finds BLUE FISH too: \(status.stringValue)"
        )
        await findHighlightReachesTheScreen(
            check, textView: textView, sample: sample, match: "fish", occurrence: 2,
            expected: true, when: "after Find All (unwrapped)")

        options.setSelected(true, forSegment: 1)
        options.sendAction(options.action, to: options.target)
        findAllButton.performClick(nil)
        for _ in 0..<50 where !status.stringValue.contains("of") { await settle(milliseconds: 20) }
        check(
            status.stringValue == "1 of 3", "Whole Word leaves out fishing: \(status.stringValue)")
        close.performClick(nil)
        check(
            field.isHiddenOrHasHiddenAncestor && item.textHighlightCount == 0
                && window.firstResponder === textView,
            "closing the bar drops the highlights and returns focus to the text")
        await findHighlightReachesTheScreen(
            check, textView: textView, sample: sample, match: "fish", occurrence: 2,
            expected: false, when: "after closing the bar (unwrapped)")
    }

    private func findHighlightReachesTheScreen(
        _ check: (Bool, String) -> Void, textView: NSTextView, sample: String, match: String,
        occurrence: Int, expected: Bool, when moment: String
    ) async {
        #if DEBUG
            await settle(milliseconds: MarkdownSmoke.displayPassMilliseconds)
            let ns = sample as NSString
            var search = NSRange(location: 0, length: ns.length)
            var found = NSRange(location: NSNotFound, length: 0)
            for _ in 0..<occurrence {
                found = ns.range(of: match, range: search)
                guard found.location != NSNotFound else { break }
                let next = NSMaxRange(found)
                search = NSRange(location: next, length: ns.length - next)
            }
            guard found.location != NSNotFound,
                let rect = matchRect(of: found, in: textView),
                let colored = showsColorOnScreen(textView, in: rect)
            else {
                check(false, "capture Find All highlight pixels \(moment)")
                return
            }
            check(
                colored == expected,
                "Find All highlight pixels \(expected ? "appear" : "clear") on screen \(moment)")
        #endif
    }

    private func matchRect(of range: NSRange, in textView: NSTextView) -> NSRect? {
        guard let layout = textView.textLayoutManager,
            let content = layout.textContentManager,
            let from = content.location(layout.documentRange.location, offsetBy: range.location),
            let to = content.location(from, offsetBy: range.length),
            let textRange = NSTextRange(location: from, end: to)
        else { return nil }
        var rect: NSRect?
        layout.enumerateTextSegments(
            in: textRange, type: .highlight, options: [.rangeNotRequired]
        ) { _, frame, _, _ in
            let shifted = frame.offsetBy(
                dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y)
            rect = rect.map { $0.union(shifted) } ?? shifted
            return true
        }
        return rect
    }
}
