import AppKit
import Testing

@testable import WorkspaceKit

@MainActor
@Suite struct MergeWindowsTests {
    private func makeController(
        in workspace: WorkspaceRegistry,
        closeCoordinator: CloseCoordinator? = nil
    ) -> MainWindowController {
        let layout = MainFrameLayout(filler: .testBrowsers)
        let coordinator =
            closeCoordinator
            ?? CloseCoordinator(openItems: { workspace.allItems }) { _ in .cancel }
        let controller = MainWindowController(
            layout: layout, workspace: workspace,
            dispatcher: CommandDispatcher(registry: CommandRegistry()),
            closeCoordinator: coordinator)
        return controller
    }

    @Test func mergesThreeLayoutsInOrderPreservingSidesDrawerPreviewAndClearingZoom() {
        let target = MainFrameLayout(filler: .testBrowsers)
        let second = MainFrameLayout(filler: .testBrowsers)
        let third = MainFrameLayout(filler: .testBrowsers)

        let tLeft = TestItem("t-left", slot: .leftPanel)
        let tRight = TestItem("t-right", slot: .rightPanel)
        let tDrawer = TestItem("t-drawer", slot: .drawer)
        let tPreview = TestItem("t-preview", slot: .preview)
        target.insert(tLeft, in: .leftPanel)
        target.insert(tRight, in: .rightPanel)
        target.insert(tDrawer, in: .drawer)
        target.insert(tPreview, in: .preview)
        target.select(tLeft.id)
        target.toggleZoom(tLeft.id)

        let sLeft1 = TestItem("s-left-1", slot: .leftPanel)
        let sLeft2 = TestItem("s-left-2", slot: .leftPanel)
        let sRight = TestItem("s-right", slot: .rightPanel)
        let sDrawer = TestItem("s-drawer", slot: .drawer)
        let sPreview = TestItem("s-preview", slot: .preview)
        second.insert(sLeft1, in: .leftPanel)
        second.insert(sLeft2, in: .leftPanel)
        second.insert(sRight, in: .rightPanel)
        second.insert(sDrawer, in: .drawer)
        second.insert(sPreview, in: .preview)
        second.toggleZoom(sRight.id)

        let xLeft = TestItem("x-left", slot: .leftPanel)
        let xRight1 = TestItem("x-right-1", slot: .rightPanel)
        let xRight2 = TestItem("x-right-2", slot: .rightPanel)
        let xDrawer = TestItem("x-drawer", slot: .drawer)
        let xPreview = TestItem("x-preview", slot: .preview)
        third.insert(xLeft, in: .leftPanel)
        third.insert(xRight1, in: .rightPanel)
        third.insert(xRight2, in: .rightPanel)
        third.insert(xDrawer, in: .drawer)
        third.insert(xPreview, in: .preview)

        var notifications: [String] = []
        let tTok = target.observe { notifications.append("target") }
        let sTok = second.observe { notifications.append("second") }
        let xTok = third.observe { notifications.append("third") }
        _ = (tTok, sTok, xTok)

        target.merge(from: [target, second, third, second])

        #expect(
            target.items(in: .leftPanel).map(\.title) == [
                "t-left", "s-left-1", "s-left-2", "x-left",
            ])
        #expect(
            target.items(in: .rightPanel).map(\.title) == [
                "t-right", "s-right", "x-right-1", "x-right-2",
            ])
        #expect(target.items(in: .drawer).map(\.title) == ["t-drawer", "s-drawer", "x-drawer"])
        #expect(target.items(in: .preview).map(\.title) == ["t-preview"])
        #expect(target.selection[.leftPanel] == tLeft.id)
        #expect(target.selection[.rightPanel] == tRight.id)
        #expect(target.selection[.drawer] == tDrawer.id)
        #expect(target.selection[.preview] == tPreview.id)
        #expect(target.activePanel == .leftPanel)
        #expect(target.zoomedItemID == nil)

        #expect(second.items(in: .leftPanel).isEmpty)
        #expect(second.items(in: .rightPanel).isEmpty)
        #expect(second.items(in: .drawer).isEmpty)
        #expect(second.items(in: .preview).map(\.title) == ["s-preview"])
        #expect(second.zoomedItemID == nil)

        #expect(third.items(in: .leftPanel).isEmpty)
        #expect(third.items(in: .rightPanel).isEmpty)
        #expect(third.items(in: .drawer).isEmpty)
        #expect(third.items(in: .preview).map(\.title) == ["x-preview"])
        #expect(third.zoomedItemID == nil)

        // Item instances are reparented, never recreated or closed.
        #expect(target.item(sLeft1.id) === sLeft1)
        #expect(target.item(xRight2.id) === xRight2)
        #expect(target.item(sDrawer.id) === sDrawer)
        #expect(sLeft1.closes == 0 && xRight2.closes == 0 && sDrawer.closes == 0)

        // Sources notify before target so observers never see moved items missing.
        #expect(notifications == ["second", "third", "target"])
    }

    @Test func mergeSetsTargetSelectionWhenTargetSlotWasEmpty() {
        let target = MainFrameLayout(filler: .testBrowsers)
        let source = MainFrameLayout(filler: .testBrowsers)
        let drawerItem = TestItem("d1", slot: .drawer)
        source.insert(drawerItem, in: .drawer)
        target.merge(from: [source])
        #expect(target.items(in: .drawer).map(\.id) == [drawerItem.id])
        #expect(target.selection[.drawer] == drawerItem.id)
    }

    @Test func mergingThreeWindowsClosesSourcesWithoutPromptsAndPreservesStatus() {
        let workspace = WorkspaceRegistry()
        var promptCount = 0
        let coordinator = CloseCoordinator(openItems: { workspace.allItems }) { _ in
            promptCount += 1
            return .cancel
        }
        let target = makeController(in: workspace, closeCoordinator: coordinator)
        let source1 = makeController(in: workspace, closeCoordinator: coordinator)
        let source2 = makeController(in: workspace, closeCoordinator: coordinator)

        _ = target.frameController.view
        _ = source1.frameController.view
        _ = source2.frameController.view

        let dirty1 = TestItem("dirty-1", slot: .leftPanel)
        dirty1.ownDirty = true
        source1.layout.insert(dirty1, in: .leftPanel)
        dirty1.host?.showStatus("Modified", trailing: "12 bytes")

        let dirty2 = TestItem("dirty-2", slot: .rightPanel)
        dirty2.ownDirty = true
        source2.layout.insert(dirty2, in: .rightPanel)
        dirty2.host?.showStatus("Edited", trailing: "24 bytes")

        let source1Preview = TestItem("s1-preview", slot: .preview)
        source1.layout.insert(source1Preview, in: .preview)

        let targetPreview = TestItem("target-preview", slot: .preview)
        target.layout.insert(targetPreview, in: .preview)

        target.layout.fillEmptyPanels()
        source1.layout.fillEmptyPanels()
        source2.layout.fillEmptyPanels()

        // Both target and source1 start zoomed.
        target.layout.toggleZoom(target.layout.items(in: .leftPanel).first?.id)
        source1.layout.toggleZoom(dirty1.id)

        // All three windows disallow automatic system window tabbing.
        #expect(target.window?.tabbingMode == .disallowed)
        #expect(source1.window?.tabbingMode == .disallowed)
        #expect(source2.window?.tabbingMode == .disallowed)

        // Merge and close emptied sources.
        target.frameController.merge(from: [source1.frameController, source2.frameController])
        source1.closeWithoutAsking()
        source2.closeWithoutAsking()

        #expect(promptCount == 0)
        #expect(workspace.allLayouts.count == 1)
        #expect(workspace.allLayouts.first === target.layout)
        #expect(target.layout.zoomedItemID == nil)
        #expect(target.layout.items(in: .preview).map(\.id) == [targetPreview.id])
        #expect(target.layout.slot(of: dirty1.id) == .leftPanel)
        #expect(target.layout.slot(of: dirty2.id) == .rightPanel)
        #expect(dirty1.isDirty && dirty2.isDirty)
        #expect(dirty1.closes == 0 && dirty2.closes == 0)
        // Preview item left in source window closes cleanly with the source window.
        #expect(source1Preview.closes == 1)

        // Selecting a moved dirty tab shows its preserved status text in the target window.
        target.layout.select(dirty1.id)
        let leftPanelView = subview(in: target.frameController.view, id: SlotID.leftPanel.rawValue)
        let leading = leftPanelView.flatMap { subview(in: $0, id: "statusLine") as? NSTextField }
        let trailing = leftPanelView.flatMap {
            subview(in: $0, id: "statusTrailing") as? NSTextField
        }
        #expect(leading?.stringValue == "Modified")
        #expect(trailing?.stringValue == "12 bytes")

        target.closeWithoutAsking()
    }

    private func subview(in root: NSView, id: String) -> NSView? {
        if root.accessibilityIdentifier() == id { return root }
        return root.subviews.lazy.compactMap { subview(in: $0, id: id) }.first
    }
}
