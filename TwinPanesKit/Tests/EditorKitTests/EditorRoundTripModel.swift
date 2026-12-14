import Foundation
import TwinPanesCore

/// One character of a file's text, or one placeholder, with the bytes it came from.
struct FileCharacter {
    /// Nil for a placeholder.
    let scalar: Unicode.Scalar?
    let unitCount: Int
    let bytes: Data
}

/// A version of the file in the byte-level model. The model's undo history holds the same
/// instance the session's undo holds the same tree for.
final class FileVersion {
    let bytes: Data
    /// The encoding the text view must read this version in, once a conversion or a pick
    /// of an encoding has recorded one (D70, docs/spec/editors.md#editable-text-mode).
    var recorded: EncodingDetection?

    init(_ bytes: Data, recorded: EncodingDetection? = nil) {
        self.bytes = bytes
        self.recorded = recorded
    }
}

/// What the file must hold after each step, worked out from whole decodes of its bytes
/// rather than from the incremental maps and rewriters under test.
struct FileModel {
    private(set) var current: FileVersion
    private var saved: FileVersion
    private var undone: [FileVersion] = []
    private var history: [FileVersion] = []
    var canUndo: Bool { !history.isEmpty }
    var canRedo: Bool { !undone.isEmpty }

    init(_ version: FileVersion) {
        current = version
        saved = version
    }

    mutating func edit(to version: FileVersion) {
        history.append(current)
        current = version
        undone = []
    }

    mutating func undo() {
        guard let before = history.popLast() else { return }
        undone.append(current)
        current = before
    }

    mutating func redo() {
        guard let after = undone.popLast() else { return }
        history.append(current)
        current = after
    }

    mutating func save() { saved = current }

    mutating func revert() {
        current = saved
        history = []
        undone = []
    }
}

/// A file's bytes taken apart: the byte order mark and the characters after it.
struct FileText {
    private static let utf8ShortestTwoByte: UInt32 = 0x80
    private static let utf8ShortestThreeByte: UInt32 = 0x800
    private static let utf8ShortestFourByte: UInt32 = 0x10000

    let mark: Data
    let characters: [FileCharacter]
    let encoding: TextEncoding

    init(_ bytes: Data, _ detection: EncodingDetection) {
        encoding = detection.encoding
        mark = Data(bytes.prefix(detection.byteOrderMarkLength))
        var rest = Data(bytes.dropFirst(detection.byteOrderMarkLength))
        let decoded = TextDecoder.decode(rest, as: detection.encoding)
        let placeholders = Dictionary(
            uniqueKeysWithValues: decoded.placeholders.map { ($0.unitOffset, $0.byteCount) })
        var found: [FileCharacter] = []
        var unit = 0
        for scalar in decoded.text.unicodeScalars {
            let placeholderLength = placeholders[unit]
            let length = placeholderLength ?? Self.byteCount(of: scalar, in: detection.encoding)
            let unitCount = String(scalar).utf16.count
            found.append(
                FileCharacter(
                    scalar: placeholderLength == nil ? scalar : nil, unitCount: unitCount,
                    bytes: Data(rest.prefix(length))))
            rest = Data(rest.dropFirst(length))
            unit += unitCount
        }
        characters = found
    }

    private static func byteCount(of scalar: Unicode.Scalar, in encoding: TextEncoding) -> Int {
        switch encoding {
        case .utf8:
            switch scalar.value {
            case ..<utf8ShortestTwoByte: 1
            case ..<utf8ShortestThreeByte: 2
            case ..<utf8ShortestFourByte: 3
            default: 4
            }
        case .utf16LittleEndian, .utf16BigEndian: String(scalar).utf16.count * 2
        case .windowsLatin1, .isoLatin1, .macRoman: 1
        }
    }

    var unitCount: Int { characters.reduce(0) { $0 + $1.unitCount } }
    var hasPlaceholders: Bool { characters.contains { $0.scalar == nil } }

    /// The file offset of the character starting at `unit`.
    func byteOffset(ofUnit unit: Int) -> Int {
        var offset = mark.count
        var passed = 0
        for character in characters where passed < unit {
            passed += character.unitCount
            offset += character.bytes.count
        }
        return offset
    }

    var lineEndings: LineEndingCounts {
        var counts = LineEndingCounts()
        var follows: Unicode.Scalar?
        for character in characters {
            if character.scalar == "\n" {
                if follows == "\r" {
                    counts.cr -= 1
                    counts.crlf += 1
                } else {
                    counts.lf += 1
                }
            } else if character.scalar == "\r" {
                counts.cr += 1
            }
            follows = character.scalar
        }
        return counts
    }

    /// The file with every character `replacement` answers for swapped for its bytes.
    func rewritten(_ replacement: (FileCharacter) -> Data?) -> Data {
        characters.reduce(into: mark) { $0 += replacement($1) ?? $1.bytes }
    }

    /// The file with every line ending as `ending`.
    func withLineEndings(_ ending: Data) -> Data {
        var bytes = mark
        var followsCarriageReturn = false
        for character in characters {
            switch character.scalar {
            case "\r": bytes += ending
            case "\n": if !followsCarriageReturn { bytes += ending }
            default: bytes += character.bytes
            }
            followsCarriageReturn = character.scalar == "\r"
        }
        return bytes
    }

    /// The file as UTF-8 without a mark; placeholders keep their bytes (D-h).
    var asUTF8: Data {
        characters.reduce(into: Data()) { bytes, character in
            bytes += character.scalar.map { Data(String($0).utf8) } ?? character.bytes
        }
    }
}
