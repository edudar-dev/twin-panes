import AppKit
import Testing

@testable import BrowserKit
@testable import TwinPanesCore
@testable import WorkspaceKit

/// A path too long for its bar (#438, docs/spec/browser.md#path-bar-completion-and-navigation).
@MainActor
@Suite struct BrowserPathBarCollapseTests {
    /// The narrowest a panel gets.
    private static let narrowWidth: CGFloat = 240
    /// Wide enough for any path these tests make.
    private static let wideWidth: CGFloat = 3000

    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(
            "BrowserPathBarCollapseTests-\(UUID().uuidString)", isDirectory: true
        )
        .resolvingSymlinksInPath()
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled],
        backing: .buffered, defer: false)

    private func show(
        _ name: String, theme: PaneRole? = nil, width: CGFloat = narrowWidth
    ) async throws -> BrowserItem {
        let folder = root.appendingPathComponent(
            String(repeating: "a-long-folder-name/", count: 3) + name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let grants = FolderGrants(
            defaults: UserDefaults(suiteName: root.appendingPathComponent("defaults").path)!)
        let item = BrowserItem(folder: folder, grants: grants) { _, _ in }
        window.isReleasedWhenClosed = false
        window.contentView = item.viewController.view
        item.showPaneRole(
            try theme.map { try #require(PaneRoleStyle(role: $0, theme: .indigo)) })
        await item.listed()
        resize(to: width)
        return item
    }

    private func resize(to width: CGFloat) {
        window.setContentSize(NSSize(width: width, height: 300))
        window.layoutIfNeeded()
    }

    private func cleanUp() {
        window.close()
        try? FileManager.default.removeItem(at: root)
    }

    /// Each shown component's title, its drawn width and the width it asks for.
    private func components(_ bar: NSPathControl) throws -> [(String, CGFloat, CGFloat)] {
        let cell = try #require(bar.cell as? NSPathCell)
        return zip(bar.pathItems, cell.pathComponentCells).map { item, component in
            (
                item.title, cell.rect(of: component, withFrame: bar.bounds, in: bar).width,
                component.cellSize.width
            )
        }
    }

    @Test(arguments: [nil, PaneRole.active, .target])
    func aNarrowPanelKeepsTheRootAndTheCurrentFolder(role: PaneRole?) async throws {
        defer { cleanUp() }
        let item = try await show("Music", theme: role)
        let bar = item.controller.pathControl
        let shown = try components(bar)
        #expect(shown.map(\.0) == ["/", "…", "Music"])
        let current = try #require(shown.last)
        #expect(current.1 >= current.2.rounded(.down), "the current folder's name is whole")
        #expect(bar.collapsedFolders == Array(item.controller.pathURLs.dropFirst().dropLast()))
    }

    @Test func aCurrentNameLongerThanTheRoomIsTruncatedNotDropped() async throws {
        defer { cleanUp() }
        let name = String(repeating: "current-", count: 8)
        let item = try await show(name)
        let shown = try components(item.controller.pathControl)
        #expect(shown.map(\.0) == ["/", "…", name])
        let current = try #require(shown.last)
        #expect(current.1 > Self.narrowWidth / 3 && current.1 < current.2)
    }

    @Test func widthBringsBackTheNearestFoldersFirst() async throws {
        defer { cleanUp() }
        let item = try await show("Music")
        let bar = item.controller.pathControl
        var shownCounts: [Int] = []
        for width in stride(from: Self.narrowWidth, through: 700, by: 1) {
            resize(to: width)
            let folders = item.controller.pathURLs
            let collapsed = bar.collapsedFolders
            #expect(collapsed == Array(folders[1..<1 + collapsed.count]))
            shownCounts.append(folders.count - collapsed.count)
            // Beyond the root and the current folder, a folder shows only if it all fits.
            guard folders.count - collapsed.count > 2 else { continue }
            let squeezed = try components(bar).filter { $0.1 < $0.2.rounded(.down) }
            #expect(squeezed.map(\.0) == [], "at \(width) pt")
        }
        #expect(shownCounts == shownCounts.sorted())
        #expect(try #require(shownCounts.last) > 2)
        resize(to: Self.wideWidth)
        #expect(bar.pathItems.map(\.title) == item.controller.pathURLs.map(\.lastPathComponent))
        #expect(bar.collapsedFolders.isEmpty)
        resize(to: Self.narrowWidth)
        #expect(bar.pathItems.map(\.title) == ["/", "…", "Music"])
    }

    @Test func theEllipsisListsTheCollapsedFoldersAndGoesToTheChosenOne() async throws {
        defer { cleanUp() }
        let item = try await show("Music")
        let controller = item.controller
        let menu = controller.collapsedPathMenu()
        #expect(
            menu.items.map(\.title)
                == controller.pathControl.collapsedFolders.map(\.lastPathComponent)
        )
        let choice = try #require(
            menu.items.firstIndex { ($0.representedObject as? URL)?.path == root.path })
        menu.performActionForItem(at: choice)
        await item.listed()
        #expect(item.folder.path == root.path)
        #expect(controller.selectedEntry?.name == "a-long-folder-name")
    }

    @Test func clickingAShownFolderGoesThereDespiteTheCollapse() async throws {
        defer { cleanUp() }
        let item = try await show("Music")
        let bar = item.controller.pathControl
        let first = try #require(bar.pathItems.first)
        let last = try #require(bar.pathItems.last)
        #expect(bar.folder(of: first) == item.controller.pathURLs.first)
        #expect(bar.folder(of: last) == item.controller.pathURLs.last)
        #expect(bar.folder(of: bar.pathItems[1]) == nil)
    }
}
