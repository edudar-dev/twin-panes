import Testing
import TwinPanesCore

@testable import TextEditKit

@Test func sourceWordRangesKeepUnicodeAndLineBreaksSeparate() throws {
    let words = try StructuredWordRanges("héllo_world 😀\r\nnext", isCancelled: { false })
    #expect(words.range(at: 4) == 0..<22)
    #expect(words.range(at: 24) == 24..<28)
    #expect(words.range(at: 28) == 28..<32)
    #expect(words.range(at: 32) == 32..<40)
}

@Test func sourceWordMovementSkipsWhitespaceInBothDirections() throws {
    let words = try StructuredWordRanges("one  two\nend", isCancelled: { false })
    #expect(words.end(after: 6) == 16)
    #expect(words.start(before: 10) == 0)
    #expect(words.end(after: 16) == 24)
    #expect(words.start(before: 18) == 10)
}

@Test func wordMovementAcrossManyBlankLinesIsBounded() throws {
    let shortGap = 1024
    let longGap = 262_144
    let repetitions = 16
    let allowedRatio = 32
    func measure(_ gap: Int) throws -> Duration {
        let words = try StructuredWordRanges(
            "a" + String(repeating: "\n", count: gap) + "b", isCancelled: { false })
        let end = UInt64((gap + 2) * 2)
        return StallLimit.fastestOnCPU(of: 3) {
            for _ in 0..<repetitions {
                _ = words.end(after: 2)
                _ = words.start(before: end - 2)
            }
        }
    }
    let small = try measure(shortGap)
    let large = try measure(longGap)
    #expect(large <= small * allowedRatio)
}
