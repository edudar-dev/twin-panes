import AppKit
import Foundation
import Testing
import WorkspaceKit

@testable import EditorKit
@testable import HexViewKit
@testable import TwinPanesCore

@MainActor
@Suite(.serialized) struct SharedSessionViewsTests {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("SharedSessionViewsTests-\(UUID().uuidString)")
    var root: URL { folder.appendingPathComponent("Sessions") }

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    func writeFile(_ name: String, _ bytes: Data) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try bytes.write(to: url)
        return url
    }

    func makeView(for session: EditorSession, mode: EditorMode = .hex) async -> EditorItem {
        let item = EditorItem(session: session)
        item.controller.view.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        item.controller.view.layoutSubtreeIfNeeded()
        if mode != .hex {
            item.setMode(mode)
            await item.finishTextLoad()
        }
        return item
    }

    @Test func textOwnershipCoversPreflightCompositionHandoffAndReload() async throws {
        defer { cleanUp() }
        let url = try writeFile("notes.txt", Data("abc".utf8))
        let session = try EditorSession(url: url, sessionsRoot: root)
        let first = await makeView(for: session)
        let second = await makeView(for: session)
        defer {
            first.willClose()
            second.willClose()
        }
        first.setMode(.text)
        second.setMode(.text)
        await first.finishTextLoad()
        await second.finishTextLoad()
        #expect(second.mode == .hex)
        #expect(second.textView == nil)
        second.hexView.select(1..<2)
        let source = try #require(first.textView)
        let end = NSRange(location: 3, length: 0)
        source.setSelectedRange(end)
        source.setMarkedText(
            "か", selectedRange: NSRange(location: 1, length: 0), replacementRange: end)
        #expect(source.hasMarkedText())
        second.setMode(.text)
        #expect(second.mode == .hex)
        #expect(!session.isDirty)
        #expect(second.hexView.selection.range == 1..<2)

        first.setMode(.hex)
        second.setMode(.text)
        await second.finishTextLoad()
        #expect(first.textView == nil)
        #expect(second.textView?.string == "abcか\n")
        #expect(second.textView?.selectedRange() == NSRange(location: 1, length: 1))
        #expect(first.isDirty && second.isDirty)
        #expect(first.undo() != nil)
        await second.finishTextLoad()
        #expect(second.textView?.string == "abc")
        #expect(!session.canUndo)

        try Data("fresh".utf8).write(to: url, options: .atomic)
        try session.reloadDiscardingEdits()
        await second.finishTextLoad()
        #expect(second.textView?.string == "fresh")
        #expect(try first.read(0..<5) == Data("fresh".utf8))
    }

    @Test func restoringAnotherTextViewKeepsHexSelectionAndScrollIndependent() async throws {
        defer { cleanUp() }
        let lines = String(repeating: "a line of text\n", count: 500)
        let url = try writeFile("notes.md", Data(lines.utf8))
        let session = try EditorSession(url: url, sessionsRoot: root)
        let first = await makeView(for: session, mode: .text)
        let second = await makeView(for: session)
        defer {
            first.willClose()
            second.willClose()
        }
        let state = try #require(first.restorableState)
        second.restoreView(try #require(EditorItem.editorState(from: state)))
        #expect(second.mode == .hex)
        second.hexView.select(4..<7)
        let scrolledRow: UInt64 = 40
        second.hexView.scroll(toTopRow: scrolledRow)
        first.textView?.setSelectedRange(NSRange(location: 1, length: 1))
        first.setMode(.hex)
        #expect(second.hexView.topRow == scrolledRow)
        #expect(second.hexView.selection.range == 4..<7)
        second.setMode(.text)
        await second.finishTextLoad()
        #expect(first.textView == nil)
        #expect(second.textView?.selectedRange() == NSRange(location: 4, length: 3))
        #expect(first.hexView.selection.range == 1..<2)
    }

    @Test func sharedEditsDirtyUndoAndSaveSyncAcrossHexAndTextViews() async throws {
        defer { cleanUp() }
        let url = try writeFile("notes.txt", Data("hello world\n".utf8))
        let registry = SessionRegistry(sessionsRoot: root)
        let (session, isNew) = try registry.open(url)
        #expect(isNew)

        let hexView = await makeView(for: session, mode: .hex)
        let textView = await makeView(for: session, mode: .text)
        let peer = await makeView(for: session)
        var changes = (hex: 0, text: 0, text2: 0)
        hexView.onChange = { changes.hex += 1 }
        textView.onChange = { changes.text += 1 }
        peer.onChange = { changes.text2 += 1 }
        #expect(session.viewCount == 3)

        // Edit in hexView propagates to the Text and Hex peers and marks all dirty.
        hexView.hexView.select(0..<1)
        #expect(
            hexView.apply(
                HexEditRequest(
                    range: 0..<1, replacement: .bytes(Data("H".utf8)), column: .hex,
                    cursorAfter: 1, kind: .typing),
                selectionBefore: 0..<1))
        await textView.finishTextLoad()
        await peer.finishTextLoad()
        #expect(hexView.isDirty && textView.isDirty && peer.isDirty)
        #expect(textView.textView?.string == "Hello world\n")
        #expect(try peer.read(0..<12) == Data("Hello world\n".utf8))
        #expect(changes.hex > 0 && changes.text > 0 && changes.text2 > 0)

        // Edit in textView propagates to peer and hexView.
        textView.textView?.setSelectedRange(NSRange(location: 11, length: 0))
        textView.textView?.insertText("!", replacementRange: NSRange(location: 11, length: 0))
        await peer.finishTextLoad()
        #expect(textView.textView?.string == "Hello world!\n")
        textView.setMode(.hex)
        peer.setMode(.text)
        await peer.finishTextLoad()
        #expect(peer.textView?.string == "Hello world!\n")
        #expect(hexView.length == 13)
        #expect(try hexView.read(0..<13) == Data("Hello world!\n".utf8))

        // Undo from peer undoes across all views.
        peer.undoInText()
        await textView.finishTextLoad()
        await peer.finishTextLoad()
        #expect(try textView.read(0..<12) == Data("Hello world\n".utf8))
        #expect(peer.textView?.string == "Hello world\n")
        #expect(session.isDirty)

        // Saving from hexView cleans all views and keeps registry keyed to new inode.
        try await hexView.save()
        #expect(!hexView.isDirty && !textView.isDirty && !peer.isDirty)
        #expect(try Data(contentsOf: url) == Data("Hello world\n".utf8))
        #expect(registry.session(for: url) === session)

        // Undo after save makes all views dirty again; redo restores clean state.
        #expect(hexView.undo() != nil)
        await textView.finishTextLoad()
        await peer.finishTextLoad()
        #expect(hexView.isDirty && textView.isDirty && peer.isDirty)
        #expect(peer.textView?.string == "hello world\n")
        #expect(hexView.redo() != nil)
        await textView.finishTextLoad()
        await peer.finishTextLoad()
        #expect(!hexView.isDirty && !textView.isDirty && !peer.isDirty)

        hexView.willClose()
        textView.willClose()
        peer.willClose()
    }

    @Test func closingNonFinalViewPreservesSessionUntilLastViewCloses() async throws {
        defer { cleanUp() }
        let url = try writeFile("shared.bin", Data([1, 2, 3, 4]))
        let registry = SessionRegistry(sessionsRoot: root)
        let (session, _) = try registry.open(url)

        let first = await makeView(for: session)
        let second = await makeView(for: session)
        var firstChanges = 0
        first.onChange = { firstChanges += 1 }
        try session.overwrite(Data([9]), at: 0, selectionBefore: 0..<1, selectionAfter: 1..<2)
        let changesBeforeClose = firstChanges
        let folderURL = try #require(session.folder?.url)

        first.willClose()
        #expect(!session.isClosed)
        #expect(session.isDirty)
        #expect(session.viewCount == 1)
        #expect(registry.session(for: url) === session)
        #expect(FileManager.default.fileExists(atPath: folderURL.path))

        // Closed view no longer receives notifications, while the remaining view still works.
        try session.overwrite(Data([8]), at: 1, selectionBefore: 1..<2, selectionAfter: 2..<3)
        #expect(firstChanges == changesBeforeClose)
        #expect(try second.read(0..<2) == Data([9, 8]))

        // Closing the final view stops watching, closes the session, and drops it from registry.
        second.willClose()
        #expect(session.isClosed)
        #expect(session.viewCount == 0)
        #expect(registry.session(for: url) == nil)
        #expect(!FileManager.default.fileExists(atPath: folderURL.path))
    }

    @Test func saveAsUpdatesUrlAndMarkdownStateOnEveryView() async throws {
        defer { cleanUp() }
        let mdURL = try writeFile("doc.md", Data("# Title\n".utf8))
        let txtURL = folder.appendingPathComponent("doc.txt")
        let session = try EditorSession(url: mdURL, sessionsRoot: root)

        let first = await makeView(for: session, mode: .text)
        let second = await makeView(for: session, mode: .text)
        #expect(first.isMarkdownType && second.isMarkdownType)

        try await first.saveAs(to: txtURL)
        #expect(first.url == txtURL && second.url == txtURL)
        #expect(!first.isMarkdownType && !second.isMarkdownType)
        #expect(first.lastObservedURL == txtURL && second.lastObservedURL == txtURL)
        #expect(first.markdownLayout == .source && second.markdownLayout == .source)

        first.willClose()
        second.willClose()
    }

    @Test func outsideChangePromptsOnlyOnceAcrossViews() async throws {
        defer { cleanUp() }
        let url = try writeFile("watch.bin", Data([1, 2, 3, 4]))
        let session = try EditorSession(url: url, sessionsRoot: root)
        let first = await makeView(for: session)
        let second = await makeView(for: session)
        var prompts = 0
        first.controller.askAboutOutsideChange = { _, _ in
            prompts += 1
            return .keepMine
        }
        second.controller.askAboutOutsideChange = { _, _ in
            prompts += 1
            return .keepMine
        }
        first.shouldPresentOutsideChange = { false }
        second.shouldPresentOutsideChange = { true }

        try session.overwrite(Data([9]), at: 0, selectionBefore: 0..<1, selectionAfter: 1..<2)
        session.fileState = .changed
        session.notify(.fileChanged)
        await Task.yield()
        await Task.yield()
        #expect(prompts == 1)

        // Even when both views claim eligibility, the in-flight guard stops duplicate sheets.
        first.shouldPresentOutsideChange = { true }
        var resume: CheckedContinuation<HexEditorViewController.OutsideChangeChoice, Never>?
        prompts = 0
        second.controller.askAboutOutsideChange = { _, _ in
            prompts += 1
            return await withCheckedContinuation { resume = $0 }
        }
        first.controller.askAboutOutsideChange = { _, _ in
            prompts += 1
            return .keepMine
        }
        let taskA = Task { await second.controller.outsideChange() }
        while resume == nil { await Task.yield() }
        await first.controller.outsideChange()
        #expect(prompts == 1)
        resume?.resume(returning: .keepMine)
        await taskA.value

        first.willClose()
        second.willClose()
    }
}
