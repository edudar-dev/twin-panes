import Darwin
import Foundation

/// Measures the longest line of encoded text without decoding it, to route a file between
/// the editable text view and the large-text viewer (D75,
/// docs/spec/editors.md#read-only-large-text-viewer).
public enum TextLineScanner {
    public static let defaultChunkByteCount = 1 << 20

    /// The code units of the longest line after the byte order mark: bytes in UTF-8 and the
    /// single-byte encodings, two-byte units in UTF-16 (an odd last byte counts as one).
    /// Lines end at LF, CR or CR LF, which don't count.
    ///
    /// Against `TextModeLimits.lineByteCount`: for valid UTF-8 this is the line's UTF-8
    /// length, and in every encoding it is at least the line's UTF-16 length once decoded.
    ///
    /// Reads `source` in chunks of about `chunkByteCount`, so memory doesn't grow with the
    /// file; time does. Blocks on I/O: call it off the main actor. Throws what `source`
    /// throws, and `ByteSourceError.truncated` if it delivers less than its length.
    public static func longestLineUnitCount(
        of source: some ByteReading, as detection: EncodingDetection,
        chunkByteCount: Int = defaultChunkByteCount
    ) throws -> Int {
        let layout = CodeUnitLayout(detection.encoding)
        // Whole units, so that no chunk boundary splits one.
        let chunkLength = UInt64(max(1, chunkByteCount / layout.size) * layout.size)
        var lines = LineLengths(layout)
        var position = min(UInt64(detection.byteOrderMarkLength), source.length)
        while position < source.length {
            let end = min(source.length, position + chunkLength)
            let chunk = try source.readSequential(position..<end)
            guard UInt64(chunk.count) == end - position else {
                throw ByteSourceError.truncated(
                    expected: source.length, available: position + UInt64(chunk.count))
            }
            chunk.withUnsafeBytes { lines.add($0) }
            position = end
        }
        return lines.longestUnitCount
    }
}

/// The longest line of text fed in chunks of whole code units. A CR LF is two endings with
/// an empty line between them, which never is the longest, so no state spans the two.
private struct LineLengths {
    private let unitSize: Int
    private let lineFeed: LineEndingUnit
    private let carriageReturn: LineEndingUnit
    private var openLineByteCount = 0
    private var longestEndedByteCount = 0

    init(_ layout: CodeUnitLayout) {
        unitSize = layout.size
        lineFeed = LineEndingUnit(.lf, layout)
        carriageReturn = LineEndingUnit(.cr, layout)
    }

    var longestUnitCount: Int {
        // Rounded up for UTF-16's odd last byte, which decodes to one placeholder.
        (max(longestEndedByteCount, openLineByteCount) + unitSize - 1) / unitSize
    }

    mutating func add(_ chunk: UnsafeRawBufferPointer) {
        var lineStart = 0
        var nextLineFeed = lineFeed.offset(in: chunk, from: 0)
        var nextReturn = carriageReturn.offset(in: chunk, from: 0)
        while true {
            let lineEnd = min(nextLineFeed, nextReturn)
            guard lineEnd < chunk.count else { break }
            let byteCount = openLineByteCount + lineEnd - lineStart
            if byteCount > longestEndedByteCount { longestEndedByteCount = byteCount }
            openLineByteCount = 0
            lineStart = lineEnd + unitSize
            if lineEnd == nextLineFeed {
                nextLineFeed = lineFeed.offset(in: chunk, from: lineStart)
            } else {
                nextReturn = carriageReturn.offset(in: chunk, from: lineStart)
            }
        }
        openLineByteCount += chunk.count - lineStart
    }
}

/// LF or CR as one code unit of an encoding, found with `memchr`: a loop over the units is
/// several times slower in Debug builds (D76).
private struct LineEndingUnit {
    private let bytes: [UInt8]
    private let searchedByte: Int32
    private let searchedByteIndex: Int

    init(_ ending: LineEnding, _ layout: CodeUnitLayout) {
        bytes = [UInt8](ending.bytes(in: layout))
        // The unit's other byte in UTF-16 is zero, too common to search for.
        searchedByteIndex = bytes.firstIndex { $0 != 0 } ?? 0
        searchedByte = Int32(bytes[searchedByteIndex])
    }

    /// Where the next such unit at or after `start` begins, or `chunk.count` if none does.
    /// `chunk` starts at a unit boundary, which hits must keep to.
    func offset(in chunk: UnsafeRawBufferPointer, from start: Int) -> Int {
        guard let base = chunk.baseAddress else { return chunk.count }
        var from = start
        while from < chunk.count,
            let found = memchr(base + from, searchedByte, chunk.count - from)
        {
            let hit = base.distance(to: UnsafeRawPointer(found))
            let unitStart = hit - searchedByteIndex
            if unitStart % bytes.count == 0, unitStart + bytes.count <= chunk.count,
                memcmp(base + unitStart, bytes, bytes.count) == 0
            {
                return unitStart
            }
            from = hit + 1
        }
        return chunk.count
    }
}
