import TwinPanesCore

/// The encodings of the versions of a file that a conversion made or replaced, which the
/// text must read them in whenever the session shows them again (docs/plans/M9a.md, D-h).
/// A version is a tree identified by `PieceTree.isSameVersion`, valid for the buffer it
/// was made in only: a reload from disk replaces the buffer.
struct RecordedEncodings {
    private struct Version {
        let tree: PieceTree
        let detection: EncodingDetection
    }

    private var buffer: EditBuffer?
    private var versions: [Version] = []

    var count: Int { versions.count }

    /// Remembers that `tree`, a version of `buffer`, reads as `detection`. Records of
    /// another buffer are dropped, a record of the same tree replaced.
    mutating func record(
        _ tree: PieceTree, as detection: EncodingDetection, in buffer: EditBuffer
    ) {
        if self.buffer !== buffer { versions.removeAll() }
        self.buffer = buffer
        versions.removeAll { $0.tree.isSameVersion(as: tree) }
        versions.append(Version(tree: tree, detection: detection))
    }

    mutating func remove(_ tree: PieceTree, in buffer: EditBuffer) {
        guard self.buffer === buffer else { return }
        versions.removeAll { $0.tree.isSameVersion(as: tree) }
    }

    /// How `tree` reads, if it was recorded for `buffer`.
    func detection(of tree: PieceTree, in buffer: EditBuffer) -> EncodingDetection? {
        guard self.buffer === buffer else { return nil }
        return versions.first { $0.tree.isSameVersion(as: tree) }?.detection
    }

    /// Drops the versions `isReachable` says no history can show again.
    mutating func removeUnreachable(in buffer: EditBuffer, where isReachable: (PieceTree) -> Bool) {
        guard self.buffer === buffer else {
            versions.removeAll()
            return
        }
        versions.removeAll { !isReachable($0.tree) }
    }
}
