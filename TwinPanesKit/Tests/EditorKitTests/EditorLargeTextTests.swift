import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

/// Text mode shows a file over the size limit in the read-only viewer (docs/plans/M9b.md,
/// D-b, D-g).
@MainActor
@Suite(.serialized) struct EditorLargeTextTests {
    static let fileByteCount = TextModeLimits.fileByteCount + 1
    static let selection: Range<UInt64> = 2..<5

    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorLargeTextTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    /// A sparse file one byte over the size limit.
    func makeItem() throws -> EditorItem {
        let url = folder.appendingPathComponent("big.txt")
        try Data("one\ntwo\n".utf8).write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: Self.fileByteCount)
        try handle.close()
        return try EditorItem(url: url)
    }

    /// Returns the viewer once it has read and indexed the whole text.
    func read(_ item: EditorItem) async throws -> LargeTextViewController {
        await item.finishTextLoad()
        let viewer = try #require(item.largeText)
        // Looked at on a later turn: one report changes the status a field at a time.
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        let report = viewer.onStatusChange
        viewer.onStatusChange = {
            report?()
            change.yield()
        }
        change.yield()
        for await _ in changes
        where viewer.status.encoding != nil && viewer.status.indexingFraction == nil { break }
        viewer.onStatusChange = report
        return viewer
    }

    func isEnabled(_ action: Selector, in item: EditorItem) -> Bool {
        item.controller.validateMenuItem(
            NSMenuItem(title: "", action: action, keyEquivalent: ""))
    }

    @Test func switchingToTextShowsAFileOverTheSizeLimitWithoutAnEditor() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        #expect(viewer.readOnlyReason == .fileTooLarge)
        #expect(item.controller.textController == nil && item.textView == nil)
        #expect(item.preferredFirstResponder === viewer.textSurface)
        #expect(item.hexView.isHidden && !viewer.view.isHidden)
    }

    @Test func aLongLineSwitchesToViewerWithoutCreatingAnEditor() async throws {
        defer { cleanUp() }
        let url = folder.appendingPathComponent("long.bin")
        try Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount + 1).write(
            to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.largeText != nil)
        #expect(item.controller.textController == nil)
    }

    @Test func aHexEditMakingALongLineRoutesToTheViewer() async throws {
        defer { cleanUp() }
        let url = folder.appendingPathComponent("short.bin")
        try Data("short\n".utf8).write(to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.textView?.string == "short\n")
        item.setMode(.hex)
        let line = Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount + 1)
        #expect(item.replace(0..<item.length, with: line, selecting: 0..<0))
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.largeText != nil)
        #expect(item.textEditor == nil)
    }

    @Test func splittingALongLineInHexReturnsToEditableText() async throws {
        defer { cleanUp() }
        let url = folder.appendingPathComponent("long.bin")
        let line = Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount + 1)
        try line.write(to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.largeText != nil && item.textView == nil)
        item.setMode(.hex)
        #expect(item.replace(1..<1, with: Data("\n".utf8), selecting: 0..<0))
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.largeText == nil && item.textView?.isEditable == true)
    }

    @Test func theSelectionCarriesFromHexAndBack() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        _ = item.controller.view
        item.hexView.select(Self.selection)
        item.setMode(.text)
        let viewer = try await read(item)
        #expect(viewer.place.selectedBytes == Self.selection)
        let moved: Range<UInt64> = 10..<20
        viewer.place = LargeTextPlace(selectedBytes: moved, topByte: 0)
        #expect(viewer.canSave)
        viewer.onSwitchToHex?()
        #expect(item.mode == .hex && item.hexView.selection.range == moved)
        #expect(!item.hexView.isHidden && viewer.view.isHidden)
    }

    @Test func aHexEditIsReadAgainByTheViewer() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        #expect(try await read(item).status.lineEndings?.crlf == 0)
        item.setMode(.hex)
        #expect(item.replace(0..<1, with: Data("\r\n".utf8), selecting: 0..<0))
        item.setMode(.text)
        #expect(try await read(item).status.lineEndings?.crlf == 1)
    }

    @Test func shrinkingWithinTheLimitReturnsToTheEditor() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        _ = try await read(item)
        item.setMode(.hex)
        #expect(item.replace(8..<item.length, with: Data(), selecting: 0..<0))
        item.setMode(.text)
        await item.finishTextLoad()
        #expect(item.largeText == nil && item.textView?.string == "one\ntwo\n")
        #expect(item.preferredFirstResponder === item.textView)
    }

    static let refusedActions: [Selector] = [
        #selector(HexEditorViewController.undo(_:)),
        #selector(HexEditorViewController.redo(_:)),
        #selector(HexEditorViewController.toggleWrapLines(_:)),
        #selector(HexEditorViewController.convertToUTF8(_:)),
        #selector(HexEditorViewController.readTextAsEncoding(_:)),
        #selector(HexEditorViewController.convertLineEndings(_:)),
        #selector(HexEditorViewController.editorFind(_:)),
        #selector(HexEditorViewController.editorShowReplace(_:)),
        #selector(HexEditorViewController.editorFindNext(_:)),
        #selector(HexEditorViewController.editorFindPrevious(_:)),
        #selector(HexEditorViewController.editorFindAll(_:)),
        #selector(HexEditorViewController.editorUseSelectionForFind(_:)),
        #selector(HexEditorViewController.editorReplace(_:)),
        #selector(HexEditorViewController.editorReplaceAndFind(_:)),
        #selector(HexEditorViewController.editorReplaceAll(_:)),
        #selector(HexEditorViewController.goToOffset(_:)),
    ]

    @Test func editingFindAndGoToCommandsAreOffInTheViewer() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        _ = item.controller.view
        #expect(item.replace(0..<1, with: Data("b".utf8), selecting: 0..<1))
        item.controller.editorShowReplace(nil)
        item.setMode(.text)
        _ = try await read(item)
        #expect(item.controller.findBar.isHidden)
        let enabled = Self.refusedActions.filter { isEnabled($0, in: item) }
        #expect(enabled.isEmpty, "\(enabled)")
        #expect(!item.controller.encodingPopUp.isEnabled)
        #expect(!item.controller.lineEndingPopUp.isEnabled)
        #expect(isEnabled(#selector(HexEditorViewController.editorSave(_:)), in: item))
        item.setMode(.hex)
        #expect(isEnabled(#selector(HexEditorViewController.undo(_:)), in: item))
        #expect(isEnabled(#selector(HexEditorViewController.editorFind(_:)), in: item))
    }

    @Test func aRefusedCopyShowsInTheStatusLine() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        viewer.textSurface.perform(#selector(NSResponder.selectAll(_:)), with: nil)
        viewer.textSurface.perform(#selector(NSText.copy(_:)), with: nil)
        #expect(item.statusText.contains("too large to copy"), "\(item.statusText)")
    }
}
