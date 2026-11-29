import Foundation
import Testing

@testable import EditorKit
@testable import HexViewKit

extension HexEditorEditingTests {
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
            item.overwrite(
                Data([0xAA]), at: 16, column: .hex, selectionBefore: 16..<17,
                cursorAfter: 17, now: start + .seconds(4)))
        #expect(item.session.undoStack.undoCount == 4)
    }
}
