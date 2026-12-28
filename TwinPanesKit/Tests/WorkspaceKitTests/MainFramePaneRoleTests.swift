import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

/// A pane whose item draws a path header of its own, as a browser does.
@MainActor
private final class HeaderedItem: WorkspaceItem, PaneHeaderStyling {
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
    private(set) var style: PaneHeaderStyle?

    func showHeaderStyle(_ style: PaneHeaderStyle) { self.style = style }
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

/// Which pane is active and which is the target, as the frame shows it, and the header
/// rows of a theme that restyles the panes (docs/spec/workspace.md#pane-roles).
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

    @Test func thePanesAreMarkedBeforeAnyThemeIsChosen() throws {
        try window.layoutIfNeeded()
        #expect(try stripeRoles(in: pane(.leftPanel)) == [.active])
        #expect(try stripeRoles(in: pane(.rightPanel)) == [.target])
    }

    @Test(arguments: AppTheme.allCases)
    func everyThemeStripesBothPanesAndOnlyARestyledOneAddsAHeader(theme: AppTheme) throws {
        try restyle(theme)
        #expect(try stripeRoles(in: pane(.leftPanel)) == [.active])
        #expect(try stripeRoles(in: pane(.rightPanel)) == [.target])
        #expect(
            try shown(PaneHeaderView.self, in: root()).count == (theme.restylesPanes ? 2 : 0))
    }

    @Test func aPaneHeaderNamesItsFile() throws {
        try restyle()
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

    @Test func theHeaderSitsAboveTheItemAndALongPathTakesItsWholeWidth() throws {
        try restyle()
        let header = try #require(shown(PaneHeaderView.self, in: try pane(.leftPanel)).first)
        let item = left.viewController.view
        #expect(header.frame.height == PaneHeaderView.height)
        #expect(item.frame.maxY == header.frame.minY)
        // A text field's frame is wider than what it aligns by.
        let path = header.pathLabel.alignmentRect(forFrame: header.pathLabel.frame)
        #expect(path.maxX == header.bounds.maxX - path.minX, "inset alike at both ends")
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

    @Test(arguments: [AppTheme.system, .indigo])
    func theRolesFollowFocus(theme: AppTheme) throws {
        try restyle(theme)
        controller.frameController.switchPanel(nil)
        #expect(try stripeRoles(in: pane(.leftPanel)) == [.target])
        #expect(try stripeRoles(in: pane(.rightPanel)) == [.active])
        #expect(try window.makeFirstResponder(left.viewController.view))
        #expect(try stripeRoles(in: pane(.leftPanel)) == [.active])
    }

    @Test(arguments: [AppTheme.system, .indigo])
    func singlePaneModeShowsNoTarget(theme: AppTheme) throws {
        try restyle(theme)
        layout.toggleZoom()
        try window.layoutIfNeeded()
        #expect(try stripeRoles(in: root()) == [.active])
        layout.toggleZoom()
        try window.layoutIfNeeded()
        let roles = try [pane(.leftPanel), pane(.rightPanel)].flatMap(stripeRoles)
        #expect(roles == [.active, .target])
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
        #expect(try stripeRoles(in: root()).count == 2)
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

    @Test func anItemWithAPathHeaderOfItsOwnIsRestyledInstead() throws {
        let item = HeaderedItem()
        layout.insert(item)
        try restyle()
        #expect(item.style == .restyled)
        #expect(try shown(PaneHeaderView.self, in: pane(.leftPanel)).isEmpty)
        try restyle(.system)
        #expect(item.style == .standard)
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
