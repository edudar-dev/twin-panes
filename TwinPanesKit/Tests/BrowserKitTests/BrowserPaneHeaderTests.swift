import AppKit
import Testing

@testable import BrowserKit
@testable import TwinPanesCore
@testable import WorkspaceKit

/// The path bar as a pane header under a theme that restyles the panes (#236,
/// docs/spec/workspace.md#pane-roles): a monospaced path across the row.
@MainActor
@Suite struct BrowserPaneHeaderTests {
    /// The narrowest a panel gets.
    private static let narrowWidth: CGFloat = 240
    /// Some macOS builds make the path field a point shorter, which moves its row's
    /// center by half of that.
    private static let rowTolerance: CGFloat = 0.5
    /// Between the path and the pane's edge.
    private static let pathInset: CGFloat = 6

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

    /// Where the path ends: it takes the row's whole width but its inset.
    private var pathEnd: CGFloat { controller.view.bounds.maxX - Self.pathInset }

    private func alignedMaxX(_ view: NSView) -> CGFloat {
        view.alignmentRect(forFrame: view.frame).maxX
    }

    @Test func anUnmarkedPaneKeepsTheSystemFontAcrossTheRow() throws {
        defer { cleanUp() }
        try show(nil)
        #expect(alignedMaxX(controller.pathControl) == pathEnd)
        #expect(pathFonts().allSatisfy { $0?.isFixedPitch == false })
    }

    @Test func aMarkedPaneSetsThePathInMonospacedTypeAcrossTheRow() throws {
        defer { cleanUp() }
        let before = pathFonts()
        try show(.active)
        #expect(pathFonts().count > 1)
        #expect(pathFonts().allSatisfy { $0?.isFixedPitch == true })
        #expect(alignedMaxX(controller.pathControl) == pathEnd)
        try show(nil)
        #expect(pathFonts() == before, "the other themes keep the fonts they had")
    }

    @Test func theRowLinesUpWithTheHeaderOfOtherPanes() throws {
        defer { cleanUp() }
        try show(.active)
        let fromTop = controller.view.bounds.height - controller.pathField.frame.midY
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

    @Test func aLongPathStaysInsideANarrowPane() throws {
        defer { cleanUp() }
        try show(.target, width: Self.narrowWidth)
        #expect(controller.view.bounds.width == Self.narrowWidth)
        #expect(alignedMaxX(controller.pathControl) <= pathEnd)
        #expect(controller.pathControl.clipsToBounds, "a squeezed path stays in its pane")
    }

    @Test func pathEditingAndCompletionWorkInAMarkedPane() async throws {
        defer { cleanUp() }
        try show(.active, width: Self.narrowWidth)
        controller.editPath()
        window.layoutIfNeeded()
        #expect(alignedMaxX(controller.pathField) <= pathEnd)
        let editor = try #require(controller.pathField.currentEditor() as? NSTextView)
        editor.string = item.folder.path + "/mu"
        _ = controller.control(
            controller.pathField, textView: editor,
            doCommandBy: #selector(NSResponder.insertTab(_:)))
        await controller.pendingCompletion?.value
        #expect(editor.string == item.folder.path + "/Music/")
    }
}
