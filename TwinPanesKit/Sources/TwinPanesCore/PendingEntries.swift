import Foundation

/// Entries waiting for the next merge into a folder's listing, in the order they
/// arrived: the lister's batches and the entries a live update read again (D-f).
///
/// A live update supersedes every copy of its names that arrived before it, since
/// those may be stale or gone. `supersede(_:)` only notes where that happened, so its
/// cost is the number of names, not the number of waiting entries: while a big
/// folder's merge runs off the main actor, tens of thousands of entries can wait and
/// FSEvents can deliver hundreds of updates. `resolved()` drops the superseded copies
/// in one pass, off the main actor with the merge.
public struct PendingEntries: Sendable {
    private var entries: [DirectoryEntry] = []
    /// For each superseded name, how many entries had arrived when it last was.
    private var supersededBefore: [String: Int] = [:]

    public init(_ entries: [DirectoryEntry] = []) { self.entries = entries }

    /// No entries are waiting; superseded names alone are not entries.
    public var isEmpty: Bool { entries.isEmpty }

    /// How many entries arrived, superseded ones included.
    public var count: Int { entries.count }

    public mutating func append(_ newEntries: [DirectoryEntry]) { entries += newEntries }

    /// Supersedes every copy of `names` that has arrived so far; copies appended later
    /// stay. Costs O(`names.count`).
    public mutating func supersede(_ names: Set<String>) {
        for name in names { supersededBefore[name] = entries.count }
    }

    /// The entries in arrival order without the superseded copies. Costs O(`count`), so
    /// a big batch's is worked out off the main actor.
    public func resolved() -> [DirectoryEntry] {
        guard !supersededBefore.isEmpty else { return entries }
        return entries.indices.compactMap { index in
            let entry = entries[index]
            guard let cut = supersededBefore[entry.name] else { return entry }
            return index >= cut ? entry : nil
        }
    }
}
