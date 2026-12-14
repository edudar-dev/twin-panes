// TwinPanesCore: the UI-free engine (docs/spec/README.md#module-architecture-and-dependency-rules).

/// Build-time facts about the engine, shared by the app and tests.
public enum TwinPanesCore {
    /// Largest file the engine is tested against (docs/spec/README.md#system-constraints).
    /// Offsets are 64-bit, so this is a
    /// tested target, not a hard cap.
    public static let testedFileSizeLimit: UInt64 = 4 << 30
}
