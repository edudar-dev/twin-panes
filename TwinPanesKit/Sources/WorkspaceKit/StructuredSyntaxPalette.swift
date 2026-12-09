import AppKit
import TwinPanesCore

/// The syntax colors of structured text, shared by Quick View and the virtualized text
/// viewer, which sit in modules that can't import each other.
public enum StructuredSyntaxPalette {
    /// Returns an opaque syntax color that adapts to the drawing appearance.
    public static func color(for kind: SyntaxTokenKind) -> NSColor {
        // Nord-inspired accents, deepened in Light Mode for the native text background.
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
        return NSColor(name: nil) { appearance in
            let hex =
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? shades.dark : shades.light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }
}
