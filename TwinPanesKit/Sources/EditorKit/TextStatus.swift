import Foundation
import TextEditKit
import TwinPanesCore

/// The text mode's part of the status line (docs/plans/M9a.md, D-g): what the selection
/// holds, where the caret is and how the file is encoded. The line comes from the
/// `LineStarts` index, as finding it by scanning the text would stall the main actor.
struct TextStatus: Equatable {
    /// Counting characters walks the selection, so a larger one is counted only up to this
    /// many UTF-16 units (PLAN.md §3: no main-thread work scaling with the file).
    static let selectionCountLimit = 100_000

    /// The characters a selection holds.
    struct Selection: Equatable {
        let characterCount: Int
        /// Whether the selection was longer than `selectionCountLimit`, so more characters
        /// follow the counted ones.
        let isTruncated: Bool

        static let empty = Selection(characterCount: 0, isTruncated: false)
    }

    /// Where the caret is, a line and a column, both counted from 1.
    struct Position: Equatable {
        let line: Int
        let column: Int
        /// Whether the line is longer than `columnCountLimit` before the caret, so the real
        /// column is at least `column`.
        let isColumnTruncated: Bool
    }

    /// Counting a column walks the line up to the caret, so only this many UTF-16 units of
    /// it are counted (PLAN.md §3: no main-thread work scaling with the file).
    static let columnCountLimit = LineColumn.scanLimit

    /// Nil until the text has loaded.
    var position: Position?
    var selection: Selection
    /// Nil until the text has loaded.
    var encoding: TextEncoding?
    var lineEndings: LineEndingCounts?

    /// Counts the characters (grapheme clusters, not bytes or UTF-16 units) in `range`.
    static func selection(in text: NSString, range: NSRange) -> Selection {
        let counted = NSRange(
            location: range.location, length: min(range.length, selectionCountLimit))
        let characterCount = counted.length == 0 ? 0 : text.substring(with: counted).count
        return Selection(
            characterCount: characterCount, isTruncated: range.length > selectionCountLimit)
    }

    /// The line and column of `caret` (a UTF-16 offset in `text`, which `lineStarts`
    /// indexes). The column counts characters (grapheme clusters) from the line's start to
    /// the caret; a longer stretch than `columnCountLimit` is counted from its start only
    /// as far as the limit.
    static func position(
        ofCaret caret: Int, in text: NSString, lineStarts: LineStarts
    ) -> Position {
        let line = lineStarts.lineIndex(forUnit: caret)
        let lineStart = lineStarts.lineStart(of: line) ?? 0
        let unitsBeforeCaret = max(caret - lineStart, 0)
        let counted = NSRange(
            location: lineStart, length: min(unitsBeforeCaret, columnCountLimit))
        let characterCount = counted.length == 0 ? 0 : text.substring(with: counted).count
        return Position(
            line: line + 1, column: characterCount + 1,
            isColumnTruncated: unitsBeforeCaret > columnCountLimit)
    }

    /// The parts to join into the status line, in order.
    var parts: [String] {
        var parts: [String] = []
        if let position {
            let qualifier = position.isColumnTruncated ? "at least " : ""
            parts.append(
                "Line \(position.line.formatted()), Column \(qualifier)\(position.column.formatted())"
            )
        }
        if selection.characterCount > 0 {
            let count = selection.characterCount
            let noun = count == 1 ? "character" : "characters"
            let qualifier = selection.isTruncated ? "at least " : ""
            parts.append("Selected \(qualifier)\(count.formatted()) \(noun)")
        }
        if let encoding { parts.append(Self.name(of: encoding)) }
        if let lineEndings { parts.append(Self.name(of: lineEndings)) }
        return parts
    }

    /// The status line's reason for refusing input (D-h): the character, as itself or as its
    /// code points when it would show as nothing, and the encoding. Where converting to UTF-8
    /// would help (any encoding but UTF-8), it says so.
    static func refusalMessage(for refused: UnencodableCharacter) -> String {
        let encoding = name(of: refused.encoding)
        let message = "Can't type \(describe(refused.character)) in \(encoding)"
        guard refused.encoding != .utf8 else { return message }
        return message + "; Text › Convert to UTF-8… would allow it"
    }

    private static func describe(_ character: Character) -> String {
        guard character.unicodeScalars.allSatisfy(\.isShownAsGlyph) else {
            return character.unicodeScalars
                .map { "U+" + String($0.value, radix: 16, uppercase: true).leftPadded(to: 4) }
                .joined(separator: " ")
        }
        return "“\(character)”"
    }

    static func name(of encoding: TextEncoding) -> String {
        switch encoding {
        case .utf8: "UTF-8"
        case .utf16LittleEndian: "UTF-16 LE"
        case .utf16BigEndian: "UTF-16 BE"
        case .windowsLatin1: "Windows-1252"
        case .isoLatin1: "ISO-8859-1"
        case .macRoman: "Mac Roman"
        }
    }

    /// The kind of line ending the file has, or Mixed when it has several (D-j).
    static func name(of lineEndings: LineEndingCounts) -> String {
        if lineEndings.isMixed { return "Mixed" }
        switch lineEndings.dominant {
        case .lf: return "LF"
        case .crlf: return "CRLF"
        case .cr: return "CR"
        }
    }
}

extension Unicode.Scalar {
    /// False for what draws as nothing a reader could name: controls, format characters,
    /// separators, unassigned and private-use code points.
    fileprivate var isShownAsGlyph: Bool {
        switch properties.generalCategory {
        case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator,
            .paragraphSeparator, .spaceSeparator:
            false
        default: true
        }
    }
}

extension String {
    fileprivate func leftPadded(to width: Int) -> String {
        String(repeating: "0", count: max(width - count, 0)) + self
    }
}
