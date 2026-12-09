import AppKit
import CoreText
import Testing

@testable import TextEditKit

private let fontSize: CGFloat = 13
private let length = 4000
private let firstShown = 1000
private let glyphsShown = 100

private func shaped(_ text: String, spans: [VirtualTextSpan] = []) -> ShapedTextLine {
    ShapedTextLine(
        VirtualTextRow(id: 0, text: text, spans: spans, label: .pending),
        font: .monospacedSystemFont(ofSize: fontSize, weight: .regular))
}

private let advance = shaped("a").runs[0].xExtent.upperBound

private func xRange(_ glyphs: Range<Int>) -> Range<CGFloat> {
    CGFloat(glyphs.lowerBound) * advance..<CGFloat(glyphs.upperBound) * advance
}

@Test func onlyTheGlyphsStartingInTheVisiblePartAreChosen() {
    let line = shaped(String(repeating: "a", count: length))
    let half = advance / 2
    let visible = xRange(firstShown..<firstShown + glyphsShown)

    let chosen = line.visibleGlyphs(
        in: visible.lowerBound - half..<visible.upperBound - half, margin: 0)

    #expect(chosen.map(\.glyphs) == [firstShown..<firstShown + glyphsShown])
}

@Test func theMarginWidensTheChoiceOnBothSides() {
    let line = shaped(String(repeating: "a", count: length))
    let extra = Int(ShapedTextLine.drawingMargin / advance)

    let chosen = line.visibleGlyphs(in: xRange(firstShown..<firstShown + glyphsShown))

    #expect(chosen.first?.glyphs.lowerBound == firstShown - extra)
    #expect(chosen.first?.glyphs.upperBound == firstShown + glyphsShown + extra + 1)
}

@Test func runsOutOfViewAreLeftOut() {
    let third = length / 3
    let colored = VirtualTextSpan(units: third..<2 * third, role: .syntax(.string))
    let line = shaped(String(repeating: "a", count: length), spans: [colored])

    let chosen = line.visibleGlyphs(in: xRange(third + 10..<third + 20), margin: 0)

    #expect(chosen.map(\.run.role) == [.syntax(.string)])
}

@Test func aPartWithNoGlyphStartingInItChoosesNothing() {
    let line = shaped("abc")
    let insideTheSecond = advance * 1.25..<advance * 1.75

    #expect(line.visibleGlyphs(in: insideTheSecond, margin: 0).isEmpty)
    #expect(line.visibleGlyphs(in: xRange(firstShown..<firstShown + glyphsShown)).isEmpty)
}
