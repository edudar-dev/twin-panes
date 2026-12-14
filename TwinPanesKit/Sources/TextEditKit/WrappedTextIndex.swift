import AppKit
import CoreText

/// Visual row boundaries in a structured preview, measured off the main actor.
struct WrappedTextIndex: Sendable {
    let starts: [Int]
    let words: StructuredWordRanges
    private static let maxChunkUnits = 2048

    /// Measures rows without changing the source text; offsets are UTF-16 units.
    init(
        text: String, font: NSFont, width: CGFloat,
        isCancelled: () -> Bool = { false }
    ) throws {
        let source = text as NSString
        let tabs = NSMutableParagraphStyle()
        tabs.tabStops = []
        tabs.defaultTabInterval = ShapedTextLine.tabInterval
        var offsets = [0]
        var start = 0
        while start < source.length {
            if isCancelled() { throw CancellationError() }
            let proposedEnd = min(source.length, start + Self.maxChunkUnits)
            var end = proposedEnd
            if end < source.length {
                if source.character(at: end - 1) == 13 && source.character(at: end) == 10 {
                    end -= 1
                }
                let character = source.rangeOfComposedCharacterSequence(at: end)
                if character.location < end {
                    if character.location > start {
                        end = character.location
                    } else if (0xDC00...0xDFFF).contains(source.character(at: end)) {
                        end -= 1
                    }
                }
            }
            let chunk = source.substring(with: NSRange(location: start, length: end - start))
            let attributed = NSAttributedString(
                string: chunk, attributes: [.font: font, .paragraphStyle: tabs])
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            var offset = 0
            while offset < end - start {
                if isCancelled() { throw CancellationError() }
                let available = max(width, 1)
                let lineBreak = CTTypesetterSuggestLineBreak(typesetter, offset, available)
                let clusterBreak = CTTypesetterSuggestClusterBreak(typesetter, offset, available)
                let suggested = min(lineBreak, clusterBreak)
                var next = min(end, start + offset + max(1, suggested))
                if next < source.length {
                    let character = source.rangeOfComposedCharacterSequence(at: next)
                    if character.location < next {
                        next =
                            character.location > start + offset
                            ? character.location : min(end, NSMaxRange(character))
                    }
                }
                if next < source.length && source.character(at: next - 1) == 13
                    && source.character(at: next) == 10
                {
                    next += 1
                }
                let lastUnit = source.character(at: end - 1)
                let endsLine = lastUnit == 10 || lastUnit == 13
                if next == end && end < source.length && offset > 0 && !endsLine { break }
                offset = next - start
                if next < source.length { offsets.append(next) }
            }
            start += offset
        }
        if source.length > 0 {
            let last = source.character(at: source.length - 1)
            if last == 10 || last == 13 { offsets.append(source.length) }
        }
        starts = offsets
        words = try StructuredWordRanges(text, isCancelled: isCancelled)
    }
}
