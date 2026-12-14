import Foundation
import TextEditKit
import TwinPanesCore

/// Why a text-mode Replace or Replace All changes nothing (docs/spec/editors.md#in-file-find-and-replace).
enum TextReplaceFailure: Error, Sendable {
    /// A match holds placeholders (D70): replacing them would drop or rewrite bytes the text
    /// only shows as `U+FFFD`, so the whole replacement is refused. Hex replaces them.
    case matchHoldsInvalidBytes
    /// The replacement holds a character the file's encoding can't hold (D-h).
    case unencodable(UnencodableCharacter)
    /// The matches overlap, which a search never yields.
    case overlappingMatches

    static let invalidBytesMessage =
        "A match holds bytes that aren't text (shown as �), so nothing was replaced. "
        + "Replace them in Hex."

    var message: String {
        switch self {
        case .matchHoldsInvalidBytes: Self.invalidBytesMessage
        case .unencodable(let refused): TextStatus.refusalMessage(for: refused)
        case .overlappingMatches: "The matches overlap, so nothing was replaced"
        }
    }
}

/// Turns Replace All's matches into the byte edits of the file (docs/spec/editors.md#in-file-find-and-replace).
enum ReplaceAllPlanner {
    /// The file byte edits that make `replacements` (UTF-16 ranges of `text`, sorted) in the
    /// file `loaded` describes. A pure function of its inputs, for the search pool.
    static func byteEdits(
        for replacements: [TextSearch.Replacement], in text: String, loaded: LoadedText
    ) -> Result<[RangeReplacement], TextReplaceFailure> {
        let holdsPlaceholder = replacements.contains {
            loaded.byteMap.containsPlaceholder(in: $0.range)
        }
        guard !holdsPlaceholder else { return .failure(.matchHoldsInvalidBytes) }
        guard
            let edit = TextEdit(
                replacements.map { TextReplacement($0.range, with: $0.text) })
        else { return .failure(.overlappingMatches) }
        let translator = TextEditTranslator(
            encoding: loaded.detection.encoding,
            byteOrderMarkLength: loaded.detection.byteOrderMarkLength)
        switch translator.translate(edit, in: text as NSString, map: loaded.byteMap) {
        case .success(let edits): return .success(edits)
        case .failure(let refused): return .failure(.unencodable(refused))
        }
    }
}
