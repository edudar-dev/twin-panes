import AppKit
import Testing

@testable import BrowserKit
@testable import TwinPanesCore
@testable import WorkspaceKit

/// The path bar as a pane header under a theme that restyles the panes (#236,
/// docs/spec/workspace.md#pane-roles): monospaced path, then the pane's role.
@MainActor
@Suite struct BrowserPaneHeaderTests {
    /// The narrowest a panel gets.
    private static let narrowWidth: CGFloat = 240
    /// Some macOS builds make the path field a point shorter, which moves its row's
    /// center by half of that.
    private static let rowTolerance: CGFloat = 0.5

    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("BrowserPaneHeaderTests-\(UUID().uuidString)", isDirectory: true)
        .resolvingSymlinksInPath()
    let item: BrowserItem
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
        backing: .buffered, defer: false)

    init() async throws {
        let fm = FileManager.default
        let deep = root.appendingPathComponent(
            String(repeating: "a-long-folder-name/", count: 4), isDirectory: true)
        for folder in [deep.appendingPathComponent("Music"), root.appendingPathComponent("prefs")] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let grants = FolderGrants(
            defaults: UserDefaults(suiteName: root.appendingPathComponent("prefs/defaults").path)!)
        item = BrowserItem(folder: deep, grants: grants) { _, _ in }
        window.isReleasedWhenClosed = false
        window.contentView = item.viewController.view
        await item.listed()
        window.layoutIfNeeded()
    }

    func cleanUp() {
        window.close()
        try? FileManager.default.removeItem(at: root)
    }

    private var controller: BrowserViewController { item.controller }

    private func show(_ role: PaneRole?, width: CGFloat = 600) throws {
        item.showPaneRole(try role.map { try #require(PaneRoleStyle(role: $0, theme: .indigo)) })
        window.setContentSize(NSSize(width: width, height: 400))
        window.layoutIfNeeded()
    }

    private func pathFonts() -> [NSFont?] {
        let cells = (controller.pathControl.cell as? NSPathCell)?.pathComponentCells ?? []
        return [controller.pathField.font] + cells.map(\.font)
    }

    @Test func theRoleStaysOffTheHeaderWithoutAStyle() throws {
        defer { cleanUp() }
        try show(nil)
        #expect(controller.roleBadge.frame.width == 0)
        #expect(pathFonts().allSatisfy { $0?.isFixedPitch == false })
    }

    @Test func aRoleSetsThePathInMonospacedTypeBesideTheLabel() throws {
        defer { cleanUp() }
        let before = pathFonts()
        try show(.active)
        #expect(controller.roleBadge.style?.role == .active)
        #expect(controller.roleBadge.frame.width > 0)
        #expect(pathFonts().count > 1)
        #expect(pathFonts().allSatisfy { $0?.isFixedPitch == true })
        #expect(controller.pathControl.frame.maxX <= controller.roleBadge.frame.minX)
        try show(nil)
        #expect(pathFonts() == before, "the other themes keep the fonts they had")
    }

    @Test func theRowLinesUpWithTheHeaderOfOtherPanes() throws {
        defer { cleanUp() }
        try show(.active)
        let fromTop = controller.view.bounds.height - controller.roleBadge.frame.midY
        #expect(abs(fromTop - PaneHeaderView.height / 2) <= Self.rowTolerance)
    }

    @Test func theNextFolderKeepsTheMonospacedPath() async throws {
        defer { cleanUp() }
        try show(.target)
        item.go(to: root)
        await item.listed()
        window.layoutIfNeeded()
        #expect(pathFonts().allSatisfy { $0?.isFixedPitch == true })
    }

    @Test func aLongPathGivesWayToTheRoleInANarrowPane() throws {
        defer { cleanUp() }
        try show(.target, width: Self.narrowWidth)
        #expect(controller.view.bounds.width == Self.narrowWidth)
        #expect(controller.roleBadge.frame.maxX <= controller.view.bounds.maxX)
        #expect(
            controller.roleBadge.frame.width
                == controller.roleBadge.intrinsicContentSize.width)
        #expect(controller.pathControl.frame.maxX <= controller.roleBadge.frame.minX)
        #expect(controller.pathControl.clipsToBounds, "a squeezed path never draws over it")
    }

    @Test func pathEditingAndCompletionWorkBesideTheRole() async throws {
        defer { cleanUp() }
        try show(.active, width: Self.narrowWidth)
        controller.editPath()
        window.layoutIfNeeded()
        #expect(controller.pathField.frame.maxX <= controller.roleBadge.frame.minX)
        #expect(controller.roleBadge.frame.width > 0)
        let editor = try #require(controller.pathField.currentEditor() as? NSTextView)
        editor.string = item.folder.path + "/mu"
        _ = controller.control(
            controller.pathField, textView: editor,
            doCommandBy: #selector(NSResponder.insertTab(_:)))
        await controller.pendingCompletion?.value
        #expect(editor.string == item.folder.path + "/Music/")
    }
}
