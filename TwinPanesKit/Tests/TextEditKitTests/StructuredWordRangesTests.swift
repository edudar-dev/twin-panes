import Testing

@testable import TextEditKit

@Test func sourceWordRangesKeepUnicodeAndLineBreaksSeparate() throws {
    let words = try StructuredWordRanges("héllo_world 😀\r\nnext", isCancelled: { false })
    #expect(words.range(at: 4) == 0..<22)
    #expect(words.range(at: 24) == 24..<28)
    #expect(words.range(at: 28) == 28..<32)
    #expect(words.range(at: 32) == 32..<40)
}
