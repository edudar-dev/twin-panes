import Foundation

/// The encoding picked for a file and the length of the byte order mark that decided it.
/// The mark stays in the file but outside the text: text offset 0 is the byte after it.
public struct EncodingDetection: Equatable, Sendable {
    public let encoding: TextEncoding
    public let byteOrderMarkLength: Int

    public init(encoding: TextEncoding, byteOrderMarkLength: Int) {
        self.encoding = encoding
        self.byteOrderMarkLength = byteOrderMarkLength
    }
}

/// Picks a file's encoding (D70, docs/spec/editors.md#editable-text-mode): a byte order
/// mark,
/// then valid UTF-8, then mostly-valid UTF-8 or Foundation's guess on a sample, then
/// CP1252.
public enum EncodingDetector {
    /// The largest file the text mode opens (D-a; the starting value until the spike
    /// measures it). Detection reads no more than this.
    public static let textModeByteLimit = TextModeLimits.fileByteCount

    /// How much of the file the mostly-valid UTF-8 check and Foundation's guess look at,
    /// and all that `detectFromSample(_:)` reads.
    public static let sampleByteCount = 64 * 1024

    /// The share of one byte column that must be zero, past which the sample is taken
    /// for BOM-less UTF-16 with that column as the high byte.
    static let utf16ZeroByteShare = 0.5

    private static let byteOrderMarks: [(bytes: [UInt8], encoding: TextEncoding)] = [
        ([0xEF, 0xBB, 0xBF], .utf8), ([0xFF, 0xFE], .utf16LittleEndian),
        ([0xFE, 0xFF], .utf16BigEndian),
    ]

    private static let singleByteSuggestions: [TextEncoding] = [
        .windowsLatin1, .isoLatin1, .macRoman,
    ]

    /// Reads up to `limit` bytes of `source` and picks their encoding. Blocks on I/O: call
    /// it off the main actor. Throws what `source` throws.
    public static func detect(
        _ source: some ByteReading, limit: UInt64 = textModeByteLimit
    ) throws -> EncodingDetection {
        let bytes = try source.readSequential(0..<min(source.length, limit))
        for mark in byteOrderMarks where bytes.starts(with: mark.bytes) {
            return EncodingDetection(
                encoding: mark.encoding, byteOrderMarkLength: mark.bytes.count)
        }
        if isValidUTF8(source.length > bytes.count ? droppingSplitUTF8Sequence(bytes) : bytes) {
            return EncodingDetection(encoding: .utf8, byteOrderMarkLength: 0)
        }
        let sample = Data(bytes.prefix(sampleByteCount))
        let guess = sampleGuess(sample, isCutShort: source.length > sample.count)
        return EncodingDetection(encoding: guess ?? .windowsLatin1, byteOrderMarkLength: 0)
    }

    /// `detect` over the first `sampleByteCount` bytes only, so that opening a large file
    /// costs the same whatever its size (D70, docs/spec/editors.md#editable-text-mode). Bytes
    /// past the sample
    /// don't count: a file that is plain ASCII up to there is UTF-8. Blocks on I/O: call
    /// it off the main actor. Throws what `source` throws.
    public static func detectFromSample(_ source: some ByteReading) throws -> EncodingDetection {
        try detect(source, limit: UInt64(sampleByteCount))
    }

    /// The detection for reading `source` as `encoding` (Text › Encoding, D-i): the byte
    /// order mark counts only if it is `encoding`'s own, so a UTF-8 mark read as Latin-1 is
    /// three characters. Reads at most the mark's bytes; blocks on I/O: call it off the
    /// main actor. Throws what `source` throws.
    public static func detect(
        _ source: some ByteReading, as encoding: TextEncoding
    ) throws -> EncodingDetection {
        let longestMarkLength = byteOrderMarks.map(\.bytes.count).max() ?? 0
        let start = try source.readSequential(0..<min(source.length, UInt64(longestMarkLength)))
        let mark = byteOrderMarks.first { $0.encoding == encoding && start.starts(with: $0.bytes) }
        return EncodingDetection(encoding: encoding, byteOrderMarkLength: mark?.bytes.count ?? 0)
    }

    private static func isValidUTF8(_ bytes: Data) -> Bool {
        bytes.withUnsafeBytes { raw in
            String(validating: raw.assumingMemoryBound(to: UInt8.self), as: UTF8.self) != nil
        }
    }

    /// Drops a multi-byte sequence the read limit or the sample cut short. A sequence is at
    /// most four bytes long, so only the last three can belong to one.
    private static func droppingSplitUTF8Sequence(_ bytes: Data) -> Data {
        let tail = bytes.suffix(3)
        guard let lead = tail.lastIndex(where: { $0 & 0xC0 != 0x80 }) else { return bytes }
        let sequenceLength =
            switch bytes[lead] {
            case 0xF0...: 4
            case 0xE0...: 3
            case 0xC0...: 2
            default: 1
            }
        return bytes.endIndex - lead < sequenceLength ? bytes[..<lead] : bytes
    }

    /// Foundation answers differently with the order of the suggestions and drops UTF-16
    /// when single-byte encodings are suggested too (D-b), so UTF-16 is asked alone. The
    /// UTF-16 check comes before mostly-valid UTF-8: its zero bytes are valid UTF-8, so
    /// a few characters whose bytes pair up could pass for it.
    private static func sampleGuess(_ sample: Data, isCutShort: Bool) -> TextEncoding? {
        if let utf16 = utf16ByteOrder(of: sample) {
            return guess(evenUTF16Units(sample, utf16), among: [utf16])
        }
        if isMostlyValidUTF8(isCutShort ? droppingSplitUTF8Sequence(sample) : sample) {
            return .utf8
        }
        return guess(sample, among: singleByteSuggestions)
    }

    /// D-b rule 3: more valid multi-byte sequences than invalid bytes, which implies at
    /// least one. Invalid bytes are counted with the parser `TextDecoder` uses, so each is
    /// one placeholder there. Text in single-byte encodings rarely forms valid sequences.
    private static func isMostlyValidUTF8(_ bytes: Data) -> Bool {
        var parser = Unicode.UTF8.ForwardParser()
        var iterator = bytes.makeIterator()
        var (multiByteSequences, invalidBytes) = (0, 0)
        while true {
            switch parser.parseScalar(from: &iterator) {
            case .valid(let encoded): if encoded.count > 1 { multiByteSequences += 1 }
            case .error(let length): invalidBytes += length
            case .emptyInput: return multiByteSequences > invalidBytes
            }
        }
    }

    private static func guess(_ sample: Data, among encodings: [TextEncoding]) -> TextEncoding? {
        var converted: NSString?
        var usedLossyConversion: ObjCBool = false
        let raw = NSString.stringEncoding(
            for: sample,
            encodingOptions: [
                .suggestedEncodingsKey: encodings.map(\.foundationEncoding.rawValue),
                .useOnlySuggestedEncodingsKey: true, .allowLossyKey: false,
            ],
            convertedString: &converted, usedLossyConversion: &usedLossyConversion)
        return encodings.first { $0.foundationEncoding.rawValue == raw }
    }

    /// UTF-16 in the byte order whose high-byte column is mostly zero, if one is.
    private static func utf16ByteOrder(of sample: Data) -> TextEncoding? {
        let unitCount = sample.count / 2
        var (zerosAtEven, zerosAtOdd) = (0, 0)
        for (index, byte) in sample.prefix(unitCount * 2).enumerated() where byte == 0 {
            if index.isMultiple(of: 2) { zerosAtEven += 1 } else { zerosAtOdd += 1 }
        }
        let threshold = Double(unitCount) * utf16ZeroByteShare
        if Double(zerosAtOdd) > threshold, zerosAtOdd > zerosAtEven { return .utf16LittleEndian }
        if Double(zerosAtEven) > threshold, zerosAtEven > zerosAtOdd { return .utf16BigEndian }
        return nil
    }

    /// The sample (at least one unit long) cut to whole units, without a high surrogate whose pair the cut lost.
    private static func evenUTF16Units(_ sample: Data, _ encoding: TextEncoding) -> Data {
        let units = sample.prefix(sample.count / 2 * 2)
        let highByteOffset = encoding == .utf16LittleEndian ? 1 : 2
        let highByte = units[units.endIndex - highByteOffset]
        return (0xD8...0xDB).contains(highByte) ? units.dropLast(2) : units
    }
}
