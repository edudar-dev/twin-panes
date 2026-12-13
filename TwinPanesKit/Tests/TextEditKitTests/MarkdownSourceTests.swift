import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

struct MarkdownSourceTests {
    @Test func rangesAddressTheOriginalUTF16Source() {
        let source =
            "# Notes 🐬\r\n\r\nRésumé 🐬 e\u{301} **bold** and `code`\r\n"
            + "\r[link](https://example.com)\r"
        expectTokens(
            in: source,
            [
                ("# Notes 🐬", .key), ("**bold**", .keyword), ("`code`", .string),
                ("[link](https://example.com)", .tag),
            ])
    }

    @Test func onlyActualMarkdownSyntaxIsColored() {
        let source =
            "Plain \\*asterisks*\n\n> Quoted *emphasis*\n\n"
            + "12. [x] An item\n\n~~~\n# Not a heading\n~~~"
        expectTokens(
            in: source,
            [
                (">", .punctuation), ("*emphasis*", .keyword), ("12. [x]", .punctuation),
                ("~~~\n# Not a heading\n~~~", .string),
            ])
    }

    @Test func tabsAndLiteralTaskMarkersKeepTheirSourcePositions() {
        let source = ">\tNested *emphasis*\n\n- [x]ray\n"
        expectTokens(
            in: source,
            [
                (">", .punctuation), ("*emphasis*", .keyword), ("-", .punctuation),
            ])
    }

    @Test func parserReplacementOfNULKeepsOriginalUTF16Offsets() {
        let source = "A 🐬 \0 **bold** and `code`.\n"
        expectTokens(in: source, [("**bold**", .keyword), ("`code`", .string)])
    }

    @Test(arguments: ["-", "+", "*", "1.", "1)"])
    func flatListItemsHaveIndependentInlineBudgets(marker: String) {
        let itemCount = 80
        let source = "# Heading\n\n" + String(repeating: "\(marker) **Task**\n", count: itemCount)
        let tokens = MarkdownSource.tokens(in: source)
        #expect(tokens.first?.kind == .key)
        #expect(tokens.count(where: { $0.kind == .keyword }) == itemCount)
    }

    @Test func unusuallyDeepQuoteSyntaxFallsBackToUncoloredSource() {
        let deepQuoteCount = 257
        let source = String(repeating: "> ", count: deepQuoteCount) + "*content*\n"
        #expect(MarkdownSource.tokens(in: source).isEmpty)
    }

    private func expectTokens(in source: String, _ expected: [(String, SyntaxTokenKind)]) {
        let text = source as NSString
        let tokens = MarkdownSource.tokens(in: source)
        #expect(tokens.count == expected.count)
        for (token, (literal, kind)) in zip(tokens, expected) {
            #expect(token.range == text.range(of: literal))
            #expect(token.kind == kind)
        }
    }
}
