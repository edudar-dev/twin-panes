import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

/// What each theme draws a pane's stripe with, and which of them restyle pane headers.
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

    @Test(arguments: AppTheme.allCases)
    func theStripeIsStrongOnTheActivePaneAndFadedOnTheTarget(theme: AppTheme) {
        let active = PaneStripeStyle(role: .active, theme: theme)
        let target = PaneStripeStyle(role: .target, theme: theme)
        #expect(active.role == .active && target.role == .target)
        #expect(active.opacity == 1)
        #expect(target.opacity > 0 && target.opacity < 1)
    }

    @Test(arguments: AppTheme.allCases)
    func theStripeTakesTheThemesAccents(theme: AppTheme) throws {
        let active = PaneStripeStyle(role: .active, theme: theme)
        let target = PaneStripeStyle(role: .target, theme: theme)
        for (name, surface) in appearances {
            let palette = theme.palette?[keyPath: surface]
            let accent = try palette?.accent ?? rgb(.controlAccentColor, in: name)
            #expect(try rgb(active.color, in: name) == accent)
            #expect(try rgb(target.color, in: name) == palette?.secondaryAccent ?? accent)
        }
    }

    @Test(arguments: AppTheme.allCases)
    func onlyARestyledThemeRestylesThePaneHeaders(theme: AppTheme) {
        #expect(
            PaneHeaderStyle(theme: theme) == (theme.restylesPanes ? .restyled : .standard))
    }
}
