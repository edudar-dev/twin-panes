import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// A small seeded generator, so a failing fuzz run can be replayed from its seed.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// The counts of line endings that edits keep up to date (D72, docs/spec/editors.md#editable-text-mode).
@Suite struct LineEndingChangeTests {
    private static let seeds: [UInt64] = [1, 2, 3, 4]
    private static let runsPerSeed = 200
    private static let textUnits = 12
    private static let largestPartCount = 3
    private static let textPool = ["a", "\r", "\n", "\r\n", "ab"]
    private static let insertionPool = ["", "a", "\r", "\n", "\r\n", "x\ny\r"]

    private func counts(after edit: TextEdit, in text: String) -> LineEndingCounts {
        var counts = LineEndingCounts(counting: text.utf16)
        counts.apply(LineEndingChange(of: edit, in: text as NSString))
        return counts
    }

    private func edit(_ parts: (Range<Int>, String)...) throws -> TextEdit {
        try #require(TextEdit(parts.map { TextReplacement($0.0, with: $0.1) }))
    }

    @Test func aLineFeedTypedAfterACarriageReturnMakesOneCRLF() throws {
        let result = counts(after: try edit((2..<2, "\n")), in: "a\rb")
        #expect(result == LineEndingCounts(lf: 0, crlf: 1, cr: 0))
    }

    @Test func aCarriageReturnTypedBeforeALineFeedMakesOneCRLF() throws {
        let result = counts(after: try edit((1..<1, "\r")), in: "a\nb")
        #expect(result == LineEndingCounts(lf: 0, crlf: 1, cr: 0))
    }

    @Test func deletingTheLineFeedOfACRLFLeavesACarriageReturn() throws {
        let result = counts(after: try edit((2..<3, "")), in: "a\r\nb")
        #expect(result == LineEndingCounts(lf: 0, crlf: 0, cr: 1))
    }

    @Test func textWithAnEndingInsertedBetweenLettersAddsOne() throws {
        let result = counts(after: try edit((1..<1, "\r\n")), in: "ab")
        #expect(result == LineEndingCounts(lf: 0, crlf: 1, cr: 0))
    }

    @Test func countingTreatsATrailingCarriageReturnAsCR() {
        #expect(LineEndingCounts(counting: "a\r".utf16) == LineEndingCounts(lf: 0, crlf: 0, cr: 1))
    }

    @Test func partsThatMeetOverTheSamePairAreCountedOnce() throws {
        // Deleting the CR and the LF of one pair, as two parts.
        let result = counts(after: try edit((1..<2, ""), (2..<3, "")), in: "a\r\nb")
        #expect(result == LineEndingCounts())
    }

    private static func randomText(using rng: inout SplitMix64) throws -> String {
        try (0..<textUnits).reduce(into: "") { text, _ in
            text += try #require(textPool.randomElement(using: &rng))
        }
    }

    /// Cuts `text` at random aligned points and replaces some parts.
    private static func randomEdit(
        in text: NSString, using rng: inout SplitMix64
    ) throws -> (edit: TextEdit, result: String) {
        let partCount = Int.random(in: 1...largestPartCount, using: &rng)
        let cuts = (0..<(2 * partCount)).map { _ in Int.random(in: 0...text.length, using: &rng) }
            .sorted()
        var parts: [TextReplacement] = []
        var result = ""
        var at = 0
        for pair in stride(from: 0, to: cuts.count, by: 2) {
            let inserted = try #require(insertionPool.randomElement(using: &rng))
            parts.append(TextReplacement(cuts[pair]..<cuts[pair + 1], with: inserted))
            result += text.substring(with: NSRange(at..<cuts[pair])) + inserted
            at = cuts[pair + 1]
        }
        result += text.substring(from: at)
        return (try #require(TextEdit(parts)), result)
    }

    @Test func updatedCountsMatchCountingTheTextAfterRandomEdits() throws {
        for seed in Self.seeds {
            var rng = SplitMix64(seed: seed)
            for run in 0..<Self.runsPerSeed {
                let text = try Self.randomText(using: &rng)
                let (edit, result) = try Self.randomEdit(in: text as NSString, using: &rng)
                #expect(
                    counts(after: edit, in: text) == LineEndingCounts(counting: result.utf16),
                    "seed \(seed), run \(run): \(text.debugDescription) -> \(result.debugDescription)"
                )
            }
        }
    }
}
