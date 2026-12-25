import Testing

@testable import TextEditKit

@Suite struct TailContinuationTests {
    @Test func anAppendedTextStartsWhereTheOldEnded() {
        let continued = TailContinuation(of: "a\nb\n", in: "a\nb\nc\n", maySlide: false)
        #expect(continued?.dropped == 0 && continued?.appended == 4..<6)
    }

    @Test func aSlidTailDropsFromTheStart() {
        let continued = TailContinuation(of: "a\nb\nc\n", in: "b\nc\nd\n", maySlide: true)
        #expect(continued?.dropped == 2 && continued?.appended == 4..<6)
    }

    @Test func theLongestOverlapWinsAmongRepeatedLines() {
        let continued = TailContinuation(of: "x\nx\nx\n", in: "x\nx\nx\nx\n", maySlide: true)
        #expect(continued?.dropped == 0 && continued?.appended == 6..<8)
    }

    @Test func aReplacedTextContinuesNothing() {
        #expect(TailContinuation(of: "a\nb\n", in: "c\n", maySlide: true) == nil)
        #expect(TailContinuation(of: "a\nb\n", in: "b\nc\n", maySlide: false) == nil)
        #expect(TailContinuation(of: "", in: "c\n", maySlide: false)?.appended == 0..<2)
    }
}
