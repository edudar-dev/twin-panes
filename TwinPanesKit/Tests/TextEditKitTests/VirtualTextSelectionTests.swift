import Testing

@testable import TextEditKit

@Test func aSelectionIsCutToTheText() {
    let selection = VirtualTextSelection(anchor: 3, head: 90).clamped(to: 5..<50)

    #expect(selection == VirtualTextSelection(anchor: 5, head: 50))
}

@Test func aWordIsARunOfOneKindOfCharacter() {
    #expect(VirtualTextWords.range(around: 1, in: "foo_1 ::bar") == 0..<5)
    #expect(VirtualTextWords.range(around: 5, in: "foo_1 ::bar") == 5..<6)
    #expect(VirtualTextWords.range(around: 6, in: "foo_1 ::bar") == 6..<8)
}

@Test func aWordIsNotSplitInsideASurrogatePair() {
    #expect(VirtualTextWords.range(around: 3, in: "a 😀😀") == 2..<6)
}

@Test func theEndOfTextSelectsItsLastRun() {
    #expect(VirtualTextWords.range(around: 3, in: "ab ") == 2..<3)
    #expect(VirtualTextWords.range(around: 0, in: "") == 0..<0)
}

@Test func wordMotionSkipsSpacesThenOneRun() {
    #expect(VirtualTextWords.end(after: 0, in: "ab  cd") == 2)
    #expect(VirtualTextWords.end(after: 2, in: "ab  cd") == 6)
    #expect(VirtualTextWords.start(before: 6, in: "ab  cd") == 4)
    #expect(VirtualTextWords.start(before: 4, in: "ab  cd") == 0)
}
