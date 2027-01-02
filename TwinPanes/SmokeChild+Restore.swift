import AppKit
import BrowserKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

enum SmokeChildError: Error {
    case unknownStep(String)
    case missing(String)
}

/// Each window's state goes through a separate file in the test folder, keeping the
/// user's AppKit state private (D47, docs/spec/workspace.md#state-restoration-vs-crash-recovery).
extension SmokeChild {
    private static let firstArchive = "window.state"
    private static let movedArchive = "moved.state"

    var stateFile: URL { folder.appendingPathComponent(Self.firstArchive) }
    var movedFile: URL { folder.appendingPathComponent(Self.movedArchive) }

    /// Simulates a launch where AppKit reopens no windows after a crash.
    static func removeArchives(in folder: URL) throws {
        for name in [firstArchive, movedArchive] {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Saves two windows after moving a second view of the same file to a new window.
    func saveWindow(app: AppDelegate) async throws {
        let controller = app.openMainWindow()
        let layout = controller.layout
        guard let window = controller.window,
            let left = layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let right = layout.selectedItem(in: .rightPanel) as? BrowserItem
        else { throw SmokeChildError.missing("a browser in each panel") }
        for path in ["", "a", "a/inner"] {
            left.go(to: folder.appendingPathComponent(path))
            await left.listed()
        }
        left.goBack()
        await left.listed()
        left.sort(by: ListingOrder(column: .size, ascending: false))
        left.showHidden(true)
        await left.listed()
        right.go(to: folder.appendingPathComponent("b"))
        await right.listed()
        guard let editor = app.openFile(folder.appendingPathComponent("data.bin"), in: controller)
        else { throw SmokeChildError.missing("an editor on data.bin") }
        layout.move(editor.id, to: .rightPanel)
        let eightPerRow = NSMenuItem()
        eightPerRow.representedObject = 8
        NSApp.sendAction(
            #selector(HexEditorActions.setBytesPerRow(_:)), to: editor.viewController,
            from: eightPerRow)
        window.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(50))
        controller.frameController.toggleSidebarShown(nil)
        if let panelSplit = Self.panelSplitView(
            in: controller.frameController.view, delegate: controller.frameController)
        {
            panelSplit.setPosition(240, ofDividerAt: 0)
        }
        window.layoutIfNeeded()
        editor.hexView.select(100..<120)
        editor.hexView.scroll(toTopRow: 5)
        let second = app.newView(of: editor, in: controller)
        guard let moved = app.moveTabToNewWindow(second.id, from: controller),
            let browser = moved.layout.selectedItem(in: .rightPanel) as? BrowserItem
        else { throw SmokeChildError.missing("a moved editor and its opposite browser") }
        browser.go(to: folder.appendingPathComponent("a/inner"))
        await browser.listed()
        moved.window?.layoutIfNeeded()
        second.hexView.select(20..<30)
        moved.layout.toggleZoom()
        let missing = folder.appendingPathComponent("missing.bin")
        try Data([1]).write(to: missing)
        guard let removed = app.openFile(missing, in: controller, slot: .rightPanel)
        else { throw SmokeChildError.missing("an editor to remove before relaunch") }
        controller.layout.select(editor.id)
        app.newView(of: editor, in: controller, slot: .drawer)
        controller.layout.move(removed.id, to: .drawer)
        try archive(controller).write(to: stateFile)
        try archive(moved).write(to: movedFile)
        try FileManager.default.removeItem(at: missing)
    }

    func archive(_ controller: MainWindowController) throws -> Data {
        guard let window = controller.window, let identifier = window.identifier else {
            throw SmokeChildError.missing("a window identifier")
        }
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        archiver.encode(identifier.rawValue as NSString, forKey: "identifier")
        controller.window(window, willEncodeRestorableState: archiver)
        archiver.finishEncoding()
        return archiver.encodedData
    }

    @discardableResult
    func restore(_ data: Data, app: AppDelegate) throws -> MainWindowController {
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = true
        defer { unarchiver.finishDecoding() }
        guard let name = unarchiver.decodeObject(of: NSString.self, forKey: "identifier") else {
            throw SmokeChildError.missing("the saved window identifier")
        }
        let identifier = NSUserInterfaceItemIdentifier(name as String)
        var restoredWindow: NSWindow?
        var restoreError: (any Error)?
        MainWindowRestoration.restoreWindow(
            withIdentifier: identifier, state: unarchiver
        ) { window, error in
            restoredWindow = window
            restoreError = error
        }
        if let restoreError { throw restoreError }
        guard let restoredWindow, restoredWindow.identifier == identifier,
            let controller = app.windowControllers.first(where: { $0.window === restoredWindow })
        else { throw SmokeChildError.missing("a restored window") }
        controller.showWindow(nil)
        restoredWindow.layoutIfNeeded()
        return controller
    }

    /// Restores both windows through AppKit's callback, then merges and restores again.
    func loadWindow(app: AppDelegate) async throws -> ShownWindow {
        let controller = try restore(Data(contentsOf: stateFile), app: app)
        let moved = try restore(Data(contentsOf: movedFile), app: app)
        guard controller.window?.identifier != moved.window?.identifier,
            let editor = controller.layout.selectedItem(in: .rightPanel) as? EditorItem,
            let second = moved.layout.selectedItem(in: .leftPanel) as? EditorItem,
            let drawer = controller.layout.selectedItem(in: .drawer) as? EditorItem,
            controller.layout.items(in: .drawer).count == 1,
            editor.session === second.session, editor.session === drawer.session,
            app.sessions.sessions.count == 1,
            moved.layout.activePanel == .leftPanel, moved.layout.zoomedItemID == second.id,
            second.hexView.selection.range == 20..<30,
            let browser = moved.layout.selectedItem(in: .rightPanel) as? BrowserItem,
            browser.folder.path == folder.appendingPathComponent("a/inner").path
        else { throw SmokeChildError.missing("distinct windows with shared views and saved slots") }
        try checkLostBookmark(editor, app: app)
        let shown = try await describe(controller)
        let surface = second.viewController.view
        guard surface.window === moved.window, !surface.bounds.isEmpty,
            surface.visibleRect.contains(surface.bounds)
        else { throw SmokeChildError.missing("an unclipped zoomed editor in the moved window") }
        app.mergeAllWindows(into: controller)
        let merged = try archive(controller)
        controller.closeWithoutAsking()
        let restored = try restore(merged, app: app)
        let layout = restored.layout
        let left = layout.selectedItem(in: .leftPanel)?.viewController.view
        let right = layout.selectedItem(in: .rightPanel)?.viewController.view
        guard let left, let right,
            left.window === restored.window, right.window === restored.window,
            !left.visibleRect.isEmpty, !right.visibleRect.isEmpty,
            !left.convert(left.bounds, to: nil).intersects(right.convert(right.bounds, to: nil))
        else { throw SmokeChildError.missing("two visible, separate panels after merging") }
        guard app.windowControllers.count == 1, layout.zoomedItem == nil,
            layout.items(in: .leftPanel).map(\.title) == ["a", "data.bin"],
            layout.items(in: .rightPanel).map(\.title) == ["b", "data.bin", "inner"],
            layout.items(in: .drawer).map(\.title) == ["data.bin"],
            layout.selectedItem(in: .leftPanel)?.title == "a",
            layout.selectedItem(in: .rightPanel)?.title == "data.bin",
            app.sessions.sessions.count == 1
        else { throw SmokeChildError.missing("the merged window's saved tabs") }
        return shown
    }

    private func checkLostBookmark(_ editor: EditorItem, app: AppDelegate) throws {
        guard let state = editor.restorableState, var saved = EditorItem.editorState(from: state)
        else { throw SmokeChildError.missing("the saved editor bookmark") }
        saved.fileBookmark = Data()
        let lost = ItemState(
            kind: .editor, version: state.version, payload: try JSONEncoder().encode(saved))
        guard app.itemRestorer.item(from: lost) == nil else {
            throw SmokeChildError.missing("skipping an editor with an unusable bookmark")
        }
    }

    private func describe(_ controller: MainWindowController) async throws -> ShownWindow {
        try? await Task.sleep(for: .milliseconds(50))
        let layout = controller.layout
        for case let browser as BrowserItem in layout.allItems { await browser.listed() }
        guard let left = layout.selectedItem(in: .leftPanel) as? BrowserItem else {
            throw SmokeChildError.missing("a browser selected in the left panel")
        }
        let editor = layout.items(in: .rightPanel).lazy.compactMap { $0 as? EditorItem }.first
        let selection = editor?.hexView.selection.range
        let state = controller.frameController.windowState
        return ShownWindow(
            leftTabs: layout.items(in: .leftPanel).map(\.title),
            rightTabs: layout.items(in: .rightPanel).map(\.title),
            activePanel: layout.activePanel.rawValue,
            leftFolder: left.folder.resolvingSymlinksInPath().path,
            leftSelection: left.selectedName,
            leftCanGoBack: left.canGoBack, leftCanGoForward: left.canGoForward,
            leftSort: "\(left.order.column.rawValue) \(left.order.ascending ? "up" : "down")",
            leftShowsHidden: left.showsHidden,
            editorFile: editor?.url.lastPathComponent,
            editorSelection: selection.map { [$0.lowerBound, $0.upperBound] },
            editorBytesPerRow: editor.map { String(describing: $0.hexView.options.bytesPerRow) },
            editorIsDirty: editor?.isDirty,
            dividerFraction: state.dividerFraction,
            sidebarShown: state.sidebarShown,
            sidebarWidth: state.sidebarWidth,
            editorTopRow: editor?.hexView.topRow)
    }

    private static func panelSplitView(in root: NSView, delegate: AnyObject) -> NSSplitView? {
        if let split = root as? NSSplitView, split.delegate === delegate { return split }
        for child in root.subviews {
            if let found = panelSplitView(in: child, delegate: delegate) { return found }
        }
        return nil
    }
}
