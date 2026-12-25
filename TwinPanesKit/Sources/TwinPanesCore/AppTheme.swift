import Foundation

/// App-wide appearance preference controlling whether Twin Panes follows macOS appearance
/// or locks to Light or Dark Mode.
public enum AppAppearance: String, CaseIterable, Equatable, Hashable, Sendable {
    case system
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// Built-in coherent color themes applied across browser, editors, syntax highlighting,
/// selections, and previews. Every non-system theme defines both Light and Dark variants.
public enum AppTheme: String, CaseIterable, Equatable, Hashable, Sendable {
    case system
    case paper
    case graphite
    case harbor
    case ledger
    case lichen
    case kiln
    case indigo
    case highContrast

    public var displayName: String {
        switch self {
        case .system: "System"
        case .paper: "Paper"
        case .graphite: "Graphite"
        case .harbor: "Harbor"
        case .ledger: "Ledger"
        case .lichen: "Lichen"
        case .kiln: "Kiln"
        case .indigo: "Indigo"
        case .highContrast: "High Contrast"
        }
    }

    /// Concrete Light and Dark surface/syntax palettes for named themes; `nil` for `.system`,
    /// which resolves to native macOS semantic colors and the default muted syntax palette.
    public var palette: ThemePalette? {
        switch self {
        case .system: nil
        case .paper: .paper
        case .graphite: .graphite
        case .harbor: .harbor
        case .ledger: .ledger
        case .lichen: .lichen
        case .kiln: .kiln
        case .indigo: .indigo
        case .highContrast: .highContrast
        }
    }

    /// Whether the theme restyles the panes as well as coloring them (#233). The others
    /// keep the app's usual look, and there is no separate style setting.
    public var restylesPanes: Bool { self == .indigo }
}

/// Syntax highlighting colors for one theme polarity (Light or Dark).
public struct ThemeSyntaxColors: Equatable, Hashable, Sendable {
    public let key: EditorRGBColor
    public let string: EditorRGBColor
    public let number: EditorRGBColor
    public let keyword: EditorRGBColor
    public let tag: EditorRGBColor
    public let comment: EditorRGBColor
    public let header: EditorRGBColor

    public init(
        key: EditorRGBColor,
        string: EditorRGBColor,
        number: EditorRGBColor,
        keyword: EditorRGBColor,
        tag: EditorRGBColor,
        comment: EditorRGBColor,
        header: EditorRGBColor
    ) {
        self.key = key
        self.string = string
        self.number = number
        self.keyword = keyword
        self.tag = tag
        self.comment = comment
        self.header = header
    }

    public func color(for kind: SyntaxTokenKind) -> EditorRGBColor {
        switch kind {
        case .key: key
        case .string: string
        case .number: number
        case .keyword, .attribute: keyword
        case .tag, .columnAlt: tag
        case .comment, .punctuation: comment
        case .header: header
        }
    }
}

/// Complete color specification for one polarity (Light or Dark) of a named `AppTheme`.
public struct ThemeSurfaceColors: Equatable, Hashable, Sendable {
    public let text: EditorRGBColor
    public let secondaryText: EditorRGBColor
    public let background: EditorRGBColor
    public let alternateBackground: EditorRGBColor
    public let gutterText: EditorRGBColor
    public let gutterBackground: EditorRGBColor
    public let accent: EditorRGBColor
    /// The second accent of a theme that restyles the panes, marking folder names and the
    /// inactive pane; `nil` in the others.
    public let secondaryAccent: EditorRGBColor?
    /// The thin line parting the restyled surfaces and the track of a progress bar, in a
    /// theme that restyles the panes; `nil` in the others.
    public let hairline: EditorRGBColor?
    /// The surface of a raised control in a theme that restyles the panes; `nil` in the
    /// others.
    public let elevated: EditorRGBColor?
    public let selection: EditorRGBColor
    public let selectionText: EditorRGBColor
    public let unfocusedSelection: EditorRGBColor
    public let modifiedBytes: EditorRGBColor
    public let findHighlight: EditorRGBColor
    public let syntax: ThemeSyntaxColors

    public init(
        text: EditorRGBColor,
        secondaryText: EditorRGBColor,
        background: EditorRGBColor,
        alternateBackground: EditorRGBColor,
        gutterText: EditorRGBColor,
        gutterBackground: EditorRGBColor,
        accent: EditorRGBColor,
        secondaryAccent: EditorRGBColor? = nil,
        hairline: EditorRGBColor? = nil,
        elevated: EditorRGBColor? = nil,
        selection: EditorRGBColor,
        selectionText: EditorRGBColor,
        unfocusedSelection: EditorRGBColor,
        modifiedBytes: EditorRGBColor,
        findHighlight: EditorRGBColor,
        syntax: ThemeSyntaxColors
    ) {
        self.text = text
        self.secondaryText = secondaryText
        self.background = background
        self.alternateBackground = alternateBackground
        self.gutterText = gutterText
        self.gutterBackground = gutterBackground
        self.accent = accent
        self.secondaryAccent = secondaryAccent
        self.hairline = hairline
        self.elevated = elevated
        self.selection = selection
        self.selectionText = selectionText
        self.unfocusedSelection = unfocusedSelection
        self.modifiedBytes = modifiedBytes
        self.findHighlight = findHighlight
        self.syntax = syntax
    }
}

/// Paired Light and Dark palettes for a built-in `AppTheme`.
public struct ThemePalette: Equatable, Hashable, Sendable {
    public let light: ThemeSurfaceColors
    public let dark: ThemeSurfaceColors

    public init(light: ThemeSurfaceColors, dark: ThemeSurfaceColors) {
        self.light = light
        self.dark = dark
    }

    public static let highContrast = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x000000),
            secondaryText: EditorRGBColor(hex: 0x3A3A3C),
            background: EditorRGBColor(hex: 0xFFFFFF),
            alternateBackground: EditorRGBColor(hex: 0xF2F2F7),
            gutterText: EditorRGBColor(hex: 0x3A3A3C),
            gutterBackground: EditorRGBColor(hex: 0xEFEFF4),
            accent: EditorRGBColor(hex: 0x0040DD),
            selection: EditorRGBColor(hex: 0xB3D4FF),
            selectionText: EditorRGBColor(hex: 0x000000),
            unfocusedSelection: EditorRGBColor(hex: 0xD8D8E0),
            modifiedBytes: EditorRGBColor(hex: 0x0040DD),
            findHighlight: EditorRGBColor(hex: 0xFFE600),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x003B99),
                string: EditorRGBColor(hex: 0x005F1E),
                number: EditorRGBColor(hex: 0x9A2B00),
                keyword: EditorRGBColor(hex: 0x6B0099),
                tag: EditorRGBColor(hex: 0x005D66),
                comment: EditorRGBColor(hex: 0x48484A),
                header: EditorRGBColor(hex: 0x000000)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xFFFFFF),
            secondaryText: EditorRGBColor(hex: 0xD1D1D6),
            background: EditorRGBColor(hex: 0x000000),
            alternateBackground: EditorRGBColor(hex: 0x141418),
            gutterText: EditorRGBColor(hex: 0xC7C7CC),
            gutterBackground: EditorRGBColor(hex: 0x0D0D10),
            accent: EditorRGBColor(hex: 0x5AC8FA),
            selection: EditorRGBColor(hex: 0x1F4E8C),
            selectionText: EditorRGBColor(hex: 0xFFFFFF),
            unfocusedSelection: EditorRGBColor(hex: 0x2C2C32),
            modifiedBytes: EditorRGBColor(hex: 0x5AC8FA),
            findHighlight: EditorRGBColor(hex: 0xFFD60A),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x70C8FF),
                string: EditorRGBColor(hex: 0x6CE88D),
                number: EditorRGBColor(hex: 0xFF9F66),
                keyword: EditorRGBColor(hex: 0xE09EFF),
                tag: EditorRGBColor(hex: 0x66F0E6),
                comment: EditorRGBColor(hex: 0xAEAEB2),
                header: EditorRGBColor(hex: 0xFFFFFF)
            )
        )
    )
}
