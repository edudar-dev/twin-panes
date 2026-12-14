import AppKit

/// Where a text layout fragment (one paragraph) begins, as the ruler sees it.
struct LayoutFragmentStart: Equatable {
    /// The UTF-16 offset of the fragment's first unit.
    let unit: Int
    /// The fragment's top in the ruler's coordinates.
    let minY: CGFloat
    /// The height of the fragment's first line.
    let firstLineHeight: CGFloat
}

/// A line number to draw next to the line it numbers.
struct LineNumberLabel: Equatable {
    /// 1-based.
    let number: Int
    let minY: CGFloat
    let height: CGFloat
}

/// Which numbers the ruler draws (docs/spec/editors.md#editable-text-mode). Pure, so it is tested without
/// a window.
@MainActor
enum LineNumbering {
    /// One label per fragment that begins a line of `lineStarts`. A fragment that begins
    /// inside a line (text after a separator the index doesn't break at) gets none, and the
    /// wrapped lines inside a fragment never do. Costs O(log lineCount) a fragment.
    static func labels(
        for fragments: [LayoutFragmentStart], in lineStarts: LineStarts
    ) -> [LineNumberLabel] {
        fragments.compactMap { fragment in
            let line = lineStarts.lineIndex(forUnit: fragment.unit)
            guard lineStarts.lineStart(of: line) == fragment.unit else { return nil }
            return LineNumberLabel(
                number: line + 1, minY: fragment.minY, height: fragment.firstLineHeight)
        }
    }

    /// The digits the ruler makes room for: those of `lineCount`, but at least
    /// `minimumDigitCount`, so the strip doesn't jump at every power of ten in short files.
    static func reservedDigitCount(forLineCount lineCount: Int) -> Int {
        max(String(lineCount).count, minimumDigitCount)
    }

    static let minimumDigitCount = 3

    private static let fontSize: CGFloat = 10
    private static let numberPadding: CGFloat = 6

    /// Digits of equal width, so the numbers line up.
    static let digitFont = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)

    /// The space between the strip's edge and the numbers' right ends.
    static var trailingPadding: CGFloat { numberPadding }

    /// The strip's thickness for `lineCount` lines: the reserved digits at the digit font's
    /// width, between two paddings.
    static func thickness(forLineCount lineCount: Int) -> CGFloat {
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: digitFont]).width
        let digits = reservedDigitCount(forLineCount: lineCount)
        return (CGFloat(digits) * digitWidth + 2 * numberPadding).rounded(.up)
    }
}
