import AppKit
import TwinPanesCore

/// Resolved AppKit colors for editor surfaces. Unoverridden roles keep semantic `NSColor`s
/// so they adapt automatically to Light and Dark Mode.
public struct EditorColors: Equatable, Sendable {
    public let text: NSColor
    public let hexText: NSColor
    public let background: NSColor
    public let gutterText: NSColor
    public let modifiedBytes: NSColor
    public let findHighlight: NSColor
    public let findHighlightText: NSColor

    public static let system = EditorColors(overrides: EditorColorOverrides())

    public init(overrides: EditorColorOverrides) {
        let customText = overrides.text.map(EditorAppearance.color(from:))
        self.text = customText ?? .textColor
        self.hexText = customText ?? .labelColor
        self.background =
            overrides.background.map(EditorAppearance.color(from:)) ?? .textBackgroundColor
        self.gutterText =
            overrides.gutterText.map(EditorAppearance.color(from:)) ?? .secondaryLabelColor
        self.modifiedBytes =
            overrides.modifiedBytes.map(EditorAppearance.color(from:)) ?? .controlAccentColor
        if let highlight = overrides.findHighlight {
            self.findHighlight = EditorAppearance.color(from: highlight)
            self.findHighlightText = highlight.relativeLuminance < 0.45 ? .white : .black
        } else {
            self.findHighlight = .findHighlightColor
            self.findHighlightText = .black
        }
    }
}

/// Resolves `EditorSettings` into AppKit `NSFont` and `EditorColors` values.
@MainActor
public enum EditorAppearance {
    /// Resolves the configured editor font, falling back to System Monospaced when unset
    /// or unavailable on this machine.
    public static func font(for settings: EditorSettings, sizeOffset: CGFloat = 0) -> NSFont {
        let size = max(
            CGFloat(EditorSettings.minFontSize),
            CGFloat(settings.fontSize) + sizeOffset)
        if let name = settings.fontName {
            if let exact = NSFont(name: name, size: size) { return exact }
            if let family = NSFontManager.shared.font(
                withFamily: name, traits: [], weight: 5, size: size)
            {
                return family
            }
        }
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    public static func colors(for settings: EditorSettings) -> EditorColors {
        EditorColors(overrides: settings.colors)
    }

    public nonisolated static func color(from rgb: EditorRGBColor) -> NSColor {
        NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }

    public nonisolated static func rgbColor(from color: NSColor) -> EditorRGBColor? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        return EditorRGBColor(
            red: Double(srgb.redComponent),
            green: Double(srgb.greenComponent),
            blue: Double(srgb.blueComponent))
    }

    /// Sorted list of installed fixed-pitch font families suitable for editor views.
    public static func availableMonospacedFontFamilies() -> [String] {
        let manager = NSFontManager.shared
        var families: Set<String> = []
        for postScriptName in manager.availableFontNames(with: .fixedPitchFontMask) ?? [] {
            guard let font = NSFont(name: postScriptName, size: 13),
                let family = font.familyName,
                !family.hasPrefix(".")
            else { continue }
            families.insert(family)
        }
        return families.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
