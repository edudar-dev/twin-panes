import Foundation

private let lineFeed: UInt16 = 0x0A
private let carriageReturn: UInt16 = 0x0D

/// A kind of line ending (`docs/plans/M9a.md`, D-j).
public enum LineEnding: String, CaseIterable, Sendable {
    case lf, crlf, cr
}

/// How many line endings of each kind a text has (D-j).
public struct LineEndingCounts: Equatable, Sendable {
    public var lf = 0
    public var crlf = 0
    public var cr = 0

    public init(lf: Int = 0, crlf: Int = 0, cr: Int = 0) {
        self.lf = lf
        self.crlf = crlf
        self.cr = cr
    }

    /// The file's line ending: the most common kind, LF in a text with none. A tie goes to
    /// the kind listed first in `LineEnding`.
    public var dominant: LineEnding {
        // `max(by:)` keeps the first of equal elements, so all zeros gives LF.
        [(LineEnding.lf, lf), (.crlf, crlf), (.cr, cr)].max { $0.1 < $1.1 }?.0 ?? .lf
    }

    /// Whether the text has more than one kind (shown as Mixed).
    public var isMixed: Bool { [lf, crlf, cr].filter { $0 > 0 }.count > 1 }
}

/// Counts the line endings of encoded text fed in chunks (D-j). It works in code units, so
/// a byte that looks like LF inside a UTF-16 unit doesn't count, and a CRLF split across
/// two chunks counts once, as CRLF.
public struct LineEndingCounter: Sendable {
    /// Expects the chunks in order from the first byte of the text, after any byte order mark.
    public init(encoding: TextEncoding) {
        units = CodeUnitStream(encoding)
    }

    private var units: CodeUnitStream
    private var counted = LineEndingCounts()
    private var endsWithCarriageReturn = false

    /// The counts so far. A carriage return that ends the input counts as CR until a later
    /// chunk starts with LF.
    public var counts: LineEndingCounts {
        var counts = counted
        if endsWithCarriageReturn { counts.cr += 1 }
        return counts
    }

    public mutating func add(_ chunk: Data) {
        let layout = units.layout
        units.wholeUnits(of: chunk).withUnsafeBytes { bytes in
            for offset in stride(from: 0, to: bytes.count, by: layout.size) {
                let unit = layout.unit(at: offset, in: bytes)
                let followsCarriageReturn = endsWithCarriageReturn
                endsWithCarriageReturn = unit == carriageReturn
                if unit == lineFeed {
                    if followsCarriageReturn { counted.crlf += 1 } else { counted.lf += 1 }
                } else if followsCarriageReturn {
                    counted.cr += 1
                }
            }
        }
    }
}

/// How an encoding lays out a code unit in bytes: one byte, or two in its byte order.
private struct CodeUnitLayout: Sendable {
    let size: Int
    private let isBigEndian: Bool

    init(_ encoding: TextEncoding) {
        size = encoding == .utf16LittleEndian || encoding == .utf16BigEndian ? 2 : 1
        isBigEndian = encoding == .utf16BigEndian
    }

    func unit(at offset: Int, in bytes: UnsafeRawBufferPointer) -> UInt16 {
        guard size == 2 else { return UInt16(bytes[offset]) }
        let first = UInt16(bytes[offset])
        let second = UInt16(bytes[offset + 1])
        return isBigEndian ? first << 8 | second : second << 8 | first
    }
}

/// Cuts chunks at code unit boundaries, carrying a UTF-16 unit split across two chunks.
private struct CodeUnitStream: Sendable {
    let layout: CodeUnitLayout
    private var remainder = Data()

    init(_ encoding: TextEncoding) { layout = CodeUnitLayout(encoding) }

    /// The carried bytes and `chunk`'s whole units; the bytes after them are carried.
    mutating func wholeUnits(of chunk: Data) -> Data {
        guard layout.size > 1 else { return chunk }
        let joined = remainder + chunk
        let wholeEnd = joined.startIndex + joined.count - joined.count % layout.size
        remainder = Data(joined[wholeEnd...])
        return Data(joined[..<wholeEnd])
    }
}
