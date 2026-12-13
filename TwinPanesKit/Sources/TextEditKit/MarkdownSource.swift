import Foundation
import Markdown
import TwinPanesCore
import cmark_gfm
import cmark_gfm_extensions

enum MarkdownSource {
    private static let maximumSyntaxDepth = 128

    /// Sorted, disjoint spans in the UTF-16 coordinates of the supplied source.
    static func tokens(in source: String) -> [SyntaxToken] {
        // CMark replaces NUL before counting UTF-8 columns, preserving UTF-16 offsets.
        let parserSource = source.replacingOccurrences(of: "\0", with: "\u{FFFD}")
        guard hasBoundedNesting(parserSource) else { return [] }
        var highlighter = SourceWalker(parserSource)
        highlighter.visit(Document(parsing: parserSource))
        return highlighter.tokens()
    }

    private static func hasBoundedNesting(_ source: String) -> Bool {
        // Match Swift Markdown's GFM grammar and walk it iteratively before its
        // recursive conversion. Both packages are pinned in Package.swift.
        cmark_gfm_core_extensions_ensure_registered()
        let options = CMARK_OPT_TABLE_SPANS | CMARK_OPT_SMART | CMARK_OPT_SOURCEPOS
        guard let parser = cmark_parser_new(options) else { return false }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "tasklist"] {
            guard let syntax = cmark_find_syntax_extension(name),
                cmark_parser_attach_syntax_extension(parser, syntax) != 0
            else { return false }
        }
        cmark_parser_feed(parser, source, source.utf8.count)
        guard let document = cmark_parser_finish(parser) else { return false }
        defer { cmark_node_free(document) }
        guard let iterator = cmark_iter_new(document) else { return false }
        defer { cmark_iter_free(iterator) }

        var ancestorCount = 0
        while case let event = cmark_iter_next(iterator), event != CMARK_EVENT_DONE {
            let hasChildren = cmark_node_first_child(cmark_iter_get_node(iterator)) != nil
            if event == CMARK_EVENT_ENTER {
                guard ancestorCount < maximumSyntaxDepth else { return false }
                if hasChildren { ancestorCount += 1 }
            } else if hasChildren {
                ancestorCount -= 1
            }
        }
        return true
    }
}

private struct SourceWalker: MarkupWalker {
    private let bytes: [UInt8]
    private var lineStarts = [0]
    private var spans: [(Range<Int>, SyntaxTokenKind)] = []

    init(_ source: String) {
        bytes = Array(source.utf8)
        let lf = UInt8(ascii: "\n")
        let cr = UInt8(ascii: "\r")
        for (index, byte) in bytes.enumerated()
        where byte == lf || (byte == cr && bytes.dropFirst(index + 1).first != lf) {
            lineStarts.append(index + 1)
        }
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
        while box < range.upperBound,
            bytes[box] == UInt8(ascii: " ") || bytes[box] == UInt8(ascii: "\t")
        {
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
