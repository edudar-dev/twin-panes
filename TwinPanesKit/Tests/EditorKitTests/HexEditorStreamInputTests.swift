import AppKit
import Foundation
import HexViewKit
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import EditorKit

@MainActor
private final class RecordingHost: WorkspaceHost {
    var statuses: [String] = []
    func showStatus(_ text: String) { statuses.append(text) }
    func open(_ item: any WorkspaceItem, in slot: SlotID) {}
    func focus(_ item: any WorkspaceItem) {}
}

@MainActor
@Suite struct HexEditorStreamInputTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("HexEditorStreamInputTests-\(UUID().uuidString)")
    let targetURL: URL

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        targetURL = folder.appendingPathComponent("target.bin")
        try Data("0123456789".utf8).write(to: targetURL)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    fileprivate func makeItem() throws -> (EditorItem, RecordingHost) {
        let session = try EditorSession(
            url: targetURL, sessionsRoot: folder.appendingPathComponent("Sessions"))
        let item = EditorItem(session: session)
        let host = RecordingHost()
        item.host = host
        _ = item.viewController.view
        return (item, host)
    }

    func awaitStreamInput(_ item: EditorItem) async {
        guard item.isStreamingInput else { return }
        await withCheckedContinuation { done in
            item.controller.onStreamInputFinished = {
                item.controller.onStreamInputFinished = nil
                done.resume()
            }
        }
    }

    @Test func insertFileStreamsAndSupportsSingleUndoAndSaveRoundTrip() async throws {
        defer { cleanUp() }
        let insertURL = folder.appendingPathComponent("payload.bin")
        let payload = Data(repeating: 0xAB, count: 512 * 1024)
        try payload.write(to: insertURL)

        let (item, host) = try makeItem()
        item.hexView.select(4..<4)
        item.insertFile(at: insertURL)
        await awaitStreamInput(item)

        #expect(item.length == 10 + UInt64(payload.count))
        #expect(item.session.undoStack.undoCount == 1)
        #expect(item.controller.streamProgressBar.isHidden)
        #expect(host.statuses.last?.contains("Inserted 524,288 bytes from payload.bin") == true)
        #expect(try item.read(0..<4) == Data("0123".utf8))
        #expect(try item.read(4..<8) == Data([0xAB, 0xAB, 0xAB, 0xAB]))
        #expect(try item.read(item.length - 6..<item.length) == Data("456789".utf8))

        try await item.save()
        #expect(!item.isDirty)
        let saved = try Data(contentsOf: targetURL)
        #expect(saved.count == 10 + payload.count)

        item.controller.undo(nil)
        #expect(item.length == 10)
        #expect(try item.read(0..<10) == Data("0123456789".utf8))
        #expect(item.hexView.selection.range == 4..<4)
    }

    @Test func streamPasteAbove16MiBInsertsAsOneUndoStep() async throws {
        defer { cleanUp() }
        let (item, host) = try makeItem()
        item.hexView.select(2..<2)

        // 17 MiB ASCII paste exceeds the old 16 MiB cap without growing main-thread buffers.
        let size = HexCopy.maxBytes + 1024 * 1024
        let raw = Data(repeating: 0x41, count: size)
        let handled = item.controller.hexView(
            item.hexView, streamPaste: raw, format: .text(.ascii))
        #expect(handled)
        await awaitStreamInput(item)

        #expect(item.length == 10 + UInt64(size))
        #expect(item.session.undoStack.undoCount == 1)
        #expect(item.controller.streamProgressBar.isHidden)
        #expect(host.statuses.last?.contains("Pasted \(size.formatted()) bytes") == true)
        #expect(try item.read(0..<4) == Data("01AA".utf8))
        #expect(try item.read(item.length - 8..<item.length) == Data("23456789".utf8))

        item.controller.undo(nil)
        #expect(item.length == 10)
        #expect(!item.isDirty)
    }

    @Test func streamPasteInOverwriteModeRefusesPastEOFAndOverwritesWithinBounds() async throws {
        defer { cleanUp() }
        let (item, host) = try makeItem()
        item.isInsertMode = false
        item.hexView.select(6..<7)

        // 5 bytes at offset 6 exceeds length 10.
        let tooLong = Data("ABCDE".utf8)
        _ = item.controller.hexView(item.hexView, streamPaste: tooLong, format: .text(.ascii))
        await awaitStreamInput(item)
        #expect(item.length == 10 && !item.isDirty && !item.canUndo)
        #expect(host.statuses.last == HexPasteParser.Failure.runsPastEnd.localizedDescription)

        // 4 bytes at offset 6 fits exactly.
        let fits = Data("WXYZ".utf8)
        _ = item.controller.hexView(item.hexView, streamPaste: fits, format: .text(.ascii))
        await awaitStreamInput(item)
        #expect(item.length == 10 && item.isDirty && item.session.undoStack.undoCount == 1)
        #expect(try item.read(0..<10) == Data("012345WXYZ".utf8))
    }

    @Test func malformedStreamPasteLeavesSessionCoherent() async throws {
        defer { cleanUp() }
        let (item, host) = try makeItem()
        let badHex = Data((String(repeating: "4F ", count: 1000) + "ZZ").utf8)
        _ = item.controller.hexView(item.hexView, streamPaste: badHex, format: .hex)
        await awaitStreamInput(item)

        #expect(item.length == 10 && !item.isDirty && !item.canUndo)
        #expect(host.statuses.last == HexPasteParser.Failure.invalidHex.localizedDescription)
    }

    @Test func insertFromFileMenuValidationMatchesModeAndEditability() throws {
        defer { cleanUp() }
        let (item, _) = try makeItem()
        let menuItem = NSMenuItem(
            title: "Insert from File…",
            action: #selector(HexEditorActions.insertFromFile(_:)), keyEquivalent: "")
        #expect(item.controller.validateMenuItem(menuItem))

        // Disabled in Text mode.
        item.mode = .text
        #expect(!item.controller.validateMenuItem(menuItem))
    }

    @Test func streamProgressBarLayoutHasNoOverlapOrClipping() throws {
        defer { cleanUp() }
        let (item, _) = try makeItem()
        let root = item.viewController.view
        root.frame = NSRect(x: 0, y: 0, width: 720, height: 420)
        item.controller.streamProgressBar.update(
            title: "Inserting payload-20mib.bin…", fraction: 0.45)
        item.controller.streamProgressBar.isHidden = false
        item.controller.applyVisibility()
        root.layoutSubtreeIfNeeded()

        let bar = item.controller.streamProgressBar
        let hex = item.hexView
        #expect(bar.frame.height == StreamProgressBarView.barHeight)
        #expect(bar.frame.width == root.bounds.width)
        #expect(bar.frame.minY >= hex.frame.maxY - 0.5)
        #expect(bar.statusLabel.frame.width > 0 && bar.statusLabel.frame.height > 0)
        #expect(bar.progress.frame.width >= 100 && bar.progress.frame.height > 0)
        #expect(bar.cancelButton.frame.width > 0 && bar.cancelButton.frame.height > 0)
        #expect(!bar.statusLabel.frame.intersects(bar.progress.frame))
        #expect(!bar.progress.frame.intersects(bar.cancelButton.frame))

        // When Find bar is also shown, it sits cleanly between streamProgressBar and hexView.
        item.controller.findBar.isHidden = false
        item.controller.applyVisibility()
        root.layoutSubtreeIfNeeded()
        #expect(bar.frame.minY >= item.controller.findBar.frame.maxY - 0.5)
        #expect(item.controller.findBar.frame.minY >= hex.frame.maxY - 0.5)
    }

    @Test func streamProgressBarTakesIndigosStyleAndGivesItBack() throws {
        defer { cleanUp() }
        let preferences = EditorPreferences(initial: EditorSettings(theme: .indigo))
        let session = try EditorSession(
            url: targetURL, sessionsRoot: folder.appendingPathComponent("Sessions"))
        let item = EditorItem(session: session, editorPreferences: preferences)
        _ = item.viewController.view
        let bar = item.controller.streamProgressBar
        bar.update(title: "Inserting payload.bin…", fraction: 0.45)

        #expect(bar.progress.style == BarStyle(theme: .indigo))
        #expect(bar.progress.indicator.isHidden)
        #expect(bar.progress.fraction == 0.45)

        preferences.settings.theme = .system
        #expect(bar.progress.style == nil)
        #expect(!bar.progress.indicator.isHidden)
        #expect(bar.progress.indicator.doubleValue == 0.45)
    }

    @Test func concurrentShrinkDuringStreamingReportsFileEditedWithoutTrapping() async throws {
        defer { cleanUp() }
        let bigTarget = folder.appendingPathComponent("shrink-target.bin")
        try Data(repeating: 0x33, count: 100).write(to: bigTarget)
        let payloadURL = folder.appendingPathComponent("shrink-payload.bin")
        try Data(repeating: 0x77, count: 1024).write(to: payloadURL)

        let session = try EditorSession(
            url: bigTarget, sessionsRoot: folder.appendingPathComponent("Sessions"))
        let item = EditorItem(session: session)
        let host = RecordingHost()
        item.host = host
        _ = item.viewController.view

        // Select 80 bytes of the 100-byte file, start Insert from File, then shrink the file
        // below 80 bytes (without appending to AddBuffer) while the background write runs.
        item.hexView.select(10..<90)
        item.insertFile(at: payloadURL)
        try session.replace(0..<95, with: Data(), selectionBefore: 0..<95, selectionAfter: 0..<0)
        #expect(item.length == 5)

        await awaitStreamInput(item)
        #expect(item.length == 5)
        #expect(host.statuses.last == "The file was edited; Insert from File stopped")
        #expect(item.controller.streamProgressBar.isHidden)
    }

    @Test func cancelOperationCancelsActiveStreamAndLeavesSessionCoherent() async throws {
        defer { cleanUp() }
        let (item, host) = try makeItem()
        let largeRaw = Data(repeating: 0x41, count: 20 * 1024 * 1024)
        let handled = item.controller.hexView(
            item.hexView, streamPaste: largeRaw, format: .text(.ascii))
        #expect(handled)
        #expect(item.isStreamingInput)
        #expect(!item.controller.streamProgressBar.isHidden)

        item.controller.cancelOperation(nil)
        #expect(!item.isStreamingInput)
        #expect(item.controller.streamProgressBar.isHidden)
        #expect(item.length == 10 && !item.isDirty && !item.canUndo)
        #expect(host.statuses.last == "Cancelled")
    }
}
