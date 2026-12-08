import AppKit
import Synchronization

/// Fills a `ShapedLineCache` on one serial background queue (`docs/plans/M9b.md`, D-f).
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

    /// Shapes those of `rows` that aren't cached, in order. A later call supersedes what is
    /// left of an earlier one, so each names every row still wanted. `completion` runs on
    /// the queue, for a superseded call too.
    func shape(_ rows: [VirtualTextRow], completion: @escaping @Sendable () -> Void) {
        let request = latestRequest.withLock { latest in
            latest += 1
            return latest
        }
        queue.async { [self] in
            for row in rows {
                guard latestRequest.withLock({ $0 }) == request else { break }
                guard cache.line(for: row.id) == nil else { continue }
                autoreleasepool {
                    cache.insert(ShapedTextLine(row, font: font), for: row.id)
                }
            }
            completion()
        }
    }
}
