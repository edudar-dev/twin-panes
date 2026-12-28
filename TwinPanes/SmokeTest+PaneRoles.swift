import AppKit
import BrowserKit
import TwinPanesCore
import WorkspaceKit

/// The roles the stripes of each panel show.
private struct PaneStripes: Equatable {
    var left: [PaneRole?]
    var right: [PaneRole?]
    static let leftActive = PaneStripes(left: [.active], right: [.target])
    static let rightActive = PaneStripes(left: [.target], right: [.active])
}

extension SmokeTest {
    /// Just past the narrowest the frame allows, where each panel is near its minimum.
    private static let narrowPaneWindowWidth: CGFloat = 500
    /// About the width AppKit leaves a component it has squeezed to its icon.
    private static let iconOnlyComponentWidth: CGFloat = 32

    /// Wide enough that an editor beside a browser keeps its controls on one line.
    private static let oneLineRowWindowWidth: CGFloat = 1400

    /// How much of its color the target pane's stripe keeps.
    private static let targetStripeOpacity = 0.45
    /// How far a drawn channel may be from the expected one, for rounding to 8 bits.
    private static let channelTolerance = 2.0 / 255

    private static func shownViews(in root: NSView) -> [NSView] {
        guard !root.isHidden else { return [] }
        return [root] + root.subviews.flatMap { shownViews(in: $0) }
    }

    /// The roles the stripes under `root` draw: the accent whole for the active pane, and
    /// faded for the target (the theme's second accent, if it has one). `nil` is a stripe
    /// drawn as neither.
    private func stripeRoles(in root: NSView?, theme: AppTheme) -> [PaneRole?] {
        let stripes =
            root.map { Self.shownViews(in: $0) }?
            .filter { $0.accessibilityIdentifier() == "paneStripe" } ?? []
        return stripes.map { stripe in
            var role: PaneRole?
            stripe.effectiveAppearance.performAsCurrentDrawingAppearance {
                let dark =
                    stripe.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let palette = dark ? theme.palette?.dark : theme.palette?.light
                guard
                    let accent = palette?.accent
                        ?? EditorAppearance.rgbColor(from: .controlAccentColor),
                    let drawn = drawnColor(of: stripe, at: CGPoint(x: 1, y: 1))
                else { return }
                // Read back premultiplied, so a faded color is darker.
                let target = palette?.secondaryAccent ?? accent
                if Self.matches(drawn, accent, opacity: 1) {
                    role = .active
                } else if Self.matches(drawn, target, opacity: Self.targetStripeOpacity) {
                    role = .target
                }
            }
            return role
        }
    }

    private static func matches(
        _ drawn: EditorRGBColor, _ color: EditorRGBColor, opacity: Double
    ) -> Bool {
        [
            drawn.red - color.red * opacity, drawn.green - color.green * opacity,
            drawn.blue - color.blue * opacity,
        ].allSatisfy { abs($0) <= channelTolerance }
    }

    private func stripes(of window: NSWindow, theme: AppTheme) -> PaneStripes {
        window.layoutIfNeeded()
        func roles(_ slot: SlotID) -> [PaneRole?] {
            stripeRoles(
                in: window.contentView.flatMap { Self.view(in: $0, id: slot.rawValue) },
                theme: theme)
        }
        return PaneStripes(left: roles(.leftPanel), right: roles(.rightPanel))
    }

    /// Every theme stripes both panes, one strong and one faded.
    func checkPaneStripes(
        _ check: (Bool, String) -> Void, theme: AppTheme, window: NSWindow
    ) {
        let shown = stripes(of: window, theme: theme)
        check(
            shown == .leftActive || shown == .rightActive,
            "\(theme.displayName) \(window.effectiveAppearance.name.rawValue) stripes the "
                + "panes by role (\(shown))")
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
        var shown = stripes(of: window, theme: .indigo)
        check(
            shown == .leftActive,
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
        shown = stripes(of: window, theme: .indigo)
        check(shown == .rightActive, "the stripes follow focus to the editor (\(shown))")

        controller.layout.select(browser.id)
        window.makeFirstResponder(table)
        let singlePane = KeyChord("\r", [.command, .shift])
        let zoomed = dispatch(singlePane, in: window)
        window.layoutIfNeeded()
        let alone = stripeRoles(in: content, theme: .indigo)
        check(
            zoomed && alone == [.active],
            "Single Pane Mode shows the Active pane and no Target (\(alone))")
        _ = dispatch(singlePane, in: window)
        shown = stripes(of: window, theme: .indigo)
        check(shown == .leftActive, "leaving Single Pane Mode brings both roles back (\(shown))")
        checkSystemStripes(check, window: window, editorFile: editorFile, editorText: editorText)
        controller.layout.select(browser.id)
        window.makeFirstResponder(table)

        await narrowPaneHeader(check, window: window, browser: browser)
    }

    /// System marks the panes too, with the macOS accent and no header row, and switching
    /// to it and back keeps focus.
    private func checkSystemStripes(
        _ check: (Bool, String) -> Void, window: NSWindow, editorFile: URL, editorText: NSView
    ) {
        guard let window = window as? MainWindow, let content = window.contentView else {
            return check(false, "window has a theme to switch")
        }
        let theme = window.theme
        defer {
            window.theme = theme
            window.layoutIfNeeded()
        }
        let focused = window.firstResponder
        window.theme = .system
        var shown = stripes(of: window, theme: .system)
        check(
            shown == .leftActive && window.firstResponder === focused,
            "System stripes the panes and keeps focus (\(shown))")
        check(
            !Self.shownViews(in: content).contains {
                ($0 as? NSTextField)?.stringValue == editorFile.path
            },
            "System adds no header row above the editor")
        window.makeFirstResponder(editorText)
        shown = stripes(of: window, theme: .system)
        check(shown == .rightActive, "System's stripes follow focus (\(shown))")
    }

    /// In a narrow window, a long path stays inside its pane, also while typed, and keeps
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
        guard typing, let field = Self.view(in: view, id: "browserPath") as? NSTextField
        else { return check(false, "⇧⌘G opens the path field in a narrow pane") }
        // A text field's frame is wider than what it aligns by.
        check(
            !field.isHidden
                && field.alignmentRect(forFrame: field.frame).maxX <= view.bounds.maxX,
            "the path being typed stays inside a narrow pane")
        window.makeFirstResponder(browser.preferredFirstResponder)
        window.layoutIfNeeded()
        let bar = Self.view(in: view, id: "browserPathBar")
        check(
            bar.map {
                !$0.isHidden && $0.alignmentRect(forFrame: $0.frame).maxX <= view.bounds.maxX
            } == true,
            "the path bar stays inside a narrow pane")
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
