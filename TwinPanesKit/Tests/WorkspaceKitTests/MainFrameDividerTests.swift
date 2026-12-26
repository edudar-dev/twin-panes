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

    private func placedFrame() throws -> (MainWindowController, NSSplitView) {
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
        window.level = .belowOtherApps
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        let onDivider = split.convert(
            NSPoint(
                x: split.arrangedSubviews[0].frame.maxX + split.dividerThickness / 2,
                y: split.bounds.midY), to: nil)
        let event = try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: onDivider, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2,
                pressure: 1))
        window.sendEvent(event)
        window.layoutIfNeeded()
        #expect(abs(try fraction(of: controller) - 0.5) <= Self.tolerance)
    }
}
