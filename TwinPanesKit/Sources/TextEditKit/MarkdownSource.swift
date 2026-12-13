import Foundation
import Markdown
import TwinPanesCore

enum MarkdownSource {
    /// Sorted, disjoint spans in the UTF-16 coordinates of the supplied source.
    static func tokens(in source: String) -> [SyntaxToken] {
        // CMark expands NUL to the replacement character before counting UTF-8
        // columns. Both characters occupy one UTF-16 unit in the editor.
        let parserSource = source.replacingOccurrences(of: "\0", with: "\u{FFFD}")
        guard var highlighter = SourceWalker(parserSource) else { return [] }
        highlighter.visit(Document(parsing: parserSource))
        return highlighter.tokens()
    }
}

private struct SourceWalker: MarkupWalker {
    // Swift Markdown builds its AST recursively. Bound possible nesting before
    // handing source to the parser, including nesting formed across soft line breaks.
    private static let blockPrefixBudget = 128
    private static let inlineDelimiterBudget = 256
    private static let tabWidth = 4

    private let bytes: [UInt8]
    private var lineStarts = [0]
    private var spans: [(Range<Int>, SyntaxTokenKind)] = []

    init?(_ source: String) {
        bytes = Array(source.utf8)
        var prefix = 0
        var delimiters = 0
        var atBlockPrefix = true
        var lineIsBlank = true
        for (index, byte) in bytes.enumerated() {
            if byte == UInt8(ascii: "\r"), bytes.dropFirst(index + 1).first == UInt8(ascii: "\n") {
                continue
            }
            if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") {
                lineStarts.append(index + 1)
                if lineIsBlank { delimiters = 0 }
                lineIsBlank = true
                atBlockPrefix = true
                prefix = 0
                continue
            }
            if index == lineStarts.last, Self.startsIndependentListItem(bytes[index...]) {
                delimiters = 0
            }
            if !Self.isIndent(byte) { lineIsBlank = false }
            if atBlockPrefix {
                switch byte {
                case UInt8(ascii: "\t"): prefix += Self.tabWidth
                case UInt8(ascii: ">"): prefix += 2
                case UInt8(ascii: " "), UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*"),
                    UInt8(ascii: "."), UInt8(ascii: ")"),
                    UInt8(ascii: "0")...UInt8(ascii: "9"):
                    prefix += 1
                default: atBlockPrefix = false
                }
            }
            switch byte {
            case UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"), UInt8(ascii: "["):
                delimiters += 1
            default: break
            }
            guard prefix <= Self.blockPrefixBudget, delimiters <= Self.inlineDelimiterBudget
            else { return nil }
        }
    }

    // At the left margin, a nonempty marker that can interrupt a paragraph
    // starts a fresh inline context. Keep counting across lazy continuations.
    private static func startsIndependentListItem(_ line: ArraySlice<UInt8>) -> Bool {
        let markerLength: Int
        switch line.first {
        case UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*"): markerLength = 1
        case UInt8(ascii: "1"):
            let separator = line.dropFirst().first
            guard separator == UInt8(ascii: ".") || separator == UInt8(ascii: ")")
            else { return false }
            markerLength = 2
        default: return false
        }
        let tail = line.dropFirst(markerLength)
        guard let separator = tail.first, isIndent(separator),
            let content = tail.drop(while: isIndent).first
        else { return false }
        return content != UInt8(ascii: "\r") && content != UInt8(ascii: "\n")
    }

    private static func isIndent(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
    }

    mutating func defaultVisit(_ markup: any Markup) {
        guard let range = byteRange(of: markup) else {
            descendInto(markup)
            return
        }
        // Color a complete construct as one span. Containers with an independent
        // prefix still visit their children for inline syntax.
        switch markup {
        case is Heading: spans.append((range, .key))
        case is Emphasis, is Strong, is Strikethrough: spans.append((range, .keyword))
        case is CodeBlock, is InlineCode: spans.append((range, .string))
        case is Link, is Image: spans.append((range, .tag))
        case is InlineHTML, is HTMLBlock: spans.append((range, .comment))
        case is ThematicBreak: spans.append((range, .punctuation))
        case is BlockQuote:
            if bytes[range.lowerBound] == UInt8(ascii: ">") {
                spans.append((range.lowerBound..<(range.lowerBound + 1), .punctuation))
            }
            descendInto(markup)
        case let item as ListItem:
            if let marker = listMarker(in: range, checkbox: item.checkbox) {
                spans.append((marker, .punctuation))
            }
            descendInto(markup)
        default: descendInto(markup)
        }
    }

    private func byteRange(of markup: any Markup) -> Range<Int>? {
        guard let source = markup.range,
            let start = byteOffset(of: source.lowerBound),
            let end = byteOffset(of: source.upperBound), start < end
        else { return nil }
        return start..<end
    }

    private func byteOffset(of location: SourceLocation) -> Int? {
        let line = location.line - 1
        guard lineStarts.indices.contains(line), location.column > 0 else { return nil }
        let start = lineStarts[line]
        let end = line + 1 < lineStarts.count ? lineStarts[line + 1] : bytes.count
        let offset = start + location.column - 1
        guard offset <= end,
            offset == bytes.count
                || bytes[offset] & UTF8Bits.continuationMask != UTF8Bits.continuation
        else { return nil }
        return offset
    }

    /// CMark exposes a list item's checkbox state without a range for its marker.
    private func listMarker(in range: Range<Int>, checkbox: Checkbox?) -> Range<Int>? {
        let start = range.lowerBound
        var end = start + 1
        switch bytes[start] {
        case UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*"): break
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            while end < range.upperBound,
                (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[end])
            {
                end += 1
            }
            guard end < range.upperBound,
                bytes[end] == UInt8(ascii: ".") || bytes[end] == UInt8(ascii: ")")
            else { return nil }
            end += 1
        default: return nil
        }
        guard checkbox != nil else { return start..<end }
        var box = end
        while box < range.upperBound, Self.isIndent(bytes[box]) {
            box += 1
        }
        if box + 3 <= range.upperBound,
            bytes[box] == UInt8(ascii: "["), bytes[box + 2] == UInt8(ascii: "]"),
            [UInt8(ascii: " "), UInt8(ascii: "x"), UInt8(ascii: "X")].contains(bytes[box + 1])
        {
            end = box + 3
        }
        return start..<end
    }

    mutating func tokens() -> [SyntaxToken] {
        // The parser can give synthesized nodes overlapping ranges. Visit UTF-8
        // offsets in order so UTF-16 conversion walks each byte at most once.
        spans.sort {
            $0.0.lowerBound == $1.0.lowerBound
                ? $0.0.upperBound > $1.0.upperBound : $0.0.lowerBound < $1.0.lowerBound
        }
        var offset = 0
        var units = 0
        func advance(to end: Int) {
            while offset < end {
                let byte = bytes[offset]
                if byte & UTF8Bits.continuationMask != UTF8Bits.continuation {
                    units += byte >= UTF8Bits.fourByteStart ? 2 : 1
                }
                offset += 1
            }
        }
        var tokens: [SyntaxToken] = []
        tokens.reserveCapacity(spans.count)
        for (range, kind) in spans where range.lowerBound >= offset {
            advance(to: range.lowerBound)
            let start = units
            advance(to: range.upperBound)
            tokens.append(
                SyntaxToken(range: NSRange(location: start, length: units - start), kind: kind))
        }
        return tokens
    }
}

private enum UTF8Bits {
    static let continuationMask: UInt8 = 0xC0
    static let continuation: UInt8 = 0x80
    static let fourByteStart: UInt8 = 0xF0
}
