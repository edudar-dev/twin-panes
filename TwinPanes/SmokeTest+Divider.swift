import AppKit
import WorkspaceKit

extension SmokeTest {
    /// The panel divider moves by keyboard and evens out on ⌃⌘= or a double-click
    /// (docs/spec/workspace.md#panel-divider).
    func panelDivider(_ check: (Bool, String) -> Void, in controller: MainWindowController) async {
        let frame = controller.frameController
        guard let window = controller.window, let content = window.contentView,
            let left = Self.view(in: content, id: SlotID.leftPanel.rawValue),
            let split = left.superview as? NSSplitView
        else { return check(false, "the panels share a split view") }
        func fraction() -> Double { frame.windowState.dividerFraction ?? .nan }
        func press(_ chord: KeyChord, _ name: String) {
            check(dispatch(chord, in: window), "\(name) is dispatched")
            window.layoutIfNeeded()
        }
        let controlCommand: KeyChord.Modifiers = [.control, .command]
        let leftArrow = KeyChord(Self.arrow(NSLeftArrowFunctionKey), controlCommand)
        let rightArrow = KeyChord(Self.arrow(NSRightArrowFunctionKey), controlCommand)
        let restore = KeyChord("=", controlCommand)

        let badge = Self.view(in: content, id: "dividerPercentage")
        check(badge?.isHidden == true, "no percentage shows at rest")
        press(restore, "⌃⌘=")
        check(badge?.isHidden == false, "a keyboard resize shows the percentage")
        check(abs(fraction() - 0.5) <= 0.005, "⌃⌘= evens the panels: \(fraction())")
        press(rightArrow, "⌃⌘→")
        check(abs(fraction() - 0.55) <= 0.005, "⌃⌘→ moves the divider 5 points: \(fraction())")
        press(leftArrow, "⌃⌘←")
        press(leftArrow, "⌃⌘←")
        check(abs(fraction() - 0.45) <= 0.005, "⌃⌘← moves the divider 5 points: \(fraction())")

        doubleClickDivider(split, in: window)
        await settle()
        check(abs(fraction() - 0.5) <= 0.005, "double-clicking the divider: \(fraction())")
        await waitFor { badge?.isHidden == true }
        check(badge?.isHidden == true, "the percentage goes away after resizing")

        dragDivider(split, by: -80, in: window)
        check(fraction() < 0.47, "dragging moves the divider: \(fraction())")
        check(badge?.isHidden == false, "dragging shows the percentage")
        await waitFor { badge?.isHidden == true }
        check(badge?.isHidden == true, "the percentage goes away after dragging")

        frame.toggleZoom(nil)
        check(
            [leftArrow, rightArrow, restore].allSatisfy { !dispatch($0, in: window) },
            "Single Pane Mode disables the divider commands")
        frame.exitZoom(nil)
        window.layoutIfNeeded()
    }

    private static func arrow(_ key: Int) -> String {
        String(Character(UnicodeScalar(UInt32(key))!))
    }

    private func dividerPoint(of split: NSSplitView) -> NSPoint {
        split.convert(
            NSPoint(
                x: split.arrangedSubviews[0].frame.maxX + split.dividerThickness / 2,
                y: split.bounds.midY), to: nil)
    }

    private func mouseEvent(
        _ type: NSEvent.EventType, at point: NSPoint, clickCount: Int, in window: NSWindow
    ) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1)
    }

    private func doubleClickDivider(_ split: NSSplitView, in window: NSWindow) {
        let point = dividerPoint(of: split)
        guard let event = mouseEvent(.leftMouseDown, at: point, clickCount: 2, in: window)
        else { return }
        window.sendEvent(event)
    }

    /// The drag and mouse-up are queued first: the split view's mouse-down tracks the
    /// mouse until it sees the mouse-up.
    private func dragDivider(_ split: NSSplitView, by distance: CGFloat, in window: NSWindow) {
        let start = dividerPoint(of: split)
        let end = NSPoint(x: start.x + distance, y: start.y)
        guard let down = mouseEvent(.leftMouseDown, at: start, clickCount: 1, in: window),
            let drag = mouseEvent(.leftMouseDragged, at: end, clickCount: 1, in: window),
            let up = mouseEvent(.leftMouseUp, at: end, clickCount: 1, in: window)
        else { return }
        NSApp.postEvent(drag, atStart: false)
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
        window.layoutIfNeeded()
    }
}
