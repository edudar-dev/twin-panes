import Foundation
import Testing

@testable import TwinPanesCore

/// Builds files and versions of them; every test makes its own folder and removes it.
final class DiffFixture {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("TextTreeDiffTests-\(UUID().uuidString)")
    var sources: [ByteSource] = []

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func buffer(_ bytes: [UInt8]) throws -> EditBuffer {
        let url = folder.appendingPathComponent("file-\(sources.count).bin")
        try Data(bytes).write(to: url)
        let original = try ByteSource(url: url)
        sources.append(original)
        return try EditBuffer(original: original, addDirectory: folder)
    }
}

/// The checks every change must pass: what the window claims, and that decoding it again
/// and splicing it in gives the text of the new version.
struct DiffOracle {
    let encoding: TextEncoding
    let byteOrderMarkLength: UInt64

    private var unitSize: Int {
        encoding == .utf16LittleEndian || encoding == .utf16BigEndian ? 2 : 1
    }

    private func text(_ snapshot: EditSnapshot, _ range: Range<UInt64>? = nil) throws -> DecodedText
    {
        TextDecoder.decode(
            try snapshot.read(
                (range?.lowerBound ?? byteOrderMarkLength)..<(range?.upperBound ?? snapshot.length)),
            as: encoding)
    }

    /// Whether a line starts at `offset`, worked out from the whole file's code units.
    private func isLineStart(_ snapshot: EditSnapshot, _ offset: UInt64) throws -> Bool {
        if offset == byteOrderMarkLength || offset == snapshot.length { return true }
        let bytes = [UInt8](try snapshot.read(byteOrderMarkLength..<snapshot.length))
        let at = Int(offset - byteOrderMarkLength)
        guard at.isMultiple(of: unitSize) else { return false }
        func unit(_ index: Int) -> UInt16? {
            guard index >= 0, index + unitSize <= bytes.count else { return nil }
            if unitSize == 1 { return UInt16(bytes[index]) }
            let pair = (UInt16(bytes[index]), UInt16(bytes[index + 1]))
            return encoding == .utf16BigEndian ? pair.0 << 8 | pair.1 : pair.1 << 8 | pair.0
        }
        let (lineFeed, carriageReturn): (UInt16, UInt16) = (0x0A, 0x0D)
        return unit(at - unitSize) == lineFeed
            || (unit(at - unitSize) == carriageReturn && unit(at) != lineFeed)
    }

    func verify(_ change: TextChange, from old: EditSnapshot, to new: EditSnapshot) throws {
        let (oldText, newText) = (try text(old), try text(new))
        switch change {
        case .none:
            #expect(oldText == newText)
        case .decodeAgain:
            Issue.record("unexpected decodeAgain")
        case .window(let window):
            #expect(window.oldBytes.lowerBound == window.newBytes.lowerBound)
            #expect(window.oldBytes.lowerBound >= byteOrderMarkLength)
            #expect(try isLineStart(old, window.oldBytes.lowerBound))
            #expect(try isLineStart(new, window.newBytes.lowerBound))
            #expect(try isLineStart(old, window.oldBytes.upperBound))
            #expect(try isLineStart(new, window.newBytes.upperBound))
            let start = window.oldBytes.lowerBound
            let before = try text(old, byteOrderMarkLength..<start).text.utf16.count
            let replaced = try text(old, window.oldBytes).text.utf16.count
            let inserted = try text(new, window.newBytes)
            var units = Array(oldText.text.utf16)
            units.replaceSubrange(before..<(before + replaced), with: Array(inserted.text.utf16))
            var placeholders = oldText.placeholders.filter { $0.unitOffset < before }
            placeholders += inserted.placeholders.map {
                TextPlaceholder(unitOffset: $0.unitOffset + before, byteCount: $0.byteCount)
            }
            placeholders += oldText.placeholders.filter { $0.unitOffset >= before + replaced }.map {
                TextPlaceholder(
                    unitOffset: $0.unitOffset - replaced + inserted.text.utf16.count,
                    byteCount: $0.byteCount)
            }
            #expect(
                DecodedText(
                    text: String(decoding: units, as: UTF16.self), placeholders: placeholders)
                    == newText)
        }
    }
}
