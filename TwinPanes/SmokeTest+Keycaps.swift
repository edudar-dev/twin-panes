import AppKit
import BrowserKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    /// The function-key bar as Indigo's keycaps in a real window of its own, at its width
    /// and at its narrowest. The app is in Indigo, Dark; `folder` holds a folder, listed
    /// first, and files.
    func keycapBar(_ check: (Bool, String) -> Void, showing folder: URL) async {
        let controller = app.openMainWindow()
        defer { controller.closeWithoutAsking() }
        guard let window = controller.window, let surface = AppTheme.indigo.palette?.dark,
            let bar = controller.frameController.functionKeyBar,
            let browser = controller.layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let table = browser.preferredFirstResponder as? NSTableView
        else { return check(false, "a new window has a browser and a function-key bar") }
        browser.go(to: folder)
        await browser.listed()
        let size = window.contentView?.frame.size ?? window.frame.size
        /// Asks for a window of no width, which comes back to the narrowest the frame goes.
        func narrow() -> CGFloat {
            window.setContentSize(NSSize(width: 0, height: size.height))
            window.layoutIfNeeded()
            return window.frame.width
        }
        let narrowest = narrow()
        window.setContentSize(size)
        NSApp.sendAction(Selector(("toggleFunctionKeys:")), to: nil, from: nil)
        defer { NSApp.sendAction(Selector(("toggleFunctionKeys:")), to: nil, from: nil) }
        window.makeFirstResponder(table)
        // Past ".." and the folder: a file, so every key can run.
        table.selectRowIndexes([2], byExtendingSelection: false)
        window.update()
        window.layoutIfNeeded()
        let keys = (1...FunctionKeyBar.keyCount).compactMap {
            Self.view(in: bar, id: "functionKey\($0)") as? NSButton
        }.filter { !$0.isHidden }

        /// The color of a cap's leading border.
        func border(_ title: String) -> String? {
            keys.first { $0.title == title }.flatMap {
                drawnColor(of: $0, at: CGPoint(x: 0, y: $0.bounds.midY))
            }.map(Self.cssColor)
        }
        check(
            border("F3 View") == surface.hairline.map(Self.cssColor)
                && border("F5 Copy…") == Self.cssColor(surface.accent),
            "Indigo draws the keys as caps, Copy in the accent: \(keys.map(\.title))")

        let narrowestShown = narrow()
        let shown = keys.map { $0.convert($0.bounds, to: bar) }
        check(
            narrowestShown == narrowest && !shown.isEmpty
                && shown.allSatisfy { bar.bounds.contains($0) && $0.width > 0 }
                && zip(shown, shown.dropFirst()).allSatisfy { $0.maxX <= $1.minX }
                // A cap that cut its title would give it in a tool tip.
                && keys.allSatisfy { $0.toolTip == nil },
            "Indigo's keycaps fit the narrowest window whole, \(Int(narrowestShown)) pt")
    }
}
