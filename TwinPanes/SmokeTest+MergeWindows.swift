import AppKit
import BrowserKit
import EditorKit
import WorkspaceKit

extension SmokeTest {
    /// Verifies `Window › Merge All Windows` across three real windows with distinct
    /// tab sides, dirty file editors, drawer items, zoom, preview pane retention,
    /// disabled automatic system window tabbing, and Quick View Edit routing.
    func mergeWindows(_ check: (Bool, String) -> Void) async {
        check(
            !NSWindow.allowsAutomaticWindowTabbing,
            "automatic system window tabbing is disabled")

        guard let mergeCommand = app.registry.command(.mergeAllWindows) else {
            return check(false, "Merge All Windows is registered")
        }
        let windowMenu = NSApp.mainMenu?.item(withTitle: "Window")?.submenu
        let mergeMenuItem = windowMenu?.items.first {
            $0.action == #selector(AppActions.mergeAllMainWindows(_:))
        }
        check(
            mergeMenuItem != nil
                && mergeCommand.action == #selector(AppActions.mergeAllMainWindows(_:))
                && mergeCommand.action != #selector(NSWindow.mergeAllWindows(_:)),
            "Window menu uses dedicated mergeAllMainWindows(_:) action")

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("smoke-merge-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let leftFile = folder.appendingPathComponent("left-dirty.txt")
        let rightFile = folder.appendingPathComponent("right-dirty.txt")
        let previewFile = folder.appendingPathComponent("quickview.txt")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("left-orig".utf8).write(to: leftFile)
            try Data("right-orig".utf8).write(to: rightFile)
            try Data("preview-content".utf8).write(to: previewFile)
        } catch {
            return check(false, "create merge-windows temp files: \(error)")
        }

        let first = app.openMainWindow()
        check(
            mergeMenuItem.map { !app.validateMenuItem($0) } == true,
            "Merge All Windows is disabled with one window open")

        let second = app.openMainWindow()
        let third = app.openMainWindow()
        check(
            app.windowControllers.count == 3
                && [first, second, third].allSatisfy { $0.window?.tabbingMode == .disallowed },
            "three windows open with system window tabbing disallowed")
        check(
            mergeMenuItem.map { app.validateMenuItem($0) } == true,
            "Merge All Windows is enabled with three windows open")

        // Target window: preview pane open, drawer item present, and zoomed.
        if !first.frameController.isPreviewPaneShown {
            first.frameController.togglePreviewPane(nil)
        }
        let targetDrawer = app.makeEditorSession().makeView()
        first.layout.insert(targetDrawer, in: .drawer)
        first.layout.toggleZoom(first.layout.items(in: .leftPanel).first?.id)

        // Second window: dirty file on the left, placeholder on the right, drawer item, zoomed.
        guard
            let leftDirty = app.openFile(
                leftFile, in: second, slot: .leftPanel, startingIn: .text)
        else { return check(false, "open left dirty file in second window") }
        await leftDirty.finishTextLoad()
        do {
            try leftDirty.session.replace(
                0..<0, with: Data("L-EDIT:".utf8), selectionBefore: 0..<0, selectionAfter: 7..<7)
        } catch {
            return check(false, "edit left dirty file: \(error)")
        }
        let secondRightExtra = app.makeEditorSession().makeView()
        second.layout.insert(secondRightExtra, in: .rightPanel)
        let secondDrawer = app.makeEditorSession().makeView()
        second.layout.insert(secondDrawer, in: .drawer)
        second.layout.toggleZoom(leftDirty.id)

        // Third window: browser listing temp folder + following Quick View on right + dirty right file + drawer item.
        guard let thirdBrowser = third.layout.items(in: .leftPanel).first as? BrowserItem else {
            return check(false, "third window starts with a left browser")
        }
        thirdBrowser.go(to: folder)
        await thirdBrowser.listed()
        if let qvIndex = thirdBrowser.entries.firstIndex(where: { $0.name == "quickview.txt" }),
            let table = thirdBrowser.preferredFirstResponder as? NSTableView
        {
            table.selectRowIndexes([qvIndex + 1], byExtendingSelection: false)
            app.openQuickView(from: thirdBrowser, placement: .oppositePanel)
        }
        let movedQuickView = third.layout.items(in: .rightPanel).compactMap {
            $0 as? QuickViewItem
        }.first
        check(movedQuickView != nil, "third window opened a following Quick View on the right")

        guard
            let rightDirty = app.openFile(
                rightFile, in: third, slot: .rightPanel, startingIn: .text)
        else { return check(false, "open right dirty file in third window") }
        await rightDirty.finishTextLoad()
        do {
            try rightDirty.session.replace(
                0..<0, with: Data("R-EDIT:".utf8), selectionBefore: 0..<0, selectionAfter: 7..<7)
        } catch {
            return check(false, "edit right dirty file: \(error)")
        }
        let thirdDrawer = app.makeEditorSession().makeView()
        third.layout.insert(thirdDrawer, in: .drawer)

        await settle()

        // Explicitly order windows front-to-back: first (target), third, second.
        second.window?.orderFront(nil)
        third.window?.orderFront(nil)
        first.window?.makeKeyAndOrderFront(nil)
        await settle()

        let ordered = app.orderedWindowControllers()
        guard let target = ordered.first else {
            return check(false, "ordered windows is non-empty")
        }
        let targetHadPreview = target.frameController.isPreviewPaneShown
        let sources = ordered.filter { $0 !== target }
        check(
            target === first
                && sources.map(ObjectIdentifier.init)
                    == [third, second].map(ObjectIdentifier.init),
            "frontmost window is the merge target and sources follow z-order")
        let expectedLeft = ([target] + sources).flatMap {
            $0.layout.items(in: .leftPanel).map(\.id)
        }
        let expectedRight = ([target] + sources).flatMap {
            $0.layout.items(in: .rightPanel).map(\.id)
        }
        let expectedDrawer = ([target] + sources).flatMap { $0.layout.items(in: .drawer).map(\.id) }
        check(
            expectedLeft.count >= 4 && expectedRight.count >= 5 && expectedDrawer.count == 3,
            "pre-merge counts ready (L:\(expectedLeft.count) R:\(expectedRight.count) D:\(expectedDrawer.count))"
        )

        // An open modal sheet on any window blocks merging so beginSheetModal never hangs.
        if let sourceWindow = second.window {
            let sheet = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 240, height: 100),
                styleMask: [.titled], backing: .buffered, defer: true)
            sourceWindow.beginSheet(sheet) { _ in }
            await settle()
            check(
                sourceWindow.attachedSheet === sheet
                    && mergeMenuItem.map { !app.validateMenuItem($0) } == true,
                "Merge All Windows is disabled while a source window has a modal sheet")
            app.mergeAllWindows(into: target)
            await settle()
            check(
                app.windowControllers.count == 3 && sourceWindow.attachedSheet === sheet,
                "mergeAllWindows refuses to merge while a source window has a modal sheet")
            sourceWindow.endSheet(sheet)
            await settle()
            second.window?.orderFront(nil)
            third.window?.orderFront(nil)
            first.window?.makeKeyAndOrderFront(nil)
            await settle()
        }

        // Invoke through the command dispatcher targeting the frontmost window.
        let dispatched = app.dispatcher.perform(mergeCommand, in: target.window)
        check(dispatched, "Merge All Windows command dispatched")
        await settle()

        check(
            app.windowControllers.count == 1 && app.windowControllers.first === target,
            "emptied source windows closed leaving only the target window")
        check(
            app.workspace.allLayouts.count == 1 && app.workspace.allLayouts.first === target.layout,
            "only the target layout remains registered")
        check(
            target.window?.attachedSheet == nil,
            "merging dirty windows raised no dirty-session prompt sheet")
        check(
            target.layout.items(in: .leftPanel).map(\.id) == expectedLeft,
            "left panel tabs appended in window order")
        check(
            target.layout.items(in: .rightPanel).map(\.id) == expectedRight,
            "right panel tabs appended in window order")
        check(
            target.layout.items(in: .drawer).map(\.id) == expectedDrawer,
            "bottom-drawer items appended in window order")
        check(
            target.layout.zoomedItemID == nil,
            "target zoom was cleared by merge")
        check(
            target.frameController.isPreviewPaneShown == targetHadPreview && targetHadPreview,
            "target preview pane state retained")
        check(
            target.layout.item(leftDirty.id) === leftDirty
                && target.layout.slot(of: leftDirty.id) == .leftPanel
                && target.layout.item(rightDirty.id) === rightDirty
                && target.layout.slot(of: rightDirty.id) == .rightPanel,
            "dirty editors kept their object identity and panel sides")

        let leftBytes = (try? leftDirty.read(0..<leftDirty.length)).map {
            String(decoding: $0, as: UTF8.self)
        }
        let rightBytes = (try? rightDirty.read(0..<rightDirty.length)).map {
            String(decoding: $0, as: UTF8.self)
        }
        check(
            leftDirty.isDirty && leftBytes == "L-EDIT:left-orig"
                && rightDirty.isDirty && rightBytes == "R-EDIT:right-orig",
            "dirty sessions retained unsaved edits across merge")

        if let qv = movedQuickView {
            check(
                app.quickViewSources[qv.id] == thirdBrowser.id,
                "following Quick View stayed linked to its source browser after merge")
            target.layout.select(qv.id)
            await settle()
            target.window?.makeFirstResponder(qv.preferredFirstResponder)
            if let editCommand = app.registry.command(.browserEdit) {
                let opened = app.dispatcher.perform(editCommand, in: target.window)
                let openedEditor = target.layout.items(in: .rightPanel).compactMap {
                    $0 as? EditorItem
                }.first { $0.url.lastPathComponent == "quickview.txt" }
                check(
                    opened && openedEditor != nil
                        && app.controller(containing: openedEditor!.id) === target,
                    "Quick View Edit after merge opens in the target window")
            } else {
                check(false, "browserEdit command registered")
            }
        }

        check(
            mergeMenuItem.map { !app.validateMenuItem($0) } == true,
            "Merge All Windows is disabled again after merging to one window")

        // Clean up dirty sessions and close the target window cleanly.
        leftDirty.discardChanges()
        rightDirty.discardChanges()
        target.closeWithoutAsking()
        await settle()
        check(app.workspace.allLayouts.isEmpty, "merged target window closes cleanly")
    }
}
