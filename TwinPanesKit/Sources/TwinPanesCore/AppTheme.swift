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
    case nord
    case solarized
    case gruvbox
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
        case .nord: "Nord"
        case .solarized: "Solarized"
        case .gruvbox: "Gruvbox"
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
        case .nord: .nord
        case .solarized: .solarized
        case .gruvbox: .gruvbox
        case .highContrast: .highContrast
        }
    }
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

    public static let nord = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x2E3440),
            secondaryText: EditorRGBColor(hex: 0x4C566A),
            background: EditorRGBColor(hex: 0xECEFF4),
            alternateBackground: EditorRGBColor(hex: 0xE5E9F0),
            gutterText: EditorRGBColor(hex: 0x4C566A),
            gutterBackground: EditorRGBColor(hex: 0xE5E9F0),
            accent: EditorRGBColor(hex: 0x5E81AC),
            selection: EditorRGBColor(hex: 0xC8D6E8),
            selectionText: EditorRGBColor(hex: 0x2E3440),
            unfocusedSelection: EditorRGBColor(hex: 0xD8DEE9),
            modifiedBytes: EditorRGBColor(hex: 0x5E81AC),
            findHighlight: EditorRGBColor(hex: 0xEBCB8B),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x3B6289),
                string: EditorRGBColor(hex: 0x466837),
                number: EditorRGBColor(hex: 0x934B28),
                keyword: EditorRGBColor(hex: 0x78497C),
                tag: EditorRGBColor(hex: 0x2D6A6A),
                comment: EditorRGBColor(hex: 0x4C566A),
                header: EditorRGBColor(hex: 0x2E3440)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xECEFF4),
            secondaryText: EditorRGBColor(hex: 0xA5B1C2),
            background: EditorRGBColor(hex: 0x2E3440),
            alternateBackground: EditorRGBColor(hex: 0x353C4A),
            gutterText: EditorRGBColor(hex: 0x95A2B5),
            gutterBackground: EditorRGBColor(hex: 0x272C36),
            accent: EditorRGBColor(hex: 0x88C0D0),
            selection: EditorRGBColor(hex: 0x434C5E),
            selectionText: EditorRGBColor(hex: 0xECEFF4),
            unfocusedSelection: EditorRGBColor(hex: 0x3B4252),
            modifiedBytes: EditorRGBColor(hex: 0x88C0D0),
            findHighlight: EditorRGBColor(hex: 0xEBCB8B),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x81A1C1),
                string: EditorRGBColor(hex: 0xA3BE8C),
                number: EditorRGBColor(hex: 0xD08770),
                keyword: EditorRGBColor(hex: 0xB48EAD),
                tag: EditorRGBColor(hex: 0x8FBCBB),
                comment: EditorRGBColor(hex: 0x9BA7BC),
                header: EditorRGBColor(hex: 0xECEFF4)
            )
        )
    )

    public static let solarized = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x465A61),
            secondaryText: EditorRGBColor(hex: 0x586E75),
            background: EditorRGBColor(hex: 0xFDF6E3),
            alternateBackground: EditorRGBColor(hex: 0xEEE8D5),
            gutterText: EditorRGBColor(hex: 0x586E75),
            gutterBackground: EditorRGBColor(hex: 0xEEE8D5),
            accent: EditorRGBColor(hex: 0x268BD2),
            selection: EditorRGBColor(hex: 0xD5E2D9),
            selectionText: EditorRGBColor(hex: 0x073642),
            unfocusedSelection: EditorRGBColor(hex: 0xE5DFCC),
            modifiedBytes: EditorRGBColor(hex: 0x268BD2),
            findHighlight: EditorRGBColor(hex: 0xE5C76B),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x1E6FA8),
                string: EditorRGBColor(hex: 0x1D7A72),
                number: EditorRGBColor(hex: 0xB53E14),
                keyword: EditorRGBColor(hex: 0x6065B5),
                tag: EditorRGBColor(hex: 0x667A00),
                comment: EditorRGBColor(hex: 0x586E75),
                header: EditorRGBColor(hex: 0x073642)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xB5C2C2),
            secondaryText: EditorRGBColor(hex: 0x839496),
            background: EditorRGBColor(hex: 0x002B36),
            alternateBackground: EditorRGBColor(hex: 0x073642),
            gutterText: EditorRGBColor(hex: 0x839496),
            gutterBackground: EditorRGBColor(hex: 0x00212B),
            accent: EditorRGBColor(hex: 0x2AA198),
            selection: EditorRGBColor(hex: 0x164B58),
            selectionText: EditorRGBColor(hex: 0xFDF6E3),
            unfocusedSelection: EditorRGBColor(hex: 0x0B3C49),
            modifiedBytes: EditorRGBColor(hex: 0x268BD2),
            findHighlight: EditorRGBColor(hex: 0xB58900),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x4BA3E3),
                string: EditorRGBColor(hex: 0x2AA198),
                number: EditorRGBColor(hex: 0xE06C3A),
                keyword: EditorRGBColor(hex: 0x9196E6),
                tag: EditorRGBColor(hex: 0x97AA1E),
                comment: EditorRGBColor(hex: 0x839496),
                header: EditorRGBColor(hex: 0xFDF6E3)
            )
        )
    )

    public static let gruvbox = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x3C3836),
            secondaryText: EditorRGBColor(hex: 0x665C54),
            background: EditorRGBColor(hex: 0xFBF1C7),
            alternateBackground: EditorRGBColor(hex: 0xF2E5BC),
            gutterText: EditorRGBColor(hex: 0x665C54),
            gutterBackground: EditorRGBColor(hex: 0xEBDBB2),
            accent: EditorRGBColor(hex: 0x076678),
            selection: EditorRGBColor(hex: 0xD5C4A1),
            selectionText: EditorRGBColor(hex: 0x282828),
            unfocusedSelection: EditorRGBColor(hex: 0xE6D8B4),
            modifiedBytes: EditorRGBColor(hex: 0x076678),
            findHighlight: EditorRGBColor(hex: 0xFABD2F),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x076678),
                string: EditorRGBColor(hex: 0x595D0A),
                number: EditorRGBColor(hex: 0xAF3A03),
                keyword: EditorRGBColor(hex: 0x8F3F71),
                tag: EditorRGBColor(hex: 0x427B58),
                comment: EditorRGBColor(hex: 0x665C54),
                header: EditorRGBColor(hex: 0x282828)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xEBDBB2),
            secondaryText: EditorRGBColor(hex: 0xBDAE93),
            background: EditorRGBColor(hex: 0x282828),
            alternateBackground: EditorRGBColor(hex: 0x32302F),
            gutterText: EditorRGBColor(hex: 0xA89984),
            gutterBackground: EditorRGBColor(hex: 0x1D2021),
            accent: EditorRGBColor(hex: 0x83A598),
            selection: EditorRGBColor(hex: 0x504945),
            selectionText: EditorRGBColor(hex: 0xFBF1C7),
            unfocusedSelection: EditorRGBColor(hex: 0x3C3836),
            modifiedBytes: EditorRGBColor(hex: 0x83A598),
            findHighlight: EditorRGBColor(hex: 0xD79921),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x83A598),
                string: EditorRGBColor(hex: 0xB8BB26),
                number: EditorRGBColor(hex: 0xFE8019),
                keyword: EditorRGBColor(hex: 0xD3869B),
                tag: EditorRGBColor(hex: 0x8EC07C),
                comment: EditorRGBColor(hex: 0xA89984),
                header: EditorRGBColor(hex: 0xFBF1C7)
            )
        )
    )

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
