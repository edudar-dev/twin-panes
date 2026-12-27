import AppKit
import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import EditorKit

/// The controls over an editor, whose line meets the one under a browser's column titles
/// in the other panel (docs/spec/workspace.md#pane-roles).
@MainActor
@Suite struct EditorHeaderRowTests {
    /// Wide enough that the controls of any file stay on one line.
    private static let size = NSSize(width: 900, height: 600)
    private static let separatorHeight: CGFloat = 1

    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorHeaderRowTests-\(UUID().uuidString).md")
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
        backing: .buffered, defer: false)

    private func show(_ mode: EditorMode, _ preferences: EditorPreferences) throws -> EditorItem {
        try Data("# Title\n".utf8).write(to: url)
        let item = try EditorItem(url: url, editorPreferences: preferences)
        window.isReleasedWhenClosed = false
        // Nothing in the editor keeps a window from shrinking around it, as a split view would.
        let width = item.controller.view.widthAnchor
        width.constraint(equalToConstant: Self.size.width).isActive = true
        window.contentView = item.controller.view
        item.setMode(mode)
        return item
    }

    private func cleanUp() {
        window.close()
        try? FileManager.default.removeItem(at: url)
    }

    /// How far below the editor's top the line under its controls ends.
    private func lineEnd(of item: EditorItem) throws -> CGFloat {
        let row = try #require(item.controller.headerRow)
        window.layoutIfNeeded()
        return item.controller.view.bounds.maxY - row.frame.minY + Self.separatorHeight
    }

    // Hex shows no Follow button; Text does, the tallest control of the row.
    @Test(arguments: [EditorMode.hex, .text])
    func aRestyledThemeMakesTheRowAsTallAsTheColumnHeader(mode: EditorMode) throws {
        defer { cleanUp() }
        let preferences = EditorPreferences(initial: EditorSettings(theme: .indigo))
        #expect(try lineEnd(of: show(mode, preferences)) == ColumnHeader.height)
    }

    @Test func switchingThemesResizesTheRow() throws {
        defer { cleanUp() }
        let preferences = EditorPreferences(initial: EditorSettings(theme: .system))
        let item = try show(.text, preferences)
        let plain = try lineEnd(of: item)
        preferences.settings.theme = .indigo
        #expect(try lineEnd(of: item) == ColumnHeader.height)
        preferences.settings.theme = .system
        #expect(try lineEnd(of: item) == plain)
    }
}
