import Foundation
import TwinPanesCore

/// The text mode's part of the status line (docs/plans/M9a.md, D-g): what the selection
/// holds and how the file is encoded. `Line, Column` joins them when step 13 adds the
/// `LineStarts` index; finding a line number scans the text, which the main actor mustn't.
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

    /// The parts to join into the status line, in order.
    var parts: [String] {
        var parts: [String] = []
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
