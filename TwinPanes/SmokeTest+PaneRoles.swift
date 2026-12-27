import AppKit
import BrowserKit
import TwinPanesCore
import WorkspaceKit

/// The roles one part of the window shows: what its stripes draw and its labels name.
private struct PaneMarks: Equatable {
    var stripes: [PaneRole]
    var labels: [PaneRole]
}

extension SmokeTest {
    /// Just past the narrowest the frame allows, where each panel is near its minimum.
    private static let narrowPaneWindowWidth: CGFloat = 500
    /// About the width AppKit leaves a component it has squeezed to its icon.
    private static let iconOnlyComponentWidth: CGFloat = 32

    /// Wide enough that an editor beside a browser keeps its controls on one line.
    private static let oneLineRowWindowWidth: CGFloat = 1400

    private static func shownViews(in root: NSView) -> [NSView] {
        guard !root.isHidden else { return [] }
        return [root] + root.subviews.flatMap { shownViews(in: $0) }
    }

    /// The orange stripe is the active pane's; this reads them in Dark.
    private func paneMarks(in root: NSView?) -> PaneMarks {
        let views = root.map { Self.shownViews(in: $0) } ?? []
        let accent = ThemePalette.indigo.dark.accent
        return PaneMarks(
            stripes: views.filter { $0.accessibilityIdentifier() == "paneStripe" }
                .map { drawnColor(of: $0, at: CGPoint(x: 1, y: 1)) == accent ? .active : .target },
            labels: views.compactMap { ($0 as? PaneRoleBadge)?.style?.role })
    }

    private func panes(of window: NSWindow) -> (left: PaneMarks, right: PaneMarks) {
        window.layoutIfNeeded()
        func marks(_ slot: SlotID) -> PaneMarks {
            paneMarks(
                in: window.contentView.flatMap { Self.view(in: $0, id: slot.rawValue) })
        }
        return (marks(.leftPanel), marks(.rightPanel))
    }

    /// Only a theme that restyles the panes marks them.
    func checkPaneMarks(
        _ check: (Bool, String) -> Void, theme: AppTheme, window: NSWindow
    ) {
        let shown = panes(of: window)
        let marks = [shown.left, shown.right]
        check(
            marks.map(\.stripes.count) == (theme.restylesPanes ? [1, 1] : [0, 0])
                && (theme.restylesPanes || marks.allSatisfy(\.labels.isEmpty)),
            "\(theme.displayName) marks the panes' roles only if it restyles them")
    }

    /// The line under an editor's controls meets the one under a browser's column titles.
    private func checkHeaderLines(
        _ check: (Bool, String) -> Void, browser table: NSTableView, in content: NSView
    ) {
        let row = Self.view(in: content, id: "editorMode")?.superview
        guard let header = table.headerView, let row else {
            return check(false, "both panels have header rows to compare")
        }
        let columnsEnd = header.convert(header.bounds, to: nil).minY
        // The separator is the point under the row.
        let controlsEnd = row.convert(row.bounds, to: nil).minY - 1
        check(
            controlsEnd == columnsEnd,
            "the editor's header line meets the browser's (\(controlsEnd), \(columnsEnd))")
    }

    /// Under a restyled theme in Dark: the marks of a browser beside an editor, following
    /// focus, in Single Pane Mode and while a path is typed.
    func paneRolesFlow(
        _ check: (Bool, String) -> Void, in controller: MainWindowController,
        browser: BrowserItem, editorFile: URL, editorText: NSView
    ) async {
        guard let window = controller.window, let content = window.contentView,
            let table = browser.preferredFirstResponder as? NSTableView
        else { return check(false, "window has panes for the role checks") }
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        var shown = panes(of: window)
        let active = PaneMarks(stripes: [.active], labels: [.active])
        let target = PaneMarks(stripes: [.target], labels: [.target])
        check(
            shown.left == active && shown.right == target,
            "the focused browser's pane is Active and the editor's the Target (\(shown))")
        let frame = window.frame
        window.setFrame(
            NSRect(
                origin: frame.origin,
                size: NSSize(width: Self.oneLineRowWindowWidth, height: frame.height)),
            display: true)
        window.layoutIfNeeded()
        checkHeaderLines(check, browser: table, in: content)
        window.setFrame(frame, display: true)
        window.layoutIfNeeded()
        let header = Self.shownViews(in: content).compactMap { $0 as? NSTextField }
            .first { $0.stringValue == editorFile.path }
        let field = Self.view(in: browser.viewController.view, id: "browserPath") as? NSTextField
        check(
            header?.font?.isFixedPitch == true && field?.font?.isFixedPitch == true,
            "both pane headers show the path in monospaced type")

        window.makeFirstResponder(editorText)
        shown = panes(of: window)
        check(
            shown.left == target && shown.right == active,
            "the stripes and labels follow focus to the editor (\(shown))")

        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        let singlePane = KeyChord("\r", [.command, .shift])
        let zoomed = dispatch(singlePane, in: window)
        window.layoutIfNeeded()
        check(
            zoomed && paneMarks(in: content) == active,
            "Single Pane Mode shows the Active pane and no Target (\(paneMarks(in: content)))")
        _ = dispatch(singlePane, in: window)
        shown = panes(of: window)
        check(
            shown.left == active && shown.right == target,
            "leaving Single Pane Mode brings both roles back (\(shown))")

        await narrowPaneHeader(check, window: window, browser: browser)
    }

    /// In a narrow window, a long path gives way to the role, also while typed, and keeps
    /// the current folder.
    private func narrowPaneHeader(
        _ check: (Bool, String) -> Void, window: NSWindow, browser: BrowserItem
    ) async {
        let size = window.contentLayoutRect.size
        let frame = window.frame
        window.setContentSize(NSSize(width: Self.narrowPaneWindowWidth, height: size.height))
        defer { window.setFrame(frame, display: true) }
        let typing = dispatch(KeyChord("g", [.command, .shift]), in: window)
        window.layoutIfNeeded()
        let view = browser.viewController.view
        let badge = Self.shownViews(in: view).compactMap { $0 as? PaneRoleBadge }.first
        guard typing, let badge,
            let field = Self.view(in: view, id: "browserPath") as? NSTextField
        else { return check(false, "⇧⌘G opens the path field in a marked pane") }
        // A text field's frame is wider than what it aligns by.
        check(
            !field.isHidden && badge.frame.width > 0
                && field.alignmentRect(forFrame: field.frame).maxX <= badge.frame.minX
                && badge.frame.maxX <= view.bounds.maxX,
            "the path being typed stops before the role in a narrow pane")
        window.makeFirstResponder(browser.preferredFirstResponder)
        window.layoutIfNeeded()
        let bar = Self.view(in: view, id: "browserPathBar")
        check(
            bar.map {
                !$0.isHidden && $0.alignmentRect(forFrame: $0.frame).maxX <= badge.frame.minX
            } == true,
            "the path bar stops before the role in a narrow pane")
        if let bar = bar as? NSPathControl {
            await collapsedPath(check, bar: bar, browser: browser)
        }
    }

    /// The narrow bar shows the current folder's name and offers the folders it left out.
    private func collapsedPath(
        _ check: (Bool, String) -> Void, bar: NSPathControl, browser: BrowserItem
    ) async {
        let start = browser.folder
        let cell = bar.cell as? NSPathCell
        let current = cell?.pathComponentCells.last
        let drawn = current.flatMap { cell?.rect(of: $0, withFrame: bar.bounds, in: bar).width }
        let menu = browser.collapsedPathMenu()
        check(
            bar.pathItems.last?.title == start.lastPathComponent
                && bar.pathItems.contains { $0.title == "…" }
                && (drawn ?? 0) > Self.iconOnlyComponentWidth && menu.numberOfItems > 0,
            "a narrow bar collapses the path's middle and keeps the current folder")
        guard menu.numberOfItems > 0 else { return }
        let chosen = menu.items[menu.numberOfItems - 1].title
        menu.performActionForItem(at: menu.numberOfItems - 1)
        await browser.listed()
        check(
            browser.folder.lastPathComponent == chosen,
            "choosing a collapsed folder goes there")
        browser.go(to: start)
        await browser.listed()
    }
}
