/// The sizes past which the text mode isn't offered (D-a in
/// `docs/plans/M9a.md`, set from the spike's measurements).
public enum TextModeLimits {
    /// The largest file the text mode opens (16 MiB): its decoded storage and layout cost
    /// about 6.5 times the file's size. Above it the file stays in Hex.
    public static let fileByteCount: UInt64 = 16 * 1024 * 1024
}
