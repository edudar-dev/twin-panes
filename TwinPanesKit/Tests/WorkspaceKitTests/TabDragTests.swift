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
        var draggingSequenceNumber = 0
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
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

    private func makeWindowPair() -> (MainWindowController, MainWindowController) {
        let workspace = WorkspaceRegistry()
        let dispatcher = CommandDispatcher(registry: CommandRegistry())
        let closer = CloseCoordinator(openItems: { workspace.allItems }) { _ in .discard }
        func make() -> MainWindowController {
            let c = MainWindowController(
                layout: MainFrameLayout(filler: .testBrowsers), workspace: workspace,
                dispatcher: dispatcher, closeCoordinator: closer)
            c.layout.fillEmptyPanels()
            return c
        }
        return (make(), make())
    }

    private func findView(in node: NSView?, matching: (NSView) -> Bool) -> NSView? {
        guard let node else { return nil }
        if matching(node) { return node }
        for child in node.subviews {
            if let found = findView(in: child, matching: matching) { return found }
        }
        return nil
    }

    private func panel(of slot: SlotID, in controller: MainWindowController) -> NSView? {
        findView(in: controller.window?.contentView) {
            $0.accessibilityIdentifier() == slot.rawValue
        }
    }

    private func statusText(
        of slot: SlotID, in controller: MainWindowController
    ) -> (
        String, String
    ) {
        let root = panel(of: slot, in: controller)
        let lead = findView(in: root) { $0.accessibilityIdentifier() == "statusLine" }
        let trail = findView(in: root) { $0.accessibilityIdentifier() == "statusTrailing" }
        return (
            (lead as? NSTextField)?.stringValue ?? "",
            (trail as? NSTextField)?.stringValue ?? ""
        )
    }

    @Test func draggingATabAcrossWindowsMovesTheItemPreservesStatusAndFocus() {
        let (first, second) = makeWindowPair()
        let moved = TestItem("moved")
        moved.ownDirty = true
        first.layout.insert(moved, in: .leftPanel)
        moved.host?.showStatus("Offset 0x20 (32)", trailing: "Modified")
        second.layout.insert(TestItem("otherRight", slot: .rightPanel), in: .rightPanel)
        #expect(second.frameController.canDropTab(moved.id, in: .rightPanel))
        second.frameController.dropTab(moved.id, in: .rightPanel, at: 0)
        #expect(first.layout.item(moved.id) == nil && moved.closes == 0 && moved.isDirty)
        #expect(first.layout.items(in: .leftPanel).map(\.kind) == ["filler"])
        #expect(second.layout.item(moved.id) === moved && second.layout.activePanel == .rightPanel)
        #expect(
            second.layout.items(in: .rightPanel).map(\.title) == [
                "moved", "rightPanel", "otherRight",
            ])
        #expect(second.layout.focusedPanelItem === moved)
        #expect(second.window?.firstResponder === moved.viewController.view)
        #expect(statusText(of: .rightPanel, in: second) == ("Offset 0x20 (32)", "Modified"))
    }

    @Test func soleBrowserTabCannotBeDraggedToAnotherWindow() {
        let (first, second) = makeWindowPair()
        let onlyBrowser = first.layout.items(in: .leftPanel)[0]
        #expect(!second.frameController.canDropTab(onlyBrowser.id, in: .rightPanel))
        second.frameController.dropTab(onlyBrowser.id, in: .rightPanel, at: 0)
        #expect(first.layout.slot(of: onlyBrowser.id) == .leftPanel)
        #expect(second.layout.item(onlyBrowser.id) == nil)
    }

    @Test func lastNonBrowserTabLeavingWindowRefillsSourcePanelAndClearsZoom() {
        let (first, second) = makeWindowPair()
        let sourceBrowser = first.layout.items(in: .leftPanel)[0]
        let onlyTab = TestItem("onlyTab")
        first.layout.insert(onlyTab, in: .leftPanel)
        first.layout.remove(sourceBrowser.id)
        first.layout.toggleZoom(onlyTab.id)
        second.frameController.acceptTab(onlyTab.id, from: first.layout, in: .leftPanel)
        #expect(first.layout.zoomedItemID == nil)
        #expect(first.layout.items(in: .leftPanel).map(\.kind) == ["filler"])
        #expect(second.layout.focusedPanelItem === onlyTab && onlyTab.closes == 0)
    }

    @Test func crossWindowDropExitsZoomInDestinationAndRejectsWhileZoomed() {
        let (first, second) = makeWindowPair()
        let moved = TestItem("moved")
        first.layout.insert(moved, in: .leftPanel)
        second.layout.toggleZoom()
        #expect(!second.frameController.canDropTab(moved.id, in: .leftPanel))
        let accepted = second.frameController.acceptTab(
            moved.id, from: first.layout, in: .leftPanel)
        #expect(accepted === moved && second.layout.zoomedItemID == nil)
        #expect(second.layout.focusedPanelItem === moved)
    }

    @Test func tabBarPasteboardHandlersAcceptAndMoveCrossWindowTabs() {
        let (first, second) = makeWindowPair()
        let moved = TestItem("moved")
        first.layout.insert(moved, in: .leftPanel)
        guard
            let destBar = findView(
                in: panel(of: .rightPanel, in: second), matching: { $0 is TabBarView })
                as? TabBarView
        else {
            Issue.record("expected tab bar in destination right panel")
            return
        }
        let info = StubTabDragInfo(tabID: moved.id)
        defer { info.draggingPasteboard.releaseGlobally() }
        #expect(destBar.draggingUpdated(info) == .move && destBar.performDragOperation(info))
        #expect(first.layout.item(moved.id) == nil && second.layout.item(moved.id) === moved)
        let onlyBrowser = first.layout.items(in: .leftPanel)[0]
        let rejected = StubTabDragInfo(tabID: onlyBrowser.id)
        defer { rejected.draggingPasteboard.releaseGlobally() }
        #expect(destBar.draggingUpdated(rejected) == [] && !destBar.performDragOperation(rejected))
        #expect(first.layout.slot(of: onlyBrowser.id) == .leftPanel)
    }

    @Test func crossWindowDropPreservesSecondWindowIndependentAfterSourceCloses() {
        let (first, second) = makeWindowPair()
        let moved = TestItem("moved")
        moved.ownDirty = true
        first.layout.insert(moved, in: .leftPanel)
        second.frameController.dropTab(moved.id, in: .leftPanel, at: 0)
        first.closeWithoutAsking()
        #expect(moved.closes == 0 && second.layout.item(moved.id) === moved)
        #expect(second.layout.focusedPanelItem === moved)
    }

    @Test func moveTabToNewWindowValidatesPerWindowAndForwardsMovableTab() {
        let (first, _) = makeWindowPair()
        var forwarded: [ItemID] = []
        first.frameController.onMoveTabToNewWindow = { forwarded.append($0) }
        let menuItem = NSMenuItem(
            title: "Move Tab to New Window",
            action: #selector(MainFrameViewController.moveTabToNewWindow(_:)), keyEquivalent: "")
        #expect(!first.frameController.validateMenuItem(menuItem))
        first.frameController.moveTabToNewWindow(nil)
        #expect(forwarded.isEmpty)
        let editor = TestItem("editor")
        first.layout.insert(editor, in: .leftPanel)
        #expect(first.frameController.validateMenuItem(menuItem))
        first.frameController.moveTabToNewWindow(nil)
        #expect(forwarded == [editor.id])
        first.layout.toggleZoom(editor.id)
        #expect(first.frameController.validateMenuItem(menuItem))
    }
}
