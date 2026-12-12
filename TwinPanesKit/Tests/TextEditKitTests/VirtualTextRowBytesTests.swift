import Testing

@testable import TextEditKit

/// "a" then three undecodable bytes shown as one placeholder, then "b".
private let placeholderRow = VirtualTextRow(
    id: 0, text: "a\u{FFFD}b", spans: [], label: .pending, byteOffsets: [100, 101, 104, 105])
/// "é" takes two bytes and "😀" four, in two UTF-16 units.
private let unicodeRow = VirtualTextRow(
    id: 1, text: "é😀x", spans: [], label: .pending, byteOffsets: [0, 2, 2, 6, 7])

@Test func aByteOnACharacterStartMapsToItsBoundary() {
    #expect(unicodeRow.unit(floorOf: 2) == 1)
    #expect(unicodeRow.unit(ceilOf: 2) == 1)
    #expect(unicodeRow.unit(floorOf: 6) == 3)
}

@Test func aByteInsideACharacterRoundsToItsStartOrEnd() {
    #expect(unicodeRow.unit(floorOf: 1) == 0)
    #expect(unicodeRow.unit(ceilOf: 1) == 1)
    #expect(unicodeRow.unit(floorOf: 4) == 1)
    #expect(unicodeRow.unit(ceilOf: 4) == 3)
}

@Test func theBoundaryInsideASurrogatePairIsNeverChosenByFloor() {
    #expect(unicodeRow.unit(floorOf: 3) == 1)
}

@Test func aPlaceholderIsOneUnitWhateverNumberOfBytesItStandsFor() {
    #expect(placeholderRow.unit(floorOf: 102) == 1)
    #expect(placeholderRow.unit(ceilOf: 102) == 2)
    #expect(placeholderRow.unit(floorOf: 104) == 2)
}

@Test func bytesBeforeOrAfterTheRowClampToItsEnds() {
    #expect(placeholderRow.unit(floorOf: 0) == 0)
    #expect(placeholderRow.unit(ceilOf: 500) == 3)
}

@Test func aRowWithoutAByteMapHasNoBytes() {
    let row = VirtualTextRow(id: 2, text: "x", spans: [], label: .pending)

    #expect(row.bytes == nil)
    #expect(row.unit(floorOf: 5) == 0)
    #expect(row.unit(ceilOf: 5) == 0)
}

@Test(arguments: [("ab", 2), ("ab\n", 2), ("ab\r\n", 2), ("ab\r", 2), ("\n", 0), ("", 0)])
func aTrailingLineBreakIsNotContent(text: String, count: Int) {
    let row = VirtualTextRow(id: 3, text: text, spans: [], label: .pending)

    #expect(row.contentUnitCount == count)
}

@Test func aByteBelongsToTheRowItStartsAndTheEndOfTheLastRowToIt() {
    let rows = [
        VirtualTextRow(id: 0, text: "a", spans: [], label: .pending, byteOffsets: [0, 10]),
        VirtualTextRow(id: 1, text: "b", spans: [], label: .pending, byteOffsets: [10, 20]),
    ]

    #expect(rows.index(holding: 9) == 0)
    #expect(rows.index(holding: 10) == 1)
    #expect(rows.index(holding: 20) == 1)
    #expect(rows.index(holding: 21) == nil)
}
