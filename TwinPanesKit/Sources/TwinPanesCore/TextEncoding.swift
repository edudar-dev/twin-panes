import Foundation

/// The encodings the text mode decodes and encodes losslessly (D70,
/// docs/spec/editors.md#editable-text-mode).
public enum TextEncoding: String, CaseIterable, Sendable {
    case utf8, utf16LittleEndian, utf16BigEndian, windowsLatin1, isoLatin1, macRoman

    public var foundationEncoding: String.Encoding {
        switch self {
        case .utf8: .utf8
        case .utf16LittleEndian: .utf16LittleEndian
        case .utf16BigEndian: .utf16BigEndian
        case .windowsLatin1: .windowsCP1252
        case .isoLatin1: .isoLatin1
        case .macRoman: .macOSRoman
        }
    }

    /// The name people know the encoding by, for menus, status text and messages.
    public var displayName: String {
        switch self {
        case .utf8: "UTF-8"
        case .utf16LittleEndian: "UTF-16 LE"
        case .utf16BigEndian: "UTF-16 BE"
        case .windowsLatin1: "Windows-1252"
        case .isoLatin1: "ISO-8859-1"
        case .macRoman: "Mac Roman"
        }
    }

    /// The byte-to-character table of a single-byte encoding; nil for UTF-8 and UTF-16.
    public var singleByteTable: SingleByteTable? {
        switch self {
        case .utf8, .utf16LittleEndian, .utf16BigEndian: nil
        case .windowsLatin1: .windowsLatin1
        case .isoLatin1: .isoLatin1
        case .macRoman: .macRoman
        }
    }
}

/// The 256 characters of a single-byte encoding, built once from Foundation's conversion
/// (D-b). Every defined byte maps to one character in the Basic Multilingual Plane.
public struct SingleByteTable: Sendable {
    private let scalars: [Unicode.Scalar?]
    private let bytesByScalar: [Unicode.Scalar: UInt8]

    private init(_ encoding: String.Encoding) {
        scalars = (0...UInt8.max).map { byte in
            let decoded = String(data: Data([byte]), encoding: encoding)?.unicodeScalars
            return decoded?.count == 1 ? decoded?.first : nil
        }
        bytesByScalar = Dictionary(
            scalars.enumerated().compactMap { byte, scalar in scalar.map { ($0, UInt8(byte)) } },
            uniquingKeysWith: { first, _ in first })
    }

    static let windowsLatin1 = SingleByteTable(.windowsCP1252)
    static let isoLatin1 = SingleByteTable(.isoLatin1)
    static let macRoman = SingleByteTable(.macOSRoman)

    /// The character `byte` stands for, or nil where the encoding defines none (five
    /// bytes in CP1252); D-c decodes those as placeholders.
    public func scalar(for byte: UInt8) -> Unicode.Scalar? { scalars[Int(byte)] }

    /// The byte that stands for `scalar`, or nil if the encoding can't hold it.
    public func byte(for scalar: Unicode.Scalar) -> UInt8? { bytesByScalar[scalar] }
}
