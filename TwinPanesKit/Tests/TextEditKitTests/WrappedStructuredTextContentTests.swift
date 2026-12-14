import AppKit
import Testing
import TwinPanesCore

@testable import TextEditKit

@Suite @MainActor struct WrappedStructuredTextContentTests {
    @Test func rowsPreserveTextColorsAndCopyAcrossWraps() async throws {
        let text = "one 😀 two three\nend"
        let token = SyntaxToken(range: NSRange(location: 4, length: 6), kind: .string)
        let document = StructuredDocument(text: text, tokens: [token])
        let index = try WrappedTextIndex(
            text: text, font: .monospacedSystemFont(ofSize: 12, weight: .regular), width: 35)
        let content = WrappedStructuredTextContent(
            document, index: index, queue: DispatchQueue(label: "wrapped-test"))
        let rows: [VirtualTextRow] = try await withCheckedThrowingContinuation { done in
            content.rows(0..<content.extent.rowCount, pinned: nil) { done.resume(with: $0) }
        }
        #expect(rows.count > 1)
        #expect(rows.map(\.text).joined() == text)
        #expect(rows.contains { !$0.spans.isEmpty })
        let copied: String = try await withCheckedThrowingContinuation { done in
            content.copyText(of: content.extent.textBytes) { done.resume(with: $0) }
        }
        #expect(copied == text)
    }
}

extension WrappedStructuredTextContentTests {
    @Test func locatingAndPinningUseSourceOffsets() async throws {
        let text = "one two three four"
        let index = try WrappedTextIndex(
            text: text, font: .monospacedSystemFont(ofSize: 12, weight: .regular), width: 35)
        let content = WrappedStructuredTextContent(
            StructuredDocument(text: text), index: index,
            queue: DispatchQueue(label: "wrapped-locate"))
        let secondStart = UInt64(index.starts[1] * 2)
        let position: VirtualTextRowPosition? = try await withCheckedThrowingContinuation { done in
            content.locate(secondStart) { done.resume(with: $0) }
        }
        #expect(position == VirtualTextRowPosition(number: 1, start: secondStart))
        let rows: [VirtualTextRow] = try await withCheckedThrowingContinuation { done in
            content.rows(1..<2, pinned: position) { done.resume(with: $0) }
        }
        #expect(rows.first?.bytes?.lowerBound == secondStart)
    }
}
