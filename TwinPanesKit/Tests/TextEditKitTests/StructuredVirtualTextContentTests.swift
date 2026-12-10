import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// The most UTF-16 units of one line a row holds: two bytes each in a segment.
private let unitsPerRow = LargeTextLimits.segmentByteCount / 2
private let bytesPerUnit: UInt64 = 2
private let queue = DispatchQueue(label: "StructuredVirtualTextContentTests")

private func token(_ units: Range<Int>, _ kind: SyntaxTokenKind) -> SyntaxToken {
    SyntaxToken(range: NSRange(units), kind: kind)
}

private func span(_ units: Range<Int>, _ kind: SyntaxTokenKind) -> VirtualTextSpan {
    VirtualTextSpan(units: units, role: .syntax(kind))
}

@MainActor
private func answer<Value: Sendable>(
    _ request: (@escaping @MainActor (Result<Value, any Error>) -> Void) -> Void
) async throws -> Value {
    try await withCheckedThrowingContinuation { done in
        request {
            MainActor.preconditionIsolated()
            done.resume(with: $0)
        }
    }
}

@Suite @MainActor struct StructuredVirtualTextContentTests {
    private func content(
        _ text: String, tokens: [SyntaxToken] = []
    ) throws -> StructuredVirtualTextContent {
        try StructuredVirtualTextContent(
            StructuredDocument(text: text, tokens: tokens), queue: queue)
    }

    private func allRows(
        of content: StructuredVirtualTextContent
    ) async throws -> [VirtualTextRow] {
        try await answer {
            content.rows(0..<content.extent.rowCount, pinned: nil, completion: $0)
        }
    }

    @Test func theWholeTextHasExactNumberedRowsFromTheStart() async throws {
        let text = "{\r\n  \"é\": 1\n}\n"
        let content = try content(text)
        #expect(content.extent.isComplete)
        #expect(content.extent.rowCount == 4)
        #expect(content.extent.lineCount == 4)
        #expect(content.extent.textBytes == 0..<UInt64(text.utf16.count) * bytesPerUnit)
        let rows = try await allRows(of: content)
        #expect(rows.map(\.text) == ["{\r\n", "  \"é\": 1\n", "}\n", ""])
        #expect(rows.map(\.label) == [.line(1), .line(2), .line(3), .line(4)])
    }

    @Test func anEmptyDocumentHasOneEmptyRow() async throws {
        let rows = try await allRows(of: try content(""))
        #expect(rows.map(\.text) == [""])
        #expect(rows.map(\.spans) == [[]])
    }

    @Test func tokensColorTheirRowsFromTheRowsOwnStart() async throws {
        // The emoji is two UTF-16 units, which the tokens' ranges count.
        let content = try content(
            "😀: 1\nkey: 2\n",
            tokens: [token(4..<5, .number), token(6..<9, .key), token(11..<12, .number)])
        let rows = try await allRows(of: content)
        #expect(
            rows.map(\.spans) == [
                [span(4..<5, .number)], [span(0..<3, .key), span(5..<6, .number)], [],
            ]
        )
    }

    @Test func aTokenOverSeveralRowsIsCutAtEach() async throws {
        let overflow = 10
        let text = String(repeating: "a", count: unitsPerRow + overflow) + "\nbb\n"
        let content = try content(text, tokens: [token(1..<text.utf16.count - 2, .comment)])
        let rows = try await allRows(of: content)
        #expect(rows.map(\.label) == [.line(1), .continuation, .line(2), .line(3)])
        #expect(
            rows.map(\.spans) == [
                [span(1..<unitsPerRow, .comment)], [span(0..<overflow + 1, .comment)],
                [span(0..<1, .comment)], [],
            ])
    }

    /// `StructuredDocument` promises no order, and Quick View lets a later token win.
    @Test func overlappingTokensKeepTheirOrderAndAnyPastTheTextAreCut() async throws {
        let content = try content(
            "abcdef\n",
            tokens: [
                token(2..<4, .key), token(0..<6, .string), token(1..<2, .number),
                token(5..<50, .tag), token(40..<50, .keyword),
            ])
        let rows = try await allRows(of: content)
        #expect(
            rows.first?.spans == [
                span(2..<4, .key), span(0..<6, .string), span(1..<2, .number),
                span(5..<7, .tag),
            ])
    }

    @Test func rowsCutAroundAByteAreColoredToo() async throws {
        let content = try content("one\ntwo\n", tokens: [token(4..<7, .keyword)])
        let around = try await answer {
            content.rows(around: 4 * bytesPerUnit, before: 0, after: 1, completion: $0)
        }
        #expect(around.rows.map(\.text) == ["two\n"])
        #expect(around.rows.map(\.spans) == [[span(0..<3, .keyword)]])
    }

    @Test func aByteIsLocatedAndCopiedByItsPlaceInTheText() async throws {
        let content = try content("\u{FEFF}one\ntwo\n")
        let position = try await answer { content.locate(6 * bytesPerUnit, completion: $0) }
        #expect(position == VirtualTextRowPosition(number: 1, start: 5 * bytesPerUnit))
        let copied = try await answer {
            content.copyText(of: 0..<7 * bytesPerUnit, completion: $0)
        }
        #expect(copied == "\u{FEFF}one\ntw")
    }
}
