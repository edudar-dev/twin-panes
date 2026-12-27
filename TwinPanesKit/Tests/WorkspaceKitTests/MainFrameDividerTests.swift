import AppKit
import Testing

@testable import WorkspaceKit

/// The panel divider answers to keyboard moves and a double-click
/// (docs/spec/workspace.md#panel-divider).
@MainActor
@Suite struct MainFrameDividerTests {
    private static let windowSize = NSSize(width: 1000, height: 600)
    private static let startFraction = 0.3
    private static let step = 0.05
    private static let tolerance = 0.005

    func placedFrame() throws -> (MainWindowController, NSSplitView) {
        let controller = MainFramePreviewPaneTests().makeController()
        let window = try #require(controller.window)
        window.setContentSize(Self.windowSize)
        window.layoutIfNeeded()
        controller.frameController.viewDidAppear()
        let left = try #require(
            MainFrameFocusTests.view(in: window.contentView!, id: SlotID.leftPanel.rawValue))
        let split = try #require(left.superview as? NSSplitView)
        split.setPosition(
            round((split.bounds.width - split.dividerThickness) * Self.startFraction),
            ofDividerAt: 0)
        window.layoutIfNeeded()
        return (controller, split)
    }

    private func fraction(of controller: MainWindowController) throws -> Double {
        try #require(controller.frameController.windowState.dividerFraction)
    }

    private func isEnabled(_ action: Selector, _ frame: MainFrameViewController) -> Bool {
        frame.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: ""))
    }

    private static let actions = [
        #selector(MainFrameViewController.moveDividerLeft(_:)),
        #selector(MainFrameViewController.moveDividerRight(_:)),
        #selector(MainFrameViewController.equalizePanels(_:)),
    ]

    @Test func eachMoveTakesFivePercentAndRestoreEvensThePanels() throws {
        let (controller, _) = try placedFrame()
        let frame = controller.frameController
        frame.moveDividerRight(nil)
        #expect(
            abs(try fraction(of: controller) - (Self.startFraction + Self.step)) <= Self.tolerance)
        frame.moveDividerLeft(nil)
        #expect(abs(try fraction(of: controller) - Self.startFraction) <= Self.tolerance)
        frame.equalizePanels(nil)
        #expect(abs(try fraction(of: controller) - 0.5) <= Self.tolerance)
    }

    @Test func movesStopAtThePanelsMinimumWidth() throws {
        let (controller, split) = try placedFrame()
        for _ in 0..<20 { controller.frameController.moveDividerLeft(nil) }
        #expect(split.arrangedSubviews[0].frame.width >= 240)
        for _ in 0..<20 { controller.frameController.moveDividerRight(nil) }
        #expect(split.arrangedSubviews[1].frame.width >= 240)
    }

    @Test func singlePaneModeDisablesTheDividerCommands() throws {
        let (controller, _) = try placedFrame()
        let frame = controller.frameController
        #expect(Self.actions.allSatisfy { isEnabled($0, frame) })
        frame.toggleZoom(nil)
        #expect(!Self.actions.contains { isEnabled($0, frame) })
        frame.equalizePanels(nil)
        frame.toggleZoom(nil)
        #expect(abs(try fraction(of: controller) - Self.startFraction) <= Self.tolerance)
    }

    /// A side pane pushes the divider; the user's restore replaces the position it was
    /// pushed from.
    @Test func restoringBesideASidePaneKeepsTheEvenSplitWhenItCloses() throws {
        let (controller, split) = try placedFrame()
        let frame = controller.frameController
        let window = try #require(controller.window)
        frame.previewPane = MainFramePreviewPaneTests().focusableVC()
        split.setPosition(split.bounds.width - 250, ofDividerAt: 0)
        window.layoutIfNeeded()
        frame.togglePreviewPane(nil)
        frame.equalizePanels(nil)
        frame.togglePreviewPane(nil)
        window.layoutIfNeeded()
        #expect(abs(try fraction(of: controller) - 0.5) <= Self.tolerance)
    }

    @Test func doubleClickingTheDividerEvensThePanels() throws {
        let (controller, split) = try placedFrame()
        let window = try #require(controller.window)
        try doubleClick(
            split,
            at: NSPoint(
                x: split.arrangedSubviews[0].frame.maxX + split.dividerThickness / 2,
                y: split.bounds.midY), in: window)
        #expect(abs(try fraction(of: controller) - 0.5) <= Self.tolerance)
    }

    /// Views in a panel that don't take a click pass it up to the split view.
    @Test func doubleClickingInAPanelLeavesTheSplit() throws {
        let (controller, split) = try placedFrame()
        let window = try #require(controller.window)
        let panel = split.arrangedSubviews[0]
        let footer = try #require(MainFrameFocusTests.view(in: panel, id: "statusLine"))
        try doubleClick(
            footer, at: NSPoint(x: footer.bounds.midX, y: footer.bounds.midY), in: window)
        // Past the panel's only tab, the tab bar is empty.
        let emptyTabBar = NSPoint(x: panel.bounds.maxX - 8, y: panel.bounds.maxY - 8)
        try doubleClick(panel, at: emptyTabBar, in: window)
        #expect(abs(try fraction(of: controller) - Self.startFraction) <= Self.tolerance)
    }

    /// Sends the click to the view under `point` itself: a window that isn't key, as in a
    /// test run, drops clicks on views that don't accept the first mouse.
    private func doubleClick(_ view: NSView, at point: NSPoint, in window: NSWindow) throws {
        let location = view.convert(point, to: nil)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2,
                pressure: 1))
        try #require(window.contentView?.hitTest(location)).mouseDown(with: event)
        window.layoutIfNeeded()
    }
}
