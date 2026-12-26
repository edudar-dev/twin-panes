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

        press(restore, "⌃⌘=")
        check(abs(fraction() - 0.5) <= 0.005, "⌃⌘= evens the panels: \(fraction())")
        press(rightArrow, "⌃⌘→")
        check(abs(fraction() - 0.55) <= 0.005, "⌃⌘→ moves the divider 5 points: \(fraction())")
        press(leftArrow, "⌃⌘←")
        press(leftArrow, "⌃⌘←")
        check(abs(fraction() - 0.45) <= 0.005, "⌃⌘← moves the divider 5 points: \(fraction())")

        doubleClickDivider(split, in: window)
        await settle()
        check(abs(fraction() - 0.5) <= 0.005, "double-clicking the divider: \(fraction())")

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

    private func doubleClickDivider(_ split: NSSplitView, in window: NSWindow) {
        let point = split.convert(
            NSPoint(
                x: split.arrangedSubviews[0].frame.maxX + split.dividerThickness / 2,
                y: split.bounds.midY), to: nil)
        guard
            let event = NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2,
                pressure: 1)
        else { return }
        window.sendEvent(event)
    }
}
