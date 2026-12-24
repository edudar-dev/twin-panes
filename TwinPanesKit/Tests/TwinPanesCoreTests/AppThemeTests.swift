import Foundation
import Testing

@testable import TwinPanesCore

@Suite("AppTheme & Appearance")
struct AppThemeTests {
    /// The themes held to the long-session contrast minimums. Listed by exclusion, so that a
    /// theme added later is covered without being added here.
    static let calmThemes = AppTheme.allCases.filter {
        ![.system, .highContrast].contains($0)
    }

    @Test("Calm themes meet the long-session contrast minimums", arguments: calmThemes)
    func calmThemeContrast(theme: AppTheme) throws {
        let textMinimum = 7.0
        let secondaryMinimum = 4.5
        let palette = try #require(theme.palette)
        for (polarity, surface) in [("light", palette.light), ("dark", palette.dark)] {
            func expect(
                _ color: EditorRGBColor, on background: EditorRGBColor, atLeast minimum: Double,
                _ role: String
            ) {
                let ratio = color.contrastRatio(with: background)
                #expect(ratio >= minimum, "\(polarity) \(role): \(ratio) < \(minimum)")
            }
            let surfaces = [
                ("background", surface.background),
                ("alternate row", surface.alternateBackground),
                ("window", surface.gutterBackground),
                ("inactive selection", surface.unfocusedSelection),
            ]
            for (name, background) in surfaces {
                expect(surface.text, on: background, atLeast: textMinimum, "text on \(name)")
                expect(
                    surface.secondaryText, on: background, atLeast: secondaryMinimum,
                    "secondary text on \(name)")
            }
            expect(
                surface.selectionText, on: surface.selection, atLeast: textMinimum,
                "text on selection")
            expect(
                surface.text, on: surface.selection, atLeast: textMinimum,
                "uncolored text on selection")
            expect(
                surface.gutterText, on: surface.gutterBackground, atLeast: secondaryMinimum,
                "gutter text")
            for kind in SyntaxTokenKind.allCases {
                expect(
                    surface.syntax.color(for: kind), on: surface.background,
                    atLeast: secondaryMinimum, "\(kind) syntax")
            }
        }
    }

    /// Ledger separates tokens by two hues only; these three read as plain text.
    @Test("Ledger draws keys, keywords and headers in the text color")
    func ledgerKeepsKeysKeywordsAndHeadersPlain() throws {
        let palette = try #require(AppTheme.ledger.palette)
        for surface in [palette.light, palette.dark] {
            for kind in [SyntaxTokenKind.key, .keyword, .attribute, .header] {
                #expect(surface.syntax.color(for: kind) == surface.text, "\(kind)")
            }
        }
    }

    @Test("Only Indigo restyles the panes, and it alone has a second accent")
    func onlyIndigoRestylesThePanes() {
        for theme in AppTheme.allCases {
            #expect(theme.restylesPanes == (theme == .indigo), "\(theme)")
            for surface in [theme.palette?.light, theme.palette?.dark].compactMap({ $0 }) {
                #expect((surface.secondaryAccent != nil) == theme.restylesPanes, "\(theme)")
            }
        }
    }

    @Test("Only a theme that restyles the panes has a hairline")
    func onlyIndigoHasAHairline() throws {
        for theme in AppTheme.allCases {
            for surface in [theme.palette?.light, theme.palette?.dark].compactMap({ $0 }) {
                #expect((surface.hairline != nil) == theme.restylesPanes, "\(theme)")
            }
        }
        let palette = try #require(AppTheme.indigo.palette)
        #expect(palette.light.hairline == EditorRGBColor(hex: 0xCDD2E4))
        #expect(palette.dark.hairline == EditorRGBColor(hex: 0x383F5D))
    }

    @Test("Footer text and progress fills read on what they're drawn on under Indigo")
    func barContrast() throws {
        let textMinimum = 4.5
        let graphicMinimum = 3.0
        let palette = try #require(AppTheme.indigo.palette)
        for surface in [palette.light, palette.dark] {
            let track = try #require(surface.hairline)
            #expect(
                surface.secondaryText.contrastRatio(with: surface.gutterBackground) >= textMinimum)
            #expect(surface.accent.contrastRatio(with: track) >= graphicMinimum)
        }
    }

    @Test("A second accent reads as a name on every row it can be drawn on")
    func secondAccentContrast() throws {
        let readableMinimum = 4.5
        let palette = try #require(AppTheme.indigo.palette)
        for surface in [palette.light, palette.dark] {
            let accent = try #require(surface.secondaryAccent)
            for background in [
                surface.background, surface.alternateBackground, surface.unfocusedSelection,
            ] {
                #expect(accent.contrastRatio(with: background) >= readableMinimum)
            }
        }
    }

    @Test("Every named theme meets readable contrast ratios in both Light and Dark variants")
    func namedThemeContrast() {
        let namedThemes = AppTheme.allCases.filter { $0 != .system }
        #expect(!namedThemes.isEmpty)
        for theme in namedThemes {
            guard let palette = theme.palette else {
                Issue.record("\(theme) should provide a ThemePalette")
                continue
            }
            for (polarity, surface) in [("light", palette.light), ("dark", palette.dark)] {
                let textRatio = surface.text.contrastRatio(with: surface.background)
                #expect(
                    textRatio >= 4.5,
                    "\(theme.rawValue)/\(polarity) text contrast \(textRatio) < 4.5")
                let altTextRatio = surface.text.contrastRatio(with: surface.alternateBackground)
                #expect(
                    altTextRatio >= 4.5,
                    "\(theme.rawValue)/\(polarity) alt-row text contrast \(altTextRatio) < 4.5")
                let selRatio = surface.selectionText.contrastRatio(with: surface.selection)
                #expect(
                    selRatio >= 4.5,
                    "\(theme.rawValue)/\(polarity) selection contrast \(selRatio) < 4.5")
                let secondaryRatio = surface.secondaryText.contrastRatio(with: surface.background)
                #expect(
                    secondaryRatio >= 4.0,
                    "\(theme.rawValue)/\(polarity) secondary contrast \(secondaryRatio) < 4.0")
                let gutterRatio = surface.gutterText.contrastRatio(with: surface.gutterBackground)
                #expect(
                    gutterRatio >= 4.0,
                    "\(theme.rawValue)/\(polarity) gutter contrast \(gutterRatio) < 4.0")
                for kind in [
                    SyntaxTokenKind.key, .string, .number, .keyword, .attribute, .tag, .columnAlt,
                    .comment, .punctuation, .header,
                ] {
                    let tokenColor = surface.syntax.color(for: kind)
                    let syntaxRatio = tokenColor.contrastRatio(with: surface.background)
                    #expect(
                        syntaxRatio >= 3.0,
                        "\(theme.rawValue)/\(polarity) \(kind) syntax contrast \(syntaxRatio) < 3.0"
                    )
                }
            }
        }
    }

    @Test(
        "A saved removed theme loads as System and keeps the other settings",
        arguments: ["nord", "solarized", "gruvbox"])
    @MainActor
    func savedRemovedThemeLoadsAsSystem(stored: String) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("theme-prefs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suitePath = dir.appendingPathComponent("prefs.plist").path
        let defaults = try #require(UserDefaults(suiteName: suitePath))

        let earlier = EditorPreferences(defaults: defaults)
        earlier.settings.appearance = .dark
        earlier.settings.fontName = "Menlo-Regular"
        earlier.settings.fontSize = 15
        earlier.settings.colors = EditorColorOverrides(
            text: EditorRGBColor(hex: 0x112233),
            background: EditorRGBColor(hex: 0xF0E0D0),
            gutterText: EditorRGBColor(hex: 0x445566),
            modifiedBytes: EditorRGBColor(hex: 0x778899),
            findHighlight: EditorRGBColor(hex: 0xAABBCC))
        let kept = earlier.settings
        #expect(kept.theme == .system)
        defaults.set(stored, forKey: EditorPreferences.themeKey)

        let launched = EditorPreferences(defaults: defaults)

        #expect(launched.settings == kept)
    }

    @Test("System theme has nil custom palette")
    func systemThemePaletteIsNil() {
        #expect(AppTheme.system.palette == nil)
    }

    @Test("Appearance and theme persist in UserDefaults and fall back on invalid values")
    @MainActor
    func appearanceAndThemePersistence() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("theme-prefs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suitePath = dir.appendingPathComponent("prefs.plist").path
        let defaults = try #require(UserDefaults(suiteName: suitePath))

        let prefs = EditorPreferences(defaults: defaults)
        #expect(prefs.settings.appearance == .system)
        #expect(prefs.settings.theme == .system)

        prefs.settings.appearance = .dark
        prefs.settings.theme = .harbor

        let reloaded = EditorPreferences(defaults: defaults)
        #expect(reloaded.settings.appearance == .dark)
        #expect(reloaded.settings.theme == .harbor)

        // Malformed values fall back to .system.
        defaults.set("neon-invalid", forKey: EditorPreferences.themeKey)
        defaults.set("sepia-invalid", forKey: EditorPreferences.appearanceKey)
        let fallback = EditorPreferences(defaults: defaults)
        #expect(fallback.settings.appearance == .system)
        #expect(fallback.settings.theme == .system)

        // Reset restores both to .system.
        reloaded.resetToDefaults()
        #expect(reloaded.settings.appearance == .system)
        #expect(reloaded.settings.theme == .system)
    }
}

@Suite("Color mixing")
struct EditorRGBColorMixingTests {
    @Test func mixingMovesEachChannelTowardTheOtherColor() {
        let from = EditorRGBColor(hex: 0x000000)
        let to = EditorRGBColor(hex: 0x64C8FF)
        #expect(from.mixed(with: to, fraction: 0) == from)
        #expect(from.mixed(with: to, fraction: 0.5) == EditorRGBColor(hex: 0x326480))
        #expect(from.mixed(with: to, fraction: 1) == to)
    }
}
