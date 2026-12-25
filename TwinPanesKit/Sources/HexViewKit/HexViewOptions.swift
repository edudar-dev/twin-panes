import Foundation

/// User-selectable display settings of a hex view (D18, docs/spec/editors.md#hex-mode).
public struct HexViewOptions: Equatable, Sendable {
    public enum OffsetBase: String, CaseIterable, Sendable {
        case hex
        case decimal
        case both
    }

    public enum BytesPerRow: Equatable, Sendable {
        case fixed(Int)
        /// As many bytes as fit the view's width, in multiples of 8.
        case autoFit
    }

    /// The order the hex column draws the bytes of a group in. It never changes the file,
    /// offsets, selection, copy or the text column.
    public enum ByteOrder: String, CaseIterable, Sendable {
        /// File order, so a group reads as a big-endian number.
        case bigEndian
        /// Each group reversed, so it reads as a little-endian number.
        case littleEndian
    }

    /// How the text column draws and encodes bytes (D18, docs/spec/editors.md#hex-mode).
    public enum TextEncoding: String, CaseIterable, Sendable {
        case ascii
        case latin1
        case utf8
        case utf16LittleEndian
        case utf16BigEndian
        case ebcdicCP037

        /// Human-readable name for menus and status messages.
        public var displayName: String {
            switch self {
            case .ascii: "ASCII"
            case .latin1: "Latin-1"
            case .utf8: "UTF-8"
            case .utf16LittleEndian: "UTF-16 LE"
            case .utf16BigEndian: "UTF-16 BE"
            case .ebcdicCP037: "EBCDIC (CP037)"
            }
        }

        /// Bytes of lookbehind and lookahead needed on each side of a row to decode
        /// multi-byte sequences crossing row or page boundaries.
        public var boundaryContextBytes: Int {
            switch self {
            case .ascii, .latin1, .ebcdicCP037: 0
            case .utf8: 3
            case .utf16LittleEndian, .utf16BigEndian: 2
            }
        }

        /// Whether each byte decodes independently as one character cell.
        public var isSingleByte: Bool { boundaryContextBytes == 0 }

        /// Whether `scalar` is drawn as its own glyph rather than a `.` control placeholder.
        public static func isPrintable(_ scalar: Unicode.Scalar) -> Bool {
            (0x20...0x7E).contains(scalar.value) || scalar.value >= 0xA0
        }

        /// The character drawn for `byte` in single-byte encodings, or `nil` for a
        /// placeholder dot (always `nil` for multi-byte encodings; use `HexTextDecoder`).
        public func character(for byte: UInt8) -> Character? {
            switch self {
            case .ascii:
                return (0x20...0x7E).contains(byte) ? Character(UnicodeScalar(byte)) : nil
            case .latin1:
                return (0x20...0x7E).contains(byte) || byte >= 0xA0
                    ? Character(UnicodeScalar(byte)) : nil
            case .ebcdicCP037:
                let scalar = HexEBCDICCP037.scalar(for: byte)
                return Self.isPrintable(scalar) ? Character(scalar) : nil
            case .utf8, .utf16LittleEndian, .utf16BigEndian:
                return nil
            }
        }

        /// The single byte that typing `character` writes, or nil if this encoding can't
        /// represent it in one byte.
        public func byte(for character: Character) -> UInt8? {
            guard let bytes = encodedBytes(for: character), bytes.count == 1 else { return nil }
            return bytes[bytes.startIndex]
        }

        /// The bytes that typing or pasting `character` writes in this encoding, or nil if
        /// this encoding can't hold it or it is non-printable.
        public func encodedBytes(for character: Character) -> Data? {
            switch self {
            case .ascii, .latin1:
                guard character.unicodeScalars.count == 1,
                    let value = character.unicodeScalars.first?.value, value < 0x100
                else { return nil }
                let byte = UInt8(value)
                return self.character(for: byte) != nil ? Data([byte]) : nil
            case .ebcdicCP037:
                guard character.unicodeScalars.count == 1,
                    let scalar = character.unicodeScalars.first,
                    Self.isPrintable(scalar),
                    let byte = HexEBCDICCP037.byte(for: scalar)
                else { return nil }
                return Data([byte])
            case .utf8:
                guard !character.unicodeScalars.isEmpty,
                    character.unicodeScalars.allSatisfy(Self.isPrintable)
                else { return nil }
                return Data(String(character).utf8)
            case .utf16LittleEndian:
                guard !character.unicodeScalars.isEmpty,
                    character.unicodeScalars.allSatisfy(Self.isPrintable)
                else { return nil }
                var out = Data()
                for unit in String(character).utf16 {
                    out.append(UInt8(unit & 0xFF))
                    out.append(UInt8(unit >> 8))
                }
                return out
            case .utf16BigEndian:
                guard !character.unicodeScalars.isEmpty,
                    character.unicodeScalars.allSatisfy(Self.isPrintable)
                else { return nil }
                var out = Data()
                for unit in String(character).utf16 {
                    out.append(UInt8(unit >> 8))
                    out.append(UInt8(unit & 0xFF))
                }
                return out
            }
        }
    }

    public static let allowedBytesPerRow = [8, 16, 32]
    public static let allowedGrouping = [1, 2, 4, 8]

    /// 8, 16 or 32, or fit to the width; anything else falls back to 16.
    public var bytesPerRow: BytesPerRow {
        didSet { bytesPerRow = Self.valid(bytesPerRow) }
    }
    /// Bytes per group in the hex column: 1, 2, 4 or 8; anything else falls back to 1.
    public var grouping: Int {
        didSet { grouping = Self.valid(grouping: grouping) }
    }
    public var offsetBase: OffsetBase
    public var textEncoding: TextEncoding
    public var byteOrder: ByteOrder

    /// Whether the hex column draws any bytes out of file order; single bytes can't be.
    public var reversesGroups: Bool { byteOrder == .littleEndian && grouping > 1 }

    public init(
        bytesPerRow: BytesPerRow = .fixed(16), grouping: Int = 1, offsetBase: OffsetBase = .hex,
        textEncoding: TextEncoding = .ascii, byteOrder: ByteOrder = .bigEndian
    ) {
        self.bytesPerRow = Self.valid(bytesPerRow)
        self.grouping = Self.valid(grouping: grouping)
        self.offsetBase = offsetBase
        self.textEncoding = textEncoding
        self.byteOrder = byteOrder
    }

    private static func valid(_ value: BytesPerRow) -> BytesPerRow {
        if case .fixed(let count) = value, !allowedBytesPerRow.contains(count) { return .fixed(16) }
        return value
    }

    private static func valid(grouping: Int) -> Int {
        allowedGrouping.contains(grouping) ? grouping : 1
    }
}
