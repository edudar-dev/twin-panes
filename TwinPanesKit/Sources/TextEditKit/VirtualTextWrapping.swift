import AppKit
import CoreText

/// Cuts a bounded source row into width-dependent display rows off the main actor.
enum VirtualTextWrapping {
    static func rows(_ row: VirtualTextRow, width: CGFloat, font: NSFont) -> [VirtualTextRow] {
        let source = row.text as NSString
        guard source.length > 0, row.byteOffsets.count == source.length + 1 else { return [row] }
        let tabs = NSMutableParagraphStyle()
        tabs.tabStops = []
        tabs.defaultTabInterval = ShapedTextLine.tabInterval
        let typesetter = CTTypesetterCreateWithAttributedString(
            NSAttributedString(string: row.text, attributes: [.font: font, .paragraphStyle: tabs]))
        var remainingSpans = row.spans[...]
        var marked = IndexSet()
        row.highlights.forEach { marked.insert(integersIn: $0) }
        var result: [VirtualTextRow] = []
        let textEnd = row.contentUnitCount
        var start = 0
        while start < source.length {
            let lineBreak = CTTypesetterSuggestLineBreak(typesetter, start, width)
            let clusterBreak = CTTypesetterSuggestClusterBreak(typesetter, start, width)
            var boundary = min(source.length, start + max(1, min(lineBreak, clusterBreak)))
            if boundary < source.length {
                let cluster = source.rangeOfComposedCharacterSequence(at: boundary)
                if cluster.location < boundary {
                    boundary = cluster.location > start ? cluster.location : NSMaxRange(cluster)
                }
            }
            if boundary >= textEnd { boundary = source.length }
            let range = start..<boundary
            // IndexedText emits placeholder spans in source order.
            let spans = remainingSpans.prefix { $0.units.lowerBound < boundary }.compactMap {
                span -> VirtualTextSpan? in
                let part = span.units.clamped(to: range)
                guard !part.isEmpty else { return nil }
                return VirtualTextSpan(
                    units: (part.lowerBound - start)..<(part.upperBound - start), role: span.role)
            }
            remainingSpans = remainingSpans.drop { $0.units.upperBound <= boundary }
            let highlights = marked.rangeView(of: range).map {
                ($0.lowerBound - start)..<($0.upperBound - start)
            }
            result.append(
                VirtualTextRow(
                    id: VirtualTextRow.id(for: row.byteOffsets[start]..<row.byteOffsets[boundary]),
                    text: source.substring(with: NSRange(range)),
                    spans: spans, label: start == 0 ? row.label : .continuation,
                    highlights: highlights, byteOffsets: Array(row.byteOffsets[start...boundary])))
            start = boundary
        }
        return result
    }
}
