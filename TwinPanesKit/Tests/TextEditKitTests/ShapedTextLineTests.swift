import AppKit
import CoreText
import Testing
import TwinPanesCore

@testable import TextEditKit

private let fontSize: CGFloat = 13
/// What summing run widths may be off by, in points.
private let roundingTolerance: CGFloat = 0.01

private func shaped(_ text: String, _ spans: [VirtualTextSpan] = []) -> ShapedTextLine {
    ShapedTextLine(
        VirtualTextRow(id: 0, text: text, spans: spans, label: .pending),
        font: .monospacedSystemFont(ofSize: fontSize, weight: .regular))
}

private func units(of run: ShapedTextLine.Run) -> Range<Int> {
    let range = CTRunGetStringRange(run.glyphs)
    return range.location..<range.location + range.length
}

/// The strongest red and green after drawing `line`'s runs with that fill color set.
private func inkColor(
    of line: ShapedTextLine, filledWithRed red: CGFloat, green: CGFloat
)
    throws -> (red: UInt8, green: UInt8)
{
    let (width, height, bytesPerPixel) = (40, 20, 4)
    let context = try #require(
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * bytesPerPixel, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColorSpace(CGColorSpaceCreateDeviceRGB())
    context.setFillColor([red, green, 0, 1])
    let baseline: CGFloat = 5
    context.textPosition = CGPoint(x: 0, y: baseline)
    for run in line.runs { CTRunDraw(run.glyphs, context, CFRange()) }
    let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    let offsets = stride(from: 0, to: width * height * bytesPerPixel, by: bytesPerPixel)
    return (offsets.map { data[$0] }.max() ?? 0, offsets.map { data[$0 + 1] }.max() ?? 0)
}

@Test func spansBecomeRunsCarryingTheirRoles() {
    let line = shaped(
        "abcdef", [VirtualTextSpan(units: 2..<4, role: .syntax(.string))])

    #expect(line.runs.map(units) == [0..<2, 2..<4, 4..<6])
    #expect(line.runs.map(\.role) == [nil, .syntax(.string), nil])
}

@Test func aPlaceholderKeepsItsRole() {
    let line = shaped("a\u{FFFD}", [VirtualTextSpan(units: 1..<2, role: .placeholder)])

    #expect(line.runs.last?.role == .placeholder)
}

@Test func aSpanReachingPastTheTextIsCutToIt() {
    let line = shaped(
        "ab",
        [
            VirtualTextSpan(units: 1..<9, role: .syntax(.key)),
            VirtualTextSpan(units: 5..<7, role: .placeholder),
        ])

    #expect(line.runs.map(units) == [0..<1, 1..<2])
    #expect(line.runs.map(\.role) == [nil, .syntax(.key)])
}

@Test func runExtentsTileABidirectionalLineLeftToRight() throws {
    let line = shaped(
        "ab אבג 漢字 😀", [VirtualTextSpan(units: 1..<5, role: .syntax(.number))])

    let extents = line.runs.map(\.xExtent)
    let width = CTLineGetTypographicBounds(line.line, nil, nil, nil)
    #expect(extents.first?.lowerBound == 0)
    #expect(abs(try #require(extents.last).upperBound - width) < roundingTolerance)
    for (left, right) in zip(extents, extents.dropFirst()) {
        #expect(abs(left.upperBound - right.lowerBound) < roundingTolerance)
    }
    let starts = line.runs.map { units(of: $0).lowerBound }
    #expect(starts != starts.sorted())
}

@Test func tabsKeepAdvancingFarAlongALine() {
    let tabCount = 20
    let line = shaped(String(repeating: "\t", count: tabCount))

    let width = CTLineGetTypographicBounds(line.line, nil, nil, nil)
    #expect(abs(width - Double(tabCount) * ShapedTextLine.tabInterval) < roundingTolerance)
}

@Test func theFillColorAtDrawTimeColorsTheText() throws {
    let line = shaped("MM", [VirtualTextSpan(units: 0..<1, role: .syntax(.keyword))])

    let red = try inkColor(of: line, filledWithRed: 1, green: 0)
    let green = try inkColor(of: line, filledWithRed: 0, green: 1)

    #expect(red.red > 0 && red.green == 0)
    #expect(green.green > 0 && green.red == 0)
}

@Test func theCostGrowsWithTextAndWithRuns() {
    let plain = shaped("abcd").byteCost

    #expect(shaped("abcdabcd").byteCost > plain)
    #expect(shaped("abcd", [VirtualTextSpan(units: 1..<2, role: .placeholder)]).byteCost > plain)
}

@Test func theWidthIsWhereTheLastRunEnds() {
    let advance = shaped("a").runs[0].xExtent.upperBound

    #expect(shaped("ab\tc").width == ShapedTextLine.tabInterval + advance)
    #expect(shaped("").width == 0)
}

@Test func headerSpansUseBoldFont() throws {
    let line = shaped("head body", [VirtualTextSpan(units: 0..<4, role: .syntax(.header))])
    let header = try #require(line.runs.first)
    let attributes = CTRunGetAttributes(header.glyphs) as NSDictionary
    let font = try #require(attributes[NSAttributedString.Key.font] as? NSFont)
    #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
}

@Test func headerSpansPreserveCustomFontFamily() throws {
    let menlo = try #require(NSFont(name: "Menlo-Regular", size: 14))
    let line = ShapedTextLine(
        VirtualTextRow(
            id: 0, text: "[section] body",
            spans: [VirtualTextSpan(units: 0..<9, role: .syntax(.header))],
            label: .pending),
        font: menlo)
    let header = try #require(line.runs.first)
    let attributes = CTRunGetAttributes(header.glyphs) as NSDictionary
    let headerFont = try #require(attributes[NSAttributedString.Key.font] as? NSFont)
    #expect(headerFont.familyName == menlo.familyName)
    #expect(headerFont.pointSize == menlo.pointSize)
    #expect(headerFont.fontDescriptor.symbolicTraits.contains(.bold))
}
