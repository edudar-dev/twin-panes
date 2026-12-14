import Foundation

/// The first character of a string that `encoding` can't hold (D-h refuses the edit).
public struct UnencodableCharacter: Error, Equatable {
    public let character: Character
    public let encoding: TextEncoding
}

/// Encodes the strings text edits insert (D70, docs/spec/editors.md#editable-text-mode);
/// the rest of the file
/// is never re-encoded.
public enum TextEncoder {
    /// Encodes `text` in `encoding`, without a byte order mark, scalar by scalar as given
    /// (no normalization). Throws the first character the encoding can't hold.
    public static func encode(
        _ text: String, as encoding: TextEncoding
    ) throws(UnencodableCharacter) -> Data {
        switch encoding {
        case .utf8: Data(text.utf8)
        case .utf16LittleEndian:
            Data(text.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] })
        case .utf16BigEndian:
            Data(text.utf16.flatMap { [UInt8($0 >> 8), UInt8(truncatingIfNeeded: $0)] })
        case .windowsLatin1: try encode(text, with: .windowsLatin1, encoding)
        case .isoLatin1: try encode(text, with: .isoLatin1, encoding)
        case .macRoman: try encode(text, with: .macRoman, encoding)
        }
    }

    private static func encode(
        _ text: String, with table: SingleByteTable, _ encoding: TextEncoding
    ) throws(UnencodableCharacter) -> Data {
        var bytes = Data()
        for character in text {
            for scalar in character.unicodeScalars {
                guard let byte = table.byte(for: scalar) else {
                    throw UnencodableCharacter(character: character, encoding: encoding)
                }
                bytes.append(byte)
            }
        }
        return bytes
    }
}
