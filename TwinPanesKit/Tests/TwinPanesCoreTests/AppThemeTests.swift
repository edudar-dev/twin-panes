import Foundation
import Testing

@testable import TwinPanesCore

@Suite("AppTheme & Appearance")
struct AppThemeTests {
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
        prefs.settings.theme = .solarized

        let reloaded = EditorPreferences(defaults: defaults)
        #expect(reloaded.settings.appearance == .dark)
        #expect(reloaded.settings.theme == .solarized)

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
