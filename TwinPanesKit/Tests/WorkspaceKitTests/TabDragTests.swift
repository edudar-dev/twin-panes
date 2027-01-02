import AppKit
import Testing

@testable import WorkspaceKit

/// Dragging tabs within a tab bar and onto the other panel's (D46, docs/spec/workspace.md#single-main-frame-and-layout).
/// A synthesized drag isn't reliable, so the drag itself is checked by hand.
@MainActor
@Suite struct TabDragTests {
    let layout = MainFrameLayout(filler: .testBrowsers)
    let a = TestItem("a"), b = TestItem("b"), c = TestItem("c")

    func frame() -> MainFrameViewController {
        for item in [a, b, c] { layout.insert(item) }
        layout.fillEmptyPanels()
        return MainFrameViewController(
            layout: layout,
            closeCoordinator: CloseCoordinator(openItems: { [] }) { _ in .discard })
    }

    func titles(in slot: SlotID) -> [String] { layout.items(in: slot).map(\.title) }

    @Test func aDraggedTabReadsBackAsItsItem() {
        let id = ItemID()
        #expect(ItemID(draggedTab: id.draggedTab) == id)
    }

    @Test func workspaceTabPasteboardTypeMatchesMainBundle() {
        let prefix = Bundle.main.bundleIdentifier ?? "io.github.edudar.twinpanes"
        #expect(NSPasteboard.PasteboardType.workspaceTab.rawValue == "\(prefix).tab")
    }

    @Test func otherPasteboardContentIsntATab() {
        let item = NSPasteboardItem()
        item.setString("not a tab", forType: .string)
        #expect(ItemID(draggedTab: item) == nil)
    }

    @Test(arguments: [(-5.0, 0), (10.0, 0), (60.0, 1), (130.0, 2), (500.0, 3)])
    func theDropGoesAfterTheTabsLeftOfIt(x: Double, expected: Int) {
        #expect(tabInsertionIndex(at: x, tabCentres: [50, 120, 190]) == expected)
    }

    @Test func anEmptyTabBarTakesTheDropFirst() {
        #expect(tabInsertionIndex(at: 40, tabCentres: []) == 0)
    }

    @Test func droppingATabFurtherRightReordersIt() {
        let frame = frame()
        frame.dropTab(a.id, in: .leftPanel, at: 3)
        #expect(titles(in: .leftPanel) == ["b", "c", "a"])
    }

    @Test func droppingATabFurtherLeftReordersIt() {
        let frame = frame()
        frame.dropTab(c.id, in: .leftPanel, at: 0)
        #expect(titles(in: .leftPanel) == ["c", "a", "b"])
    }

    @Test(arguments: [1, 2])
    func droppingATabNextToItselfLeavesTheOrder(insertion: Int) {
        let frame = frame()
        frame.dropTab(b.id, in: .leftPanel, at: insertion)
        #expect(titles(in: .leftPanel) == ["a", "b", "c"])
    }

    @Test func droppingOnTheOtherPanelMovesTheTabThere() {
        let frame = frame()
        frame.dropTab(b.id, in: .rightPanel, at: 0)
        #expect(titles(in: .leftPanel) == ["a", "c"])
        #expect(titles(in: .rightPanel) == ["b", "rightPanel"])
        #expect(layout.focusedPanelItem === b)
    }

    @Test func aPanelsOnlyBrowserCantBeDroppedOnTheOtherPanel() {
        let frame = frame()
        let browser = layout.items(in: .rightPanel)[0]
        #expect(frame.canDropTab(browser.id, in: .rightPanel))
        #expect(!frame.canDropTab(browser.id, in: .leftPanel))
    }

    @Test func aTabFromAnotherWindowCantBeDropped() {
        let frame = frame()
        #expect(!frame.canDropTab(ItemID(), in: .leftPanel))
        #expect(frame.canDropTab(a.id, in: .rightPanel))
    }

    // MARK: Cross-window drags and moves (#24)

    @MainActor
    private final class StubTabDragInfo: NSObject, NSDraggingInfo {
        let draggingPasteboard: NSPasteboard
        var draggingDestinationWindow: NSWindow?
        var draggingSourceOperationMask: NSDragOperation = .move
        var draggingLocation: NSPoint = .zero
        var draggedImageLocation: NSPoint = .zero
        nonisolated var draggedImage: NSImage? { nil }
        var draggingSource: Any?
        var draggingSequenceNumber: Int = 0
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination: Bool = false
        var numberOfValidItemsForDrop: Int = 1
        var springLoadingHighlight: NSSpringLoadingHighlight = .none

        init(tabID: ItemID) {
            let board = NSPasteboard(name: .init("TabDragTests-\(UUID().uuidString)"))
            board.clearContents()
            board.writeObjects([tabID.draggedTab])
            draggingPasteboard = board
        }

        func slideDraggedImage(to screenPoint: NSPoint) {}
        func enumerateDraggingItems(
            options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?,
            classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
            using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
        ) {}
        func resetSpringLoading() {}
    }

    private func makeWindowPair() -> (
        workspace: WorkspaceRegistry, first: MainWindowController, second: MainWindowController
    ) {
        let workspace = WorkspaceRegistry()
        let dispatcher = CommandDispatcher(registry: CommandRegistry())
        let closer = CloseCoordinator(openItems: { workspace.allItems }) { _ in .discard }
        let first = MainWindowController(
            layout: MainFrameLayout(filler: .testBrowsers), workspace: workspace,
            dispatcher: dispatcher, closeCoordinator: closer)
        let second = MainWindowController(
            layout: MainFrameLayout(filler: .testBrowsers), workspace: workspace,
            dispatcher: dispatcher, closeCoordinator: closer)
        first.layout.fillEmptyPanels()
        second.layout.fillEmptyPanels()
        return (workspace, first, second)
    }

    private func statusText(
        of slot: SlotID, in controller: MainWindowController
    ) -> (
        String, String
    ) {
        let root = controller.window?.contentView
        func view(id: String, in node: NSView?) -> NSView? {
            guard let node else { return nil }
            if node.accessibilityIdentifier() == id { return node }
            return node.subviews.lazy.compactMap { view(id: id, in: $0) }.first
        }
        let panel = view(id: slot.rawValue, in: root)
        let leading = (view(id: "statusLine", in: panel) as? NSTextField)?.stringValue ?? ""
        let trailing = (view(id: "statusTrailing", in: panel) as? NSTextField)?.stringValue ?? ""
        return (leading, trailing)
    }

    private func tabBar(of slot: SlotID, in controller: MainWindowController) -> TabBarView? {
        func find(in node: NSView) -> TabBarView? {
            if let bar = node as? TabBarView { return bar }
            return node.subviews.lazy.compactMap(find).first
        }
        func panel(id: String, in node: NSView) -> NSView? {
            if node.accessibilityIdentifier() == id { return node }
            return node.subviews.lazy.compactMap { panel(id: id, in: $0) }.first
        }
        guard let root = controller.window?.contentView,
            let slotView = panel(id: slot.rawValue, in: root)
        else { return nil }
        return find(in: slotView)
    }

    @Test func draggingATabAcrossWindowsMovesTheItemPreservesStatusAndFocus() {
        let (_, first, second) = makeWindowPair()
        let moved = TestItem("moved")
        moved.ownDirty = true
        let otherRight = TestItem("otherRight", slot: .rightPanel)
        first.layout.insert(moved, in: .leftPanel)
        moved.host?.showStatus("Offset 0x20 (32)", trailing: "Modified")
        second.layout.insert(otherRight, in: .rightPanel)

        #expect(second.frameController.canDropTab(moved.id, in: .rightPanel))
        second.frameController.dropTab(moved.id, in: .rightPanel, at: 0)

        #expect(first.layout.item(moved.id) == nil)
        #expect(first.layout.items(in: .leftPanel).map(\.kind) == ["filler"])
        #expect(moved.closes == 0)
        #expect(moved.isDirty)
        #expect(second.layout.item(moved.id) === moved)
        #expect(
            second.layout.items(in: .rightPanel).map(\.title) == [
                "moved", "rightPanel", "otherRight",
            ])
        #expect(second.layout.activePanel == .rightPanel)
        #expect(second.layout.focusedPanelItem === moved)
        #expect(second.window?.firstResponder === moved.viewController.view)
        let status = statusText(of: .rightPanel, in: second)
        #expect(status.0 == "Offset 0x20 (32)")
        #expect(status.1 == "Modified")
    }

    @Test func soleBrowserTabCannotBeDraggedToAnotherWindow() {
        let (_, first, second) = makeWindowPair()
        let onlyBrowser = first.layout.items(in: .leftPanel)[0]
        #expect(!second.frameController.canDropTab(onlyBrowser.id, in: .rightPanel))
        second.frameController.dropTab(onlyBrowser.id, in: .rightPanel, at: 0)
        #expect(first.layout.slot(of: onlyBrowser.id) == .leftPanel)
        #expect(second.layout.item(onlyBrowser.id) == nil)
    }

    @Test func lastNonBrowserTabLeavingWindowRefillsSourcePanelAndClearsZoom() {
        let (_, first, second) = makeWindowPair()
        let sourceBrowser = first.layout.items(in: .leftPanel)[0]
        let onlyTab = TestItem("onlyTab")
        first.layout.insert(onlyTab, in: .leftPanel)
        first.layout.remove(sourceBrowser.id)
        first.layout.toggleZoom(onlyTab.id)
        #expect(first.layout.items(in: .leftPanel).map(\.id) == [onlyTab.id])
        #expect(first.layout.zoomedItemID == onlyTab.id)

        second.frameController.acceptTab(onlyTab.id, from: first.layout, in: .leftPanel)

        #expect(first.layout.zoomedItemID == nil)
        #expect(first.layout.items(in: .leftPanel).map(\.kind) == ["filler"])
        #expect(second.layout.focusedPanelItem === onlyTab)
        #expect(onlyTab.closes == 0)
    }

    @Test func crossWindowDropExitsZoomInDestinationAndRejectsWhileZoomed() {
        let (_, first, second) = makeWindowPair()
        let moved = TestItem("moved")
        first.layout.insert(moved, in: .leftPanel)
        second.layout.toggleZoom()

        #expect(!second.frameController.canDropTab(moved.id, in: .leftPanel))
        let accepted = second.frameController.acceptTab(
            moved.id, from: first.layout, in: .leftPanel)
        #expect(accepted === moved)
        #expect(second.layout.zoomedItemID == nil)
        #expect(second.layout.focusedPanelItem === moved)
    }

    @Test func tabBarPasteboardHandlersAcceptAndMoveCrossWindowTabs() {
        let (_, first, second) = makeWindowPair()
        let moved = TestItem("moved")
        first.layout.insert(moved, in: .leftPanel)
        guard let destBar = tabBar(of: .rightPanel, in: second) else {
            Issue.record("expected tab bar in destination right panel")
            return
        }
        let info = StubTabDragInfo(tabID: moved.id)
        #expect(destBar.draggingUpdated(info) == .move)
        #expect(destBar.performDragOperation(info))
        #expect(first.layout.item(moved.id) == nil)
        #expect(second.layout.slot(of: moved.id) == .rightPanel)
        #expect(second.layout.item(moved.id) === moved)

        let onlyBrowser = first.layout.items(in: .leftPanel)[0]
        let rejected = StubTabDragInfo(tabID: onlyBrowser.id)
        #expect(destBar.draggingUpdated(rejected) == [])
        #expect(!destBar.performDragOperation(rejected))
        #expect(first.layout.slot(of: onlyBrowser.id) == .leftPanel)
    }

    @Test func crossWindowDropPreservesSecondWindowIndependentAfterSourceCloses() {
        let (_, first, second) = makeWindowPair()
        let moved = TestItem("moved")
        moved.ownDirty = true
        first.layout.insert(moved, in: .leftPanel)
        second.frameController.dropTab(moved.id, in: .leftPanel, at: 0)
        first.closeWithoutAsking()

        #expect(moved.closes == 0)
        #expect(second.layout.item(moved.id) === moved)
        #expect(second.layout.focusedPanelItem === moved)
    }

    @Test func moveTabToNewWindowValidatesPerWindowAndForwardsMovableTab() {
        let (_, first, _) = makeWindowPair()
        var forwarded: [ItemID] = []
        first.frameController.onMoveTabToNewWindow = { forwarded.append($0) }
        let menuItem = NSMenuItem(
            title: "Move Tab to New Window",
            action: #selector(MainFrameViewController.moveTabToNewWindow(_:)),
            keyEquivalent: "")
        #expect(!first.frameController.validateMenuItem(menuItem))
        first.frameController.moveTabToNewWindow(nil)
        #expect(forwarded.isEmpty)

        let editor = TestItem("editor")
        first.layout.insert(editor, in: .leftPanel)
        #expect(first.frameController.validateMenuItem(menuItem))
        first.frameController.moveTabToNewWindow(nil)
        #expect(forwarded == [editor.id])

        // Single Pane Mode keeps Move Tab to New Window enabled for a movable tab.
        first.layout.toggleZoom(editor.id)
        #expect(first.frameController.validateMenuItem(menuItem))
    }
}
