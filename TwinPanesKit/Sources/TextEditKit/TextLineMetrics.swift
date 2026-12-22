import AppKit

/// Shared vertical line metrics for editable Text mode (`TextModeViewController`) and the
/// virtualized text surface (`VirtualTextView`), keeping line height consistent when
/// switching between Quick View, the Large-Text viewer, and editable Text mode.
enum TextLineMetrics {
    /// Extra vertical breathing room added to each line's natural glyph height, matching
    /// `HexView` and `VirtualTextView`.
    static let rowSpacing: Double = 3.0

    /// Total line height for `font`, in points.
    static func lineHeight(for font: NSFont) -> Double {
        let glyphHeight = Double(font.ascender - font.descender)
        return (glyphHeight + Double(font.leading)).rounded(.up) + rowSpacing
    }

    /// Baseline offset from the top of a row of height `lineHeight(for: font)`.
    static func baselineOffset(for font: NSFont) -> Double {
        let glyphHeight = Double(font.ascender - font.descender)
        let height = lineHeight(for: font)
        return ((height - glyphHeight) / 2 + Double(font.ascender)).rounded()
    }

    /// Paragraph style for TextKit 2 matching `lineHeight(for: font)` on every line
    /// (wrapped or unwrapped) without clipping taller fallback glyphs such as emoji or CJK.
    static func paragraphStyle(for font: NSFont) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        // TextKit 2 adds positive font leading on top of minimumLineHeight, while
        // lineHeight(for:) already includes it.
        style.minimumLineHeight = max(0, lineHeight(for: font) - Double(max(0, font.leading)))
        return style
    }
}
