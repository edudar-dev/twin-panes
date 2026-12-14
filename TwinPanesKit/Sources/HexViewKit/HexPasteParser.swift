import Foundation

/// Paste formats and the decoded-byte limit (D66, docs/spec/editors.md#hex-mode).
enum HexPasteParser {
    enum Failure: Error, Equatable, LocalizedError {
        case empty
        case invalidHex
        case unencodable(Character)
        case tooLarge
        var errorDescription: String? {
            switch self {
            case .empty: return "There are no bytes to paste"
            case .invalidHex: return "Paste requires pairs of hex digits"
            case .unencodable(let character):
                return "“\(character)” cannot be pasted in this text encoding"
            case .tooLarge: return "Paste exceeds the \(HexCopy.maxBytes)-byte limit"
            }
        }
    }

    /// Refuses the whole input on malformed hex, an unrepresentable text character,
    /// or more than `HexCopy.maxBytes` decoded bytes. Separators occur between pairs.
    static func parse(_ input: String, as format: HexCopy.Format) throws -> Data {
        let bytes: Data
        switch format {
        case .hex: bytes = try hex(input)
        case .text(let encoding): bytes = try text(input, encoding: encoding)
        }
        guard !bytes.isEmpty else { throw Failure.empty }
        return bytes
    }

    private static func hex(_ input: String) throws -> Data {
        var bytes = Data()
        bytes.reserveCapacity(min(input.utf8.count / 2, HexCopy.maxBytes))
        var scalars = input.unicodeScalars.makeIterator()
        while var high = scalars.next() {
            if high.properties.isWhitespace || high == "," { continue }
            var low = scalars.next()
            if high == "0", low == "x" || low == "X" {
                guard let digit = scalars.next() else { throw Failure.invalidHex }
                high = digit
                low = scalars.next()
            }
            guard let highDigit = hexDigit(high), let low, let lowDigit = hexDigit(low) else {
                throw Failure.invalidHex
            }
            guard bytes.count < HexCopy.maxBytes else { throw Failure.tooLarge }
            bytes.append(highDigit << 4 | lowDigit)
        }
        return bytes
    }

    private static func hexDigit(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar.value {
        case 0x30...0x39: return UInt8(scalar.value - 0x30)
        case 0x41...0x46: return UInt8(scalar.value - 0x41 + 10)
        case 0x61...0x66: return UInt8(scalar.value - 0x61 + 10)
        default: return nil
        }
    }

    private static func text(_ input: String, encoding: HexViewOptions.TextEncoding) throws -> Data
    {
        var bytes = Data()
        bytes.reserveCapacity(min(input.utf8.count, HexCopy.maxBytes))
        for character in input {
            guard let byte = encoding.byte(for: character) else {
                throw Failure.unencodable(character)
            }
            guard bytes.count < HexCopy.maxBytes else { throw Failure.tooLarge }
            bytes.append(byte)
        }
        return bytes
    }
}
