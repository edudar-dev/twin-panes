import AppKit
import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import EditorKit
@testable import HexViewKit

/// An editor tab's view comes back after a relaunch (D18, D47, docs/spec/editors.md#editor-item-and-mode-routing).
@MainActor
@Suite struct HexEditorStateTests {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("HexEditorStateTests-\(UUID().uuidString).bin")
    let item: EditorItem

    init() throws {
        try Data((0..<4096).map { UInt8($0 % 256) }).write(to: url)
        item = try EditorItem(url: url)
        _ = item.controller.view
    }

    func cleanUp() { try? FileManager.default.removeItem(at: url) }

    func savedState() throws -> EditorState {
        let state = try #require(item.restorableState)
        return try #require(EditorItem.editorState(from: state))
    }

    /// Another tab on the same file, as the app opens it when restoring.
    func restoredTab(_ state: EditorState) -> EditorItem {
        let tab = EditorItem(session: item.session)
        _ = tab.controller.view
        tab.restoreView(state)
        return tab
    }

    /// Holds the editor at `width`: nothing in it keeps a window it is the content of from
    /// shrinking around it, as a panel's split view would.
    private func keep(_ view: NSView, width: CGFloat) {
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    @Test func newTabsStartInInsertMode() {
        defer { cleanUp() }
        #expect(item.isInsertMode)
    }

    @Test(arguments: [false, true])
    func headerControlSelectsTheCurrentMode(insertMode: Bool) throws {
        defer { cleanUp() }
        item.isInsertMode = insertMode
        let control = try #require(
            item.controller.view.subviews
                .compactMap { $0 as? WrappingRowView }
                .flatMap(\.subviews)
                .compactMap { $0 as? NSSegmentedControl }
                .first { $0.accessibilityIdentifier() == "editorInsertMode" })
        #expect(control.label(forSegment: 0) == "Insert")
        #expect(control.label(forSegment: 1) == "Overwrite")
        #expect(control.selectedSegment == (insertMode ? 0 : 1))
        #expect(control.controlSize == .small)
        #expect(control.segmentStyle == .automatic)
        #if compiler(>=6.4)
            if #available(macOS 27.0, *) {
                #expect(control.role == .automatic)
            }
        #endif
        #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                #expect(control.borderShape == .automatic)
            }
        #endif
    }

    @Test func insertModeCommandTogglesTheTabMode() {
        defer { cleanUp() }
        let before = item.isInsertMode
        item.controller.toggleInsertMode(nil)
        #expect(item.isInsertMode != before)
    }

    @Test(arguments: [false, true])
    func insertModeMenuReflectsTheTabMode(insertMode: Bool) {
        defer { cleanUp() }
        item.isInsertMode = insertMode
        let menu = NSMenuItem(
            title: "Insert Mode", action: #selector(HexEditorViewController.toggleInsertMode(_:)),
            keyEquivalent: "")
        #expect(item.controller.validateMenuItem(menu))
        #expect(menu.state == (insertMode ? .on : .off))
    }

    @Test(arguments: [false, true])
    func restoredTabKeepsItsEditingMode(insertMode: Bool) throws {
        defer { cleanUp() }
        item.isInsertMode = insertMode
        let tab = restoredTab(try savedState())
        #expect(tab.isInsertMode == insertMode)
    }

    @Test func legacyStateWithoutModeRestoresInsertMode() throws {
        defer { cleanUp() }
        var state = try savedState()
        state.isInsertMode = nil
        let legacyVersion = 1
        let legacy = ItemState(
            kind: .editor, version: legacyVersion, payload: try JSONEncoder().encode(state))
        let decoded = try #require(EditorItem.editorState(from: legacy))
        #expect(restoredTab(decoded).isInsertMode)
    }

    @Test func restoringInsertModeKeepsTheEndPosition() throws {
        defer { cleanUp() }
        item.isInsertMode = true
        item.hexView.go(to: item.length)
        let tab = restoredTab(try savedState())
        #expect(tab.hexView.selection.range == item.length..<item.length)
    }

    @Test func restoringInsertModeKeepsABarWithoutASelection() throws {
        defer { cleanUp() }
        item.isInsertMode = true
        item.hexView.go(to: 5)
        let tab = restoredTab(try savedState())
        #expect(tab.hexView.selection.range == 5..<5 && tab.hexView.selection.cursor == 5)
    }

    @Test func restoringOverwriteModeClampsTheEndPosition() throws {
        defer { cleanUp() }
        item.isInsertMode = true
        item.hexView.go(to: item.length)
        var state = try savedState()
        state.isInsertMode = false
        let tab = restoredTab(state)
        #expect(tab.hexView.selection.range == (item.length - 1)..<item.length)
    }

    @Test func theStateIsAnEditorsCurrentVersion() throws {
        defer { cleanUp() }
        let state = try #require(item.restorableState)
        #expect(state.kind == .editor && state.version == EditorItem.stateVersion)
    }

    @Test func theBookmarkResolvesToTheFile() throws {
        defer { cleanUp() }
        let resolved = try #require(BookmarkStore.resolve(try savedState().fileBookmark))
        #expect(
            resolved.url.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path)
    }

    @Test func optionsSelectionAndScrollComeBack() throws {
        defer { cleanUp() }
        let options = HexViewOptions(
            bytesPerRow: .fixed(8), grouping: 2, offsetBase: .decimal, textEncoding: .latin1,
            byteOrder: .littleEndian)
        item.hexView.options = options
        item.hexView.select(100..<120)
        item.hexView.scroll(toTopRow: 40)
        let tab = restoredTab(try savedState())
        #expect(tab.hexView.options == options)
        #expect(tab.hexView.selection.range == 100..<120)
        #expect(tab.hexView.topRow == 40)
    }

    /// The app restores a tab before showing it, so before its view has loaded.
    @Test func aViewRestoredBeforeItLoadsKeepsItsSelectionAndScroll() throws {
        defer { cleanUp() }
        item.hexView.select(100..<120)
        item.hexView.scroll(toTopRow: 3)
        let state = try savedState()
        let tab = EditorItem(session: item.session)
        tab.restoreView(state)
        _ = tab.controller.view
        #expect(tab.hexView.selection.range == 100..<120)
        #expect(tab.hexView.topRow == 3)
    }

    @Test func aSelectionPastTheEndIsClampedToTheFile() throws {
        defer { cleanUp() }
        var state = try savedState()
        (state.selectionStart, state.selectionEnd) = (5000, 6000)
        let tab = restoredTab(state)
        #expect(tab.hexView.selection.range == 4096..<4096)
    }

    @Test func optionsThisBuildDoesntKnowKeepTheirDefaults() throws {
        defer { cleanUp() }
        var state = try savedState()
        (state.offsetBase, state.textEncoding, state.bytesPerRow) = ("octal", "ebcdic", 12)
        let tab = restoredTab(state)
        #expect(tab.hexView.options == HexViewOptions())
    }

    /// States saved before the byte-order option have no value for it.
    @Test func aStateWithoutAByteOrderShowsFileOrder() throws {
        defer { cleanUp() }
        item.hexView.options.byteOrder = .littleEndian
        var state = try savedState()
        state.byteOrder = nil
        #expect(restoredTab(state).hexView.options.byteOrder == .bigEndian)
    }

    @Test func theStatusLineSaysWhenGroupsAreLittleEndian() {
        defer { cleanUp() }
        _ = item.controller.view
        item.hexView.options = HexViewOptions(byteOrder: .littleEndian)
        #expect(!item.statusText.contains("Little-endian"))
        item.hexView.options.grouping = 4
        #expect(item.statusText.contains("Little-endian groups"))
    }

    /// Single bytes have no order, so the choice is only offered for larger groups.
    @Test func byteOrderIsOfferedOnlyForGroups() {
        defer { cleanUp() }
        _ = item.controller.view
        let choice = NSMenuItem(
            title: "", action: #selector(HexEditorViewController.setByteOrder(_:)),
            keyEquivalent: "")
        choice.representedObject = HexViewOptions.ByteOrder.littleEndian.rawValue
        #expect(!item.controller.validateMenuItem(choice))
        item.hexView.options.grouping = 2
        #expect(item.controller.validateMenuItem(choice) && choice.state == .off)
        item.controller.setByteOrder(choice)
        #expect(item.hexView.options.byteOrder == .littleEndian)
        #expect(item.controller.validateMenuItem(choice) && choice.state == .on)
    }

    @Test func aPayloadThatIsntAnEditorsIsRefused() {
        defer { cleanUp() }
        let state = ItemState(kind: .editor, version: 1, payload: Data("not json".utf8))
        #expect(EditorItem.editorState(from: state) == nil)
    }

    @Test func wrongKindAndUnsupportedVersionsAreRefused() throws {
        defer { cleanUp() }
        let valid = try #require(item.restorableState)
        let wrongKind = ItemState(
            kind: ItemKind(rawValue: "other"), version: valid.version, payload: valid.payload)
        let zeroVersion = ItemState(kind: .editor, version: 0, payload: valid.payload)
        let futureVersion = ItemState(
            kind: .editor, version: EditorItem.stateVersion + 1, payload: valid.payload)
        #expect(EditorItem.editorState(from: wrongKind) == nil)
        #expect(EditorItem.editorState(from: zeroVersion) == nil)
        #expect(EditorItem.editorState(from: futureVersion) == nil)
    }

    @Test func invalidGroupingReversedSelectionAndShrunkenFileScrollAreClamped() throws {
        defer { cleanUp() }
        var state = try savedState()
        state.grouping = 3
        state.selectionStart = 300
        state.selectionEnd = 100
        state.topRow = 10_000
        state.topOffset = 1_000_000
        let tab = restoredTab(state)
        #expect(tab.hexView.options.grouping == HexViewOptions().grouping)
        #expect(tab.hexView.selection.range == 300..<300)  // an insert-mode bar
        #expect(tab.hexView.topRow < tab.hexView.layout.rowCount)

        var maxState = try savedState()
        maxState.selectionStart = UInt64.max
        maxState.selectionEnd = UInt64.max
        let maxTab = restoredTab(maxState)
        #expect(maxTab.hexView.selection.range == 4096..<4096)
    }

    @Test func emptyFileSavesAndRestoresSafely() throws {
        defer { cleanUp() }
        let emptyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("HexEditorStateTests-empty-\(UUID().uuidString).bin")
        try Data().write(to: emptyURL)
        defer { try? FileManager.default.removeItem(at: emptyURL) }

        let emptyItem = try EditorItem(url: emptyURL)
        _ = emptyItem.controller.view
        let saved = try #require(emptyItem.restorableState)
        let decoded = try #require(EditorItem.editorState(from: saved))
        #expect(decoded.selectionStart == 0 && decoded.selectionEnd == 0 && decoded.topRow == 0)

        var nonZeroState = try savedState()
        (nonZeroState.selectionStart, nonZeroState.selectionEnd, nonZeroState.topRow) = (50, 60, 10)
        nonZeroState.topOffset = 160
        let restored = EditorItem(session: emptyItem.session)
        restored.restoreView(nonZeroState)
        #expect(restored.hexView.selection.range == 0..<0)
        #expect(restored.hexView.topRow == 0)
    }

    @Test func autoFitPreservesByteOffsetAfterWindowLayout() throws {
        defer { cleanUp() }
        item.hexView.options = HexViewOptions(bytesPerRow: .autoFit)
        let sourceWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false)
        sourceWindow.isReleasedWhenClosed = false
        defer { sourceWindow.close() }
        sourceWindow.contentViewController = item.controller
        keep(item.controller.view, width: 600)
        sourceWindow.setContentSize(NSSize(width: 600, height: 400))
        sourceWindow.layoutIfNeeded()
        sourceWindow.contentView?.layoutSubtreeIfNeeded()

        let narrowBytesPerRow = item.hexView.layout.bytesPerRow
        item.hexView.scroll(toTopRow: 40)
        let expectedOffset = UInt64(40 * narrowBytesPerRow)
        let state = try savedState()
        #expect(state.topOffset == expectedOffset)

        let tab = EditorItem(session: item.session)
        tab.restoreView(state)
        let wideWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false)
        wideWindow.isReleasedWhenClosed = false
        defer { wideWindow.close() }
        wideWindow.contentViewController = tab.controller
        keep(tab.controller.view, width: 1200)
        wideWindow.setContentSize(NSSize(width: 1200, height: 400))
        wideWindow.layoutIfNeeded()
        wideWindow.contentView?.layoutSubtreeIfNeeded()

        let wideBytesPerRow = tab.hexView.layout.bytesPerRow
        #expect(wideBytesPerRow > narrowBytesPerRow)
        let expectedRow = expectedOffset / UInt64(wideBytesPerRow)
        #expect(tab.hexView.topRow == expectedRow)
    }

    @Test func nearEOFScrollRestoresIntoShorterWindow() throws {
        defer { cleanUp() }
        item.hexView.options = HexViewOptions(bytesPerRow: .fixed(16))
        let shortWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 150),
            styleMask: [.titled], backing: .buffered, defer: false)
        shortWindow.isReleasedWhenClosed = false
        defer { shortWindow.close() }
        shortWindow.contentViewController = item.controller
        shortWindow.setContentSize(NSSize(width: 600, height: 150))
        shortWindow.layoutIfNeeded()
        shortWindow.contentView?.layoutSubtreeIfNeeded()

        item.hexView.scroll(toTopRow: 245)
        let savedRow = item.hexView.topRow
        #expect(savedRow > 240)
        let state = try savedState()

        let tab = EditorItem(session: item.session)
        tab.restoreView(state)
        let restoredWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 150),
            styleMask: [.titled], backing: .buffered, defer: false)
        restoredWindow.isReleasedWhenClosed = false
        defer { restoredWindow.close() }
        restoredWindow.contentViewController = tab.controller
        restoredWindow.setContentSize(NSSize(width: 600, height: 150))
        restoredWindow.layoutIfNeeded()
        restoredWindow.contentView?.layoutSubtreeIfNeeded()

        #expect(tab.hexView.topRow == savedRow)
    }
}
