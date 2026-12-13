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

    @Test(arguments: ["-", "+", "*", ".", ")"])
    func flatListsRemainColored(marker: String) {
        let itemCount = 80
        let list = (1...itemCount).map { item in
            let prefix = marker == "." || marker == ")" ? "\(item)\(marker)" : marker
            return "\(prefix) **Task**\n"
        }.joined()
        let tokens = MarkdownSource.tokens(in: "# Heading\n\n" + list)
        #expect(tokens.first?.kind == .key)
        #expect(tokens.count(where: { $0.kind == .keyword }) == itemCount)
    }

    @Test func delimiterRichFencedCodeRemainsColored() {
        let lineCount = 80
        let code =
            "```\n"
            + String(repeating: "let my_long_test_variable_name = 0\n", count: lineCount) + "```"
        expectTokens(in: "# Heading\n\n" + code, [("# Heading", .key), (code, .string)])
    }

    @Test func unusuallyDeepQuoteSyntaxFallsBackToUncoloredSource() {
        let deepQuoteCount = 257
        let source = String(repeating: "> ", count: deepQuoteCount) + "*content*\n"
        #expect(MarkdownSource.tokens(in: source).isEmpty)
    }

    @Test func deepInlineNestingAcrossSoftBreaksFallsBackToUncoloredSource() {
        let shallowDepth = 4
        let deepDepth = 257
        func nestedEmphasis(depth: Int) -> String {
            String(repeating: "*open\n", count: depth)
                + "middle" + String(repeating: "\nclose*", count: depth)
        }
        #expect(
            MarkdownSource.tokens(in: nestedEmphasis(depth: shallowDepth)).first?.kind == .keyword)
        #expect(MarkdownSource.tokens(in: nestedEmphasis(depth: deepDepth)).isEmpty)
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
