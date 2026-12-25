import AppKit
import TwinPanesCore

extension AppAppearance {
    /// AppKit appearance corresponding to this preference; `nil` follows macOS appearance.
    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Cached dynamic `NSColor` set for a built-in `AppTheme` so value equality is stable and
/// drawing never allocates new dynamic-color providers.
private struct ResolvedThemeColors: Sendable {
    let text: NSColor
    let secondaryText: NSColor
    let background: NSColor
    let alternateBackground: NSColor
    let gutterText: NSColor
    let gutterBackground: NSColor
    let accent: NSColor
    let secondaryAccent: NSColor?
    let selection: NSColor
    let selectionText: NSColor
    let unfocusedSelection: NSColor
    let modifiedBytes: NSColor
    let findHighlight: NSColor
    let findHighlightText: NSColor
    /// How the panes are marked, under a theme with a second accent to mark the target.
    let activePane: PaneRoleStyle?
    let targetPane: PaneRoleStyle?

    /// Under a theme with a hairline, which restyles the bars.
    let barStyle: BarStyle?
    /// Under a theme with the colors of raised controls, which restyles the function-key bar.
    let keycapStyle: KeycapStyle?

    /// How much of its color the target pane's stripe keeps.
    private static let targetStripeAlpha = 0.45
    /// How far a role label moves from its accent toward the text color; the light orange
    /// is otherwise too pale to read at its size.
    private static let activeInkShift = 0.4
    private static let targetInkShift = 0.3

    init(palette: ThemePalette) {
        func pair(_ path: KeyPath<ThemeSurfaceColors, EditorRGBColor>) -> NSColor {
            StructuredSyntaxPalette.dynamicColor(
                light: palette.light[keyPath: path], dark: palette.dark[keyPath: path])
        }
        self.text = pair(\.text)
        self.secondaryText = pair(\.secondaryText)
        self.background = pair(\.background)
        self.alternateBackground = pair(\.alternateBackground)
        self.gutterText = pair(\.gutterText)
        self.gutterBackground = pair(\.gutterBackground)
        self.accent = pair(\.accent)
        if let light = palette.light.secondaryAccent, let dark = palette.dark.secondaryAccent {
            self.secondaryAccent = StructuredSyntaxPalette.dynamicColor(light: light, dark: dark)
        } else {
            self.secondaryAccent = nil
        }
        self.selection = pair(\.selection)
        self.selectionText = pair(\.selectionText)
        self.unfocusedSelection = pair(\.unfocusedSelection)
        self.modifiedBytes = pair(\.modifiedBytes)
        self.findHighlight = pair(\.findHighlight)
        let lightText: EditorRGBColor =
            palette.light.findHighlight.relativeLuminance < 0.45
            ? EditorRGBColor(hex: 0xFFFFFF) : EditorRGBColor(hex: 0x000000)
        let darkText: EditorRGBColor =
            palette.dark.findHighlight.relativeLuminance < 0.45
            ? EditorRGBColor(hex: 0xFFFFFF) : EditorRGBColor(hex: 0x000000)
        self.findHighlightText = StructuredSyntaxPalette.dynamicColor(
            light: lightText, dark: darkText)
        if let light = palette.light.secondaryAccent, let dark = palette.dark.secondaryAccent {
            self.activePane = Self.paneStyle(
                .active, light: (palette.light.accent, palette.light.text),
                dark: (palette.dark.accent, palette.dark.text))
            self.targetPane = Self.paneStyle(
                .target, light: (light, palette.light.text), dark: (dark, palette.dark.text))
        } else {
            self.activePane = nil
            self.targetPane = nil
        }
        if let light = palette.light.hairline, let dark = palette.dark.hairline {
            self.barStyle = BarStyle(
                text: self.secondaryText,
                hairline: StructuredSyntaxPalette.dynamicColor(light: light, dark: dark),
                accent: self.accent)
        } else {
            self.barStyle = nil
        }
        func optionalPair(_ path: KeyPath<ThemeSurfaceColors, EditorRGBColor?>) -> NSColor? {
            guard let light = palette.light[keyPath: path], let dark = palette.dark[keyPath: path]
            else { return nil }
            return StructuredSyntaxPalette.dynamicColor(light: light, dark: dark)
        }
        if let face = optionalPair(\.elevated), let hairline = optionalPair(\.hairline),
            let number = self.secondaryAccent
        {
            self.keycapStyle = KeycapStyle(
                face: face, hairline: hairline, number: number, title: self.text,
                accent: self.accent)
        } else {
            self.keycapStyle = nil
        }
    }

    private static func paneStyle(
        _ role: PaneRole, light: (accent: EditorRGBColor, text: EditorRGBColor),
        dark: (accent: EditorRGBColor, text: EditorRGBColor)
    ) -> PaneRoleStyle {
        let dot = StructuredSyntaxPalette.dynamicColor(light: light.accent, dark: dark.accent)
        let stripe =
            role == .active
            ? dot
            : StructuredSyntaxPalette.dynamicColor(
                light: light.accent, dark: dark.accent, alpha: targetStripeAlpha)
        let shift = role == .active ? activeInkShift : targetInkShift
        let ink = StructuredSyntaxPalette.dynamicColor(
            light: light.accent.mixed(with: light.text, fraction: shift),
            dark: dark.accent.mixed(with: dark.text, fraction: shift))
        return PaneRoleStyle(role: role, dot: dot, stripe: stripe, ink: ink)
    }

    private static let byTheme = Dictionary(
        uniqueKeysWithValues: AppTheme.allCases.compactMap { theme in
            theme.palette.map { (theme, ResolvedThemeColors(palette: $0)) }
        })

    static func forTheme(_ theme: AppTheme) -> ResolvedThemeColors? {
        byTheme[theme]
    }
}

/// Resolved AppKit colors for the file browser list and cells. For `.system`, native
/// semantic colors and standard AppKit selection emphasis are used.
public struct BrowserColors: Equatable, Sendable {
    public let theme: AppTheme
    public let background: NSColor
    public let alternateBackground: NSColor
    public let text: NSColor
    public let secondaryText: NSColor
    /// Custom selection background for non-system themes; `nil` lets AppKit draw native selection.
    public let selection: NSColor?
    public let selectionText: NSColor
    public let unfocusedSelection: NSColor?
    /// Folder names under a theme that restyles the panes; `nil` colors them as other names.
    public let folderText: NSColor?
    /// The bar on a selected row's leading edge in the active pane under such a theme.
    public let selectionBar: NSColor?
    /// That bar in the inactive pane.
    public let unfocusedSelectionBar: NSColor?

    public static let system = BrowserColors(theme: .system)

    public init(theme: AppTheme) {
        self.theme = theme
        if let resolved = ResolvedThemeColors.forTheme(theme) {
            self.background = resolved.background
            self.alternateBackground = resolved.alternateBackground
            self.text = resolved.text
            self.secondaryText = resolved.secondaryText
            self.selection = resolved.selection
            self.selectionText = resolved.selectionText
            self.unfocusedSelection = resolved.unfocusedSelection
            self.folderText = resolved.secondaryAccent
            self.selectionBar = theme.restylesPanes ? resolved.accent : nil
            self.unfocusedSelectionBar = resolved.secondaryAccent
        } else {
            let alternating = NSColor.alternatingContentBackgroundColors
            self.background = alternating.first ?? .textBackgroundColor
            self.alternateBackground = alternating.count > 1 ? alternating[1] : self.background
            self.text = .labelColor
            self.secondaryText = .secondaryLabelColor
            self.selection = nil
            self.selectionText = .alternateSelectedControlTextColor
            self.unfocusedSelection = nil
            self.folderText = nil
            self.selectionBar = nil
            self.unfocusedSelectionBar = nil
        }
    }

    public func stripe(forRow row: Int) -> NSColor {
        row.isMultiple(of: 2) ? background : alternateBackground
    }
}

extension PaneRoleStyle {
    /// `nil` under a theme that leaves the panes as they are.
    public init?(role: PaneRole, theme: AppTheme) {
        let resolved = theme.restylesPanes ? ResolvedThemeColors.forTheme(theme) : nil
        guard let style = role == .active ? resolved?.activePane : resolved?.targetPane else {
            return nil
        }
        self = style
    }
}

/// How a theme that restyles the panes draws footers and progress bars (#233,
/// docs/spec/workspace.md#window-chrome-and-themes).
public struct BarStyle: Equatable, Sendable {
    /// Footer text.
    public let text: NSColor
    /// The line parting a footer from its pane, and the track of a progress bar.
    public let hairline: NSColor
    /// What a progress bar fills its track with.
    public let accent: NSColor

    fileprivate init(text: NSColor, hairline: NSColor, accent: NSColor) {
        self.text = text
        self.hairline = hairline
        self.accent = accent
    }

    /// `nil` under a theme that leaves the bars as they are.
    public init?(theme: AppTheme) {
        guard theme.restylesPanes, let style = ResolvedThemeColors.forTheme(theme)?.barStyle
        else { return nil }
        self = style
    }
}

/// How a theme that restyles the panes draws the function-key bar as keycaps (#233,
/// docs/spec/workspace.md#window-chrome-and-themes).
public struct KeycapStyle: Equatable, Sendable {
    /// The surface of a cap.
    public let face: NSColor
    /// A cap's border, and the line parting the bar from what is above it.
    public let hairline: NSColor
    /// The F-key's name.
    public let number: NSColor
    /// The command's title.
    public let title: NSColor
    /// The border, key name and title of an accented command's cap.
    public let accent: NSColor

    fileprivate init(
        face: NSColor, hairline: NSColor, number: NSColor, title: NSColor, accent: NSColor
    ) {
        self.face = face
        self.hairline = hairline
        self.number = number
        self.title = title
        self.accent = accent
    }

    /// `nil` under a theme that leaves the bar as it is.
    public init?(theme: AppTheme) {
        guard theme.restylesPanes, let style = ResolvedThemeColors.forTheme(theme)?.keycapStyle
        else { return nil }
        self = style
    }
}

/// Content that draws bars but can't read the theme from its own window, such as the
/// Activity popover, so the main frame hands it the style.
@MainActor
public protocol BarStyleShowing: AnyObject {
    /// `nil` under a theme that leaves the bars as they are.
    func showBarStyle(_ style: BarStyle?)
}

/// Resolved AppKit colors for editor surfaces. Individual color overrides layer on top of
/// the active `AppTheme`; unoverridden roles inherit the theme (or native Light/Dark-adaptive
/// semantic `NSColor`s for `.system`).
public struct EditorColors: Equatable, Sendable {
    public let theme: AppTheme
    public let text: NSColor
    public let hexText: NSColor
    public let background: NSColor
    public let gutterText: NSColor
    public let gutterBackground: NSColor
    public let accent: NSColor
    public let selection: NSColor
    public let unfocusedSelection: NSColor
    public let modifiedBytes: NSColor
    public let findHighlight: NSColor
    public let findHighlightText: NSColor

    public static let system = EditorColors(theme: .system, overrides: EditorColorOverrides())

    public init(theme: AppTheme = .system, overrides: EditorColorOverrides) {
        self.theme = theme
        let base = ResolvedThemeColors.forTheme(theme)
        let customText = overrides.text.map(EditorAppearance.color(from:))
        self.text = customText ?? base?.text ?? .textColor
        self.hexText = customText ?? base?.text ?? .labelColor
        self.background =
            overrides.background.map(EditorAppearance.color(from:))
            ?? base?.background ?? .textBackgroundColor
        self.gutterText =
            overrides.gutterText.map(EditorAppearance.color(from:))
            ?? base?.gutterText ?? .secondaryLabelColor
        self.gutterBackground = base?.gutterBackground ?? .windowBackgroundColor
        self.accent = base?.accent ?? .controlAccentColor
        self.selection = base?.selection ?? .selectedTextBackgroundColor
        self.unfocusedSelection =
            base?.unfocusedSelection ?? .unemphasizedSelectedTextBackgroundColor
        self.modifiedBytes =
            overrides.modifiedBytes.map(EditorAppearance.color(from:))
            ?? base?.modifiedBytes ?? .controlAccentColor
        if let highlight = overrides.findHighlight {
            self.findHighlight = EditorAppearance.color(from: highlight)
            self.findHighlightText = highlight.relativeLuminance < 0.45 ? .white : .black
        } else if let base {
            self.findHighlight = base.findHighlight
            self.findHighlightText = base.findHighlightText
        } else {
            self.findHighlight = .findHighlightColor
            self.findHighlightText = .black
        }
    }

    public func syntaxColor(for kind: SyntaxTokenKind) -> NSColor {
        StructuredSyntaxPalette.color(for: kind, theme: theme)
    }
}

/// Resolves `EditorSettings` into AppKit `NSFont`, `EditorColors`, and `BrowserColors` values.
@MainActor
public enum EditorAppearance {
    /// Resolves the configured editor font, falling back to System Monospaced when unset
    /// or unavailable on this machine.
    public static func font(
        for settings: EditorSettings, sizeOffset: CGFloat = 0, zoom: ViewerZoom = .actualSize
    ) -> NSFont {
        let baseSize = max(
            CGFloat(EditorSettings.minFontSize),
            CGFloat(settings.fontSize) + sizeOffset)
        let size = CGFloat(zoom.scaledFontSize(base: Double(baseSize)))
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
        EditorColors(theme: settings.theme, overrides: settings.colors)
    }

    public static func browserColors(for settings: EditorSettings) -> BrowserColors {
        BrowserColors(theme: settings.theme)
    }

    /// The surface behind the main window's chrome: title bar, sidebar, bars, headers
    /// and footers.
    public static func chromeBackground(for theme: AppTheme) -> NSColor {
        ResolvedThemeColors.forTheme(theme)?.gutterBackground ?? .windowBackgroundColor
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
