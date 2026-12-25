import AppKit
import Testing

@testable import HexViewKit

/// Overwrite typing against the fake source (bytes are their offset, truncated).
@MainActor
@Suite struct HexViewEditingTests {
    let source = FakeHexSource(count: 1000)
    let spy = DelegateSpy()
    let view = HexView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))

    init() {
        source.cached = true
        spy.source = source
        view.options.bytesPerRow = .fixed(16)
        view.delegate = spy
        view.dataSource = source
    }

    func byte(_ offset: Int) -> UInt8 { source.data[offset] }

    @Test func insertHexCreatesAByteThenFinishesItsLowNibble() {
        view.isInsertMode = true
        view.go(to: 5)
        view.insertText("A")
        #expect(source.data[5..<7] == Data([0xA0, 5]))
        #expect(view.pendingNibble == 5 && view.selection.cursor == 5)
        view.insertText("B")
        #expect(source.data[5..<7] == Data([0xAB, 5]))
        #expect(view.selection.cursor == 6 && view.pendingNibble == nil)
        #expect(spy.requests.map(\.range) == [5..<5, 5..<6])
        #expect(view.layout.length == source.length)
    }

    @Test func insertTypingReplacesMultipleSelectedBytes() {
        view.isInsertMode = true
        view.select(5..<8)
        view.insertText("CD")
        #expect(source.data[5..<7] == Data([0xCD, 8]))
        #expect(source.length == 998)
        #expect(spy.requests.map(\.range) == [5..<8, 5..<6])
        #expect(view.selection.cursor == 6)
    }

    @Test(arguments: [1, 3])
    func insertHexReplacesASelectionExtendedFromTheEnd(count: UInt64) {
        view.isInsertMode = true
        view.moveToEndOfDocument(nil)
        for _ in 0..<count { view.moveLeftAndModifySelection(nil) }
        let end = source.length, start = end - count
        view.insertText("AB")
        #expect(spy.requests.map(\.range) == [start..<end, start..<(start + 1)])
        #expect(source.data.last == 0xAB && source.length == start + 1)
        #expect(view.selection.range == source.length..<source.length)
    }

    @Test(arguments: [1, 3])
    func insertTextReplacesASelectionExtendedForward(count: UInt64) {
        view.isInsertMode = true
        view.insertTab(nil)
        view.go(to: 5)
        for _ in 0..<count { view.moveRightAndModifySelection(nil) }
        view.insertText("Q")
        #expect(spy.requests.map(\.range) == [5..<(5 + count)])
        #expect(source.data[5..<7] == Data([0x51, UInt8(5 + count)]))
        #expect(view.selection.range == 6..<6)
    }

    @Test func insertTextCanAppendAndReplaceASelection() {
        view.isInsertMode = true
        view.insertTab(nil)
        view.select(5..<8)
        view.insertText("Q")
        #expect(source.data[5..<7] == Data([0x51, 8]))
        view.moveToEndOfDocument(nil)
        let end = source.length
        view.insertText("xy")
        #expect(source.data.suffix(2) == Data("xy".utf8))
        #expect(view.selection.cursor == end + 2)
        #expect(view.selection.range.isEmpty)
    }

    @Test func insertHexIntoAnEmptyFileDoesNotReadExistingBytes() {
        source.data = Data()
        view.reloadData()
        view.isInsertMode = true
        source.cached = false
        view.insertText("1")
        #expect(source.reads.isEmpty)
        #expect(source.data == Data([0x10]))
        view.insertText("2AB")
        #expect(source.data == Data([0x12, 0xAB]))
        #expect(view.selection.cursor == 2)
        #expect(spy.requests.map(\.range) == [0..<0, 0..<1, 1..<1, 1..<2])
    }

    @Test func insertTextIntoAnEmptyFileAdvancesToTheEndPosition() {
        source.data = Data()
        view.reloadData()
        view.isInsertMode = true
        view.insertTab(nil)
        view.insertText("Hi")
        #expect(source.data == Data("Hi".utf8))
        #expect(view.selection.cursor == 2 && view.selection.range.isEmpty)
        #expect(spy.requests.map(\.range) == [0..<0, 1..<1])
    }

    @Test func movingAfterAnInsertedHighNibbleStartsAnotherByte() {
        view.isInsertMode = true
        view.go(to: 5)
        view.insertText("A")
        view.moveRight(nil)
        view.moveLeft(nil)
        view.insertText("B")
        #expect(source.data[5..<8] == Data([0xB0, 0xA0, 5]))
        #expect(spy.requests.map(\.range) == [5..<5, 5..<5])
    }

    @Test func refusedInsertionKeepsSelectionAndPendingNibble() {
        view.isInsertMode = true
        view.select(5..<8)
        spy.readOnly = true
        view.insertText("A")
        #expect(source.length == 1000)
        #expect(view.selection.range == 5..<8 && view.pendingNibble == nil)
        #expect(spy.requests.isEmpty)
    }

    @Test func twoHexDigitsMakeOneByteAndAdvance() {
        view.go(to: 5)
        view.insertText("a")
        #expect(byte(5) == 0xA5)
        #expect(view.selection.cursor == 5)
        #expect(view.pendingNibble == 5)
        view.insertText("B")
        #expect(byte(5) == 0xAB)
        #expect(view.selection.cursor == 6)
        #expect(view.pendingNibble == nil)
        #expect(spy.writes.map(\.cursorAfter) == [5, 6])
        // Several digits in one insert: "1234" writes two bytes.
        view.insertText("1234")
        #expect(byte(6) == 0x12 && byte(7) == 0x34)
        #expect(view.selection.cursor == 8)
    }

    @Test func movingTheCursorDropsAHalfTypedByte() {
        view.go(to: 5)
        view.insertText("f")
        view.moveRight(nil)
        view.moveLeft(nil)
        view.insertText("1")
        // The second digit starts a new byte instead of finishing the first.
        #expect(byte(5) == 0x15)
        #expect(view.selection.cursor == 5)
    }

    @Test func refusesKeysThatMeanNothing() {
        view.go(to: 5)
        view.insertText("g")
        view.insertText("٣")  // a non-ASCII digit
        #expect(spy.writes.isEmpty)
        #expect(byte(5) == 5 && view.selection.cursor == 5)
        spy.readOnly = true
        view.insertText("a")
        #expect(byte(5) == 5)
    }

    @Test func textColumnTypesInItsEncoding() {
        view.go(to: 10)
        view.insertTab(nil)
        view.insertText("Zz")
        #expect(byte(10) == 0x5A && byte(11) == 0x7A)
        #expect(view.selection.cursor == 12)
        view.insertText("é")
        #expect(spy.unencodable == ["é"])
        #expect(byte(12) == 12)
        view.options.textEncoding = .latin1
        view.insertText("é")
        #expect(byte(12) == 0xE9)
        #expect(spy.writes.allSatisfy { $0.column == .text })
    }

    @Test func typingStartsAtTheSelectionAndStopsAtTheLastByte() {
        view.select(20..<30)
        view.insertTab(nil)
        view.insertText("Q")
        #expect(byte(20) == 0x51)
        #expect(view.selection.range == 21..<22)
        view.moveToEndOfDocument(nil)
        view.insertText("xy")
        #expect(byte(999) == 0x79)
        #expect(view.selection.cursor == 999)
        #expect(source.data.count == 1000)

        // Two-digit hex entry at the last byte writes the full byte and stays put.
        view.insertTab(nil)
        view.insertText("A")
        #expect(view.pendingNibble == 999 && view.selection.cursor == 999)
        view.insertText("C")
        #expect(byte(999) == 0xAC && view.pendingNibble == nil && view.selection.cursor == 999)
    }

    @Test func emptyFileTabAndReloadAreSafe() {
        // Tab and reloadData drop pendingNibble.
        view.go(to: 5)
        view.insertText("A")
        #expect(view.pendingNibble == 5)
        view.insertTab(nil)
        #expect(view.pendingNibble == nil)
        view.insertTab(nil)
        view.insertText("B")
        #expect(view.pendingNibble == 5)
        view.reloadData()
        #expect(view.pendingNibble == nil)

        // Empty (0-byte) file accepts no edits in either column.
        let emptySource = FakeHexSource(count: 0)
        emptySource.cached = true
        let emptySpy = DelegateSpy()
        emptySpy.source = emptySource
        let emptyView = HexView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        emptyView.delegate = emptySpy
        emptyView.dataSource = emptySource
        emptyView.insertText("A")
        emptyView.insertTab(nil)
        emptyView.insertText("X")
        #expect(emptySpy.writes.isEmpty)
    }

    @Test func hexTypingFallsBackToReadWhenUncachedAndReportsErrors() {
        source.cached = false
        view.go(to: 5)
        view.insertText("AB")
        #expect(byte(5) == 0xAB)
        #expect(view.selection.cursor == 6)

        source.readError = ReadFailed()
        view.insertText("C")
        #expect(byte(6) == 6)
        #expect(spy.errors == 1)
    }

    @Test func hexTypingChecksWillBeginEditBeforeUncachedRead() {
        source.cached = false
        spy.willBeginEdit = false
        view.go(to: 5)
        view.insertText("A")
        #expect(spy.willBeginEditCalls == 1)
        #expect(source.reads.isEmpty)
        #expect(spy.writes.isEmpty)
        #expect(view.pendingNibble == nil && view.selection.cursor == 5)
        #expect(byte(5) == 5)
    }

    @Test func textColumnRejectsControlCharacters() {
        view.go(to: 10)
        view.insertTab(nil)
        view.insertText("\u{00}")
        view.insertText("\n")
        view.insertText("\u{7F}")
        #expect(spy.writes.isEmpty)
        #expect(spy.unencodable.count == 3)
        view.options.textEncoding = .latin1
        view.insertText("\u{85}")
        #expect(spy.writes.isEmpty)
        #expect(spy.unencodable.count == 4)
    }

    @Test func textColumnWritesMultiByteAndEBCDICAndEnforcesBounds() {
        view.go(to: 10)
        view.insertTab(nil)

        // UTF-8 overwrite writes 3 bytes for '€' and advances cursor by 3.
        view.options.textEncoding = .utf8
        view.insertText("€")
        #expect(Array(source.data[10..<13]) == [0xE2, 0x82, 0xAC])
        #expect(view.selection.cursor == 13)

        // UTF-16 LE overwrite writes 2 bytes for 'A' and rejects overwrite past EOF.
        view.options.textEncoding = .utf16LittleEndian
        view.insertText("A")
        #expect(Array(source.data[13..<15]) == [0x41, 0x00])
        #expect(view.selection.cursor == 15)
        view.moveToEndOfDocument(nil)  // offset 999: only 1 byte left
        let lastBefore = source.data[999]
        view.insertText("Z")
        #expect(source.data[999] == lastBefore)

        // EBCDIC CP037 writes mapped byte and rejects unencodable scalars.
        view.options.textEncoding = .ebcdicCP037
        view.go(to: 20)
        view.insertText("Hi")
        #expect(Array(source.data[20..<22]) == [0xC8, 0x89])
        let unencodableBefore = spy.unencodable.count
        view.insertText("€")
        #expect(spy.unencodable.count == unencodableBefore + 1)

        // Insert mode inserts multi-byte UTF-16 BE cleanly.
        view.isInsertMode = true
        view.options.textEncoding = .utf16BigEndian
        view.go(to: 0)
        view.insertText("A")
        #expect(source.data.count == 1002)
        #expect(Array(source.data[0..<2]) == [0x00, 0x41])
        #expect(view.selection.cursor == 2)
    }

    /// Drawing the changed-bytes fill with ranges past the end and short data must not trap.
    @Test func drawsModifiedRangesEvenOnShortData() throws {
        source.modified = [0..<5, 990..<5000]
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        view.moveToEndOfDocument(nil)
        source.shortBy = 40
        view.cacheDisplay(in: view.bounds, to: rep)
    }
}
