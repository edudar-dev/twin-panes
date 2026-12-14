import AppKit
import BrowserKit
import WorkspaceKit

extension SmokeTest {
    /// Two panels, always (D45, docs/spec/workspace.md#single-main-frame-and-layout): a new window shows a browser in each
    /// panel, a panel's only browser can't be closed, and closing a panel's last other tab
    /// leaves a browser at the other panel's folder.
    func twoPanels(_ check: (Bool, String) -> Void, in controller: MainWindowController) async {
        let layout = controller.layout
        guard let window = controller.window, let content = window.contentView,
            let left = layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let right = layout.selectedItem(in: .rightPanel) as? BrowserItem
        else {
            check(false, "a new window shows a browser in each panel")
            return
        }
        check(right.folder == left.folder, "the right panel starts in the left panel's folder")
        let widths = [SlotID.leftPanel, .rightPanel].map { slot in
            Self.view(in: content, id: slot.rawValue).map { $0.isHidden ? 0 : $0.frame.width } ?? 0
        }
        check(
            widths[0] >= 240 && abs(widths[0] - widths[1]) <= 1,
            "both panels are shown as equal halves: \(widths.map { Int($0) }) pt")

        window.makeFirstResponder(left.preferredFirstResponder)
        check(
            !dispatch(KeyChord("w", .command), in: window),
            "⌘W is disabled on a panel's only browser")
        check(layout.items(in: .leftPanel).map(\.id) == [left.id], "the panel's only browser stays")

        // Clicking into a panel makes it the active one (D-b). Home needs a grant the
        // smoke test doesn't have, so the lists show the temporary folder instead.
        for browser in [left, right] {
            browser.go(to: FileManager.default.temporaryDirectory)
            await browser.listed()
        }
        panelStatusChecks(check, in: controller)
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        for (panel, browser) in [(SlotID.rightPanel, right), (.leftPanel, left)] {
            guard let list = browser.preferredFirstResponder else {
                check(false, "the \(panel.rawValue)'s file list takes focus")
                continue
            }
            click(list, in: window)
            await settle()
            check(
                layout.activePanel == panel && window.firstResponder === list,
                "clicking into the \(panel.rawValue)'s file list makes it the active panel")
        }

        // Tab and ⇧Tab in a file list switch panels, as real key events (D-b).
        let switches = [("Tab", KeyChord.tab, right), ("⇧Tab", KeyChord("\t", .shift), left)]
        for (name, chord, target) in switches {
            check(dispatch(chord, in: window), "\(name) in a file list is dispatched")
            check(
                layout.focusedPanelItem === target
                    && window.firstResponder === target.preferredFirstResponder,
                "\(name) switches to the other panel's file list")
        }

        await listEndKeys(check, browser: left, window: window)

        layout.insert(app.makeEditorSession().makeView(), in: .rightPanel)
        controller.frameController.closeItem(right.id)
        await settle()
        check(
            layout.items(in: .rightPanel).map(\.kind) == [.editor],
            "a panel's browser closes while the panel has another tab")
        check(dispatch(KeyChord("w", .command), in: window), "⌘W closes a panel's last editor")
        await settle()
        let replacement = layout.items(in: .rightPanel).first as? BrowserItem
        check(
            layout.items(in: .rightPanel).count == 1 && replacement?.folder == left.folder,
            "closing a panel's last editor leaves a browser at the other panel's folder")

        // A tab is selected on mouse-up, so that a drag can start from it (step 5).
        let editor = app.makeEditorSession().makeView()
        layout.insert(editor, in: .leftPanel)
        window.layoutIfNeeded()
        let leftTab = Self.view(in: content, id: SlotID.leftPanel.rawValue).flatMap {
            Self.tab(titled: left.title, in: $0)
        }
        if let leftTab { click(leftTab, in: window) }
        await settle()
        check(
            leftTab != nil && layout.selectedItem(in: .leftPanel) === left,
            "clicking a tab selects it")
        controller.frameController.closeItem(editor.id)
        await settle()

        // Window › Move Tab to Other Panel moves the same item (D-b).
        guard let moveTab = app.registry.command(.moveTabToOtherPanel) else {
            return check(false, "Move Tab to Other Panel is a command")
        }
        let moved = app.makeEditorSession().makeView()
        layout.insert(moved, in: .leftPanel)
        check(app.dispatcher.perform(moveTab, in: window), "Move Tab to Other Panel runs")
        check(
            layout.slot(of: moved.id) == .rightPanel && layout.focusedPanelItem === moved,
            "Move Tab to Other Panel moves the tab and activates its new panel")
        layout.activate(.leftPanel)
        check(
            !app.dispatcher.perform(moveTab, in: window),
            "Move Tab to Other Panel is disabled for a panel's only browser")
        controller.frameController.closeItem(moved.id)
        await settle()
    }

    /// ⌘→ and ⌘← in a file list select its last and first rows and scroll to them; the
    /// path field leaves both keys to its text.
    private func listEndKeys(
        _ check: (Bool, String) -> Void, browser: BrowserItem, window: NSWindow
    ) async {
        let fileCount = 200  // far more rows than a panel shows
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-ends-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<fileCount {
                try Data().write(to: folder.appendingPathComponent("file-\(index)"))
            }
        } catch {
            return check(false, "create a folder longer than the list: \(error)")
        }
        let before = browser.folder
        defer { browser.go(to: before) }
        browser.go(to: folder)
        await browser.listed()
        window.makeFirstResponder(browser.preferredFirstResponder)
        guard let table = browser.preferredFirstResponder as? NSTableView else {
            return check(false, "the browser exposes its file list table")
        }
        let left = KeyChord(String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)), .command)
        let right = KeyChord(String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)), .command)
        let lastRow = fileCount  // the ".." row is row 0
        for (name, chord, row) in [("⌘→", right, lastRow), ("⌘←", left, 0)] {
            check(dispatch(chord, in: window), "\(name) in a file list is dispatched")
            await settle()
            check(
                table.selectedRowIndexes == [row]
                    && table.rows(in: table.visibleRect).contains(row),
                "\(name) selects row \(row) and shows it: \(Array(table.selectedRowIndexes))")
        }
        check(dispatch(KeyChord("g", [.command, .shift]), in: window), "⇧⌘G opens the path field")
        check(
            !dispatch(left, in: window) && !dispatch(right, in: window),
            "the path field keeps ⌘← and ⌘→")
        press("\u{1b}", in: window)
        await settle()
    }

    /// Clicks the middle of `view`'s visible part with real mouse events. The mouse-up is
    /// queued first: a table's mouse-down tracks the mouse until it sees one.
    func click(_ view: NSView, in window: NSWindow) {
        // Views don't clip to their bounds since macOS 14, so the visible rect can reach
        // past them.
        let visible = view.visibleRect.intersection(view.bounds)
        let point = view.convert(NSPoint(x: visible.midX, y: visible.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return }
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
    }

    private func panelStatusChecks(
        _ check: (Bool, String) -> Void, in controller: MainWindowController
    ) {
        let frame = controller.frameController
        guard let window = controller.window, let content = window.contentView else { return }
        let previewWasShown = frame.isPreviewPaneShown
        if !previewWasShown { frame.togglePreviewPane(nil) }
        defer { if !previewWasShown { frame.togglePreviewPane(nil) } }
        window.layoutIfNeeded()
        for slot in [SlotID.leftPanel, .rightPanel] {
            guard let panel = Self.view(in: content, id: slot.rawValue),
                let leading = Self.view(in: panel, id: "statusLine"),
                let trailing = Self.view(in: panel, id: "statusTrailing") as? NSTextField
            else { check(false, "each panel contains its status line"); continue }
            let statusBounds = leading.convert(leading.bounds, to: panel)
            check(
                statusBounds.minX >= 0 && statusBounds.maxX <= panel.bounds.maxX
                    && abs(statusBounds.minY - panel.bounds.minY - 4) <= 1
                    && !trailing.stringValue.isEmpty,
                "\(slot.rawValue) shows folder stats within its bottom boundary")
        }
        for (id, side) in [("sidebar", frame.sidebar?.view), ("preview", frame.previewPane?.view)] {
            guard let side else {
                check(false, "\(id) is present for full-height layout check"); continue
            }
            // macOS 26 insets sidebar content inside its full-height split-item wrapper.
            var pane = side
            while let parent = pane.superview, !(parent is NSSplitView) { pane = parent }
            let edgeTolerance: CGFloat = 1
            check(
                abs(pane.convert(pane.bounds, to: content).minY - content.bounds.minY)
                    <= edgeTolerance,
                "\(id) reaches the bottom of the window")
        }
    }

    /// The tab titled `title`: tabs are radio buttons labelled with their item's title.
    static func tab(titled title: String, in root: NSView) -> NSView? {
        if root.accessibilityRole() == .radioButton && root.accessibilityLabel() == title {
            return root
        }
        return root.subviews.lazy.compactMap { tab(titled: title, in: $0) }.first
    }
}
