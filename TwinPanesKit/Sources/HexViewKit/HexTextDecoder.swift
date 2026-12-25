import Foundation

/// Decodes byte slices into text-column cells and character byte spans for every
/// `HexViewOptions.TextEncoding` (D18, docs/spec/editors.md#hex-mode).
public enum HexTextDecoder {
    /// What a single byte cell in the text column displays.
    public enum CellKind: Equatable, Sendable {
        /// A valid printable Unicode scalar starting at this byte.
        case scalar(Unicode.Scalar)
        /// A valid non-printable or control scalar starting at this byte (drawn as `.`).
        case nonPrintable
        /// An invalid or truncated byte sequence starting at this byte (drawn as `U+FFFD`).
        case invalid
        /// A trailing continuation byte of a multi-byte sequence started at an earlier byte
        /// (drawn blank).
        case continuation
    }

    /// One decoded byte cell in a row, together with the full file byte range of the
    /// character or invalid unit it belongs to.
    public struct Cell: Equatable, Sendable {
        public let kind: CellKind
        /// File byte range of the decoded sequence (length 1...4) this byte belongs to.
        public let byteRange: Range<UInt64>

        public init(kind: CellKind, byteRange: Range<UInt64>) {
            self.kind = kind
            self.byteRange = byteRange
        }
    }

    /// Bounded chunk size for `decodeText` so copying up to 16 MiB never materializes a
    /// full-file `[Cell]` array. Even-aligned for UTF-16.
    private static let decodeTextChunkBytes: UInt64 = 16 * 1024

    /// Whether `scalar` is drawn as its own glyph rather than a `.` control placeholder.
    public static func isPrintable(_ scalar: Unicode.Scalar) -> Bool {
        HexViewOptions.TextEncoding.isPrintable(scalar)
    }

    /// Maps an EBCDIC CP037 (IBM-037) byte to its Unicode scalar (`U+0000...U+00FF`).
    public static func ebcdicCP037Scalar(for byte: UInt8) -> Unicode.Scalar {
        HexEBCDICCP037.scalar(for: byte)
    }

    /// Maps a Unicode scalar to its EBCDIC CP037 (IBM-037) byte, or `nil` if unrepresentable.
    public static func ebcdicCP037Byte(for scalar: Unicode.Scalar) -> UInt8? {
        HexEBCDICCP037.byte(for: scalar)
    }

    /// Decodes `rowRange` using `bytes` covering `windowStart..<(windowStart + UInt64(bytes.count))`.
    /// For multi-byte encodings, callers supply up to `encoding.boundaryContextBytes` before
    /// and after `rowRange` so sequences crossing row or page boundaries decode accurately.
    public static func decodeRow(
        bytes: Data, windowStart: UInt64, rowRange: Range<UInt64>,
        encoding: HexViewOptions.TextEncoding
    ) -> [Cell] {
        let windowEnd = windowStart + UInt64(bytes.count)
        let clampedStart = max(rowRange.lowerBound, windowStart)
        let clampedEnd = min(rowRange.upperBound, windowEnd)
        guard clampedStart < clampedEnd else { return [] }
        let clampedRange = clampedStart..<clampedEnd
        switch encoding {
        case .ascii, .latin1, .ebcdicCP037:
            return decodeSingleByteRow(
                bytes: bytes, windowStart: windowStart, rowRange: clampedRange, encoding: encoding)
        case .utf8:
            return decodeUTF8Row(
                bytes: bytes, windowStart: windowStart, windowEnd: windowEnd,
                rowRange: clampedRange)
        case .utf16LittleEndian:
            return decodeUTF16Row(
                bytes: bytes, windowStart: windowStart, windowEnd: windowEnd,
                rowRange: clampedRange, littleEndian: true)
        case .utf16BigEndian:
            return decodeUTF16Row(
                bytes: bytes, windowStart: windowStart, windowEnd: windowEnd,
                rowRange: clampedRange, littleEndian: false)
        }
    }

    /// Returns the file byte range of the character or invalid unit containing `offset`.
    public static func characterRange(
        containing offset: UInt64, in bytes: Data, windowStart: UInt64,
        encoding: HexViewOptions.TextEncoding
    ) -> Range<UInt64> {
        decodeRow(
            bytes: bytes, windowStart: windowStart, rowRange: offset..<(offset + 1),
            encoding: encoding
        ).first?.byteRange ?? offset..<(offset + 1)
    }

    /// Decodes `bytes` into text for clipboard copy: printable scalars as themselves,
    /// non-printable valid scalars as `.`, and invalid/truncated sequences as `U+FFFD`.
    public static func decodeText(
        _ bytes: Data, encoding: HexViewOptions.TextEncoding
    ) -> String {
        guard !bytes.isEmpty else { return "" }
        let total = UInt64(bytes.count)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(bytes.count)
        var offset: UInt64 = 0
        while offset < total {
            let end = min(total, offset + decodeTextChunkBytes)
            for cell in decodeRow(
                bytes: bytes, windowStart: 0, rowRange: offset..<end, encoding: encoding)
            {
                switch cell.kind {
                case .scalar(let scalar): out.append(scalar)
                case .nonPrintable: out.append(".")
                case .invalid: out.append("\u{FFFD}")
                case .continuation: break
                }
            }
            offset = end
        }
        return String(out)
    }

    // MARK: - Single-byte encodings

    private static func decodeSingleByteRow(
        bytes: Data, windowStart: UInt64, rowRange: Range<UInt64>,
        encoding: HexViewOptions.TextEncoding
    ) -> [Cell] {
        rowRange.map { offset in
            let b = byte(at: offset, in: bytes, windowStart: windowStart)
            let scalar: Unicode.Scalar?
            switch encoding {
            case .ascii: scalar = (0x20...0x7E).contains(b) ? Unicode.Scalar(b) : nil
            case .latin1: scalar = (0x20...0x7E).contains(b) || b >= 0xA0 ? Unicode.Scalar(b) : nil
            case .ebcdicCP037:
                let mapped = ebcdicCP037Scalar(for: b)
                scalar = isPrintable(mapped) ? mapped : nil
            case .utf8, .utf16LittleEndian, .utf16BigEndian: scalar = nil
            }
            return Cell(
                kind: scalar.map(CellKind.scalar) ?? .nonPrintable,
                byteRange: offset..<(offset + 1))
        }
    }

    // MARK: - UTF-8

    private static func decodeUTF8Row(
        bytes: Data, windowStart: UInt64, windowEnd: UInt64, rowRange: Range<UInt64>
    ) -> [Cell] {
        var cells: [Cell] = []
        cells.reserveCapacity(Int(rowRange.count))
        var cursor = rowRange.lowerBound

        // Check whether a valid UTF-8 sequence starting up to 3 bytes before `rowRange`
        // crosses into `rowRange`.
        if (byte(at: cursor, in: bytes, windowStart: windowStart) & 0xC0) == 0x80 {
            let lookbackLimit = cursor >= 3 ? max(windowStart, cursor - 3) : windowStart
            var lead = cursor
            while lead > lookbackLimit {
                lead -= 1
                if let (_, length) = decodeUTF8Sequence(
                    at: lead, in: bytes, windowStart: windowStart, windowEnd: windowEnd),
                    lead + UInt64(length) > cursor
                {
                    let span = lead..<(lead + UInt64(length))
                    let stop = min(rowRange.upperBound, span.upperBound)
                    while cursor < stop {
                        cells.append(Cell(kind: .continuation, byteRange: span))
                        cursor += 1
                    }
                    break
                }
            }
        }

        while cursor < rowRange.upperBound {
            if let (scalar, length) = decodeUTF8Sequence(
                at: cursor, in: bytes, windowStart: windowStart, windowEnd: windowEnd)
            {
                let span = cursor..<(cursor + UInt64(length))
                let head: CellKind = isPrintable(scalar) ? .scalar(scalar) : .nonPrintable
                cells.append(Cell(kind: head, byteRange: span))
                for offset in (cursor + 1)..<min(rowRange.upperBound, span.upperBound) {
                    _ = offset
                    cells.append(Cell(kind: .continuation, byteRange: span))
                }
                cursor = span.upperBound
            } else {
                cells.append(Cell(kind: .invalid, byteRange: cursor..<(cursor + 1)))
                cursor += 1
            }
        }
        return cells
    }

    private static func decodeUTF8Sequence(
        at offset: UInt64, in bytes: Data, windowStart: UInt64, windowEnd: UInt64
    ) -> (Unicode.Scalar, Int)? {
        let b0 = byte(at: offset, in: bytes, windowStart: windowStart)
        if b0 < 0x80 { return (Unicode.Scalar(b0), 1) }
        if (0xC2...0xDF).contains(b0), offset + 1 < windowEnd {
            let b1 = byte(at: offset + 1, in: bytes, windowStart: windowStart)
            guard (b1 & 0xC0) == 0x80 else { return nil }
            return Unicode.Scalar((UInt32(b0 & 0x1F) << 6) | UInt32(b1 & 0x3F)).map { ($0, 2) }
        }
        if (0xE0...0xEF).contains(b0), offset + 2 < windowEnd {
            let b1 = byte(at: offset + 1, in: bytes, windowStart: windowStart)
            let b2 = byte(at: offset + 2, in: bytes, windowStart: windowStart)
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80 else { return nil }
            let cp = (UInt32(b0 & 0x0F) << 12) | (UInt32(b1 & 0x3F) << 6) | UInt32(b2 & 0x3F)
            guard cp >= 0x800, !(0xD800...0xDFFF).contains(cp) else { return nil }
            return Unicode.Scalar(cp).map { ($0, 3) }
        }
        if (0xF0...0xF4).contains(b0), offset + 3 < windowEnd {
            let b1 = byte(at: offset + 1, in: bytes, windowStart: windowStart)
            let b2 = byte(at: offset + 2, in: bytes, windowStart: windowStart)
            let b3 = byte(at: offset + 3, in: bytes, windowStart: windowStart)
            guard (b1 & 0xC0) == 0x80, (b2 & 0xC0) == 0x80, (b3 & 0xC0) == 0x80 else { return nil }
            let cp =
                (UInt32(b0 & 0x07) << 18) | (UInt32(b1 & 0x3F) << 12) | (UInt32(b2 & 0x3F) << 6)
                | UInt32(b3 & 0x3F)
            guard cp >= 0x10000, cp <= 0x10FFFF else { return nil }
            return Unicode.Scalar(cp).map { ($0, 4) }
        }
        return nil
    }

    // MARK: - UTF-16

    private static func decodeUTF16Row(
        bytes: Data, windowStart: UInt64, windowEnd: UInt64, rowRange: Range<UInt64>,
        littleEndian: Bool
    ) -> [Cell] {
        var cells: [Cell] = []
        cells.reserveCapacity(Int(rowRange.count))

        func emitSpan(_ span: Range<UInt64>, head: CellKind) {
            for offset in span where rowRange.contains(offset) {
                let kind: CellKind = offset == span.lowerBound ? head : .continuation
                cells.append(Cell(kind: kind, byteRange: span))
            }
        }

        // UTF-16 code units align on even file offsets.
        var unitOffset = rowRange.lowerBound & ~1
        if unitOffset < windowStart {
            cells.append(Cell(kind: .invalid, byteRange: windowStart..<(windowStart + 1)))
            unitOffset += 2
        }

        // Check whether a surrogate pair started 2 bytes before `unitOffset`.
        if unitOffset >= 2, windowStart <= unitOffset - 2, unitOffset + 1 < windowEnd {
            let prev = readUInt16(
                at: unitOffset - 2, in: bytes, windowStart: windowStart, littleEndian: littleEndian)
            let curr = readUInt16(
                at: unitOffset, in: bytes, windowStart: windowStart, littleEndian: littleEndian)
            if (0xD800...0xDBFF).contains(prev), (0xDC00...0xDFFF).contains(curr) {
                emitSpan((unitOffset - 2)..<(unitOffset + 2), head: .continuation)
                unitOffset += 2
            }
        }

        while unitOffset < rowRange.upperBound {
            guard unitOffset + 1 < windowEnd else {
                emitSpan(unitOffset..<(unitOffset + 1), head: .invalid)
                break
            }
            let unit = readUInt16(
                at: unitOffset, in: bytes, windowStart: windowStart, littleEndian: littleEndian)
            if (0xD800...0xDBFF).contains(unit), unitOffset + 3 < windowEnd {
                let low = readUInt16(
                    at: unitOffset + 2, in: bytes, windowStart: windowStart,
                    littleEndian: littleEndian)
                if (0xDC00...0xDFFF).contains(low),
                    let scalar = Unicode.Scalar(
                        0x10000 + ((UInt32(unit) - 0xD800) << 10) + (UInt32(low) - 0xDC00))
                {
                    let head: CellKind = isPrintable(scalar) ? .scalar(scalar) : .nonPrintable
                    emitSpan(unitOffset..<(unitOffset + 4), head: head)
                    unitOffset += 4
                    continue
                }
            }
            if !(0xD800...0xDFFF).contains(unit), let scalar = Unicode.Scalar(unit) {
                let head: CellKind = isPrintable(scalar) ? .scalar(scalar) : .nonPrintable
                emitSpan(unitOffset..<(unitOffset + 2), head: head)
            } else {
                emitSpan(unitOffset..<(unitOffset + 2), head: .invalid)
            }
            unitOffset += 2
        }
        return cells
    }

    private static func byte(at offset: UInt64, in bytes: Data, windowStart: UInt64) -> UInt8 {
        bytes[bytes.startIndex + Int(offset - windowStart)]
    }

    private static func readUInt16(
        at offset: UInt64, in bytes: Data, windowStart: UInt64, littleEndian: Bool
    ) -> UInt16 {
        let b0 = UInt16(byte(at: offset, in: bytes, windowStart: windowStart))
        let b1 = UInt16(byte(at: offset + 1, in: bytes, windowStart: windowStart))
        return littleEndian ? (b0 | (b1 << 8)) : ((b0 << 8) | b1)
    }
}
