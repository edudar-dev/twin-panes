import CoreGraphics
import Testing

@testable import TextEditKit

@MainActor
struct LineNumberingTests {
    private static let fragmentHeight: CGFloat = 16

    private func fragments(at units: [Int]) -> [LayoutFragmentStart] {
        units.enumerated().map { index, unit in
            LayoutFragmentStart(
                unit: unit, minY: CGFloat(index) * Self.fragmentHeight,
                firstLineHeight: Self.fragmentHeight)
        }
    }

    private func numbers(_ text: String, fragmentsAt units: [Int]) -> [Int] {
        LineNumbering.labels(for: fragments(at: units), in: LineStarts(text)).map(\.number)
    }

    @Test func firstLineIsNumberedOne() {
        #expect(numbers("a\nb\nc", fragmentsAt: [0, 2, 4]) == [1, 2, 3])
    }

    @Test func aScrolledWindowIsNumberedFromItsFirstFragment() {
        let text = (1...100).map { _ in "x" }.joined(separator: "\n")
        let thirtiethLineStart = 29 * 2
        #expect(
            numbers(text, fragmentsAt: [thirtiethLineStart, thirtiethLineStart + 2]) == [30, 31])
    }

    @Test func aFragmentInsideALineGetsNoNumber() {
        // "abc" wrapped in the view: a continuation starts at unit 2, inside line 1.
        #expect(numbers("abc\ndef", fragmentsAt: [0, 2, 4]) == [1, 2])
    }

    @Test func emptyTextHasOneEmptyLineNumberedOne() {
        #expect(numbers("", fragmentsAt: [0]) == [1])
    }

    @Test func aFinalLineEndingGivesAnEmptyLastLineANumber() {
        #expect(numbers("a\n", fragmentsAt: [0, 2]) == [1, 2])
    }

    @Test func noFragmentsGiveNoLabels() {
        #expect(numbers("a\nb", fragmentsAt: []).isEmpty)
    }

    @Test func labelsKeepTheFragmentsPositionAndFirstLineHeight() {
        let labels = LineNumbering.labels(for: fragments(at: [0, 2]), in: LineStarts("a\nb"))
        #expect(
            labels == [
                LineNumberLabel(number: 1, minY: 0, height: Self.fragmentHeight),
                LineNumberLabel(number: 2, minY: Self.fragmentHeight, height: Self.fragmentHeight),
            ])
    }

    @Test func fewDigitsReserveTheMinimum() {
        #expect(
            LineNumbering.reservedDigitCount(forLineCount: 1) == LineNumbering.minimumDigitCount)
        #expect(
            LineNumbering.reservedDigitCount(forLineCount: 999) == LineNumbering.minimumDigitCount)
    }

    @Test func moreDigitsReserveTheirCount() {
        #expect(LineNumbering.reservedDigitCount(forLineCount: 1_000) == 4)
        #expect(LineNumbering.reservedDigitCount(forLineCount: 200_000) == 6)
    }

    @Test func thicknessGrowsWithTheDigitCount() {
        let threeDigits = LineNumbering.thickness(forLineCount: 999)
        #expect(LineNumbering.thickness(forLineCount: 1) == threeDigits)
        #expect(LineNumbering.thickness(forLineCount: 1_000) > threeDigits)
        #expect(
            LineNumbering.thickness(forLineCount: 200_000)
                > LineNumbering.thickness(forLineCount: 1_000))
    }
}
