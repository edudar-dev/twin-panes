/// The sizes past which the text mode isn't offered or isn't the default
/// (docs/spec/editors.md#editable-text-mode, docs/spec/README.md#system-constraints).
public enum TextModeLimits {
    /// The largest file the text mode opens (16 MiB): its decoded storage and layout cost
    /// about 6.5 times the file's size. Above it the file stays in Hex.
    public static let fileByteCount: UInt64 = 16 * 1024 * 1024

    /// The longest line a file may have and still open in Text by default (64 KiB). It is
    /// measured in bytes of the line's decoded text as UTF-8, which equals its UTF-16 unit
    /// count for ASCII, the case the spike measured (a 64 KiB line stalls 133 ms unwrapped);
    /// other scripts count up to 3 times more, so they err towards Hex.
    public static let lineByteCount = 64 * 1024
}
