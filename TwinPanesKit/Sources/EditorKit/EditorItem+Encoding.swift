import TextEditKit
import TwinPanesCore

/// The encoding follows the bytes through undo and redo of a conversion (docs/plans/M9a.md,
/// D-h).
extension EditorItem {
    /// Records that a conversion made `to` out of `from`, which the text view read as
    /// `fromEncoding`, so that showing either version again reads it in its own encoding.
    /// Call in the turn the session edit was made, before the text catches up with it.
    func noteConversion(
        from: EditSnapshot, fromEncoding: EncodingDetection, to: EditSnapshot,
        toEncoding: EncodingDetection
    ) {
        guard !from.tree.isSameVersion(as: to.tree) else { return }
        for (snapshot, detection) in [(from, fromEncoding), (to, toEncoding)]
        where snapshot.length > 0 {
            recordedEncodings.record(snapshot.tree, as: detection, in: session.buffer)
        }
    }
}
