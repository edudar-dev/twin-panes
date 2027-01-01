import Foundation

/// CRC-32C of one contiguous span, in file order.
public enum SelectionChecksum {
    public enum Failure: Error { case invalidRange, shortRead, cancelled }

    private static let chunkSize: UInt64 = 256 * 1024

    /// Reads on the caller's worker. Return false from progress to stop before the next read.
    public static func calculate(
        _ source: any ByteReading, range: Range<UInt64>,
        progress: (UInt64) -> Bool
    ) throws -> UInt32 {
        guard !range.isEmpty, range.upperBound <= source.length else {
            throw Failure.invalidRange
        }
        var offset = range.lowerBound
        var seed = UInt32.max
        guard progress(0) else { throw Failure.cancelled }
        while offset < range.upperBound {
            let end = offset + min(chunkSize, range.upperBound - offset)
            let bytes = try source.readSequential(offset..<end)
            guard bytes.count == end - offset else { throw Failure.shortRead }
            seed = JournalFormat.crc32c(bytes, seed: seed, finish: false)
            offset = end
            guard progress(offset - range.lowerBound) else { throw Failure.cancelled }
        }
        return JournalFormat.crc32c([], seed: seed)
    }
}
