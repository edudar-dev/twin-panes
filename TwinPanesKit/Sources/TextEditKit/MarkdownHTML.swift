import Foundation
import TwinPanesCore
import cmark_gfm
import cmark_gfm_extensions

/// Pure CommonMark/GFM to hardened HTML renderer for Markdown preview (D78,
/// docs/spec/editors.md). Parses in a single `cmark-gfm` pass guarded by an iterative
/// 128-ancestor depth check, emits top-level blocks with stable IDs and `data-line`
/// and `data-end-line` attributes, strips raw HTML, and rewrites links and images for sandboxed `WKWebView`.
public enum MarkdownHTML {
    public static let maximumSyntaxDepth = 128
    public static let contentSecurityPolicy =
        "default-src 'none'; img-src tp-md:; style-src tp-md:; form-action 'none'"
    public static let baseURL = URL(string: "tp-md://doc/")!
    public static let stylesheetURL = URL(string: "tp-md://style/preview.css")!
    public static let deepNestingMessage =
        "Markdown nesting is too deep to preview — edit in Source mode."

    /// One top-level HTML block inside `<main id="tp-md-content">`.
    public struct Block: Equatable, Sendable {
        public let id: String
        public let startLine: Int
        public let html: String
    }

    /// The rendered blocks and metadata for a Markdown document.
    public struct DocumentResult: Equatable, Sendable {
        static let empty = DocumentResult(
            blocks: [], exceededNestingLimit: false, hasRelativeImages: false)
        public let blocks: [Block]
        public let exceededNestingLimit: Bool
        public let hasRelativeImages: Bool

        public var bodyHTML: String { blocks.map(\.html).joined(separator: "\n") }
    }

    /// Parses `source` and returns top-level HTML blocks plus relative-image metadata.
    public static func render(_ source: String) -> DocumentResult {
        let parserSource = source.replacingOccurrences(of: "\0", with: "\u{FFFD}")
        cmark_gfm_core_extensions_ensure_registered()
        let options = CMARK_OPT_SMART | CMARK_OPT_SOURCEPOS
        guard let parser = cmark_parser_new(options) else { return .empty }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "tasklist", "autolink"] {
            if let syntax = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, syntax)
            }
        }
        cmark_parser_feed(parser, parserSource, parserSource.utf8.count)
        guard let document = cmark_parser_finish(parser) else { return .empty }
        defer { cmark_node_free(document) }

        guard hasBoundedNesting(document) else {
            let notice =
                "<div id=\"tp-md-b0\" data-line=\"1\"><p class=\"tp-md-notice\">"
                + "\(escapeHTML(deepNestingMessage))</p></div>"
            return DocumentResult(
                blocks: [Block(id: "tp-md-b0", startLine: 1, html: notice)],
                exceededNestingLimit: true,
                hasRelativeImages: false)
        }

        var renderer = HTMLRenderer()
        return renderer.renderDocument(document)
    }

    /// Wraps `bodyHTML` in a complete HTML5 document with strict CSP and bundled stylesheet.
    public static func fullPageHTML(bodyHTML: String, theme: AppTheme = .system) -> String {
        let htmlOpen =
            theme == .system
            ? "<html>" : "<html data-tp-theme=\"\(escapeAttribute(theme.rawValue))\">"
        return """
            <!DOCTYPE html>
            \(htmlOpen)
            <head>
            <meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
            <link rel="stylesheet" href="\(stylesheetURL.absoluteString)">
            </head>
            <body>
            <main id="tp-md-content">
            \(bodyHTML)
            </main>
            </body>
            </html>
            """
    }

    /// Builds a GitHub-style heading slug for `#anchor` links.
    public static func githubHeadingSlug(_ rawText: String) -> String {
        var cleaned = ""
        cleaned.reserveCapacity(rawText.count)
        for scalar in rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .unicodeScalars
        {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                cleaned.unicodeScalars.append(scalar)
            } else if scalar == " " {
                cleaned.append("-")
            }
        }
        return cleaned
    }

    /// Formats a placeholder `<span class="tp-md-img-placeholder">` for an unavailable image.
    public static func imagePlaceholderHTML(alt: String, reason: String) -> String {
        let label = alt.isEmpty ? reason : "\(alt) (\(reason))"
        return
            "<span class=\"tp-md-img-placeholder\" data-reason=\"\(escapeAttribute(reason))\">"
            + "\(escapeHTML(label))</span>"
    }

    static func escapeHTML(_ text: String) -> String {
        var out = String()
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func escapeAttribute(_ text: String) -> String { escapeHTML(text) }

    private static func hasBoundedNesting(_ document: CMarkNode) -> Bool {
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

private typealias CMarkNode = UnsafeMutablePointer<cmark_node>

private struct HTMLRenderer {
    private var slugCounts: [String: Int] = [:]
    private var usedSlugs: Set<String> = []
    private var hasRelativeImages = false

    mutating func renderDocument(_ document: CMarkNode) -> MarkdownHTML.DocumentResult {
        var blocks: [MarkdownHTML.Block] = []
        var blockIndex = 0
        var node = cmark_node_first_child(document)
        while let current = node {
            defer { node = cmark_node_next(current) }
            if nodeType(current) == "html_block" { continue }
            var inner = ""
            appendBlock(current, into: &inner)
            guard !inner.isEmpty else { continue }
            let startLine = max(1, Int(cmark_node_get_start_line(current)))
            let endLine = max(startLine, Int(cmark_node_get_end_line(current)))
            let id = "tp-md-b\(blockIndex)"
            blockIndex += 1
            let wrapped =
                "<div id=\"\(id)\" data-line=\"\(startLine)\" data-end-line=\"\(endLine)\">"
                + "\(inner)</div>"
            blocks.append(MarkdownHTML.Block(id: id, startLine: startLine, html: wrapped))
        }
        return MarkdownHTML.DocumentResult(
            blocks: blocks, exceededNestingLimit: false, hasRelativeImages: hasRelativeImages)
    }

    private func nodeType(_ node: CMarkNode) -> String {
        cmark_node_get_type_string(node).map { String(cString: $0) } ?? ""
    }

    private mutating func appendBlock(
        _ node: CMarkNode, into out: inout String, tightParagraph: Bool = false,
        leadingInlineHTML: String = ""
    ) {
        switch nodeType(node) {
        case "html_block":
            return
        case "paragraph":
            if tightParagraph {
                out += leadingInlineHTML
                appendChildren(node, into: &out)
            } else {
                out += "<p>\(leadingInlineHTML)"
                appendChildren(node, into: &out)
                out += "</p>"
            }
        case "heading":
            let level = min(max(Int(cmark_node_get_heading_level(node)), 1), 6)
            let slug = uniqueHeadingSlug(for: node)
            let idAttr = slug.isEmpty ? "" : " id=\"\(MarkdownHTML.escapeAttribute(slug))\""
            out += "<h\(level)\(idAttr)>"
            appendChildren(node, into: &out)
            out += "</h\(level)>"
        case "code_block":
            let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
            let lang = sanitizeLanguage(info)
            let classAttr =
                lang.isEmpty ? "" : " class=\"language-\(MarkdownHTML.escapeAttribute(lang))\""
            let code = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
            out += "<pre><code\(classAttr)>\(MarkdownHTML.escapeHTML(code))</code></pre>"
        case "block_quote":
            out += "<blockquote>\n"
            appendChildren(node, into: &out)
            out += "</blockquote>"
        case "list":
            appendList(node, into: &out)
        case "thematic_break":
            out += "<hr>"
        case "table":
            appendTable(node, into: &out)
        default:
            appendChildren(node, into: &out)
        }
    }

    private mutating func appendList(_ node: CMarkNode, into out: inout String) {
        let isOrdered = cmark_node_get_list_type(node) == CMARK_ORDERED_LIST
        let isTight = cmark_node_get_list_tight(node) != 0
        let tag = isOrdered ? "ol" : "ul"
        var startAttr = ""
        if isOrdered {
            let start = Int(cmark_node_get_list_start(node))
            if start != 1 { startAttr = " start=\"\(start)\"" }
        }
        out += "<\(tag)\(startAttr)>\n"
        var item = cmark_node_first_child(node)
        while let current = item {
            defer { item = cmark_node_next(current) }
            appendListItem(current, isTight: isTight, into: &out)
        }
        out += "</\(tag)>"
    }

    private mutating func appendListItem(_ node: CMarkNode, isTight: Bool, into out: inout String) {
        let isTask = nodeType(node) == "tasklist"
        var pendingCheckbox = ""
        if isTask {
            let checked = cmark_gfm_extensions_get_tasklist_item_checked(node)
            let checkedAttr = checked ? " checked" : ""
            out += "<li class=\"tp-task-item\">"
            pendingCheckbox = "<input type=\"checkbox\" disabled\(checkedAttr)> "
        } else {
            out += "<li>"
        }
        var child = cmark_node_first_child(node)
        var isFirst = true
        while let current = child {
            defer {
                child = cmark_node_next(current)
                isFirst = false
            }
            if !isFirst { out += "\n" }
            let type = nodeType(current)
            let tightParagraph = isTight && type == "paragraph"
            var leadingInlineHTML = ""
            if isFirst && !pendingCheckbox.isEmpty {
                if !isTight && type == "paragraph" {
                    leadingInlineHTML = pendingCheckbox
                } else {
                    out += pendingCheckbox
                }
                pendingCheckbox = ""
            }
            appendBlock(
                current, into: &out, tightParagraph: tightParagraph,
                leadingInlineHTML: leadingInlineHTML)
        }
        if !pendingCheckbox.isEmpty { out += pendingCheckbox }
        out += "</li>\n"
    }

    private mutating func appendTable(_ table: CMarkNode, into out: inout String) {
        let columnCount = Int(cmark_gfm_extensions_get_table_columns(table))
        let alignments = cmark_gfm_extensions_get_table_alignments(table)
        func alignClass(at column: Int) -> String {
            guard let alignments, column < columnCount else { return "" }
            switch alignments[column] {
            case UInt8(ascii: "l"): return " class=\"tp-align-left\""
            case UInt8(ascii: "c"): return " class=\"tp-align-center\""
            case UInt8(ascii: "r"): return " class=\"tp-align-right\""
            default: return ""
            }
        }
        out += "<table>\n"
        var bodyOpen = false
        var row = cmark_node_first_child(table)
        while let currentRow = row {
            defer { row = cmark_node_next(currentRow) }
            let type = nodeType(currentRow)
            let isHeader = type == "table_header"
            if isHeader {
                out += "<thead>\n"
            } else if !bodyOpen {
                out += "<tbody>\n"
                bodyOpen = true
            }
            out += "<tr>"
            var cell = cmark_node_first_child(currentRow)
            var column = 0
            while let currentCell = cell {
                defer {
                    cell = cmark_node_next(currentCell)
                    column += 1
                }
                let cellTag = isHeader ? "th" : "td"
                out += "<\(cellTag)\(alignClass(at: column))>"
                appendChildren(currentCell, into: &out)
                out += "</\(cellTag)>"
            }
            out += "</tr>\n"
            if isHeader { out += "</thead>\n" }
        }
        if bodyOpen { out += "</tbody>\n" }
        out += "</table>"
    }

    private mutating func appendChildren(_ node: CMarkNode, into out: inout String) {
        var child = cmark_node_first_child(node)
        while let current = child {
            defer { child = cmark_node_next(current) }
            appendNode(current, into: &out)
        }
    }

    private mutating func appendNode(_ node: CMarkNode, into out: inout String) {
        switch nodeType(node) {
        case "text":
            if let literal = cmark_node_get_literal(node) {
                out += MarkdownHTML.escapeHTML(String(cString: literal))
            }
        case "softbreak": out += "\n"
        case "linebreak": out += "<br>"
        case "code":
            let code = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
            out += "<code>\(MarkdownHTML.escapeHTML(code))</code>"
        case "html_inline", "html_block": return
        case "emph": wrap("em", node, into: &out)
        case "strong": wrap("strong", node, into: &out)
        case "strikethrough": wrap("del", node, into: &out)
        case "link": appendLink(node, into: &out)
        case "image": appendImage(node, into: &out)
        default: appendBlock(node, into: &out)
        }
    }

    private mutating func wrap(_ tag: String, _ node: CMarkNode, into out: inout String) {
        out += "<\(tag)>"
        appendChildren(node, into: &out)
        out += "</\(tag)>"
    }

    private mutating func appendLink(_ node: CMarkNode, into out: inout String) {
        let raw = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
        switch MarkdownResourcePolicy.classifyLink(raw) {
        case .anchor(let fragment):
            out += "<a href=\"\(MarkdownHTML.escapeAttribute(fragment))\">"
        case .external(let urlString):
            let escaped = MarkdownHTML.escapeAttribute(urlString)
            out += "<a href=\"\(escaped)\" title=\"\(escaped)\">"
        case .relative(let target):
            let href = MarkdownResourcePolicy.relativeLinkURL(for: target)?.absoluteString ?? ""
            out += "<a href=\"\(MarkdownHTML.escapeAttribute(href))\">"
        case .unsupported:
            out += "<a class=\"tp-md-disabled-link\">"
        }
        appendChildren(node, into: &out)
        out += "</a>"
    }

    private mutating func appendImage(_ node: CMarkNode, into out: inout String) {
        let raw = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
        let alt = plainText(of: node)
        switch MarkdownResourcePolicy.classifyImage(raw) {
        case .local(let path):
            hasRelativeImages = true
            let src = MarkdownResourcePolicy.localImageURL(for: path)?.absoluteString ?? ""
            let titleAttr =
                cmark_node_get_title(node).map { String(cString: $0) }
                .flatMap { $0.isEmpty ? nil : " title=\"\(MarkdownHTML.escapeAttribute($0))\"" }
                ?? ""
            out +=
                "<img class=\"tp-md-local-img\" data-tp-md-local=\"1\" "
                + "src=\"\(MarkdownHTML.escapeAttribute(src))\" "
                + "alt=\"\(MarkdownHTML.escapeAttribute(alt))\"\(titleAttr)>"
        case .placeholder(let reason):
            out += MarkdownHTML.imagePlaceholderHTML(alt: alt, reason: reason)
        }
    }

    private mutating func uniqueHeadingSlug(for node: CMarkNode) -> String {
        let base = MarkdownHTML.githubHeadingSlug(plainText(of: node))
        guard !base.isEmpty else { return "" }
        var suffix = slugCounts[base, default: 0]
        var candidate = suffix == 0 ? base : "\(base)-\(suffix)"
        while usedSlugs.contains(candidate) || Self.isReservedInternalID(candidate) {
            suffix += 1
            candidate = "\(base)-\(suffix)"
        }
        slugCounts[base] = suffix + 1
        usedSlugs.insert(candidate)
        return candidate
    }

    private static func isReservedInternalID(_ id: String) -> Bool {
        if id == "tp-md-content" { return true }
        guard id.hasPrefix("tp-md-b") else { return false }
        let suffix = id.dropFirst("tp-md-b".count)
        return !suffix.isEmpty && suffix.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private func plainText(of node: CMarkNode) -> String {
        var out = ""
        collectPlainText(node, into: &out)
        return out
    }

    private func collectPlainText(_ node: CMarkNode, into out: inout String) {
        var child = cmark_node_first_child(node)
        while let current = child {
            defer { child = cmark_node_next(current) }
            switch nodeType(current) {
            case "text", "code":
                if let literal = cmark_node_get_literal(current) {
                    out += String(cString: literal)
                }
            case "softbreak":
                out += " "
            case "html_inline", "html_block":
                break
            default:
                collectPlainText(current, into: &out)
            }
        }
    }

    private func sanitizeLanguage(_ info: String) -> String {
        let token = info.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        return String(
            token.filter {
                $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "+")
            })
    }
}
