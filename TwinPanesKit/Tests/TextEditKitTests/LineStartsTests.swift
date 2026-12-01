import Foundation
import Testing

@testable import TextEditKit

/// A small seeded generator, so a failing fuzz run can be replayed from its seed.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// The straightforward answer: scans every unit.
private func bruteForceStarts(_ text: String) -> [Int] {
    let units = Array(text.utf16)
    var starts = [0]
    var index = 0
    while index < units.count {
        if units[index] == 0x0D {
            if index + 1 < units.count, units[index + 1] == 0x0A { index += 1 }
            starts.append(index + 1)
        } else if units[index] == 0x0A {
            starts.append(index + 1)
        }
        index += 1
    }
    return starts
}

private func bruteForceLine(of unit: Int, in starts: [Int]) -> Int {
    starts.lastIndex { $0 <= unit } ?? 0
}

@Suite struct LineStartsTests {
    static let fuzzSeeds = 200
    static let fuzzEditsPerSeed = 25
    static let fuzzMaxTextLength = 40
    static let fuzzMaxReplacementLength = 12
    /// Heavy on the breaks, so CR LF pairs are made, split and joined often.
    static let fuzzPieces = [
        "a", "b", "é", "😀", "\n", "\r", "\r\n", "\n", "\r", "\u{2028}", "\u{2029}", "\u{0C}",
    ]

    private static func randomText(
        _ random: inout SeededGenerator, maxPieces: Int
    ) -> String {
        let count = Int.random(in: 0...maxPieces, using: &random)
        return (0..<count).map { _ in fuzzPieces.randomElement(using: &random) ?? "" }
            .joined()
    }

    private func expectMatches(_ index: LineStarts, _ text: String, _ context: String) {
        let expected = bruteForceStarts(text)
        #expect(index.lineCount == expected.count, "\(context)")
        for (line, start) in expected.enumerated() {
            #expect(index.lineStart(of: line) == start, "\(context) line \(line)")
        }
        for unit in 0...text.utf16.count {
            #expect(
                index.lineIndex(forUnit: unit) == bruteForceLine(of: unit, in: expected),
                "\(context) unit \(unit)")
        }
    }

    @Test func emptyTextHasOneEmptyLine() {
        let index = LineStarts("")
        #expect(index.lineCount == 1)
        #expect(index.lineStart(of: 0) == 0)
    }

    @Test func eachLineEndingKindEndsALine() {
        #expect(LineStarts("a\nb\rc\r\nd").lineCount == 4)
    }

    @Test func aCRLFPairIsOneBreak() {
        let index = LineStarts("a\r\nb")
        #expect(index.lineStart(of: 1) == 3)
        #expect(index.lineCount == 2)
    }

    @Test func textEndingWithALineEndingHasAnEmptyLastLine() {
        for text in ["a\n", "a\r", "a\r\n"] {
            let index = LineStarts(text)
            #expect(index.lineCount == 2, "\(text.debugDescription)")
            #expect(index.lineStart(of: 1) == text.utf16.count)
        }
    }

    @Test func unicodeSeparatorsAndFormFeedDoNotEndLines() {
        #expect(LineStarts("a\u{2028}b\u{2029}c\u{0C}d").lineCount == 1)
    }

    @Test func aLineOutsideTheTextHasNoStart() {
        let index = LineStarts("a\nb")
        #expect(index.lineStart(of: 2) == nil)
        #expect(index.lineStart(of: -1) == nil)
    }

    @Test func unitsOutsideTheTextBelongToTheNearestLine() {
        let index = LineStarts("a\nb")
        #expect(index.lineIndex(forUnit: -5) == 0)
        #expect(index.lineIndex(forUnit: 100) == 1)
    }

    @Test func aFreshIndexMatchesTheBruteForceModel() {
        for seed in 0..<Self.fuzzSeeds {
            var random = SeededGenerator(state: UInt64(seed))
            let text = Self.randomText(&random, maxPieces: Self.fuzzMaxTextLength)
            expectMatches(LineStarts(text), text, "seed \(seed)")
        }
    }

    @Test func insertingALineFeedAfterACarriageReturnJoinsThePair() {
        var index = LineStarts("a\rb")
        index.replaceRange(2..<2, withText: "\n", in: "a\rb" as NSString)
        expectMatches(index, "a\r\nb", "join")
    }

    @Test func insertingBetweenACarriageReturnAndLineFeedSplitsThePair() {
        var index = LineStarts("a\r\nb")
        index.replaceRange(2..<2, withText: "x", in: "a\r\nb" as NSString)
        expectMatches(index, "a\rx\nb", "split")
    }

    @Test func deletingBetweenACarriageReturnAndLineFeedJoinsThem() {
        var index = LineStarts("a\rx\nb")
        index.replaceRange(2..<3, withText: "", in: "a\rx\nb" as NSString)
        expectMatches(index, "a\r\nb", "delete join")
    }

    @Test func editsKeepTheIndexEqualToTheBruteForceModel() {
        for seed in 0..<Self.fuzzSeeds {
            var random = SeededGenerator(state: UInt64(seed) &+ 1_000)
            var text = Self.randomText(&random, maxPieces: Self.fuzzMaxTextLength)
            var index = LineStarts(text)
            for step in 0..<Self.fuzzEditsPerSeed {
                let old = text as NSString
                let lower = Int.random(in: 0...old.length, using: &random)
                let upper = Int.random(in: lower...old.length, using: &random)
                let replacement = Self.randomText(
                    &random, maxPieces: Self.fuzzMaxReplacementLength)
                index.replaceRange(lower..<upper, withText: replacement, in: old)
                text = old.replacingCharacters(
                    in: NSRange(location: lower, length: upper - lower), with: replacement)
                expectMatches(index, text, "seed \(seed) step \(step)")
            }
        }
    }

    @Test func editsAtTheStartAndTheEndKeepTheIndexCorrect() {
        var index = LineStarts("a\r\nb\n")
        index.replaceRange(0..<0, withText: "\n", in: "a\r\nb\n" as NSString)
        expectMatches(index, "\na\r\nb\n", "start")
        index.replaceRange(6..<6, withText: "\r", in: "\na\r\nb\n" as NSString)
        expectMatches(index, "\na\r\nb\n\r", "end")
    }

    @Test func aRangePastTheTextIsClamped() {
        var index = LineStarts("a\n")
        index.replaceRange(1..<50, withText: "b\n", in: "a\n" as NSString)
        expectMatches(index, "ab\n", "clamped")
    }
}
