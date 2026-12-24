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
            // A legacy scroller, which a Mac without a trackpad gets, takes its width from the
            // columns whenever AppKit next tiles: not at the same moment in two lists.
            try #require(controller.tableView.enclosingScrollView).hasVerticalScroller = false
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

        func rowView(_ row: Int) throws -> ThemedTableRowView {
            try #require(
                table.rowView(atRow: row, makeIfNecessary: true) as? ThemedTableRowView)
        }

        var titles: [String] { table.tableColumns.map(\.headerCell.stringValue) }
        var widths: [CGFloat] { table.tableColumns.map(\.width) }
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

    @Test func aRestyledThemeColorsFolderNamesWithItsSecondAccent() async throws {
        let listing = try await Listing()
        defer { listing.close() }
        listing.preferences.settings.theme = .indigo
        let surface = try #require(AppTheme.indigo.palette).light
        let accent = try #require(surface.secondaryAccent)
        let folder = try listing.cell(listing.folderRow)
        let file = try listing.cell(listing.fileRow)
        #expect(folder.isFolder && !file.isFolder)

        #expect(try draws(accent, in: folder))
        #expect(try !draws(accent, in: file))
        #expect(try draws(surface.text, in: file))
        // On the active selection every name takes the selection's text color.
        folder.backgroundStyle = .emphasized
        #expect(try !draws(accent, in: folder))

        let parent = try #require(
            listing.table.view(atColumn: 0, row: 0, makeIfNecessary: false)
                as? NSTableCellView)
        func parentColor() -> EditorRGBColor? {
            var color: EditorRGBColor?
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                color = parent.textField?.textColor.flatMap(EditorAppearance.rgbColor(from:))
            }
            return color
        }
        parent.backgroundStyle = .normal
        #expect(parentColor() == accent)
        parent.backgroundStyle = .emphasized
        #expect(parentColor() == surface.selectionText)
    }

    @Test(arguments: [true, false])
    func aSelectedRowHasTheBarOfItsPane(active: Bool) async throws {
        let listing = try await Listing()
        defer { listing.close() }
        listing.table.selectRowIndexes([listing.fileRow], byExtendingSelection: false)
        listing.preferences.settings.theme = .indigo
        let surface = try #require(AppTheme.indigo.palette).light
        let bar = active ? surface.accent : try #require(surface.secondaryAccent)
        let tint = active ? surface.selection : surface.unfocusedSelection
        let row = try listing.rowView(listing.fileRow)
        row.isEmphasized = active
        // The bar's two points, and the tint right after them.
        #expect(try color(of: row, x: 0.5) == bar)
        #expect(try color(of: row, x: 1.5) == bar)
        #expect(try color(of: row, x: 2.5) == tint)

        listing.preferences.settings.theme = .harbor
        let harbor = try #require(AppTheme.harbor.palette).light
        #expect(
            try color(of: row, x: 0.5)
                == (active ? harbor.selection : harbor.unfocusedSelection))
    }

    @Test func columnLabelsAreSmallAndUppercaseOnlyUnderARestyledTheme() async throws {
        let listing = try await Listing()
        defer { listing.close() }
        let titles = ["Name", "Size", "Date Modified", "Kind"]
        let header = try #require(listing.table.headerView)
        let plain = try picture(of: header)
        #expect(listing.titles == titles)

        listing.preferences.settings.theme = .indigo
        #expect(listing.titles == titles.map { $0.uppercased() })
        let label = listing.table.tableColumns[0].headerCell.attributedStringValue
        let font = try #require(label.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.isFixedPitch && font.pointSize < NSFont.smallSystemFontSize)
        #expect(try picture(of: header) != plain)

        listing.preferences.settings.theme = .system
        #expect(listing.titles == titles)
        #expect(try picture(of: header) == plain, "the header is AppKit's own again")
    }

    @Test func aRestyledThemeWidensOnlyColumnsStillAtTheirDefaultWidth() async throws {
        let listing = try await Listing()
        defer { listing.close() }
        let plain = listing.widths
        let plainWidth = listing.table.frame.width
        let (modified, kind) = (2, 3)
        listing.preferences.settings.theme = .indigo
        let restyled = listing.widths
        // A date and time in the monospaced font needs a wider column, which the last
        // one makes room for: a list that fitted its pane still does.
        #expect(restyled[modified] > plain[modified])
        #expect(restyled[kind] < plain[kind])
        #expect(listing.table.frame.width == plainWidth)
        listing.preferences.settings.theme = .system
        #expect(listing.widths == plain)

        let dragged: CGFloat = 200
        listing.table.tableColumns[modified].width = dragged
        listing.preferences.settings.theme = .indigo
        #expect(listing.widths[modified] == dragged)
        listing.preferences.settings.theme = .system
        #expect(listing.widths[modified] == dragged)
    }

    @Test func aLastColumnDraggedShortOfThePaneKeepsItsWidth() async throws {
        let listing = try await Listing()
        defer { listing.close() }
        let dragged: CGFloat = 60
        let kind = try #require(listing.table.tableColumns.last)
        kind.width = dragged
        for theme in [AppTheme.indigo, .system] {
            listing.preferences.settings.theme = theme
            #expect(kind.width == dragged, "\(theme)")
        }
    }

    @Test func aListOpenedUnderARestyledThemeIsSetAsOneSwitchedToIt() async throws {
        let opened = try await Listing(theme: .indigo)
        defer { opened.close() }
        let switched = try await Listing()
        defer { switched.close() }
        switched.preferences.settings.theme = .indigo
        #expect(opened.titles == switched.titles)
        #expect(opened.widths == switched.widths)
        #expect(try fontName(opened.cell(opened.fileRow)) == FileCell.monospacedFont.fontName)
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

    /// The color a row draws `x` points from its leading edge, near its top.
    private func color(of view: NSView, x: CGFloat) throws -> EditorRGBColor {
        let (bytes, width, _) = try pixels(of: view)
        let scale = CGFloat(width) / view.bounds.width
        let offset = (width + Int(x * scale)) * 4
        return EditorRGBColor(
            red: Double(bytes[offset]) / 255, green: Double(bytes[offset + 1]) / 255,
            blue: Double(bytes[offset + 2]) / 255)
    }

    /// Whether any pixel of the cell's text is solidly `color`.
    private func draws(_ color: EditorRGBColor, in cell: FileCell) throws -> Bool {
        let (bytes, _, _) = try pixels(of: cell)
        let wanted = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
        // Antialiased glyph centres come within a few steps of the fill color.
        let tolerance = 6
        let opaque = 250
        return stride(from: 0, to: bytes.count, by: 4).contains { start in
            Int(bytes[start + 3]) >= opaque
                && (0..<3).allSatisfy { abs(Int(bytes[start + $0]) - wanted[$0]) <= tolerance }
        }
    }

    private func fontName(_ cell: FileCell) throws -> String {
        let line = cell.preparedLine(width: 200).line
        let run = try #require((CTLineGetGlyphRuns(line) as? [CTRun])?.first)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        return try #require(attributes[NSAttributedString.Key.font] as? NSFont).fontName
    }

    /// The view's pixels but for its two trailing points, where AppKit draws the header a
    /// divider after any column resize.
    private func picture(of view: NSView) throws -> [UInt8] {
        let (bytes, width, height) = try pixels(of: view)
        let kept = width - Int(2 * CGFloat(width) / view.bounds.width)
        return (0..<height).flatMap { bytes[$0 * width * 4..<($0 * width + kept) * 4] }
    }

    /// The bitmap's pixels as sRGB bytes, four to a pixel.
    private func pixels(of view: NSView) throws -> (bytes: [UInt8], width: Int, height: Int) {
        // Drawn into sRGB, so that reading it back converts nothing.
        let bitmap = try #require(
            view.bitmapImageRepForCachingDisplay(in: view.bounds)?.retagging(with: .sRGB))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = try #require(bitmap.cgImage)
        let (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let sRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: &bytes, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (bytes, width, height)
    }
}
