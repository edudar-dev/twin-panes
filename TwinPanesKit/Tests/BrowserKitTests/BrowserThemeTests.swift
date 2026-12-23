import AppKit
import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import BrowserKit

@MainActor
@Suite("Browser Theme")
struct BrowserThemeTests {
    @Test("BrowserItem applies theme updates live without discarding folder listing or selection")
    func browserLiveThemeUpdates() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("browser-theme-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("a".utf8).write(to: dir.appendingPathComponent("alpha.txt"))
        try Data("b".utf8).write(to: dir.appendingPathComponent("beta.txt"))

        let prefs = EditorPreferences()
        let suite = dir.appendingPathComponent("prefs.plist").path
        let grants = FolderGrants(defaults: try #require(UserDefaults(suiteName: suite)))
        let item = BrowserItem(folder: dir, grants: grants, editorPreferences: prefs) { _, _ in }
        defer { item.willClose() }

        let vc = item.controller
        _ = vc.view
        vc.view.frame = NSRect(x: 0, y: 0, width: 480, height: 320)
        vc.view.layoutSubtreeIfNeeded()
        item.go(to: dir)
        await item.listed()
        vc.tableView.reloadData()
        vc.view.layoutSubtreeIfNeeded()
        vc.tableView.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let selectedBefore = vc.tableView.selectedRowIndexes
        let initialRowView = try #require(
            vc.tableView.rowView(atRow: 1, makeIfNecessary: true) as? ThemedTableRowView)
        #expect(initialRowView.browserColors == .system)

        #expect(vc.browserColors == .system)

        prefs.settings.theme = .harbor
        #expect(vc.browserColors.theme == .harbor)
        #expect(vc.tableView.backgroundColor == vc.browserColors.background)
        #expect(vc.tableView.selectedRowIndexes == selectedBefore)
        // A legacy scroller's track is drawn over the scroll view, not the table.
        let scrollView = try #require(vc.tableView.enclosingScrollView)
        #expect(scrollView.backgroundColor == vc.browserColors.background)
        let rowView = try #require(
            vc.tableView.rowView(atRow: 1, makeIfNecessary: false) as? ThemedTableRowView)
        #expect(rowView === initialRowView)
        #expect(rowView.browserColors.theme == .harbor)

        let light = NSAppearance(named: .aqua)!
        light.performAsCurrentDrawingAppearance {
            #expect(
                EditorAppearance.rgbColor(from: vc.stripe(0))
                    == ThemePalette.harbor.light.background)
            #expect(
                EditorAppearance.rgbColor(from: vc.stripe(1))
                    == ThemePalette.harbor.light.alternateBackground)
        }

        prefs.settings.theme = .system
        #expect(vc.browserColors == .system)
        #expect(scrollView.backgroundColor == .controlBackgroundColor)
        #expect(vc.tableView.selectedRowIndexes == selectedBefore)
    }
}
