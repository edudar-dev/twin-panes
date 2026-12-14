import Foundation

/// One `U+FFFD` unit in decoded text that stands for bytes the encoding can't decode, so
/// they survive editing untouched (D70, docs/spec/editors.md#editable-text-mode).
public struct TextPlaceholder: Equatable, Sendable {
    /// Where the placeholder is in the text, in UTF-16 units.
    public let unitOffset: Int
    /// The bytes it stands for: 1, or 2 for an unpaired UTF-16 surrogate.
    public let byteCount: Int

    public init(unitOffset: Int, byteCount: Int) {
        self.unitOffset = unitOffset
        self.byteCount = byteCount
    }
}

/// Bytes decoded as text, with the placeholder map: every placeholder, in text order.
public struct DecodedText: Equatable, Sendable {
    public let text: String
    public let placeholders: [TextPlaceholder]

    public init(text: String, placeholders: [TextPlaceholder]) {
        self.text = text
        self.placeholders = placeholders
    }
}

/// Decodes bytes losslessly (D-c): every byte either belongs to a character of the text
/// or to a placeholder.
public enum TextDecoder {
    /// Decodes `bytes`, which start after any byte order mark. Pure computation that
    /// scales with the input: call it off the main actor for large text.
    public static func decode(_ bytes: Data, as encoding: TextEncoding) -> DecodedText {
        var output = DecodingOutput()
        switch encoding {
        case .utf8: decodeUnicode(bytes, Unicode.UTF8.ForwardParser(), into: &output)
        case .utf16LittleEndian, .utf16BigEndian:
            decodeUnicode(codeUnits(bytes, encoding), Unicode.UTF16.ForwardParser(), into: &output)
            if !bytes.count.isMultiple(of: 2) { output.appendPlaceholder(byteCount: 1) }
        case .windowsLatin1: decodeSingleByte(bytes, .windowsLatin1, into: &output)
        case .isoLatin1: decodeSingleByte(bytes, .isoLatin1, into: &output)
        case .macRoman: decodeSingleByte(bytes, .macRoman, into: &output)
        }
        return DecodedText(
            text: String(decoding: output.units, as: UTF16.self),
            placeholders: output.placeholders)
    }

    /// The standard library's parser follows the Unicode Standard's well-formed sequences
    /// (Table 3-7) and reports each ill-formed run by length; every code unit of it becomes
    /// its own placeholder (D-c), so an unpaired surrogate keeps its two bytes.
    private static func decodeUnicode<Parser: Unicode.Parser>(
        _ codeUnits: some Sequence<Parser.Encoding.CodeUnit>, _ parser: Parser,
        into output: inout DecodingOutput
    ) {
        var parser = parser
        var iterator = codeUnits.makeIterator()
        let bytesPerUnit = MemoryLayout<Parser.Encoding.CodeUnit>.size
        while true {
            switch parser.parseScalar(from: &iterator) {
            case .valid(let encoded):
                output.units.append(contentsOf: Parser.Encoding.decode(encoded).utf16)
            case .error(let length):
                for _ in 0..<length { output.appendPlaceholder(byteCount: bytesPerUnit) }
            case .emptyInput:
                return
            }
        }
    }

    /// The whole code units of `bytes`, read in `encoding`'s byte order.
    private static func codeUnits(_ bytes: Data, _ encoding: TextEncoding) -> [UInt16] {
        let isHighByteFirst = encoding == .utf16BigEndian
        return stride(from: bytes.startIndex, to: bytes.endIndex - 1, by: 2).map { index in
            let (first, second) = (UInt16(bytes[index]), UInt16(bytes[index + 1]))
            return isHighByteFirst ? first << 8 | second : second << 8 | first
        }
    }

    private static func decodeSingleByte(
        _ bytes: Data, _ table: SingleByteTable, into output: inout DecodingOutput
    ) {
        for byte in bytes {
            if let scalar = table.scalar(for: byte) {
                output.units.append(contentsOf: scalar.utf16)
            } else {
                output.appendPlaceholder(byteCount: 1)
            }
        }
    }
}

private struct DecodingOutput {
    static let placeholderUnit: UInt16 = 0xFFFD
    var units: [UInt16] = []
    var placeholders: [TextPlaceholder] = []
    mutating func appendPlaceholder(byteCount: Int) {
        placeholders.append(TextPlaceholder(unitOffset: units.count, byteCount: byteCount))
        units.append(Self.placeholderUnit)
    }
}
