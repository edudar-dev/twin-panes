import AppKit
import Testing

@testable import WorkspaceKit

@MainActor
@Suite struct PanelStatusViewTests {
    /// What `MainFrameViewController` holds a panel's width with.
    private static let panelHolding = NSLayoutConstraint.Priority(251)

    @Test func aLongTrailingStatusDoesNotHoldThePanelWide() {
        let panelMinimum: CGFloat = 240
        let status = PanelStatusView()
        status.update(
            message: "Line 100000, Column 120",
            trailing: "UTF-16 LE · CRLF · 1,234,567,890 bytes · Read-only")
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 100))
        status.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(status)
        let dragged = status.widthAnchor.constraint(equalToConstant: panelMinimum)
        dragged.priority = Self.panelHolding
        NSLayoutConstraint.activate([
            dragged, status.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            status.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        container.layoutSubtreeIfNeeded()
        #expect(status.frame.width == panelMinimum)
    }

    @Test func theMessageTruncatesBeforeTheTrailingStatus() throws {
        let status = PanelStatusView()
        status.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        status.update(
            message: "A status message that is much too long for a narrow panel",
            trailing: "UTF-8 · Read-only")
        status.layoutSubtreeIfNeeded()
        let trailing = try #require(
            status.subviews.first { $0.accessibilityIdentifier() == "statusTrailing" })
        #expect(trailing.frame.width >= trailing.intrinsicContentSize.width)
    }
}
