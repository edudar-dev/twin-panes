import Foundation

public enum UTF8ConversionError: Error, Equatable, CustomStringConvertible {
    /// The text is UTF-8 already; Convert to UTF-8 is not offered for it.
    case alreadyUTF8

    public var description: String { "The text is already UTF-8" }
}

/// Re-encodes text as UTF-8 from chunks of another encoding, keeping every byte the
/// encoding can't decode as it was (docs/plans/M9a.md, D-h and review decision 8). It
/// follows `TextDecoder`'s reading of the bytes, one chunk at a time: a UTF-16 unit or
/// surrogate pair split across chunks is carried over.
///
/// Characters come out as their UTF-8 bytes. A placeholder's bytes come out unchanged,
/// so the result can read differently from the source where those bytes meet others:
/// the undefined bytes of a single-byte encoding are continuation bytes in UTF-8 and
/// stay invalid, but the two bytes of an unpaired UTF-16 surrogate, or an odd trailing
/// byte, may read as a character or join the bytes beside them.
public struct UTF8Converter: Sendable {
    /// Throws `UTF8ConversionError.alreadyUTF8` for UTF-8.
    public init(from encoding: TextEncoding) throws(UTF8ConversionError) {
        switch encoding {
        case .utf8: throw .alreadyUTF8
        case .utf16LittleEndian, .utf16BigEndian:
            source = .utf16(isBigEndian: encoding == .utf16BigEndian)
        case .windowsLatin1, .isoLatin1, .macRoman:
            guard let table = encoding.singleByteTable else { throw .alreadyUTF8 }
            source = .singleByte(
                (0...UInt8.max).map { byte in
                    table.scalar(for: byte).map { Array(String($0).utf8) } ?? [byte]
                })
        }
    }

    private enum Source: Sendable {
        /// The UTF-8 bytes of each byte value, or the byte itself where it has no character.
        case singleByte([[UInt8]])
        case utf16(isBigEndian: Bool)
    }

    private static let highSurrogates: ClosedRange<UInt16> = 0xD800...0xDBFF
    private static let lowSurrogates: ClosedRange<UInt16> = 0xDC00...0xDFFF

    private let source: Source
    /// UTF-16 bytes not converted yet: a high surrogate waiting for its pair, then an odd
    /// byte waiting for its unit. At most three bytes.
    private var held = Data()

    /// The UTF-8 for `chunk`, which continues the text after the previous chunk (the
    /// first chunk starts after any byte order mark). A UTF-16 unit or pair that the chunk
    /// ends inside is held back for the next chunk or `finish()`.
    public mutating func convert(_ chunk: Data) -> Data {
        switch source {
        case .singleByte(let utf8ByByte):
            var output = [UInt8]()
            output.reserveCapacity(chunk.count)
            for byte in chunk { output.append(contentsOf: utf8ByByte[Int(byte)]) }
            return Data(output)
        case .utf16(let isBigEndian):
            return convertUTF16(held + chunk, isBigEndian: isBigEndian, isLast: false)
        }
    }

    /// What was held back at the end of the input, as it was: an unpaired high surrogate
    /// and an odd trailing byte are placeholders.
    public mutating func finish() -> Data {
        guard case .utf16(let isBigEndian) = source else { return Data() }
        return convertUTF16(held, isBigEndian: isBigEndian, isLast: true)
    }

    /// Converts `bytes` unit by unit, as `TextDecoder` reads them; holds back what the
    /// next chunk may complete unless `isLast`.
    private mutating func convertUTF16(_ bytes: Data, isBigEndian: Bool, isLast: Bool) -> Data {
        let start = bytes.startIndex
        let unitCount = bytes.count / 2
        func unit(_ index: Int) -> UInt16 {
            let (first, second) = (
                UInt16(bytes[start + 2 * index]), UInt16(bytes[start + 2 * index + 1])
            )
            return isBigEndian ? first << 8 | second : second << 8 | first
        }
        var output = [UInt8]()
        output.reserveCapacity(bytes.count * 3 / 2)
        var index = 0
        var heldFrom = bytes.count
        while index < unitCount {
            let current = unit(index)
            if Self.highSurrogates.contains(current) {
                guard index + 1 < unitCount else {
                    if !isLast { heldFrom = 2 * index; break }
                    output.append(contentsOf: bytes[(start + 2 * index)..<(start + 2 * index + 2)])
                    index += 1
                    continue
                }
                let next = unit(index + 1)
                if Self.lowSurrogates.contains(next) {
                    let value = 0x10000 + (UInt32(current - 0xD800) << 10) + UInt32(next - 0xDC00)
                    output.append(contentsOf: Self.utf8(of: value))
                    index += 2
                } else {
                    output.append(contentsOf: bytes[(start + 2 * index)..<(start + 2 * index + 2)])
                    index += 1
                }
            } else if Self.lowSurrogates.contains(current) {
                output.append(contentsOf: bytes[(start + 2 * index)..<(start + 2 * index + 2)])
                index += 1
            } else {
                output.append(contentsOf: Self.utf8(of: UInt32(current)))
                index += 1
            }
        }
        if heldFrom == bytes.count, bytes.count % 2 == 1, !isLast { heldFrom = bytes.count - 1 }
        if isLast { output.append(contentsOf: bytes[(start + 2 * unitCount)...]) }
        held = isLast ? Data() : Data(bytes[(start + heldFrom)...])
        return Data(output)
    }

    private static func utf8(of value: UInt32) -> [UInt8] {
        // Callers pass scalar values only: surrogates are handled before.
        Array(String(Unicode.Scalar(value).map(Character.init) ?? "\u{FFFD}").utf8)
    }
}
