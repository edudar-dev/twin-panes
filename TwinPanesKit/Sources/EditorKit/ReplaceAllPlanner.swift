import Foundation

/// Why a text-mode replacement changes nothing (docs/plans/M9a.md, D-k).
enum TextReplaceFailure: Error, Sendable {
    /// A match holds placeholders (D-c): replacing them would drop or rewrite bytes the text
    /// only shows as `U+FFFD`, so the whole replacement is refused. Hex replaces them.
    case matchHoldsInvalidBytes

    static let invalidBytesMessage =
        "A match holds bytes that aren't text (shown as �), so nothing was replaced. "
        + "Replace them in Hex."

    var message: String {
        switch self {
        case .matchHoldsInvalidBytes: Self.invalidBytesMessage
        }
    }
}
