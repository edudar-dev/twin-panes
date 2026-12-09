import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

@MainActor
struct StructuredSyntaxPaletteTests {
    private let accents: [SyntaxTokenKind] = [
        .key, .string, .number, .keyword, .tag, .attribute, .columnAlt,
    ]

    @Test func accentsAreMutedAndReadableInBothAppearances() throws {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try #require(NSAppearance(named: name))
            let background = try resolved(.textBackgroundColor, in: appearance)
            for kind in accents {
                let color = try resolved(StructuredSyntaxPalette.color(for: kind), in: appearance)
                #expect(color.alphaComponent == 1)
                #expect(color.saturationComponent <= 0.5)
                let luminances = [luminance(color), luminance(background)].sorted()
                #expect((luminances[1] + 0.05) / (luminances[0] + 0.05) >= 4.5)
            }
        }
    }

    @Test func existingColorAdaptsWhenAppearanceChanges() throws {
        let color = StructuredSyntaxPalette.color(for: .key)
        var components: [CGFloat] = []
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let appearance = try #require(NSAppearance(named: name))
            components.append(try resolved(color, in: appearance).redComponent)
        }
        #expect(components[0] < components[1])
    }

    private func resolved(_ color: NSColor, in appearance: NSAppearance) throws -> NSColor {
        var resolved: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)
        }
        return try #require(resolved)
    }

    private func luminance(_ color: NSColor) -> CGFloat {
        let linear = [color.redComponent, color.greenComponent, color.blueComponent].map {
            $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
        }
        return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
    }
}
