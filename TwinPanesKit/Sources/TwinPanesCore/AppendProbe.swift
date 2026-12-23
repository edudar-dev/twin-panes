import Foundation

/// The bytes at the start and at the end of one version of a file, kept to tell a later
/// version that only appended to it from one that rewrote it
/// (docs/spec/storage.md#following-a-file).
struct AppendProbe: Sendable {
    /// How many bytes at each end are compared.
    static let sampleByteCount: UInt64 = 4_096

    let identity: FileIdentity
    private let head: Data
    private let tail: Data

    /// Reads both samples; blocks on I/O.
    init(of source: ByteSource) throws {
        identity = source.identity
        head = try source.readSequential(Self.headRange(of: source.length))
        tail = try source.readSequential(Self.tailRange(of: source.length))
    }

    /// Whether `source` is the same file, longer, with the sampled bytes unchanged.
    func isAppendedTo(by source: ByteSource) throws -> Bool {
        guard source.identity.key == identity.key, source.length > identity.size else {
            return false
        }
        return try source.readSequential(Self.headRange(of: identity.size)) == head
            && source.readSequential(Self.tailRange(of: identity.size)) == tail
    }

    private static func headRange(of length: UInt64) -> Range<UInt64> {
        0..<min(length, sampleByteCount)
    }

    private static func tailRange(of length: UInt64) -> Range<UInt64> {
        length - min(length, sampleByteCount)..<length
    }
}
