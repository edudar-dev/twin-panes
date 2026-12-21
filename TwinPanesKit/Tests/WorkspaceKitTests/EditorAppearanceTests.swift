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
}
