import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

/// What a theme that restyles the panes draws a pane's role with (#236).
@MainActor
@Suite("Pane Role Style")
struct PaneRoleStyleTests {
    private let readableMinimum = 4.5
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
                    (PaneRoleStyle(role: role, theme: theme) != nil) == theme.restylesPanes,
                    "\(theme)")
            }
        }
    }

    @Test func theRoleLabelsAreUppercase() {
        #expect(PaneRole.active.label == "ACTIVE")
        #expect(PaneRole.target.label == "TARGET")
    }

    @Test func theActivePaneIsOrangeAndTheTargetMutedIndigo() throws {
        let active = try #require(PaneRoleStyle(role: .active, theme: .indigo))
        let target = try #require(PaneRoleStyle(role: .target, theme: .indigo))
        for (name, surface) in appearances {
            let palette = ThemePalette.indigo[keyPath: surface]
            let indigo = try #require(palette.secondaryAccent)
            #expect(try rgb(active.dot, in: name) == palette.accent)
            #expect(try rgb(active.stripe, in: name) == palette.accent)
            #expect(try rgb(target.dot, in: name) == indigo)
            #expect(try rgb(target.stripe, in: name) == indigo)
        }
        #expect(active.stripe.alphaComponent == 1)
        #expect(target.stripe.alphaComponent < 1)
    }

    @Test func theRoleLabelReadsOnTheHeader() throws {
        for role in [PaneRole.active, .target] {
            let style = try #require(PaneRoleStyle(role: role, theme: .indigo))
            for (name, surface) in appearances {
                let header = ThemePalette.indigo[keyPath: surface].gutterBackground
                let ratio = try rgb(style.ink, in: name).contrastRatio(with: header)
                #expect(ratio >= readableMinimum, "\(role) \(name.rawValue) \(ratio)")
            }
        }
    }
}
