import AppKit
import BrowserKit
import EditorKit
import TextEditKit
import WorkspaceKit

/// What the Follow smoke checks write.
private enum FollowSmoke {
    static let lineCount = 400
    /// Over the editable-text limit, so that the read-only viewer shows it.
    static let largeLineCount = 2_000_000
    /// Appends made faster than the app reads them.
    static let burstWrites = 100
    static let burstIntervalMilliseconds = 5
}

extension SmokeTest {
    /// Follow keeps the end of a growing file in view (docs/spec/editors.md#following-a-file).
    func followFile(_ check: (Bool, String) -> Void, in first: MainWindowController) async {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-follow-\(UUID().uuidString)", isDirectory: true)
        guard
            (try? FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)) != nil
        else { return check(false, "create the Follow smoke directory") }
        defer { try? FileManager.default.removeItem(at: folder) }
        await followEditableText(check, url: folder.appendingPathComponent("app.log"))
        await followLargeText(check, url: folder.appendingPathComponent("large.log"))
        await followQuickView(check, url: folder.appendingPathComponent("view.log"), in: first)
        first.window?.makeKeyAndOrderFront(nil)
    }

    private func followEditableText(_ check: (Bool, String) -> Void, url: URL) async {
        guard writeLines(FollowSmoke.lineCount, to: url), let item = app.openFile(url),
            let host = app.controller(containing: item.id), let window = host.window
        else { return check(false, "open a log to follow") }
        defer {
            item.willClose()
            host.layout.remove(item.id)
        }
        await item.finishTextLoad()
        window.layoutIfNeeded()
        guard let text = item.textView, let clip = text.enclosingScrollView?.contentView,
            let button = Self.view(in: item.viewController.view, id: "editorFollow") as? NSButton
        else { return check(false, "a log opens in Text mode with a Follow toggle") }
        check(button.state == .off && !item.isFollowing, "Follow starts off")
        button.performClick(nil)
        let isAtEnd: () -> Bool = {
            clip.bounds.maxY >= text.frame.maxY - clip.bounds.height / 2
        }
        check(item.isFollowing && isAtEnd(), "Follow jumps to the end of the file")
        let dots = { Self.view(in: item.viewController.view, id: "waitingDots") }
        check(
            await waitUntil { dots()?.isHidden == false },
            "a followed file at its end shows the waiting dots")

        append("first appended line\n", to: url)
        check(
            await waitUntil { text.string.hasSuffix("first appended line\n") },
            "a line another process appends appears in the followed tab")
        check(isAtEnd(), "the view stays at the end")

        clip.scroll(to: .zero)
        check(dots()?.isHidden == true, "scrolling up hides the waiting dots")
        let held = clip.bounds.origin.y
        append("second appended line\n", to: url)
        check(
            await waitUntil { text.string.hasSuffix("second appended line\n") },
            "a followed file still loads while the view is scrolled up")
        check(
            clip.bounds.origin.y == held && !isAtEnd(),
            "a view scrolled up keeps its place (\(held) then \(clip.bounds.origin.y))")
        // A smoke run never becomes the active app, so the marks wait to be seen.
        let marks = { Self.view(in: item.viewController.view, id: "newRowMarks") }
        check(await waitUntil { marks() != nil }, "an appended line is marked as new")
        let toEnd = Self.view(in: item.viewController.view, id: "scrollToEnd") as? NSButton
        check(
            toEnd?.isHidden == false && (toEnd?.frame.width ?? 0) > 0,
            "a paused view offers Scroll to End")
        toEnd?.performClick(nil)
        check(toEnd?.isHidden == true && isAtEnd(), "Scroll to End returns to the end")
        append("third appended line\n", to: url)
        check(
            await waitUntil { text.string.hasSuffix("third appended line\n") && isAtEnd() },
            "following resumes after Scroll to End")
        check(dots()?.isHidden == false, "the waiting dots return at the end")
        button.performClick(nil)
        check(dots()?.isHidden == true, "Follow off hides the waiting dots")
        check(marks() == nil, "Follow off clears the new-row marks")
        button.performClick(nil)

        check(writeLines(1, to: url), "truncate the followed log")
        check(
            await waitUntil { text.string == "line 0\n" }, "a truncated log is read again")
        let rotated = url.appendingPathExtension("1")
        try? FileManager.default.moveItem(at: url, to: rotated)
        check(writeLines(2, to: url), "recreate the rotated log")
        check(
            await waitUntil { text.string == "line 0\nline 1\n" },
            "a rotated log is followed at its path")
    }

    private func followLargeText(_ check: (Bool, String) -> Void, url: URL) async {
        guard writeLines(FollowSmoke.largeLineCount, to: url), let item = app.openFile(url),
            let host = app.controller(containing: item.id), let window = host.window
        else { return check(false, "open a large log to follow") }
        defer {
            item.willClose()
            host.layout.remove(item.id)
        }
        await item.finishTextLoad()
        window.layoutIfNeeded()
        guard
            item.preferredFirstResponder?.tryToPerform(
                #selector(HexEditorActions.toggleFollow(_:)), with: nil) == true,
            item.isFollowing
        else { return check(false, "View › Follow turns following on for a large log") }
        let gate = StallGate(smoke: self)
        defer { gate.close() }
        await gate.check("following rapid writes to a large log", check) {
            for _ in 0..<FollowSmoke.burstWrites {
                append("burst\n", to: url)
                await settle(milliseconds: FollowSmoke.burstIntervalMilliseconds)
            }
            append("last line\n", to: url)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            check(
                await waitUntil {
                    item.length == size.map(UInt64.init) && item.isViewingTextEnd
                }, "a large log shows its appended end")
        }
    }

    private func followQuickView(
        _ check: (Bool, String) -> Void, url: URL, in controller: MainWindowController
    ) async {
        guard writeLines(FollowSmoke.lineCount, to: url), let window = controller.window,
            let browser = controller.layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let table = browser.preferredFirstResponder as? NSTableView
        else { return check(false, "browse to a log to follow in Quick View") }
        let savedFolder = browser.folder
        defer { browser.go(to: savedFolder) }
        browser.go(to: url.deletingLastPathComponent())
        await browser.listed()
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        select(name: url.lastPathComponent, in: browser, table: table)
        _ = dispatch(.function(3), in: window)
        guard let view = controller.layout.selectedItem(in: .rightPanel) as? QuickViewItem
        else { return check(false, "F3 opens Quick View on the log") }
        defer {
            view.willClose()
            controller.layout.remove(view.id)
            controller.layout.select(browser.id)
            window.makeFirstResponder(table)
        }
        guard
            let modes = Self.view(in: view.viewController.view, id: "quickViewModeControl")
                as? NSSegmentedControl,
            let textMode = (0..<modes.segmentCount).first(where: {
                modes.label(forSegment: $0) == "Text"
            })
        else { return check(false, "Quick View offers Text mode for a log") }
        modes.selectedSegment = textMode
        _ = modes.sendAction(modes.action, to: modes.target)
        window.layoutIfNeeded()
        check(
            await copiedQuickViewText(view) { $0.hasPrefix("line 0\n") } != nil,
            "Quick View shows the log in Text mode")
        check(
            view.preferredFirstResponder?.tryToPerform(
                #selector(HexEditorActions.toggleFollow(_:)), with: nil) == true
                && view.followsFile,
            "View › Follow turns following on for Quick View")
        append("appended line\n", to: url)
        check(
            await copiedQuickViewText(view) { $0.hasSuffix("appended line\n") } != nil,
            "Quick View shows a line appended to the followed file")
        let button =
            Self.view(in: view.viewController.view, id: "quickViewFollow") as? NSButton
        check(button?.state == .on, "the Follow toggle shows following")
        button?.performClick(nil)
        check(
            button?.state == .off && !view.followsFile, "the Follow toggle turns following off")
        button?.performClick(nil)
        check(
            button?.state == .on && view.followsFile, "the Follow toggle turns following on")
    }

    private func writeLines(_ count: Int, to url: URL) -> Bool {
        let text = (0..<count).map { "line \($0)\n" }.joined()
        return (try? Data(text.utf8).write(to: url)) != nil
    }

    /// Appends as another process would, with no file coordination.
    private func append(_ text: String, to url: URL) {
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(text.utf8))
    }
}
