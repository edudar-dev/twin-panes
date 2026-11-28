import AppKit
import Testing

@testable import WorkspaceKit

/// Each panel shows its selected tab's status, independently of keyboard focus.
@MainActor
@Suite struct MainFrameStatusTests {
    let layout = MainFrameLayout(filler: .testBrowsers)
    let left = TestItem("left")
    let right = TestItem("right", slot: .rightPanel)

    func frame() -> MainFrameViewController {
        let frame = MainFrameViewController(
            layout: layout,
            closeCoordinator: CloseCoordinator(openItems: { [] }) { _ in .discard })
        layout.insert(left)
        layout.insert(right)
        layout.activate(.leftPanel)
        frame.loadView()
        return frame
    }

    func find(_ id: String, in view: NSView) -> NSView? {
        if view.accessibilityIdentifier() == id { return view }
        return view.subviews.lazy.compactMap { find(id, in: $0) }.first
    }

    func statusLine(of frame: MainFrameViewController, in slot: SlotID = .leftPanel) -> String? {
        guard let panel = find(slot.rawValue, in: frame.view) else { return nil }
        return (find("statusLine", in: panel) as? NSTextField)?.stringValue
    }

    func trailingStatus(of frame: MainFrameViewController, in slot: SlotID = .leftPanel) -> String?
    {
        guard let panel = find(slot.rawValue, in: frame.view) else { return nil }
        return (find("statusTrailing", in: panel) as? NSTextField)?.stringValue
    }

    @Test func theActivePanelsTabWritesTheStatusLine() {
        let frame = frame()
        left.host?.showStatus("from the left")
        #expect(statusLine(of: frame) == "from the left")
    }

    @Test func theActivePanelsTabWritesLeadingAndTrailingStatus() {
        let frame = frame()
        left.host?.showStatus("2 selected · 1 KB", trailing: "15 items (7 folders)")
        #expect(statusLine(of: frame) == "2 selected · 1 KB")
        #expect(trailingStatus(of: frame) == "15 items (7 folders)")
        left.host?.showStatus("only leading")
        #expect(statusLine(of: frame) == "only leading")
        #expect(trailingStatus(of: frame) == "")
    }

    @Test func bothPanelsShowTheirOwnStatusWithoutChangingFocus() {
        let frame = frame()
        left.host?.showStatus("from the left", trailing: "left stats")
        right.host?.showStatus("from the right", trailing: "right stats")
        #expect(statusLine(of: frame) == "from the left")
        #expect(trailingStatus(of: frame) == "left stats")
        #expect(statusLine(of: frame, in: .rightPanel) == "from the right")
        #expect(trailingStatus(of: frame, in: .rightPanel) == "right stats")
        layout.activate(.rightPanel)
        #expect(statusLine(of: frame) == "from the left")
        #expect(statusLine(of: frame, in: .rightPanel) == "from the right")
    }

    @Test func aTabBehindTheSelectedOneDoesntWriteTheStatusLine() {
        let frame = frame()
        let front = TestItem("front")
        layout.insert(front)
        left.host?.showStatus("from behind")
        #expect(statusLine(of: frame) == "")
        front.host?.showStatus("from the front")
        #expect(statusLine(of: frame) == "from the front")
    }

    @Test func theZoomedItemWritesTheStatusLine() {
        let frame = frame()
        layout.toggleZoom(right.id)
        right.host?.showStatus("zoomed")
        let zoom = find("zoomStatus", in: frame.view)
        #expect(zoom?.isHidden == false)
        #expect(
            zoom.flatMap { find("statusLine", in: $0) as? NSTextField }?.stringValue == "zoomed")
        layout.exitZoom()
        #expect(zoom?.isHidden == true)
        #expect(statusLine(of: frame, in: .rightPanel) == "zoomed")
    }

    @Test func selectingATabRestoresItsLatestStatus() {
        let frame = frame()
        left.host?.showStatus("left", trailing: "left stats")
        let front = TestItem("front")
        layout.insert(front)
        #expect(statusLine(of: frame) == "")
        front.host?.showStatus("front")
        left.host?.showStatus("updated behind", trailing: "updated stats")
        #expect(statusLine(of: frame) == "front")
        layout.select(left.id)
        #expect(statusLine(of: frame) == "updated behind")
        #expect(trailingStatus(of: frame) == "updated stats")
    }

    @Test func movingATabMovesItsStatusAndRestoresThePreviousTabsStatus() {
        let frame = frame()
        left.host?.showStatus("left")
        let moving = TestItem("moving")
        layout.insert(moving)
        moving.host?.showStatus("moving", trailing: "moving stats")
        layout.move(moving.id, to: .rightPanel)
        #expect(statusLine(of: frame) == "left")
        #expect(statusLine(of: frame, in: .rightPanel) == "moving")
        #expect(trailingStatus(of: frame, in: .rightPanel) == "moving stats")
    }
}
