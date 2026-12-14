/// The large-text viewer's sizes (D75, D76,
/// docs/spec/editors.md#read-only-large-text-viewer).
public enum LargeTextLimits {
    /// The most bytes of one line a visual row holds (4 KiB), which bounds the memory of
    /// a shaped row; a longer line continues on further rows.
    public static let segmentByteCount = 4 * 1024

    /// The distance between the line index's checkpoints (64 KiB): what a lookup scans at
    /// most, traded against the table's size.
    public static let checkpointByteSpacing = 64 * 1024
}
