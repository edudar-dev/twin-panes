import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

/// What a theme that restyles the panes draws a pane's stripe with (#236).
@MainActor
@Suite("Pane Stripe Style")
struct PaneStripeStyleTests {
    private let appearances: [(NSAppearance.Name, KeyPath<ThemePalette, ThemeSurfaceColors>)] = [
        (.aqua, \.light), (.darkAqua, \.dark),
    ]

    private func rgb(_ color: NSColor, in name: NSAppearance.Name) throws -> EditorRGBColor {
        var resolved: EditorRGBColor?
        try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
            resolved = EditorAppearance.rgbColor(from: color)
        }
        return try #require(resolved)
    }

    @Test func onlyARestyledThemeMarksThePanes() {
        for theme in AppTheme.allCases {
            for role in [PaneRole.active, .target] {
                #expect(
                    (PaneStripeStyle(role: role, theme: theme) != nil) == theme.restylesPanes,
                    "\(theme)")
            }
        }
    }

    @Test func theActivePaneIsOrangeAndTheTargetMutedIndigo() throws {
        let active = try #require(PaneStripeStyle(role: .active, theme: .indigo))
        let target = try #require(PaneStripeStyle(role: .target, theme: .indigo))
        for (name, surface) in appearances {
            let palette = ThemePalette.indigo[keyPath: surface]
            let indigo = try #require(palette.secondaryAccent)
            #expect(try rgb(active.color, in: name) == palette.accent)
            #expect(try rgb(target.color, in: name) == indigo)
        }
        #expect(active.opacity == 1)
        #expect(target.opacity < 1)
    }
}
