import AppKit
import Testing

@testable import WorkspaceKit

@MainActor
@Suite struct OperationsPopoverHostTests {
    private func makeController() -> MainWindowController {
        let layout = MainFrameLayout(filler: .testBrowsers)
        layout.fillEmptyPanels()
        return MainWindowController(
            layout: layout, workspace: WorkspaceRegistry(),
            dispatcher: CommandDispatcher(registry: CommandRegistry()),
            closeCoordinator: CloseCoordinator(openItems: { [] }) { _ in .discard })
    }

    @Test func toolbarItemValidatesOnlyWhenContentIsAttached() throws {
        let controller = makeController()
        defer { controller.closeWithoutAsking() }
        let toolbar = try #require(controller.window?.toolbar)
        let item = try #require(toolbar.items.first { $0.itemIdentifier == .toggleOperations })
        let frame = controller.frameController

        #expect(!frame.validateToolbarItem(item))

        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        frame.operationsPopoverContent = content
        #expect(frame.validateToolbarItem(item))
    }

    @Test func indicatorStateUpdatesToolbarIconAndToolTip() throws {
        let controller = makeController()
        defer { controller.closeWithoutAsking() }
        let toolbar = try #require(controller.window?.toolbar)
        let item = try #require(toolbar.items.first { $0.itemIdentifier == .toggleOperations })
        let frame = controller.frameController

        frame.operationsIndicatorState = .running(progress: 0.4)
        #expect(item.toolTip == "Show Activity (Running)")
        #expect(item.image != nil)

        frame.operationsIndicatorState = .failed
        #expect(item.toolTip == "Show Activity (Errors)")
        #expect(item.image != nil)

        frame.operationsIndicatorState = .idle
        #expect(item.toolTip == "Show Activity")
        #expect(item.image != nil)
    }

    @Test func toggleOpensAndClosesPopoverAndNotifiesUserOpen() {
        let controller = makeController()
        defer { controller.closeWithoutAsking() }
        let frame = controller.frameController
        // An animated close needs a lit display to finish.
        frame.animatesOperationsPopover = false
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        frame.operationsPopoverContent = content

        var userOpenCount = 0
        frame.onOperationsPopoverUserOpen = { userOpenCount += 1 }

        controller.window?.level = .belowOtherApps
        controller.window?.orderBack(nil)
        frame.toggleOperationsPopover(nil)
        #expect(userOpenCount == 1)
        #expect(frame.isOperationsPopoverShown)

        var closeCount = 0
        frame.onOperationsPopoverClose = { closeCount += 1 }
        frame.toggleOperationsPopover(nil)
        #expect(closeCount == 1)
        #expect(userOpenCount == 1)
        #expect(!frame.isOperationsPopoverShown)
    }

    /// A popover mid-fade: AppKit has announced the close but `isShown` is still true.
    /// A real fade needs a lit display, so the tests announce it themselves and then
    /// finish with an unanimated close.
    private func makeFadingPopover() -> (MainWindowController, MainFrameViewController) {
        let controller = makeController()
        let frame = controller.frameController
        frame.animatesOperationsPopover = false
        let content = NSViewController()
        content.view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        frame.operationsPopoverContent = content
        controller.window?.level = .belowOtherApps
        controller.window?.orderBack(nil)
        frame.showOperationsPopover()
        frame.popoverWillClose(Notification(name: NSPopover.willCloseNotification))
        return (controller, frame)
    }

    private func finishClose(_ frame: MainFrameViewController) {
        frame.operationsPopover.performClose(nil)
    }

    @Test func toggleDuringFadeReopensAsUserOpenedAfterTheClose() {
        let (controller, frame) = makeFadingPopover()
        defer { controller.closeWithoutAsking() }
        var events: [String] = []
        frame.onOperationsPopoverClose = { events.append("closed") }
        frame.onOperationsPopoverUserOpen = { events.append("user opened") }

        frame.toggleOperationsPopover(nil)
        finishClose(frame)

        #expect(events == ["closed", "user opened"])
        #expect(frame.isOperationsPopoverShown)
    }

    @Test func secondToggleDuringFadeLeavesThePopoverClosed() {
        let (controller, frame) = makeFadingPopover()
        defer { controller.closeWithoutAsking() }

        frame.toggleOperationsPopover(nil)
        frame.toggleOperationsPopover(nil)
        finishClose(frame)

        #expect(!frame.isOperationsPopoverShown)
    }

    @Test func showDuringFadeReopensWithoutCountingAsUserOpened() {
        let (controller, frame) = makeFadingPopover()
        defer { controller.closeWithoutAsking() }
        var userOpenCount = 0
        frame.onOperationsPopoverUserOpen = { userOpenCount += 1 }

        frame.showOperationsPopover()
        finishClose(frame)

        #expect(userOpenCount == 0)
        #expect(frame.isOperationsPopoverShown)
    }

    @Test func hideDuringFadeCancelsTheReopen() {
        let (controller, frame) = makeFadingPopover()
        defer { controller.closeWithoutAsking() }

        frame.showOperationsPopover()
        frame.hideOperationsPopover()
        finishClose(frame)

        #expect(!frame.isOperationsPopoverShown)
    }
}
