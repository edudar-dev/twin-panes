import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

@MainActor
@Suite struct EditorAppearanceTests {
    @Test func fontResolutionHandlesDefaultNamedUnknownAndOffset() {
        let defaultFont = EditorAppearance.font(for: .default)
        #expect(defaultFont.pointSize == CGFloat(EditorSettings.defaultFontSize))

        let fallback = EditorAppearance.font(
            for: EditorSettings(fontName: "NonexistentFontFamilyXYZ", fontSize: 15))
        #expect(fallback.pointSize == 15)

        let compact = EditorAppearance.font(
            for: EditorSettings(fontSize: EditorSettings.minFontSize), sizeOffset: -4)
        #expect(compact.pointSize == CGFloat(EditorSettings.minFontSize))

        let families = EditorAppearance.availableMonospacedFontFamilies()
        #expect(!families.isEmpty)
        if let first = families.first {
            let resolved = EditorAppearance.font(for: EditorSettings(fontName: first, fontSize: 14))
            #expect(resolved.pointSize == 14)
        }
    }

    @Test func colorsDefaultToSemanticAndComputeHighlightContrast() {
        let system = EditorAppearance.colors(for: .default)
        #expect(system == .system)
        #expect(system.text == .textColor)
        #expect(system.hexText == .labelColor)
        #expect(system.background == .textBackgroundColor)
        #expect(system.gutterText == .secondaryLabelColor)
        #expect(system.modifiedBytes == .controlAccentColor)
        #expect(system.findHighlight == .findHighlightColor)
        #expect(system.findHighlightText == .black)

        let darkHighlight = EditorColors(
            overrides: EditorColorOverrides(findHighlight: EditorRGBColor(hex: 0x102030)))
        #expect(darkHighlight.findHighlightText == .white)

        let lightHighlight = EditorColors(
            overrides: EditorColorOverrides(findHighlight: EditorRGBColor(hex: 0xFFEE88)))
        #expect(lightHighlight.findHighlightText == .black)

        let roundTrip = EditorAppearance.rgbColor(
            from: EditorAppearance.color(from: EditorRGBColor(hex: 0x336699)))
        #expect(roundTrip == EditorRGBColor(hex: 0x336699))
    }

    @Test func chromeFollowsTheThemeAndKeepsLabelsReadable() throws {
        #expect(EditorAppearance.chromeBackground(for: .system) == .windowBackgroundColor)
        for theme in AppTheme.allCases {
            guard let palette = theme.palette else { continue }
            for (name, surface) in [
                (NSAppearance.Name.aqua, palette.light), (.darkAqua, palette.dark),
            ] {
                var chrome: EditorRGBColor?
                NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                    chrome = EditorAppearance.rgbColor(
                        from: EditorAppearance.chromeBackground(for: theme))
                }
                let background = try #require(chrome)
                #expect(background == surface.gutterBackground)
                #expect(surface.text.contrastRatio(with: background) >= 4.5)
                #expect(surface.secondaryText.contrastRatio(with: background) >= 4.0)
            }
        }
    }

    @Test func appAppearanceMapsToNSAppearance() {
        #expect(AppAppearance.system.nsAppearance == nil)
        #expect(AppAppearance.light.nsAppearance?.name == .aqua)
        #expect(AppAppearance.dark.nsAppearance?.name == .darkAqua)
    }

    @Test func themesResolveDynamicColorsAcrossLightAndDarkAndLayerOverrides() {
        let light = NSAppearance(named: .aqua)!
        let dark = NSAppearance(named: .darkAqua)!

        for theme in AppTheme.allCases where theme != .system {
            let palette = theme.palette!
            let colors = EditorColors(theme: theme, overrides: EditorColorOverrides())

            light.performAsCurrentDrawingAppearance {
                #expect(
                    EditorAppearance.rgbColor(from: colors.background) == palette.light.background)
                #expect(EditorAppearance.rgbColor(from: colors.text) == palette.light.text)
                #expect(
                    EditorAppearance.rgbColor(from: colors.selection) == palette.light.selection)
                #expect(
                    EditorAppearance.rgbColor(from: colors.syntaxColor(for: .key))
                        == palette.light.syntax.key)
            }
            dark.performAsCurrentDrawingAppearance {
                #expect(
                    EditorAppearance.rgbColor(from: colors.background) == palette.dark.background)
                #expect(EditorAppearance.rgbColor(from: colors.text) == palette.dark.text)
                #expect(EditorAppearance.rgbColor(from: colors.selection) == palette.dark.selection)
                #expect(
                    EditorAppearance.rgbColor(from: colors.syntaxColor(for: .key))
                        == palette.dark.syntax.key)
            }

            let browser = BrowserColors(theme: theme)
            #expect(browser.selection != nil)
            light.performAsCurrentDrawingAppearance {
                #expect(
                    EditorAppearance.rgbColor(from: browser.stripe(forRow: 0))
                        == palette.light.background)
                #expect(
                    EditorAppearance.rgbColor(from: browser.stripe(forRow: 1))
                        == palette.light.alternateBackground)
            }
            dark.performAsCurrentDrawingAppearance {
                #expect(
                    EditorAppearance.rgbColor(from: browser.stripe(forRow: 0))
                        == palette.dark.background)
                #expect(
                    EditorAppearance.rgbColor(from: browser.stripe(forRow: 1))
                        == palette.dark.alternateBackground)
            }
        }

        // Individual color overrides layer on top of the active theme.
        let customBG = EditorRGBColor(hex: 0x112233)
        let layered = EditorColors(
            theme: .nord, overrides: EditorColorOverrides(background: customBG))
        light.performAsCurrentDrawingAppearance {
            #expect(EditorAppearance.rgbColor(from: layered.background) == customBG)
            #expect(EditorAppearance.rgbColor(from: layered.text) == ThemePalette.nord.light.text)
        }
    }
}
