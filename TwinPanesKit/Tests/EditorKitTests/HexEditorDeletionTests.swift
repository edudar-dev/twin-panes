import Foundation
import Testing

@testable import EditorKit
@testable import HexViewKit

extension HexEditorEditingTests {
    @Test func insertHexPairAtEOFIsOneUndoStep() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.hexView.isInsertMode = true
        let end = item.length
        item.hexView.go(to: end)
        item.hexView.insertText("AB")
        #expect(try item.read(end..<(end + 1)) == Data([0xAB]))
        #expect(item.hexView.selection.range.isEmpty && item.session.undoStack.undoCount == 1)
    }

    @Test func undoInsertRestoresTheEmptyEndSelection() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.hexView.isInsertMode = true
        let end = item.length
        item.hexView.go(to: end)
        item.hexView.insertText("AB")
        item.controller.undo(nil)
        #expect(item.length == end && item.hexView.selection.range == end..<end)
    }

    @Test func redoInsertRestoresTheAppendedByte() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.hexView.isInsertMode = true
        let end = item.length
        item.hexView.go(to: end)
        item.hexView.insertText("AB")
        item.controller.undo(nil)
        item.controller.redo(nil)
        #expect(try item.read(end..<(end + 1)) == Data([0xAB]))
        #expect(item.hexView.selection.range == (end + 1)..<(end + 1))
    }

    @Test func clipboardInsertionAtEOFAppendsTheByte() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.hexView.isInsertMode = true
        let end = item.length
        item.hexView.go(to: end)
        let request = HexEditRequest(
            range: end..<end, replacement: .bytes(Data([0xCD])), column: .hex,
            cursorAfter: end + 1, kind: .clipboard)
        #expect(item.apply(request, selectionBefore: end..<end))
        #expect(item.length == end + 1)
        #expect(try item.read(end..<(end + 1)) == Data([0xCD]))
    }

    @Test func undoBackspaceRestoresTheEmptyEndSelection() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.hexView.isInsertMode = true
        let end = item.length
        item.hexView.go(to: end)
        item.hexView.deleteBackward(nil)
        item.controller.undo(nil)
        #expect(item.length == end && item.hexView.selection.range == end..<end)
    }

    @Test(arguments: [1, 3])
    func undoAndRedoRestoreAnInsertModeSelectionAndBar(count: UInt64) throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.hexView.isInsertMode = true
        item.hexView.go(to: 5)
        for _ in 0..<count { item.hexView.moveRightAndModifySelection(nil) }
        item.hexView.deleteBackward(nil)
        item.controller.undo(nil)
        #expect(item.hexView.selection.range == 5..<(5 + count))
        #expect(item.hexView.selection.cursor == 5 + count)
        item.controller.redo(nil)
        #expect(item.length == 256 - count && item.hexView.selection.range == 5..<5)
    }

    @Test func forwardDeletionZeroesThroughTheSessionAndUndoes() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        item.hexView.go(to: 5)
        let revision = item.contentRevision
        item.hexView.deleteForward(nil)
        #expect(item.contentRevision != revision)
        #expect(try byte(item, 5) == 0 && item.length == 256)
        #expect((item.buffer.add?.length ?? 0) == 0 && item.hexView.selection.cursor == 6)
        item.controller.undo(nil)
        #expect(try byte(item, 5) == 5 && item.hexView.selection.cursor == 5)
    }

    @Test func deletionBurstsBreakOnDirectionChangesTypingAndPauses() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem()
        let start = ContinuousClock.now
        func remove(_ offset: UInt64, kind: HexEditRequest.Kind, after seconds: Int) {
            let cursor = kind == .backwardDeletion ? offset : offset + 1
            let before = kind == .backwardDeletion ? offset + 1 : offset
            #expect(
                item.apply(
                    HexEditRequest(
                        range: offset..<(offset + 1), replacement: .zeros, column: .hex,
                        cursorAfter: cursor, kind: kind),
                    selectionBefore: before..<(before + 1), now: start + .seconds(seconds)))
        }
        remove(15, kind: .backwardDeletion, after: 0)
        remove(14, kind: .backwardDeletion, after: 1)
        #expect(item.session.undoStack.undoCount == 1)
        remove(14, kind: .forwardDeletion, after: 1)
        #expect(item.session.undoStack.undoCount == 2)
        remove(15, kind: .forwardDeletion, after: 4)
        #expect(item.session.undoStack.undoCount == 3)
        #expect(
            item.apply(
                HexEditRequest(
                    range: 16..<17, replacement: .bytes(Data([0xAA])), column: .hex,
                    cursorAfter: 17),
                selectionBefore: 16..<17, now: start + .seconds(4)))
        #expect(item.session.undoStack.undoCount == 4)
    }
}
