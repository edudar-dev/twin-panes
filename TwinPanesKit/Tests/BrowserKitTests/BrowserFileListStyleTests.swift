import AppKit
import CoreText
import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import BrowserKit

/// The file list as a theme that restyles the panes sets it (#235), and back.
@MainActor
@Suite("Browser File List Style")
struct BrowserFileListStyleTests {
    /// A browser showing a folder "sub" and enough files to scroll, in Light.
    @MainActor
    private struct Listing {
        let directory: URL
        let preferences = EditorPreferences()
        let item: BrowserItem
        let controller: BrowserViewController
        var table: NSTableView { controller.tableView }
        /// Row 0 is "..", and folders sort first.
        let folderRow = 1
        let fileRow = 2

        init(theme: AppTheme = .system) async throws {
            preferences.settings.theme = theme
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("list-style-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent("sub"), withIntermediateDirectories: true)
            for index in 0..<60 {
                try Data().write(to: directory.appendingPathComponent("file-\(100 + index).txt"))
            }
            let suite = directory.appendingPathComponent(".prefs.plist").path
            let grants = FolderGrants(defaults: try #require(UserDefaults(suiteName: suite)))
            item = BrowserItem(
                folder: directory, grants: grants, editorPreferences: preferences
            ) { _, _ in }
            controller = item.controller
            controller.view.appearance = NSAppearance(named: .aqua)
            controller.view.frame = NSRect(x: 0, y: 0, width: 700, height: 320)
            controller.view.layoutSubtreeIfNeeded()
            item.go(to: directory)
            await item.listed()
            controller.view.layoutSubtreeIfNeeded()
        }

        func close() {
            item.willClose()
            try? FileManager.default.removeItem(at: directory)
        }

        func cell(_ row: Int, column: Int = 0) throws -> FileCell {
            try #require(
                table.view(atColumn: column, row: row, makeIfNecessary: true) as? FileCell)
        }
    }

    @Test func aRestyledThemeSetsNamesAndDetailsInMonospacedType() async throws {
        let listing = try await Listing()
        defer { listing.close() }
        let name = try listing.cell(listing.fileRow)
        let size = try listing.cell(listing.fileRow, column: 1)
        _ = name.preparedLine(width: 200)
        let plain = name.lineBuilds

        listing.preferences.settings.theme = .harbor
        _ = name.preparedLine(width: 200)
        #expect(name.lineBuilds == plain, "another color needs no new layout")
        #expect(try fontName(name) == FileCell.font.fontName)

        listing.preferences.settings.theme = .indigo
        for cell in [name, size] {
            #expect(try fontName(cell) == FileCell.monospacedFont.fontName)
        }
        let parent = try #require(
            listing.table.view(atColumn: 0, row: 0, makeIfNecessary: false)
                as? NSTableCellView)
        #expect(parent.textField?.font == FileCell.monospacedFont)

        listing.preferences.settings.theme = .system
        #expect(try fontName(name) == FileCell.font.fontName)
        #expect(parent.textField?.font == FileCell.font)
    }

    @Test func aListOpenedUnderARestyledThemeIsSetAsOneSwitchedToIt() async throws {
        let listing = try await Listing(theme: .indigo)
        defer { listing.close() }
        let name = try listing.cell(listing.fileRow)
        #expect(try fontName(name) == FileCell.monospacedFont.fontName)
    }

    @Test func switchingStylesKeepsSelectionAndScrollPosition() async throws {
        let listing = try await Listing()
        defer { listing.close() }
        let selected: IndexSet = [40, 41]
        listing.table.selectRowIndexes(selected, byExtendingSelection: false)
        listing.table.scrollRowToVisible(50)
        let top = listing.table.visibleRect.origin
        #expect(top.y > 0)
        for theme in [AppTheme.indigo, .system, .indigo, .harbor] {
            listing.preferences.settings.theme = theme
            listing.controller.view.layoutSubtreeIfNeeded()
            #expect(listing.table.selectedRowIndexes == selected, "\(theme)")
            #expect(listing.table.visibleRect.origin == top, "\(theme)")
        }
    }

    private func fontName(_ cell: FileCell) throws -> String {
        let line = cell.preparedLine(width: 200).line
        let run = try #require((CTLineGetGlyphRuns(line) as? [CTRun])?.first)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        return try #require(attributes[NSAttributedString.Key.font] as? NSFont).fontName
    }
}
