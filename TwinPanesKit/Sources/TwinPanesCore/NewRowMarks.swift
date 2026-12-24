/// Which rows of a followed text are new, and how strongly each is still marked
/// (docs/spec/editors.md#following-a-file). Positions are offsets in the text, in whatever
/// unit its view counts in; times are seconds on a clock that only goes forward.
public struct NewRowMarks: Sendable {
    /// Rows arriving this long after the last ones start with a separator.
    public static let quietGap = 2.0
    /// From when a mark is first seen until it is gone.
    public static let fadeDuration = 3.0

    /// A stretch of new text, or the separator above it, and its strength from 0 to 1.
    public struct Mark: Equatable, Sendable {
        public let rows: Range<UInt64>
        public let strength: Double
    }

    /// Batches arriving this close together share a mark, to bound how many there are.
    private static let mergeInterval = 0.25
    private static let maxBatchCount = 64

    private struct Batch: Sendable {
        var rows: Range<UInt64>
        let arrivedAt: Double
        var seenAt: Double?
        var hasSeparator: Bool
        var separatorSeenAt: Double?
        var isUnseen: Bool { seenAt == nil }
    }

    /// In the order they arrived, which is also the order of their rows.
    private var batches: [Batch] = []
    private var lastArrival: Double?

    public init() {}

    /// Whether anything is still marked.
    public var isEmpty: Bool { batches.isEmpty }

    /// Whether any mark is on its way out, so that time alone changes what is shown.
    public func isFading(at now: Double) -> Bool {
        func isUnderWay(_ seenAt: Double?) -> Bool {
            seenAt != nil && !Self.isOver(seenAt, at: now)
        }
        return batches.contains {
            isUnderWay($0.seenAt) || $0.hasSeparator && isUnderWay($0.separatorSeenAt)
        }
    }

    /// New text at `rows`. `isAttended` says whether the window is active and key.
    public mutating func append(_ rows: Range<UInt64>, at now: Double, isAttended: Bool) {
        guard !rows.isEmpty else { return }
        let followsQuiet = lastArrival.map { now - $0 >= Self.quietGap } ?? true
        // Rows not seen on leaving the window start the separator, else the new ones do.
        var isFirstMissed =
            !isAttended && !batches.contains { $0.isUnseen && $0.hasSeparator }
        if isFirstMissed, let unseen = batches.firstIndex(where: \.isUnseen) {
            batches[unseen].hasSeparator = true
            isFirstMissed = false
        }
        let hasSeparator = followsQuiet || isFirstMissed
        lastArrival = now
        if !hasSeparator, let last = batches.last, last.rows.upperBound >= rows.lowerBound,
            last.isUnseen && !isAttended || now - last.arrivedAt < Self.mergeInterval
        {
            batches[batches.count - 1].rows =
                last.rows.lowerBound..<max(last.rows.upperBound, rows.upperBound)
            return
        }
        batches.append(Batch(rows: rows, arrivedAt: now, hasSeparator: hasSeparator))
        guard batches.count > Self.maxBatchCount else { return }
        // A seen batch goes first: merged with it, rows never seen would count as seen.
        if let seen = batches.firstIndex(where: { !$0.isUnseen }) {
            batches.remove(at: seen)
        } else {
            // The two oldest become one, under the older separator.
            let second = batches.remove(at: 1)
            batches[0].rows = batches[0].rows.lowerBound..<second.rows.upperBound
        }
    }

    /// The attended view shows `visible`: what it marks there starts to fade.
    public mutating func see(_ visible: Range<UInt64>, at now: Double) {
        for index in batches.indices {
            let rows = batches[index].rows
            if batches[index].isUnseen && rows.overlaps(visible) {
                batches[index].seenAt = now
            }
            if batches[index].hasSeparator && batches[index].separatorSeenAt == nil
                && visible.contains(rows.lowerBound)
            {
                batches[index].separatorSeenAt = now
            }
        }
    }

    /// Forgets marks that have faded out.
    public mutating func prune(at now: Double) {
        batches.removeAll { batch in
            Self.isOver(batch.seenAt, at: now)
                && (!batch.hasSeparator || Self.isOver(batch.separatorSeenAt, at: now))
        }
    }

    /// The text was replaced, not appended to.
    public mutating func reset() {
        batches = []
        lastArrival = nil
    }

    /// `count` units went from the start of the text, so what is left moved up.
    public mutating func dropFirst(_ count: UInt64) {
        batches = batches.compactMap { batch in
            guard batch.rows.upperBound > count else { return nil }
            var moved = batch
            // A separator goes with the row it was above.
            moved.hasSeparator = batch.hasSeparator && batch.rows.lowerBound >= count
            moved.rows =
                (max(batch.rows.lowerBound, count) - count)..<(batch.rows.upperBound - count)
            return moved
        }
    }

    public func tints(at now: Double, reducingMotion: Bool) -> [Mark] {
        batches.compactMap { batch in
            Self.mark(batch.rows, seenAt: batch.seenAt, at: now, reducingMotion: reducingMotion)
        }
    }

    /// The rows that have a separator above their first one.
    public func separators(at now: Double, reducingMotion: Bool) -> [Mark] {
        batches.compactMap { batch in
            guard batch.hasSeparator else { return nil }
            return Self.mark(
                batch.rows, seenAt: batch.separatorSeenAt, at: now,
                reducingMotion: reducingMotion)
        }
    }

    private static func isOver(_ seenAt: Double?, at now: Double) -> Bool {
        seenAt.map { now - $0 >= fadeDuration } ?? false
    }

    /// Nil once faded out.
    private static func mark(
        _ rows: Range<UInt64>, seenAt: Double?, at now: Double, reducingMotion: Bool
    ) -> Mark? {
        guard !isOver(seenAt, at: now) else { return nil }
        let faded = reducingMotion ? 0 : seenAt.map { max(0, now - $0) / fadeDuration } ?? 0
        return Mark(rows: rows, strength: 1 - faded)
    }
}
