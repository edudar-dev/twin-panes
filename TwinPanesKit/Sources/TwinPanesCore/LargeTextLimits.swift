/// The large-text viewer's sizes (docs/plans/M9b.md, D-c and D-d, set from the step 0
/// spike's measurements).
public enum LargeTextLimits {
    /// The most bytes of one line a visual row holds (4 KiB), which bounds the memory of
    /// a shaped row; a longer line continues on further rows.
    public static let segmentByteCount = 4 * 1024

    /// The distance between the line index's checkpoints (64 KiB): what a lookup scans at
    /// most, traded against the table's size.
    public static let checkpointByteSpacing = 64 * 1024
}
