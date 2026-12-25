import AppKit
import TwinPanesCore

/// The syntax colors of structured text and Markdown source highlighting, shared by
/// Quick View, editable Text mode, and the virtualized text viewer.
public enum StructuredSyntaxPalette {
    /// Returns an opaque syntax color for the default (System) theme that adapts to the
    /// current drawing appearance.
    public static func color(for kind: SyntaxTokenKind) -> NSColor {
        color(for: kind, theme: .system)
    }

    /// Returns an opaque syntax color for `kind` under `theme`, adapting automatically to
    /// Light and Dark drawing appearances.
    public static func color(for kind: SyntaxTokenKind, theme: AppTheme) -> NSColor {
        if let palette = theme.palette {
            let light = palette.light.syntax.color(for: kind)
            let dark = palette.dark.syntax.color(for: kind)
            return dynamicColor(light: light, dark: dark)
        }
        // System theme: Nord-inspired accents deepened in Light Mode for native text background.
        let shades: (light: UInt32, dark: UInt32)
        switch kind {
        case .key: shades = (0x466784, 0x81A1C1)
        case .string: shades = (0x526C42, 0xA3BE8C)
        case .number: shades = (0x806044, 0xD08770)
        case .keyword, .attribute: shades = (0x785B85, 0xB48EAD)
        case .tag, .columnAlt: shades = (0x3B706F, 0x8FBCBB)
        case .comment, .punctuation: return .secondaryLabelColor
        case .header: return .labelColor
        }
        return dynamicColor(
            light: EditorRGBColor(hex: shades.light), dark: EditorRGBColor(hex: shades.dark))
    }

    static func dynamicColor(
        light: EditorRGBColor, dark: EditorRGBColor, alpha: CGFloat = 1
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            let color = EditorAppearance.color(from: rgb)
            // `withAlphaComponent` on the dynamic color itself would fix one appearance.
            return alpha < 1 ? color.withAlphaComponent(alpha) : color
        }
    }
}
