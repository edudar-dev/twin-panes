import AppKit
import BrowserKit
import EditorKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    /// Moving tabs between windows and into a new window (#24).
    func tabMoves(_ check: (Bool, String) -> Void) async {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-tabmoves-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        let folderA = root.appendingPathComponent("folderA", isDirectory: true)
        let folderB = root.appendingPathComponent("folderB", isDirectory: true)
        let fileURL = folderA.appendingPathComponent("sample.bin")
        let otherFileURL = folderA.appendingPathComponent("other.bin")
        do {
            try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)
            try Data((0..<64).map { UInt8($0) }).write(to: fileURL)
            try Data("hello quick view".utf8).write(to: otherFileURL)
        } catch {
            return check(false, "create tab-move fixtures: \(error)")
        }
        defer { try? FileManager.default.removeItem(at: root) }

        let source = app.openMainWindow()
        let target = app.openMainWindow()
        var createdWindows: [MainWindowController] = [source, target]
        defer {
            for controller in createdWindows
            where app.windowControllers.contains(where: { $0 === controller }) {
                controller.closeWithoutAsking()
            }
        }
        guard let sourceWindow = source.window, let targetWindow = target.window,
            let sourceLeft = source.layout.selectedItem(in: .leftPanel) as? BrowserItem,
            let sourceRight = source.layout.selectedItem(in: .rightPanel) as? BrowserItem
        else { return check(false, "tab-move windows show browsers") }
        guard let moveToNewCommand = app.registry.command(.moveTabToNewWindow) else {
            return check(false, "Move Tab to New Window is registered in the command catalog")
        }
        sourceWindow.makeKeyAndOrderFront(nil)
        sourceWindow.makeFirstResponder(sourceLeft.preferredFirstResponder)
        check(
            !app.dispatcher.perform(moveToNewCommand, in: sourceWindow),
            "Move Tab to New Window is disabled on a panel's sole browser tab")

        // 1. Browser tab moved across windows and into a new window.
        let movedBrowser = app.makeBrowser(at: folderA)
        source.layout.insert(movedBrowser, in: .leftPanel)
        await movedBrowser.listed()
        movedBrowser.go(to: folderB)
        await movedBrowser.listed()
        movedBrowser.go(to: folderA)
        await movedBrowser.listed()
        let expectedSort = ListingOrder(column: .name, ascending: false)
        movedBrowser.sort(by: expectedSort)
        movedBrowser.showHidden(true)
        await settle()
        if let table = movedBrowser.preferredFirstResponder as? NSTableView {
            table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        }
        let selectedBeforeMove = movedBrowser.selectedEntry?.name
        check(
            selectedBeforeMove != nil && movedBrowser.canGoBack,
            "browser fixture has selection and navigation history before move")
        target.frameController.acceptTab(movedBrowser.id, from: source.layout, in: .rightPanel)
        await settle()
        check(
            source.layout.item(movedBrowser.id) == nil
                && target.layout.item(movedBrowser.id) === movedBrowser
                && target.layout.slot(of: movedBrowser.id) == .rightPanel,
            "dragging a browser tab across windows moves the same instance")
        check(
            movedBrowser.folder == folderA && movedBrowser.order == expectedSort
                && movedBrowser.showsHidden
                && movedBrowser.selectedEntry?.name == selectedBeforeMove
                && movedBrowser.canGoBack,
            "moved browser preserves folder, sort order, hidden setting, selection, and history")
        check(
            target.layout.focusedPanelItem === movedBrowser
                && targetWindow.firstResponder === movedBrowser.preferredFirstResponder,
            "focus lands in the moved browser's file list")
        guard let browserNewWindow = app.moveTabToNewWindow(movedBrowser.id, from: target) else {
            return check(false, "Move Tab to New Window moves a browser tab")
        }
        createdWindows.append(browserNewWindow)
        await settle()
        check(
            browserNewWindow.layout.selectedItem(in: .leftPanel) === movedBrowser
                && (browserNewWindow.layout.selectedItem(in: .rightPanel) as? BrowserItem)?.folder
                    == folderA,
            "Move Tab to New Window opens a browser's folder in the new window's opposite panel")

        // 2. Dirty editor moved across windows and into a new window.
        guard let editor = app.openFile(fileURL, in: source, slot: .leftPanel, startingIn: .hex)
        else { return check(false, "open editor fixture for tab move") }
        let session = editor.session
        source.layout.remove(sourceLeft.id)
        sourceRight.go(to: folderB)
        await sourceRight.listed()
        editor.hexView.select(4..<6)
        try? session.overwrite(
            Data([0xAA, 0xBB]), at: 4, selectionBefore: 4..<6, selectionAfter: 4..<6)
        await settle()
        check(
            editor.isDirty && session.canUndo && source.layout.items(in: .leftPanel).count == 1,
            "dirty editor is the sole tab in source left panel with undo history")
        target.frameController.acceptTab(editor.id, from: source.layout, in: .leftPanel, at: 0)
        await settle()
        let refilled = source.layout.items(in: .leftPanel).first as? BrowserItem
        check(
            source.layout.items(in: .leftPanel).count == 1 && refilled?.folder == folderB,
            "moving a panel's last editor refills the source panel from the opposite browser")
        check(
            target.layout.item(editor.id) === editor && editor.session === session
                && editor.isDirty && session.canUndo
                && editor.hexView.selection.range == 4..<6
                && (try? editor.read(4..<6)) == Data([0xAA, 0xBB]),
            "moved editor preserves instance, session, unsaved bytes, undo, and selection")
        check(
            target.layout.focusedPanelItem === editor
                && targetWindow.firstResponder === editor.hexView,
            "focus lands in the moved editor view")
        targetWindow.makeKeyAndOrderFront(nil)
        targetWindow.makeFirstResponder(editor.hexView)
        guard app.dispatcher.perform(moveToNewCommand, in: targetWindow),
            let editorNewWindow = app.controller(containing: editor.id),
            editorNewWindow !== target, let editorWindow = editorNewWindow.window
        else { return check(false, "Move Tab to New Window runs for the active dirty editor") }
        createdWindows.append(editorNewWindow)
        await settle()
        check(
            target.layout.item(editor.id) == nil
                && editorNewWindow.layout.focusedPanelItem === editor
                && editor.session === session && editor.isDirty && session.canUndo,
            "Move Tab to New Window preserves the dirty editor and its undo history")
        editorWindow.makeKeyAndOrderFront(nil)
        editorWindow.makeFirstResponder(editor.hexView)
        check(
            menu(#selector(HexEditorActions.undo(_:)), key: "z", in: editorWindow),
            "Undo menu command dispatches in destination window")
        await settle()
        check(
            (try? editor.read(4..<6)) == Data([0x04, 0x05]) && !editor.isDirty && session.canRedo,
            "undo works in the destination window after cross-window moves")
        check(
            menu(
                #selector(HexEditorActions.redo(_:)), key: "z", modifiers: [.command, .shift],
                in: editorWindow),
            "Redo menu command dispatches in destination window")
        await settle()
        check(
            (try? editor.read(4..<6)) == Data([0xAA, 0xBB]) && editor.isDirty,
            "redo works in the destination window after cross-window moves")

        // 3. Following Quick View detaches on cross-window move and routes Edit to new window.
        sourceRight.go(to: folderA)
        await sourceRight.listed()
        if let table = sourceRight.preferredFirstResponder as? NSTableView,
            let row = sourceRight.entries.firstIndex(where: { $0.name == "other.bin" })
        {
            table.selectRowIndexes(IndexSet(integer: row + 1), byExtendingSelection: false)
        }
        app.openQuickView(from: sourceRight, placement: .oppositePanel)
        await settle()
        guard let quickView = source.layout.selectedItem(in: .leftPanel) as? QuickViewItem else {
            return check(false, "Quick View fixture opened in opposite panel")
        }
        check(quickView.isFollowing, "Quick View starts following source browser")
        target.frameController.acceptTab(quickView.id, from: source.layout, in: .rightPanel, at: 0)
        await settle()
        check(
            !quickView.isFollowing && quickView.isPinned,
            "Quick View moved to another window detaches from its old source browser")
        quickView.viewController.tryToPerform(#selector(BrowserActions.browserEdit(_:)), with: nil)
        await settle()
        let openedFromQV = app.workspace.allItems.compactMap { $0 as? EditorItem }
            .first { $0.url.resolvingSymlinksInPath() == otherFileURL }
        if let openedFromQV {
            check(
                app.controller(containing: openedFromQV.id) === target,
                "moved Quick View opens its editor in the new window")
            app.controller(containing: openedFromQV.id)?.layout.remove(openedFromQV.id)
            openedFromQV.willClose()
        } else {
            check(false, "moved Quick View opens its file in an editor")
        }
        editor.discardChanges()
    }
}
