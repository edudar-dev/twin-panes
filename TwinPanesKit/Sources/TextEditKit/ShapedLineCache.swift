import Synchronization

/// Shaped lines by row id, least recently used out first, under a byte budget
/// (D77, docs/spec/editors.md#read-only-large-text-viewer). Lock-protected and synchronous, so `draw(_:)` reads it
/// without waiting for shaping.
///
/// Nothing is invalidated: content whose rows change takes a new cache, so that a late
/// result of the old one has nowhere to show up.
final class ShapedLineCache: Sendable {
    static let defaultByteBudget = 32 * 1024 * 1024

    private let state: Mutex<RecencyList>

    init(byteBudget: Int = defaultByteBudget) {
        state = Mutex(RecencyList(byteBudget: byteBudget))
    }

    /// The line, marked as used.
    func line(for rowID: UInt64) -> ShapedTextLine? {
        state.withLock { lines in
            guard let line = lines.remove(rowID) else { return nil }
            lines.append(line, for: rowID)
            return line
        }
    }

    func insert(_ line: ShapedTextLine, for rowID: UInt64) {
        state.withLock { lines in
            _ = lines.remove(rowID)
            lines.append(line, for: rowID)
            lines.trim()
        }
    }

    /// Names the rows in view and in the prefetch margin, replacing those named before.
    /// They are never evicted: the cache grows past its budget to hold them.
    func protect(_ rowIDs: Set<UInt64>) {
        state.withLock { lines in
            lines.protected = rowIDs
            lines.trim()
        }
    }
}

/// Lines linked from least to most recently used by row id. The budget holds thousands of
/// short rows, too many to search for the oldest while `draw(_:)` waits for the lock.
private struct RecencyList {
    private struct Entry {
        let line: ShapedTextLine
        var older: UInt64?
        var newer: UInt64?
    }

    let byteBudget: Int
    var protected: Set<UInt64> = []
    private var entries: [UInt64: Entry] = [:]
    private var oldest: UInt64?
    private var newest: UInt64?
    private var byteCount = 0

    init(byteBudget: Int) {
        self.byteBudget = byteBudget
    }

    mutating func append(_ line: ShapedTextLine, for rowID: UInt64) {
        entries[rowID] = Entry(line: line, older: newest)
        if let newest { entries[newest]?.newer = rowID } else { oldest = rowID }
        newest = rowID
        byteCount += line.byteCost
    }

    mutating func remove(_ rowID: UInt64) -> ShapedTextLine? {
        guard let entry = entries.removeValue(forKey: rowID) else { return nil }
        if let older = entry.older {
            entries[older]?.newer = entry.newer
        } else {
            oldest = entry.newer
        }
        if let newer = entry.newer {
            entries[newer]?.older = entry.older
        } else {
            newest = entry.older
        }
        byteCount -= entry.line.byteCost
        return entry.line
    }

    /// Evicts unprotected lines, oldest first, until the rest fit the budget.
    mutating func trim() {
        var candidate = oldest
        while byteCount > byteBudget, let rowID = candidate {
            candidate = entries[rowID]?.newer
            if !protected.contains(rowID) { _ = remove(rowID) }
        }
    }
}
