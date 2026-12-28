import AppKit
import Testing

@testable import BrowserKit
@testable import TwinPanesCore
@testable import WorkspaceKit

/// The path bar as a pane header (docs/spec/workspace.md#pane-roles), monospaced under a
/// theme that restyles the panes.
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

    private func show(_ style: PaneHeaderStyle, width: CGFloat = 600) {
        item.showHeaderStyle(style)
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

    @Test(arguments: [PaneHeaderStyle.standard, .restyled])
    func thePathTakesTheWholeRow(style: PaneHeaderStyle) {
        defer { cleanUp() }
        show(style)
        #expect(alignedMaxX(controller.pathControl) == pathEnd)
    }

    @Test func aRestyledHeaderSetsThePathInMonospacedType() {
        defer { cleanUp() }
        let before = pathFonts()
        show(.standard)
        #expect(pathFonts().allSatisfy { $0?.isFixedPitch == false })
        show(.restyled)
        #expect(pathFonts().count > 1)
        #expect(pathFonts().allSatisfy { $0?.isFixedPitch == true })
        show(.standard)
        #expect(pathFonts() == before, "the other themes keep the fonts they had")
    }

    @Test func theRowLinesUpWithTheHeaderOfOtherPanes() {
        defer { cleanUp() }
        show(.restyled)
        let fromTop = controller.view.bounds.height - controller.pathField.frame.midY
        #expect(abs(fromTop - PaneHeaderView.height / 2) <= Self.rowTolerance)
    }

    @Test func theNextFolderKeepsTheMonospacedPath() async {
        defer { cleanUp() }
        show(.restyled)
        item.go(to: root)
        await item.listed()
        window.layoutIfNeeded()
        #expect(pathFonts().allSatisfy { $0?.isFixedPitch == true })
    }

    @Test func aLongPathStaysInsideANarrowPane() {
        defer { cleanUp() }
        show(.restyled, width: Self.narrowWidth)
        #expect(controller.view.bounds.width == Self.narrowWidth)
        #expect(alignedMaxX(controller.pathControl) <= pathEnd)
        #expect(controller.pathControl.clipsToBounds, "a squeezed path stays in its pane")
    }

    @Test func pathEditingAndCompletionWorkInARestyledHeader() async throws {
        defer { cleanUp() }
        show(.restyled, width: Self.narrowWidth)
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
