import AppKit
import Testing

@testable import TextEditKit

@Suite struct WrappedTextIndexTests {
    private let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    @Test func wrapsAtTheAvailableWidthWithoutChangingText() throws {
        let text = "one two three four five"
        let narrow = try WrappedTextIndex(text: text, font: font, width: 35)
        let wide = try WrappedTextIndex(text: text, font: font, width: 500)
        #expect(narrow.starts.count > 1)
        #expect(wide.starts == [0])
        #expect(narrow.starts.first == 0)
        #expect(narrow.starts == narrow.starts.sorted())
    }

    @Test func retainsLineBreaksAndNeverSplitsACharacter() throws {
        let text = "😀e\u{301}😀e\u{301}\nlast\n"
        let index = try WrappedTextIndex(text: text, font: font, width: 12)
        let source = text as NSString
        #expect(index.starts.last == source.length)
        for start in index.starts where start < source.length {
            #expect(source.rangeOfComposedCharacterSequence(at: start).location == start)
        }
        #expect(index.starts.contains((text as NSString).range(of: "last").location))
    }
}

extension WrappedTextIndexTests {
    @Test func measurementChunksDoNotAddBreaksInsideShortLines() throws {
        let text = String(repeating: "123456789\n", count: 210)
        let index = try WrappedTextIndex(text: text, font: font, width: 500)
        #expect(index.starts == Array(stride(from: 0, through: text.utf16.count, by: 10)))
    }

    @Test func carriageReturnLineFeedIsOneBreak() throws {
        let text = "a\r\nb\r\nc"
        let index = try WrappedTextIndex(text: text, font: font, width: 500)
        #expect(index.starts == [0, 3, 6])
    }

    @Test func carriageReturnLineFeedAcrossAChunkIsOneBreak() throws {
        let prefix = String(repeating: "123456789\n", count: 204) + "1234567"
        let text = prefix + "\r\nend"
        let index = try WrappedTextIndex(text: text, font: font, width: 500)
        #expect(!index.starts.contains(prefix.utf16.count + 1))
        #expect(index.starts.contains(prefix.utf16.count + 2))
    }

    @Test func trailingWhitespaceFitsTheViewport() throws {
        let text = "ab" + String(repeating: " ", count: 100) + "\nnext"
        let width: CGFloat = 120
        let index = try WrappedTextIndex(text: text, font: font, width: width)
        let source = text as NSString
        let ends = Array(index.starts.dropFirst()) + [source.length]
        for (start, end) in zip(index.starts, ends) {
            let value = source.substring(with: NSRange(location: start, length: end - start))
            let row = VirtualTextRow(id: 0, text: value, spans: [], label: .pending)
            #expect(ShapedTextLine(row, font: font).width <= width)
        }
    }

    @Test func cancelledReflowStopsBeforeIndexing() {
        #expect(throws: CancellationError.self) {
            try WrappedTextIndex(text: "text", font: font, width: 30, isCancelled: { true })
        }
    }

    @Test func aLongCombiningSequenceStillHasBoundedRows() throws {
        let text = "x" + String(repeating: "\u{301}", count: 40_000)
        let index = try WrappedTextIndex(text: text, font: font, width: 30)
        let ends = Array(index.starts.dropFirst()) + [(text as NSString).length]
        #expect(zip(index.starts, ends).allSatisfy { $1 - $0 <= 2048 })
    }
}
