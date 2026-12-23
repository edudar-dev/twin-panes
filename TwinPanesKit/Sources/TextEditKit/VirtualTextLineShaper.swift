import AppKit
import Synchronization

/// Fills a `ShapedLineCache` on one serial background queue (D77, docs/spec/editors.md#read-only-large-text-viewer).
final class VirtualTextLineShaper: Sendable {
    /// Fonts are immutable and safe to use from any thread, though not declared so.
    nonisolated(unsafe) private let font: NSFont
    private let cache: ShapedLineCache
    private let queue: DispatchQueue
    private let latestRequest = Mutex<UInt64>(0)

    init(
        font: NSFont, cache: ShapedLineCache,
        queue: DispatchQueue = DispatchQueue(
            label: "TwinPanes.VirtualTextLineShaper", qos: .userInitiated)
    ) {
        self.font = font
        self.cache = cache
        self.queue = queue
    }

    /// Shapes those of `rows` that aren't cached, in order, and measures the highlights of
    /// those that are, where they changed. A later call supersedes what is left of an
    /// earlier one, so each names every row still wanted. `completion` runs on the queue,
    /// for a superseded call too.
    func shape(_ rows: [VirtualTextRow], completion: @escaping @Sendable () -> Void) {
        let request = latestRequest.withLock { latest in
            latest += 1
            return latest
        }
        queue.async { [self] in
            for row in rows {
                guard latestRequest.withLock({ $0 }) == request else { break }
                let cached = cache.line(for: row.id).flatMap {
                    $0.sourceText == row.text ? $0 : nil
                }
                guard cached?.highlightedUnits != row.highlights else { continue }
                autoreleasepool {
                    var line = cached ?? ShapedTextLine(row, font: font)
                    if cached != nil { line.highlight(row) }
                    cache.insert(line, for: row.id)
                }
            }
            completion()
        }
    }

    /// Breaks a bounded window around the byte before the display rows are shaped.
    func wrap(
        _ source: VirtualTextWindowRows, around byte: UInt64, before: Int, after: Int,
        width: CGFloat, completion: @escaping @MainActor @Sendable (VirtualTextWindowRows) -> Void
    ) {
        queue.async { [self] in
            let end = source.window.end
            var rows: [VirtualTextRow] = []
            var following = 0
            segments: for row in source.rows {
                for fragment in VirtualTextWrapping.rows(row, width: width, font: font) {
                    guard let bytes = fragment.bytes else { continue }
                    rows.append(fragment)
                    if following == 0 && bytes.upperBound <= byte && bytes.upperBound < end {
                        if rows.count > before { rows.removeFirst() }
                    } else {
                        following += 1
                        if following >= after { break segments }
                    }
                }
            }
            let window = VirtualTextRowWindow(
                rowStarts: rows.compactMap { $0.bytes?.lowerBound },
                end: rows.last?.bytes?.upperBound ?? end)
            let result = VirtualTextWindowRows(window: window, rows: rows)
            DispatchQueue.main.async { completion(result) }
        }
    }
}
