import AppKit
import BrowserKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    private static func shownViews(in root: NSView) -> [NSView] {
        guard !root.isHidden else { return [] }
        return [root] + root.subviews.flatMap { shownViews(in: $0) }
    }

    /// The role each stripe shown under `root` draws; the orange one is the active pane's.
    private func stripeRoles(in root: NSView?) -> [PaneRole] {
        let accent = ThemePalette.indigo.dark.accent
        return (root.map { Self.shownViews(in: $0) } ?? [])
            .filter { $0.accessibilityIdentifier() == "paneStripe" }
            .map { drawnColor(of: $0, at: CGPoint(x: 1, y: 1)) == accent ? .active : .target }
    }

    private func panes(of window: NSWindow) -> (left: [PaneRole], right: [PaneRole]) {
        window.layoutIfNeeded()
        func roles(_ slot: SlotID) -> [PaneRole] {
            stripeRoles(
                in: window.contentView.flatMap { Self.view(in: $0, id: slot.rawValue) })
        }
        return (roles(.leftPanel), roles(.rightPanel))
    }

    /// Only a theme that restyles the panes marks them.
    func checkPaneMarks(
        _ check: (Bool, String) -> Void, theme: AppTheme, window: NSWindow
    ) {
        let shown = panes(of: window)
        check(
            [shown.left.count, shown.right.count] == (theme.restylesPanes ? [1, 1] : [0, 0]),
            "\(theme.displayName) marks the panes' roles only if it restyles them")
    }

    /// Under a restyled theme in Dark: the stripes of a browser beside an editor, following
    /// focus and in Single Pane Mode.
    func paneRolesFlow(
        _ check: (Bool, String) -> Void, in controller: MainWindowController,
        browser: BrowserItem, editorText: NSView
    ) {
        guard let window = controller.window, let content = window.contentView,
            let table = browser.preferredFirstResponder as? NSTableView
        else { return check(false, "window has panes for the role checks") }
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        var shown = panes(of: window)
        check(
            shown.left == [.active] && shown.right == [.target],
            "the focused browser's pane is Active and the editor's the Target (\(shown))")

        window.makeFirstResponder(editorText)
        shown = panes(of: window)
        check(
            shown.left == [.target] && shown.right == [.active],
            "the stripes follow focus to the editor (\(shown))")

        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        let singlePane = KeyChord("\r", [.command, .shift])
        let zoomed = dispatch(singlePane, in: window)
        window.layoutIfNeeded()
        check(
            zoomed && stripeRoles(in: content) == [.active],
            "Single Pane Mode shows the Active pane and no Target (\(stripeRoles(in: content)))")
        _ = dispatch(singlePane, in: window)
        shown = panes(of: window)
        check(
            shown.left == [.active] && shown.right == [.target],
            "leaving Single Pane Mode brings both roles back (\(shown))")
    }
}
