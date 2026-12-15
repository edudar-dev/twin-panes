import AppKit
import EditorKit
import TextEditKit
import WorkspaceKit

extension SmokeTest {
    /// A saved EditorState v4 brings back the Markdown layout and the split divider position.
    func verifyMarkdownRestoration(_ check: (Bool, String) -> Void, tab: MarkdownSmokeTab) async {
        let item = tab.item
        guard let split = Self.firstSubview(ofType: NSSplitView.self, in: item.viewController.view)
        else { return check(false, "the Split layout has a split view") }
        let usableWidth = split.bounds.width - split.dividerThickness
        split.setPosition(round(usableWidth * MarkdownSmoke.splitFraction), ofDividerAt: 0)
        tab.window.layoutIfNeeded()
        guard let state = item.restorableState, let saved = EditorItem.editorState(from: state)
        else { return check(false, "save EditorState v4 for the Markdown tab") }
        let restored = EditorItem(session: item.session)
        app.configureEditor(restored)
        restored.restoreView(saved)
        await restored.finishTextLoad()
        defer { restored.willClose() }
        let fraction = restored.markdownSplitFraction
        check(
            restored.markdownLayout == .split
                && abs(fraction - MarkdownSmoke.splitFraction)
                    < MarkdownSmoke.splitFractionTolerance,
            "EditorState v4 restores markdownLayout and markdownSplitFraction (\(fraction))")
    }

    /// In a tab that is not Markdown, ⇧⌘P keeps toggling the workspace preview pane.
    func verifyPreviewShortcutScope(_ check: (Bool, String) -> Void, tab: MarkdownSmokeTab) async {
        let (host, window) = (tab.host, tab.window)
        let txtURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-nonmd-\(UUID().uuidString).txt")
        do {
            try Data("plain\n".utf8).write(to: txtURL)
        } catch {
            return check(false, "write the non-Markdown fixture")
        }
        defer { try? FileManager.default.removeItem(at: txtURL) }
        guard let txt = app.openFile(txtURL, in: host) else {
            return check(false, "open the non-Markdown fixture")
        }
        defer {
            txt.willClose()
            host.layout.remove(txt.id)
            host.layout.select(tab.item.id)
        }
        await txt.finishTextLoad()
        guard let textView = txt.textView, window.makeFirstResponder(textView) else {
            return check(false, "focus the non-Markdown text view")
        }
        let previewWasShown = host.frameController.isPreviewPaneShown
        check(
            dispatch(Self.togglePreviewChord, in: window)
                && host.frameController.isPreviewPaneShown != previewWasShown,
            "⇧⌘P toggles workspace preview pane in non-Markdown Text")
        if host.frameController.isPreviewPaneShown != previewWasShown {
            _ = dispatch(Self.togglePreviewChord, in: window)
        }
    }
}
