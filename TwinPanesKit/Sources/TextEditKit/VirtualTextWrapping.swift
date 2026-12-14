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
        let attributed = NSAttributedString(
            string: row.text, attributes: [.font: font, .paragraphStyle: tabs])
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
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
            let bytes = Array(row.byteOffsets[start...boundary])
            let byteRange = row.byteOffsets[start]..<row.byteOffsets[boundary]
            let spans = row.spans.compactMap { span -> VirtualTextSpan? in
                let part = span.units.clamped(to: range)
                guard !part.isEmpty else { return nil }
                return VirtualTextSpan(
                    units: (part.lowerBound - start)..<(part.upperBound - start), role: span.role)
            }
            let highlights = row.highlights.compactMap { highlight -> Range<Int>? in
                let part = highlight.clamped(to: range)
                guard !part.isEmpty else { return nil }
                return (part.lowerBound - start)..<(part.upperBound - start)
            }
            result.append(
                VirtualTextRow(
                    id: VirtualTextRow.id(for: byteRange),
                    text: source.substring(with: NSRange(range)),
                    spans: spans, label: start == 0 ? row.label : .continuation,
                    highlights: highlights, byteOffsets: bytes))
            start = boundary
        }
        return result
    }
}

/// Breaks only the requested source window, away from the main actor.
final class VirtualTextRowWrapper: Sendable {
    // NSFont is immutable and is shared with the background shaper.
    nonisolated(unsafe) private let font: NSFont
    private let queue: DispatchQueue

    init(font: NSFont, queue: DispatchQueue?) {
        self.font = font
        self.queue =
            queue ?? DispatchQueue(label: "TwinPanes.VirtualTextWrapping", qos: .userInitiated)
    }

    func wrap(
        _ source: VirtualTextWindowRows, around byte: UInt64, before: Int, after: Int,
        width: CGFloat, completion: @escaping @MainActor @Sendable (VirtualTextWindowRows) -> Void
    ) {
        queue.async { [self] in
            var previous: [VirtualTextRow] = []
            var following: [VirtualTextRow] = []
            var found = false
            for row in source.rows {
                for fragment in VirtualTextWrapping.rows(row, width: width, font: font) {
                    guard let bytes = fragment.bytes else { continue }
                    if !found && bytes.upperBound <= byte && bytes.upperBound < source.window.end {
                        previous.append(fragment)
                        if previous.count > before { previous.removeFirst() }
                    } else {
                        found = true
                        following.append(fragment)
                        if following.count >= after { break }
                    }
                }
                if following.count >= after { break }
            }
            let rows = previous + following
            let window = VirtualTextRowWindow(
                rowStarts: rows.compactMap { $0.bytes?.lowerBound },
                end: rows.last?.bytes?.upperBound ?? source.window.end)
            let result = VirtualTextWindowRows(window: window, rows: rows)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }
}
