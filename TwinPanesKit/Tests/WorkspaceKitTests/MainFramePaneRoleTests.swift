import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

/// A pane whose item draws a path header of its own, as a browser does.
@MainActor
private final class HeaderedItem: WorkspaceItem, PaneRoleShowing {
    let id = ItemID()
    let kind: ItemKind = "headered"
    let title = "headered"
    let preferredSlot: SlotID = .leftPanel
    let viewController: NSViewController = {
        let controller = NSViewController()
        controller.view = FocusableView()
        return controller
    }()
    weak var host: WorkspaceHost?
    var onChange: (() -> Void)?
    private(set) var style: PaneRoleStyle?

    func showPaneRole(_ style: PaneRoleStyle?) { self.style = style }
}

/// An item without a path header that is told when the pane's header is above it.
@MainActor
private final class AdaptingItem: WorkspaceItem, PaneHeaderAdapting {
    let id = ItemID()
    let kind: ItemKind = "adapting"
    let title = "adapting"
    let preferredSlot: SlotID = .leftPanel
    let viewController: NSViewController = {
        let controller = NSViewController()
        controller.view = FocusableView()
        return controller
    }()
    weak var host: WorkspaceHost?
    var onChange: (() -> Void)?
    var isUnderPaneHeader = false
}

/// Which pane is active and which is the target, as the frame shows it under a theme that
/// restyles the panes (#236, docs/spec/workspace.md#pane-roles).
@MainActor
@Suite("Main Frame Pane Roles")
struct MainFramePaneRoleTests {
    private static let longPath =
        "/Volumes/Projects/" + String(repeating: "deeply-nested/", count: 12)

    let layout = MainFrameLayout(filler: .testBrowsers)
    private let left = TestItem("left")
    private let right = TestItem("right", slot: .rightPanel)
    let controller: MainWindowController

    init() throws {
        left.paneFile = URL(fileURLWithPath: Self.longPath + "left.txt")
        layout.insert(left)
        layout.insert(right)
        layout.activate(.leftPanel)
        controller = MainWindowController(
            layout: layout, workspace: WorkspaceRegistry(),
            dispatcher: CommandDispatcher(registry: CommandRegistry()),
            closeCoordinator: CloseCoordinator(openItems: { [] }) { _ in .discard })
    }

    private var window: MainWindow { get throws { try #require(controller.window as? MainWindow) } }

    private func restyle(_ theme: AppTheme = .indigo) throws {
        try window.theme = theme
        try window.layoutIfNeeded()
    }

    /// The views of `type` under `view` that aren't hidden themselves or by an ancestor.
    private func shown<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        guard !view.isHidden else { return [] }
        return (view as? View).map { [$0] }
            ?? view.subviews.flatMap { shown(type, in: $0) }
    }

    private func root() throws -> NSView { try #require(try window.contentView) }

    private func pane(_ slot: SlotID) throws -> NSView {
        let found = try root().firstDescendant { $0.accessibilityIdentifier() == slot.rawValue }
        return try #require(found)
    }

    private func stripeRoles(in view: NSView) -> [PaneRole] {
        shown(PaneStripeView.self, in: view).compactMap { $0.style?.role }
    }

    private func headerRoles(in view: NSView) -> [PaneRole] {
        shown(PaneHeaderView.self, in: view).compactMap { $0.badge.style?.role }
    }

    @Test func otherThemesLeaveThePanesUnmarked() throws {
        try restyle(.graphite)
        #expect(try stripeRoles(in: root()).isEmpty)
        #expect(try shown(PaneHeaderView.self, in: root()).isEmpty)
    }

    @Test func eachPaneHasAStripeAndAHeaderNamingItsRole() throws {
        try restyle()
        #expect(try stripeRoles(in: pane(.leftPanel)) == [.active])
        #expect(try stripeRoles(in: pane(.rightPanel)) == [.target])
        #expect(try headerRoles(in: pane(.leftPanel)) == [.active])
        #expect(try headerRoles(in: pane(.rightPanel)) == [.target])
        let header = try #require(shown(PaneHeaderView.self, in: try pane(.leftPanel)).first)
        #expect(header.pathLabel.stringValue == left.paneFile?.path)
        #expect(header.pathLabel.font?.isFixedPitch == true)
        let other = try #require(shown(PaneHeaderView.self, in: try pane(.rightPanel)).first)
        #expect(other.pathLabel.stringValue == "right", "an item without a file is named")
    }

    @Test func theStripeSitsAtTheTopOfItsPane() throws {
        try restyle()
        let pane = try pane(.leftPanel)
        let stripe = try #require(shown(PaneStripeView.self, in: pane).first)
        let frame = stripe.convert(stripe.bounds, to: pane)
        #expect(frame.height == PaneStripeView.height)
        #expect(frame.maxY == pane.bounds.maxY)
        #expect(frame.width == pane.bounds.width)
    }

    @Test func theHeaderSitsAboveTheItemAndALongPathLeavesRoomForTheRole() throws {
        try restyle()
        let header = try #require(shown(PaneHeaderView.self, in: try pane(.leftPanel)).first)
        let item = left.viewController.view
        #expect(header.frame.height == PaneHeaderView.height)
        #expect(item.frame.maxY == header.frame.minY)
        #expect(header.badge.frame.width > 0)
        #expect(header.badge.frame.maxX <= header.bounds.maxX)
        // A text field's frame is wider than what it aligns by.
        let path = header.pathLabel.alignmentRect(forFrame: header.pathLabel.frame)
        #expect(path.maxX <= header.badge.frame.minX)
        #expect(path.width < header.pathLabel.intrinsicContentSize.width)
    }

    @Test func aSeparatorClosesTheHeader() throws {
        try restyle()
        let header = try #require(shown(PaneHeaderView.self, in: try pane(.leftPanel)).first)
        let line = try #require(shown(NSBox.self, in: header).first { $0.boxType == .separator })
        // A separator's frame is wider than what it aligns by.
        let drawn = line.alignmentRect(forFrame: line.frame)
        #expect(drawn.minY == 0)
        #expect(drawn.height == 1)
        #expect(drawn.width == header.bounds.width)
    }

    @Test func theRolesFollowFocus() throws {
        try restyle()
        controller.frameController.switchPanel(nil)
        #expect(try stripeRoles(in: pane(.leftPanel)) == [.target])
        #expect(try stripeRoles(in: pane(.rightPanel)) == [.active])
        #expect(try headerRoles(in: pane(.leftPanel)) == [.target])
        #expect(try headerRoles(in: pane(.rightPanel)) == [.active])
        #expect(try window.makeFirstResponder(left.viewController.view))
        #expect(try headerRoles(in: pane(.leftPanel)) == [.active])
    }

    @Test func singlePaneModeShowsNoTarget() throws {
        try restyle()
        layout.toggleZoom()
        try window.layoutIfNeeded()
        #expect(try stripeRoles(in: root()) == [.active])
        #expect(try headerRoles(in: root()) == [.active])
        layout.toggleZoom()
        try window.layoutIfNeeded()
        #expect(try stripeRoles(in: root()).sorted { $0.label < $1.label } == [.active, .target])
        #expect(try headerRoles(in: root()).count == 2)
    }

    @Test func switchingThemesKeepsFocusAndGivesTheRoomBack() throws {
        let item = left.viewController.view
        #expect(try window.makeFirstResponder(item))
        try window.layoutIfNeeded()
        let height = item.frame.height
        try restyle()
        #expect(item.frame.height == height - PaneHeaderView.height)
        #expect(try window.firstResponder === item)
        try restyle(.system)
        #expect(item.frame.height == height)
        #expect(try window.firstResponder === item)
        #expect(try stripeRoles(in: root()).isEmpty)
        #expect(try shown(PaneHeaderView.self, in: root()).isEmpty)
    }

    @Test func anItemIsToldWhetherThePaneHeaderIsAboveIt() throws {
        let item = AdaptingItem()
        layout.insert(item)
        #expect(!item.isUnderPaneHeader)
        try restyle()
        #expect(item.isUnderPaneHeader)
        layout.toggleZoom()
        #expect(item.isUnderPaneHeader)
        layout.toggleZoom()
        try restyle(.system)
        #expect(!item.isUnderPaneHeader)
    }

    @Test func anItemWithAPathHeaderOfItsOwnShowsTheRoleThere() throws {
        let item = HeaderedItem()
        layout.insert(item)
        try restyle()
        #expect(item.style?.role == .active)
        #expect(try shown(PaneHeaderView.self, in: pane(.leftPanel)).isEmpty)
        layout.activate(.rightPanel)
        #expect(item.style?.role == .target)
        try restyle(.system)
        #expect(item.style == nil)
    }
}

extension NSView {
    fileprivate func firstDescendant(where matches: (NSView) -> Bool) -> NSView? {
        if matches(self) { return self }
        for subview in subviews {
            if let found = subview.firstDescendant(where: matches) { return found }
        }
        return nil
    }
}
