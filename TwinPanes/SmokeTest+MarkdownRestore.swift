import AppKit
import EditorKit
import TextEditKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    /// Moves the split divider and captures the tab's EditorState v4 for `verifyMarkdownRestoration`.
    func captureMarkdownRestorationState(
        _ check: (Bool, String) -> Void, tab: MarkdownSmokeTab
    ) -> EditorState? {
        let item = tab.item
        guard let split = Self.firstSubview(ofType: NSSplitView.self, in: item.viewController.view)
        else {
            check(false, "the Split layout has a split view")
            return nil
        }
        // A pending layout can still narrow the panel, and the divider position is in points:
        // measured before it, the position is a different fraction of the settled width.
        tab.window.layoutIfNeeded()
        let usableWidth = split.bounds.width - split.dividerThickness
        split.setPosition(round(usableWidth * MarkdownSmoke.splitFraction), ofDividerAt: 0)
        tab.window.layoutIfNeeded()
        guard let state = item.restorableState, let saved = EditorItem.editorState(from: state)
        else {
            check(false, "save EditorState v4 for the Markdown tab")
            return nil
        }
        return saved
    }

    /// A saved EditorState v4 brings back the Markdown layout and the split divider position.
    /// Reopens the file in a new session once the original tab is done, as launch restoration
    /// does, so closing the restored item cannot end the session another tab is using.
    func verifyMarkdownRestoration(
        _ check: (Bool, String) -> Void, saved: EditorState, url: URL
    ) async {
        guard let (session, _) = try? app.sessions.open(url, scope: SecurityScope(url: url)) else {
            return check(false, "reopen the Markdown file to restore its state")
        }
        let restored = EditorItem(session: session, preferences: app.hexViewPreferences)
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
