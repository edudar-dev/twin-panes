import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

/// The function-key bar under a theme that restyles the panes (#233).
@MainActor
@Suite struct KeycapBarTests {
    @Test func onlyARestylingThemeHasKeycaps() {
        for theme in AppTheme.allCases {
            #expect((KeycapStyle(theme: theme) != nil) == theme.restylesPanes, "\(theme)")
        }
        #expect(KeycapStyle(theme: .indigo) == KeycapStyle(theme: .indigo))
    }
}
