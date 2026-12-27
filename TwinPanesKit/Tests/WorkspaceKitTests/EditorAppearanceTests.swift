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

        let midHighlight = EditorColors(
            overrides: EditorColorOverrides(findHighlight: EditorRGBColor(hex: 0xAAAAAA)))
        #expect(midHighlight.findHighlightText == .black)

        let roundTrip = EditorAppearance.rgbColor(
            from: EditorAppearance.color(from: EditorRGBColor(hex: 0x336699)))
        #expect(roundTrip == EditorRGBColor(hex: 0x336699))
    }

    /// The chrome's labels keep system colors, which are translucent.
    @Test func chromeFollowsTheThemeAndKeepsSystemLabelsReadable() throws {
        let minimumLabelContrast = 4.5
        // Just under what System itself gives in Light (3.95).
        let minimumSecondaryLabelContrast = 3.6
        #expect(EditorAppearance.chromeBackground(for: .system) == .windowBackgroundColor)
        for theme in AppTheme.allCases {
            guard let palette = theme.palette else { continue }
            for (name, surface) in [
                (NSAppearance.Name.aqua, palette.light), (.darkAqua, palette.dark),
            ] {
                var chrome: EditorRGBColor?
                var label: EditorRGBColor?
                var secondaryLabel: EditorRGBColor?
                NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                    let background = EditorAppearance.chromeBackground(for: theme)
                    chrome = EditorAppearance.rgbColor(from: background)
                    label = blend(.labelColor, over: background)
                    secondaryLabel = blend(.secondaryLabelColor, over: background)
                }
                let background = try #require(chrome)
                #expect(background == surface.gutterBackground)
                let labelContrast = try #require(label).contrastRatio(with: background)
                #expect(labelContrast >= minimumLabelContrast, "\(theme) \(name.rawValue)")
                let secondaryContrast = try #require(secondaryLabel)
                    .contrastRatio(with: background)
                #expect(
                    secondaryContrast >= minimumSecondaryLabelContrast,
                    "\(theme) \(name.rawValue)")
            }
        }
    }

    private func blend(_ color: NSColor, over background: NSColor) -> EditorRGBColor? {
        // Mixed by component, as drawing into sRGB does; `blended(withFraction:of:)`
        // mixes in Generic RGB.
        guard let top = color.usingColorSpace(.sRGB),
            let bottom = background.usingColorSpace(.sRGB)
        else { return nil }
        let alpha = top.alphaComponent
        func mix(_ over: CGFloat, _ under: CGFloat) -> CGFloat {
            over * alpha + under * (1 - alpha)
        }
        return EditorAppearance.rgbColor(
            from: NSColor(
                srgbRed: mix(top.redComponent, bottom.redComponent),
                green: mix(top.greenComponent, bottom.greenComponent),
                blue: mix(top.blueComponent, bottom.blueComponent), alpha: 1))
    }

    @Test func folderTextAndSelectionBarsComeOnlyWithARestyledTheme() throws {
        for theme in AppTheme.allCases where !theme.restylesPanes {
            let colors = BrowserColors(theme: theme)
            #expect(colors.folderText == nil, "\(theme)")
            #expect(colors.selectionBar == nil, "\(theme)")
            #expect(colors.unfocusedSelectionBar == nil, "\(theme)")
        }

        let colors = BrowserColors(theme: .indigo)
        let palette = try #require(AppTheme.indigo.palette)
        for (name, surface) in [
            (NSAppearance.Name.aqua, palette.light), (.darkAqua, palette.dark),
        ] {
            try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                let shown = [colors.folderText, colors.selectionBar, colors.unfocusedSelectionBar]
                    .map { $0.flatMap(EditorAppearance.rgbColor(from:)) }
                let wanted = [surface.secondaryAccent, surface.accent, surface.secondaryAccent]
                #expect(shown == wanted)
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
            theme: .harbor, overrides: EditorColorOverrides(background: customBG))
        light.performAsCurrentDrawingAppearance {
            #expect(EditorAppearance.rgbColor(from: layered.background) == customBG)
            #expect(EditorAppearance.rgbColor(from: layered.text) == ThemePalette.harbor.light.text)
        }
    }
}
