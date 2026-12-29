import AppKit
import Foundation
import Testing
import TextEditKit
import TwinPanesCore

@testable import EditorKit

/// Text mode shows a file over the size limit in the read-only viewer (D75, docs/spec/editors.md#read-only-large-text-viewer).
@MainActor
@Suite(.serialized) struct EditorLargeTextTests {
    static let fileByteCount = TextModeLimits.fileByteCount + 1
    static let selection: Range<UInt64> = 2..<5
    private static let windowBounds = NSRect(x: 0, y: 0, width: 600, height: 400)

    private final class RestorationWindow: NSWindow {
        var invalidations = 0
        override func invalidateRestorableState() {
            invalidations += 1
            super.invalidateRestorableState()
        }
    }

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

    /// Waits for `viewer.status` to satisfy `predicate` on a turn after any status update.
    func waitForStatus(
        of viewer: LargeTextViewController,
        matching predicate: @MainActor (LargeTextStatus) -> Bool
    ) async {
        // Looked at on a later turn: one report changes the status a field at a time.
        let (changes, change) = AsyncStream.makeStream(of: Void.self)
        let report = viewer.onStatusChange
        defer { viewer.onStatusChange = report }
        viewer.onStatusChange = {
            report?()
            change.yield()
        }
        change.yield()
        for await _ in changes where predicate(viewer.status) { break }
    }

    /// Returns the viewer once it has read and indexed the whole text.
    func read(_ item: EditorItem) async throws -> LargeTextViewController {
        await item.finishTextLoad()
        let viewer = try #require(item.largeText)
        await waitForStatus(of: viewer) {
            ($0.encoding != nil && $0.indexingFraction == nil) || $0.readFailure != nil
        }
        #expect(viewer.status.readFailure == nil)
        return viewer
    }

    func isEnabled(_ action: Selector, in item: EditorItem) -> Bool {
        item.controller.validateMenuItem(
            NSMenuItem(title: "", action: action, keyEquivalent: ""))
    }

    @Test func viewerUsesTheSuppliedIndexer() async throws {
        defer { cleanUp() }
        let queue = OperationQueue()
        queue.isSuspended = true
        defer { queue.isSuspended = false }
        let source = try makeItem()
        let item = EditorItem(
            session: source.session, largeTextIndexer: BackgroundLineIndexer(queue: queue))
        defer { item.stopViewer() }
        item.setMode(.text)
        await item.finishTextLoad()
        let viewer = try #require(item.largeText)
        await waitForStatus(of: viewer) { $0.encoding != nil || $0.readFailure != nil }
        #expect(viewer.status.readFailure == nil)
        #expect(viewer.status.encoding != nil)
        #expect(queue.operationCount == 1)
        #expect(viewer.status.indexingFraction == 0)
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

    @Test func wrapCommandControlsTheLargeTextViewer() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        #expect(isEnabled(#selector(HexEditorViewController.toggleWrapLines(_:)), in: item))
        #expect(!viewer.wrapsLines)
        item.controller.toggleWrapLines(nil)
        #expect(viewer.wrapsLines)
        item.controller.toggleWrapLines(nil)
        #expect(!viewer.wrapsLines)
    }

    @Test func goToLineIsAvailableInTheLargeTextViewer() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        _ = try await read(item)
        #expect(item.canGoToLine)
    }

    @Test func findBarShowsOnlyTheLargeTextOptions() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        _ = try await read(item)
        let bar = item.controller.findBar
        #expect(isEnabled(#selector(HexEditorViewController.editorFind(_:)), in: item))
        #expect(bar.kindPopUp.isHidden)
        #expect(bar.options.segmentCount == 1)
        #expect(!bar.options.isHidden)
        #expect(!isEnabled(#selector(HexEditorViewController.editorShowReplace(_:)), in: item))
    }

    @Test func findSelectsAndWrapsInTheLargeTextViewer() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        let controller = item.controller
        controller.findBar.field.stringValue = "two"
        controller.find(.forward)
        if controller.isSearching {
            let finished = AsyncSignal()
            controller.onSearchFinished = { finished.signal() }
            await finished.wait()
            controller.onSearchFinished = nil
        }
        #expect(viewer.place.selectedBytes == 4..<7)
        controller.find(.forward)
        if controller.isSearching {
            let finished = AsyncSignal()
            controller.onSearchFinished = { finished.signal() }
            await finished.wait()
            controller.onSearchFinished = nil
        }
        #expect(viewer.place.selectedBytes == 4..<7)
        #expect(controller.findBar.statusLabel.stringValue.contains("wrapped"))
    }

    @Test func findAllHighlightsMatchesInTheLargeTextViewer() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        let controller = item.controller
        controller.findBar.field.stringValue = "o"
        controller.findAll()
        if controller.isSearching {
            let finished = AsyncSignal()
            controller.onSearchFinished = { finished.signal() }
            await finished.wait()
            controller.onSearchFinished = nil
        }
        #expect(viewer.highlightedBytes == [0..<1, 6..<7])
    }

    @Test(arguments: [TextEncoding.utf8, .utf16LittleEndian, .windowsLatin1])
    func findUsesTheActiveEncoding(encoding: TextEncoding) async throws {
        defer { cleanUp() }
        let url = folder.appendingPathComponent("encoded.txt")
        let prefix = try #require("café\n".data(using: encoding.foundationEncoding))
        try prefix.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: Self.fileByteCount)
        try handle.close()
        let item = try EditorItem(url: url)
        item.encodingOverride = encoding
        item.setMode(.text)
        let viewer = try await read(item)
        let controller = item.controller
        controller.findBar.field.stringValue = "café"
        controller.find(.forward)
        if controller.isSearching {
            let finished = AsyncSignal()
            controller.onSearchFinished = { finished.signal() }
            await finished.wait()
            controller.onSearchFinished = nil
        }
        #expect(
            viewer.place.selectedBytes
                == 0..<UInt64(prefix.count - (encoding == .utf16LittleEndian ? 2 : 1)))
    }

    @Test func escapeCancelsALargeTextSearch() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        let controller = item.controller
        let gated = GatedBytes(Data("one two".utf8))
        controller.searchSourceOverride = gated
        controller.findBar.field.stringValue = "two"
        controller.editorFind(nil)
        controller.find(.forward)
        await gated.waitUntilStarted()
        controller.editorCloseFind(nil)
        #expect(!controller.isSearching)
        #expect(controller.findBar.statusLabel.stringValue == "Cancelled")
        gated.release()
        await gated.waitUntilFinished()
        #expect(viewer.place.selectedBytes == 0..<0)
    }

    @Test func anEditMakesAnInFlightLargeTextResultStale() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        let controller = item.controller
        let gated = GatedBytes(Data("one two".utf8))
        controller.searchSourceOverride = gated
        controller.findBar.field.stringValue = "two"
        controller.find(.forward)
        await gated.waitUntilStarted()
        #expect(item.replace(0..<1, with: Data("x".utf8), selecting: 0..<0))
        let finished = AsyncSignal()
        controller.onSearchFinished = { finished.signal() }
        gated.release()
        await finished.wait()
        controller.onSearchFinished = nil
        #expect(viewer.place.selectedBytes == 0..<0)
        #expect(controller.findBar.statusLabel.stringValue.contains("before edit"))
    }

    @Test func useSelectionForFindCopiesTheSelectedText() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        viewer.place = LargeTextPlace(selectedBytes: 4..<7, topByte: 0)
        let controller = item.controller
        let changed = AsyncSignal()
        let report = controller.findBar.onPatternChange
        controller.findBar.onPatternChange = {
            report?()
            changed.signal()
        }
        controller.editorUseSelectionForFind(nil)
        await changed.wait()
        controller.findBar.onPatternChange = report
        #expect(controller.findBar.field.stringValue == "two")
        #expect(!controller.findBar.isHidden)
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

    @Test func choosingAnEncodingRereadsTheViewerWithoutChangingBytes() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        let before = item.snapshot
        let place = LargeTextPlace(selectedBytes: 2..<5, topByte: 4)
        viewer.place = place
        item.readText(as: .macRoman)
        _ = try await read(item)
        #expect(item.textEncoding == .macRoman)
        #expect(viewer.status.encoding == .macRoman)
        #expect(viewer.place.selectedBytes == place.selectedBytes)
        #expect(try before.read(0..<8) == item.snapshot.read(0..<8))
        item.readText(as: nil)
        _ = try await read(item)
        #expect(item.textEncoding == .utf8)
    }

    @Test func aPlaceTakenWhileAnEncodingIsDetectedIsKept() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        viewer.place = LargeTextPlace(selectedBytes: 0..<0, topByte: 0)
        item.readText(as: .macRoman)
        // No suspension since the command, so the detection has not answered yet.
        let later = LargeTextPlace(selectedBytes: Self.selection, topByte: 4)
        viewer.place = later
        _ = try await read(item)
        #expect(item.textEncoding == .macRoman)
        #expect(viewer.place == later)
    }

    @Test func aChangeMadeWhileAnEncodingIsDetectedReachesTheViewer() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        _ = try await read(item)
        item.readText(as: .macRoman)
        // No suspension since the command, so the detection has not answered yet.
        #expect(item.replace(0..<1, with: Data("\r\n".utf8), selecting: 0..<0))
        let viewer = try await read(item)
        #expect(viewer.status.lineEndings?.crlf == 1)
        #expect(viewer.status.encoding == .macRoman)
        #expect(item.canReadTextAsAnotherEncoding)
    }

    @Test func anEncodingThatMakesTheFileEditableKeepsTheSelection() async throws {
        defer { cleanUp() }
        let url = folder.appendingPathComponent("long.bin")
        // Too long a line in bytes, but not in the two-byte units of UTF-16.
        try Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount + 2).write(
            to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        let viewer = try await read(item)
        viewer.place = LargeTextPlace(selectedBytes: 4..<8, topByte: 0)
        item.readText(as: .utf16LittleEndian)
        await item.finishTextLoad()
        #expect(item.largeText == nil)
        #expect(item.textView?.selectedRange == NSRange(location: 2, length: 2))
    }

    @Test func viewerEncodingFollowsItsVersionThroughConversionUndoAndRedo() async throws {
        defer { cleanUp() }
        let url = folder.appendingPathComponent("conversion.txt")
        let characterCount = 40_000
        try Data(repeating: 0x8E, count: characterCount).write(to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        await item.finishTextLoad()
        item.readText(as: .macRoman)
        await item.finishTextLoad()
        item.convertToUTF8()
        _ = try await read(item)
        item.readText(as: .macRoman)
        _ = try await read(item)
        item.setMode(.hex)
        item.controller.undo(nil)
        item.setMode(.text)
        await item.finishTextLoad()
        item.readText(as: .windowsLatin1)
        await item.finishTextLoad()
        item.setMode(.hex)
        item.controller.redo(nil)
        item.setMode(.text)
        _ = try await read(item)
        #expect(item.textEncoding == .macRoman)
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
        #selector(HexEditorViewController.convertToUTF8(_:)),
        #selector(HexEditorViewController.convertLineEndings(_:)),
        #selector(HexEditorViewController.editorShowReplace(_:)),
        #selector(HexEditorViewController.editorReplace(_:)),
        #selector(HexEditorViewController.editorReplaceAndFind(_:)),
        #selector(HexEditorViewController.editorReplaceAll(_:)),
    ]

    @Test func editingCommandsAreOffInTheViewer() async throws {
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
        #expect(item.controller.encodingPopUp.isEnabled)
        #expect(isEnabled(#selector(HexEditorViewController.readTextAsEncoding(_:)), in: item))
        #expect(!item.controller.lineEndingPopUp.isEnabled)
        #expect(isEnabled(#selector(HexEditorViewController.editorSave(_:)), in: item))
        item.setMode(.hex)
        #expect(isEnabled(#selector(HexEditorViewController.undo(_:)), in: item))
        #expect(isEnabled(#selector(HexEditorViewController.editorFind(_:)), in: item))
    }

    @Test func viewerStatusShowsPositionSelectionAndProgress() {
        var status = LargeTextStatus()
        status.position = .known(line: 2, column: 3, isColumnTruncated: false)
        status.selection = .init(byteCount: 5, characterCount: 4)
        status.encoding = .utf8
        status.indexingFraction = 0.5
        let parts = EditorItem.statusParts(of: status).joined(separator: " | ")
        #expect(parts.contains("Line 2, Column 3"))
        #expect(parts.contains("5 bytes"))
        #expect(parts.contains("4 characters"))
        #expect(parts.contains("UTF-8"))
        #expect(parts.contains("50%"))
    }

    @Test func selectingInViewerInvalidatesSavedWindowState() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        let window = RestorationWindow(
            contentRect: Self.windowBounds, styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = item.viewController
        item.setMode(.text)
        let viewer = try await read(item)
        window.invalidations = 0
        viewer.textSurface.selectAll(nil)
        #expect(window.invalidations > 0)
    }

    @Test func scrollingViewerInvalidatesSavedWindowState() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        let window = RestorationWindow(
            contentRect: Self.windowBounds, styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = item.viewController
        item.setMode(.text)
        let viewer = try await read(item)
        let scrollDelta: Int32 = -100
        let wheel = try #require(
            CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: scrollDelta, wheel2: 0, wheel3: 0))
        let event = try #require(NSEvent(cgEvent: wheel))
        window.invalidations = 0
        viewer.textSurface.scrollWheel(with: event)
        #expect(window.invalidations > 0)
    }

    @Test func viewerStatusShowsPendingAndFailures() {
        var status = LargeTextStatus()
        status.position = .pending
        status.selection = .init(byteCount: 12, characterCount: 4, isCharacterCountTruncated: true)
        status.readFailure = "read error"
        status.copyRefusal = .failed(message: "copy error")
        let parts = EditorItem.statusParts(of: status).joined(separator: " | ")
        #expect(parts.contains("~"))
        #expect(parts.contains("at least 4 characters"))
        #expect(parts.contains("read error"))
        #expect(parts.contains("copy error"))
    }

    @Test func viewerStatusShowsAwaitedLineAndProgress() {
        var status = LargeTextStatus()
        status.awaitedLine = 42
        status.indexingFraction = 0.5
        let parts = EditorItem.statusParts(of: status).joined(separator: " | ")
        #expect(parts.contains("Going to line 42"))
        #expect(parts.contains("indexing 50%"))
    }

    @Test func viewerStatusShowsTruncatedColumnAndLineEndings() {
        var status = LargeTextStatus()
        status.position = .known(line: 1, column: 10, isColumnTruncated: true)
        status.lineEndings = LineEndingCounts()
        let parts = EditorItem.statusParts(of: status).joined(separator: " | ")
        #expect(parts.contains("Column at least 10"))
        #expect(parts.contains("LF"))
    }

    @Test func viewerRestoresSelectionAndIndependentViewport() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        let viewer = try await read(item)
        let place = LargeTextPlace(selectedBytes: 2..<5, topByte: 4)
        viewer.place = place
        let actualPlace = viewer.place
        #expect(actualPlace.topByte != actualPlace.selectedBytes.lowerBound)
        let saved = try #require(item.restorableState)
        let state = try #require(EditorItem.editorState(from: saved))
        let restored = try EditorItem(url: item.url)
        restored.restoreView(state)
        let restoredViewer = try await read(restored)
        #expect(restored.mode == .text)
        #expect(restoredViewer.place == actualPlace)
    }

    @Test func longLineRestoresSelectionAndViewportAfterPreflight() async throws {
        defer { cleanUp() }
        let url = folder.appendingPathComponent("long.txt")
        var bytes = Data("first\nsecond\n".utf8)
        bytes.append(Data(repeating: UInt8(ascii: "a"), count: TextModeLimits.lineByteCount + 1))
        try bytes.write(to: url)
        let item = try EditorItem(url: url)
        item.setMode(.text)
        await item.finishTextLoad()
        let viewer = try #require(item.largeText)
        viewer.place = LargeTextPlace(selectedBytes: 1..<3, topByte: 6)
        let actualPlace = viewer.place
        let state = try #require(item.restorableState.flatMap(EditorItem.editorState(from:)))
        let restored = try EditorItem(url: url)
        restored.restoreView(state)
        await restored.finishTextLoad()
        #expect(restored.largeText?.place == actualPlace)
    }

    @Test func restoredViewerUsesSavedEncodingOverride() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        var state = try #require(item.restorableState.flatMap(EditorItem.editorState(from:)))
        state.mode = EditorMode.text.rawValue
        state.encodingOverride = TextEncoding.macRoman.rawValue
        let restored = try EditorItem(url: item.url)
        restored.restoreView(state)
        let viewer = try await read(restored)
        #expect(viewer.status.encoding == .macRoman)
    }

    @Test func restoredViewerClampsOutOfRangePlace() async throws {
        defer { cleanUp() }
        let item = try makeItem()
        item.setMode(.text)
        _ = try await read(item)
        var state = try #require(item.restorableState.flatMap(EditorItem.editorState(from:)))
        state.selectionStart = item.length + 10
        state.selectionEnd = item.length + 20
        state.topOffset = item.length + 10
        let restored = try EditorItem(url: item.url)
        restored.restoreView(state)
        let viewer = try await read(restored)
        #expect(viewer.place.selectedBytes == item.length..<item.length)
        #expect(viewer.place.topByte <= item.length)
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
