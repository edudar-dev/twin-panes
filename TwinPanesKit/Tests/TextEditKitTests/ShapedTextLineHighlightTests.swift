import AppKit
import CoreText
import Testing

@testable import TextEditKit

private let fontSize: CGFloat = 13
/// What measuring one place two ways may differ by, in points.
private let roundingTolerance: CGFloat = 0.01

private func row(_ text: String, _ highlights: [Range<Int>]) -> VirtualTextRow {
    VirtualTextRow(id: 0, text: text, spans: [], label: .pending, highlights: highlights)
}

private func shaped(_ text: String, _ highlights: [Range<Int>]) -> ShapedTextLine {
    ShapedTextLine(
        row(text, highlights), font: .monospacedSystemFont(ofSize: fontSize, weight: .regular))
}

/// Where the caret before unit `index` stands, in text of one direction.
private func offset(_ index: Int, in line: ShapedTextLine) -> CGFloat {
    CTLineGetOffsetForStringIndex(line.line, index, nil)
}

private func expectExtents(
    of line: ShapedTextLine, toSpan expected: [(CGFloat, CGFloat)],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let actual = line.highlightExtents.flatMap { [$0.lowerBound, $0.upperBound] }
    let wanted = expected.flatMap { [$0.0, $0.1] }
    #expect(
        actual.count == wanted.count
            && zip(actual, wanted).allSatisfy { abs($0 - $1) < roundingTolerance },
        "\(actual) is not \(wanted)", sourceLocation: sourceLocation)
}

@Test func aHighlightSpansItsUnits() {
    let line = shaped("abcdef", [1..<3])

    expectExtents(of: line, toSpan: [(offset(1, in: line), offset(3, in: line))])
}

@Test func touchingAndOverlappingHighlightsMakeOneExtent() {
    let line = shaped("abcdefgh", [5..<6, 1..<3, 3..<4, 2..<3])

    expectExtents(
        of: line,
        toSpan: [
            (offset(1, in: line), offset(4, in: line)),
            (offset(5, in: line), offset(6, in: line)),
        ])
}

@Test(arguments: ["a\u{1F600}b", "ae\u{301}b"])
func aHighlightCuttingAGraphemeCoversAllOfIt(_ text: String) {
    // The second half of the surrogate pair, or the combining accent alone.
    let line = shaped(text, [2..<3])

    expectExtents(of: line, toSpan: [(offset(1, in: line), offset(3, in: line))])
}

@Test func aHighlightedTabReachesItsStop() {
    let line = shaped("a\tb", [1..<2])

    expectExtents(of: line, toSpan: [(offset(1, in: line), ShapedTextLine.tabInterval)])
}

@Test func aRangeAcrossADirectionChangeIsSeveralExtents() throws {
    // Shown as "abc", then gimel, bet, alef, then "def": the highlighted "c" and alef are
    // two letters apart.
    let line = shaped("abc\u{5D0}\u{5D1}\u{5D2}def", [2..<4])
    let hebrewStart = offset(3, in: line)
    let hebrewEnd = try #require(line.runs.last).xExtent.lowerBound
    let hebrewLetter = (hebrewEnd - hebrewStart) / 3

    expectExtents(
        of: line,
        toSpan: [
            (offset(2, in: line), hebrewStart), (hebrewEnd - hebrewLetter, hebrewEnd),
        ])
}

@Test func unitsOutsideTheTextAreNotMarked() {
    let line = shaped("ab", [1..<10, 5..<6, 0..<0])

    expectExtents(of: line, toSpan: [(offset(1, in: line), line.width)])
}

@Test func newHighlightsAreMeasuredWithoutShapingAgain() {
    var line = shaped("abcdef", [0..<1])
    let glyphs = line.line

    line.highlight(row("abcdef", [4..<5]))

    #expect(line.line === glyphs)
    expectExtents(of: line, toSpan: [(offset(4, in: line), offset(5, in: line))])
}

@Test func onlyTheHighlightsInViewAreChosen() throws {
    let line = shaped(String(repeating: "a", count: 100), [0..<1, 50..<51, 99..<100])
    let advance = line.width / 100

    try #require(line.highlightExtents.count == 3)

    let chosen = line.visibleHighlights(in: 50.5 * advance..<90 * advance)

    #expect(Array(chosen) == [line.highlightExtents[1]])
}
