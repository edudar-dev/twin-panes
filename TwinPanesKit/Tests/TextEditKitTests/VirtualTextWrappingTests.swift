import AppKit
import Testing

@testable import TextEditKit

@Test func wrappingKeepsTextBytesAndSpansAcrossFragments() {
    let text = "one two three four\n"
    let row = VirtualTextRow(
        id: 0, text: text,
        spans: [VirtualTextSpan(units: 4..<13, role: .placeholder)], label: .line(1),
        highlights: (4..<13).map { $0..<($0 + 1) } + [8..<17],
        byteOffsets: Array(0...UInt64(text.utf16.count)))
    let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    let rows = VirtualTextWrapping.rows(row, width: 45, font: font)

    #expect(rows.count > 1)
    #expect(rows.map(\.text).joined() == text)
    #expect(rows.first?.label == .line(1))
    #expect(rows.dropFirst().allSatisfy { $0.label == .continuation })
    #expect(rows.first?.bytes?.lowerBound == 0)
    #expect(rows.last?.bytes?.upperBound == UInt64(text.utf16.count))
    #expect(rows.reduce(0) { $0 + $1.spans.reduce(0) { $0 + $1.units.count } } == 9)
    #expect(rows.reduce(0) { $0 + $1.highlights.reduce(0) { $0 + $1.count } } == 13)
}

@Test func wrappingDoesNotSplitComposedCharactersOrLineEndings() {
    let text = "e\u{301}😀x\r\n"
    let row = VirtualTextRow(
        id: 0, text: text, spans: [], label: .line(1),
        byteOffsets: [0, 1, 3, 3, 7, 8, 9, 10])
    let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    let rows = VirtualTextWrapping.rows(row, width: 1, font: font)

    #expect(rows.map(\.text) == ["e\u{301}", "😀", "x\r\n"])
    #expect(rows.map(\.bytes) == [0..<3, 3..<7, 7..<10])
}
