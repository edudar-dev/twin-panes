import Testing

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
