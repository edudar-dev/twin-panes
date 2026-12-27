import Foundation

/// A 24-bit sRGB color stored as `0xRRGGBB`, used for optional editor color overrides.
public struct EditorRGBColor: Equatable, Hashable, Sendable {
    public let hex: UInt32

    public init(hex: UInt32) {
        self.hex = hex & 0x00FF_FFFF
    }

    public init?(hexString: String) {
        var trimmed = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("#") { trimmed.removeFirst() }
        guard trimmed.count == 6, let value = UInt32(trimmed, radix: 16) else { return nil }
        self.hex = value & 0x00FF_FFFF
    }

    public init(red: Double, green: Double, blue: Double) {
        func channel(_ value: Double) -> UInt32 {
            guard value.isFinite else { return 0 }
            let clamped = min(max(value, 0), 1)
            return UInt32((clamped * 255).rounded())
        }
        self.hex = (channel(red) << 16) | (channel(green) << 8) | channel(blue)
    }

    public var red: Double { Double((hex >> 16) & 0xFF) / 255 }
    public var green: Double { Double((hex >> 8) & 0xFF) / 255 }
    public var blue: Double { Double(hex & 0xFF) / 255 }

    public var hexString: String {
        String(format: "#%06X", hex)
    }

    /// Approximate sRGB relative luminance in `0...1` (WCAG 2.1).
    public var relativeLuminance: Double {
        func linearize(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
    }

    /// Black or white, whichever contrasts more with this color as a background.
    public var contrastingTextColor: EditorRGBColor {
        let black = EditorRGBColor(hex: 0x000000)
        let white = EditorRGBColor(hex: 0xFFFFFF)
        return contrastRatio(with: black) >= contrastRatio(with: white) ? black : white
    }

    /// This color moved `fraction` of the way to `other`, channel by channel in sRGB.
    public func mixed(with other: EditorRGBColor, fraction: Double) -> EditorRGBColor {
        func channel(_ from: Double, _ to: Double) -> Double { from + (to - from) * fraction }
        return EditorRGBColor(
            red: channel(red, other.red), green: channel(green, other.green),
            blue: channel(blue, other.blue))
    }

    /// WCAG 2.1 contrast ratio against `other`, in `1.0...21.0`.
    public func contrastRatio(with other: EditorRGBColor) -> Double {
        let l1 = max(relativeLuminance, other.relativeLuminance)
        let l2 = min(relativeLuminance, other.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }
}

/// Optional sRGB color overrides for editor surfaces. Any `nil` entry falls back to the
/// native Light/Dark-adaptive semantic `NSColor`.
public struct EditorColorOverrides: Equatable, Sendable {
    public var text: EditorRGBColor?
    public var background: EditorRGBColor?
    public var gutterText: EditorRGBColor?
    public var modifiedBytes: EditorRGBColor?
    public var findHighlight: EditorRGBColor?

    public init(
        text: EditorRGBColor? = nil,
        background: EditorRGBColor? = nil,
        gutterText: EditorRGBColor? = nil,
        modifiedBytes: EditorRGBColor? = nil,
        findHighlight: EditorRGBColor? = nil
    ) {
        self.text = text
        self.background = background
        self.gutterText = gutterText
        self.modifiedBytes = modifiedBytes
        self.findHighlight = findHighlight
    }

    public var isDefault: Bool {
        text == nil && background == nil && gutterText == nil && modifiedBytes == nil
            && findHighlight == nil
    }
}

/// Global editor and display preferences persisted across launches.
///
/// Safety bounds for `editableTextLimitMiB` (`1...64` MiB, default `16` MiB) are grounded
/// in TextKit 2 profiling (~6.5× memory multiplier: 16 MiB ≈ 109 MiB, 32 MiB ≈ 202 MiB,
/// 64 MiB ≈ ~416 MiB) so raising the limit stays within bounded per-tab memory.
public struct EditorSettings: Equatable, Sendable {
    public static let defaultFontSize: Double = 13
    public static let minFontSize: Double = 9
    public static let maxFontSize: Double = 32

    public static let bytesPerMiB: UInt64 = 1024 * 1024
    public static let defaultEditableTextLimitMiB: Int =
        Int(TextModeLimits.fileByteCount / bytesPerMiB)
    public static let minEditableTextLimitMiB: Int = 1
    public static let maxEditableTextLimitMiB: Int = 64

    public static let `default` = EditorSettings()

    /// Preferred monospaced font family or PostScript name; `nil` uses System Monospaced.
    public var fontName: String? {
        didSet { fontName = Self.valid(fontName: fontName) }
    }

    /// Editor font size in points, clamped to `9...32`.
    public var fontSize: Double {
        didSet { fontSize = Self.valid(fontSize: fontSize) }
    }

    /// Maximum file size (in MiB) opened in editable Text mode, clamped to `1...64`.
    public var editableTextLimitMiB: Int {
        didSet { editableTextLimitMiB = Self.valid(editableTextLimitMiB: editableTextLimitMiB) }
    }

    /// App-wide appearance mode (System, Light, or Dark).
    public var appearance: AppAppearance

    /// Selected built-in theme palette applied across browser, editors, syntax, and previews.
    public var theme: AppTheme

    /// Optional custom colors for editor surfaces; `nil` fields use the active theme's colors.
    public var colors: EditorColorOverrides

    public var editableTextByteLimit: UInt64 {
        UInt64(editableTextLimitMiB) * Self.bytesPerMiB
    }

    public init(
        fontName: String? = nil,
        fontSize: Double = EditorSettings.defaultFontSize,
        editableTextLimitMiB: Int = EditorSettings.defaultEditableTextLimitMiB,
        appearance: AppAppearance = .system,
        theme: AppTheme = .system,
        colors: EditorColorOverrides = EditorColorOverrides()
    ) {
        self.fontName = Self.valid(fontName: fontName)
        self.fontSize = Self.valid(fontSize: fontSize)
        self.editableTextLimitMiB = Self.valid(editableTextLimitMiB: editableTextLimitMiB)
        self.appearance = appearance
        self.theme = theme
        self.colors = colors
    }

    public static func valid(fontName: String?) -> String? {
        guard let trimmed = fontName?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    public static func valid(fontSize: Double) -> Double {
        guard fontSize.isFinite else { return defaultFontSize }
        let clamped = min(max(fontSize, minFontSize), maxFontSize)
        return (clamped * 2).rounded() / 2
    }

    public static func valid(editableTextLimitMiB: Int) -> Int {
        min(max(editableTextLimitMiB, minEditableTextLimitMiB), maxEditableTextLimitMiB)
    }
}
