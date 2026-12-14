import Foundation
import Testing

@testable import TwinPanesCore

/// Whether a stretch of text holds a placeholder (D70, docs/spec/editors.md#editable-text-mode).
struct TextByteMapPlaceholderRangeTests {
    /// "ab", an invalid byte, "cd": the placeholder is unit 2.
    func map() -> TextByteMap {
        let decoded = TextDecoder.decode(Data([0x61, 0x62, 0xFF, 0x63, 0x64]), as: .utf8)
        return TextByteMap(decoded, encoding: .utf8)
    }

    @Test func aRangeOverThePlaceholderHoldsIt() {
        #expect(map().containsPlaceholder(in: 1..<4))
        #expect(map().containsPlaceholder(in: 2..<3))
    }

    @Test func aRangeBesideThePlaceholderDoesNot() {
        #expect(!map().containsPlaceholder(in: 0..<2))
        #expect(!map().containsPlaceholder(in: 3..<5))
    }

    @Test func anEmptyRangeHoldsNone() {
        #expect(!map().containsPlaceholder(in: 2..<2))
    }
}
