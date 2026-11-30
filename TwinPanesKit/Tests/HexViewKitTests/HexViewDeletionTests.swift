import AppKit
import Testing

@testable import HexViewKit

enum DeletionCommand: CaseIterable, Sendable {
    case backward, forward, selection
    @MainActor func perform(on view: HexView) {
        switch self {
        case .backward: view.deleteBackward(nil)
        case .forward: view.deleteForward(nil)
        case .selection: view.delete(nil)
        }
    }
}

extension HexViewEditingTests {
    @Test(arguments: [false, true])
    func backspaceChangesThePreviousByte(insertMode: Bool) {
        let length = source.length
        view.isInsertMode = insertMode
        view.go(to: 5)
        view.deleteBackward(nil)
        #expect(source.length == (insertMode ? length - 1 : length))
        #expect(source.data[4] == (insertMode ? 5 : 0))
        #expect(view.selection.cursor == 4 && view.pendingNibble == nil)
        #expect(spy.requests.map(\.range) == [4..<5])
        #expect(spy.requests.first?.replacement == (insertMode ? .bytes(Data()) : .zeros))
        #expect(source.reads.isEmpty)
    }

    @Test(arguments: [false, true])
    func forwardDeleteChangesTheCurrentByte(insertMode: Bool) {
        view.isInsertMode = insertMode
        view.go(to: 5)
        if !insertMode { view.insertText("A") }
        spy.selectionChanges = 0
        view.deleteForward(nil)
        #expect(source.data[5] == (insertMode ? 6 : 0))
        #expect(view.selection.cursor == (insertMode ? 5 : 6))
        #expect(spy.selectionChanges == 1)
        #expect(view.selection.length == source.length && view.pendingNibble == nil)
    }

    @Test(arguments: [false, true], DeletionCommand.allCases)
    func deletionUsesTheWholeSelection(insertMode: Bool, command: DeletionCommand) {
        let length = source.length
        view.isInsertMode = insertMode
        view.select(5..<8)
        command.perform(on: view)
        #expect(spy.requests.map(\.range) == [5..<8])
        #expect(source.length == (insertMode ? length - 3 : length))
        #expect(source.data[5] == (insertMode ? 8 : 0))
        let cursor = !insertMode && command == .forward ? 8 : 5
        #expect(view.selection.cursor == cursor)
    }

    /// ⇧← from the end position selects the last bytes; every delete key removes exactly
    /// them, not the byte before the selection.
    @Test(arguments: [1, 3], DeletionCommand.allCases)
    func insertDeletionRemovesASelectionExtendedFromTheEnd(
        count: UInt64, command: DeletionCommand
    ) {
        view.isInsertMode = true
        view.moveToEndOfDocument(nil)
        for _ in 0..<count { view.moveLeftAndModifySelection(nil) }
        let end = source.length
        command.perform(on: view)
        #expect(spy.requests.map(\.range) == [(end - count)..<end])
        #expect(view.selection.range == (end - count)..<(end - count))
    }

    @Test(arguments: [1, 3], DeletionCommand.allCases)
    func insertDeletionRemovesASelectionExtendedForward(
        count: UInt64, command: DeletionCommand
    ) {
        view.isInsertMode = true
        view.go(to: 5)
        for _ in 0..<count { view.moveRightAndModifySelection(nil) }
        command.perform(on: view)
        #expect(spy.requests.map(\.range) == [5..<(5 + count)])
        #expect(source.data[5] == UInt8(5 + count) && view.selection.range == 5..<5)
    }

    @Test func insertModeEditDeleteNeedsASelection() {
        view.isInsertMode = true
        view.go(to: 5)
        view.delete(nil)
        #expect(spy.requests.isEmpty)
    }

    @Test(arguments: [false, true])
    func deletionAtTheBoundariesIsSafe(insertMode: Bool) {
        view.isInsertMode = insertMode
        view.deleteBackward(nil)
        #expect(spy.requests.isEmpty)
        if insertMode {
            view.moveToEndOfDocument(nil)
            view.deleteForward(nil)
            #expect(spy.requests.isEmpty)
            view.deleteBackward(nil)
            #expect(view.selection.cursor == source.length && view.selection.range.isEmpty)
        } else {
            view.moveToEndOfDocument(nil)
            view.deleteForward(nil)
            #expect(view.selection.cursor == source.length - 1 && source.data.last == 0)
        }
        source.data = Data()
        view.reloadData()
        let writes = spy.requests.count
        for command in DeletionCommand.allCases { command.perform(on: view) }
        #expect(spy.requests.count == writes && view.selection.cursor == 0)
    }

    @Test func readOnlyDeletionIsRefusedAndItsMenuDisabled() {
        view.go(to: 5)
        spy.readOnly = true
        let menu = NSMenuItem(
            title: "Delete", action: #selector(HexView.delete(_:)), keyEquivalent: "")
        #expect(!view.validateMenuItem(menu))
        view.deleteForward(nil)
        #expect(source.data[5] == 5 && view.selection.cursor == 5)
        #expect(spy.requests.isEmpty)
        spy.readOnly = false
        #expect(view.validateMenuItem(menu))
        view.isInsertMode = true
        view.moveToEndOfDocument(nil)
        #expect(!view.validateMenuItem(menu))
    }
}
