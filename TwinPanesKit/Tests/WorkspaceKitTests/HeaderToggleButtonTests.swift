import AppKit
import Testing

@testable import WorkspaceKit

@MainActor
@Suite struct HeaderToggleButtonTests {
    @Test func isASmallIconOnlyPushToggle() {
        let button = HeaderToggleButton.make(symbol: "pin", label: "Keep")

        #expect(button.image != nil && button.imagePosition == .imageOnly)
        #expect(button.controlSize == .small && button.bezelStyle == .push)
        #expect(button.toolTip == "Keep" && button.accessibilityLabel() == "Keep")
        #expect(button.state == .off)
        button.performClick(nil)
        #expect(button.state == .on)
        button.performClick(nil)
        #expect(button.state == .off)
    }

    @Test func colorsTheIconOnlyWhileOn() throws {
        let button = HeaderToggleButton.make(symbol: "pin", label: "Keep")
        let off = try #require(button.image)

        button.state = .on
        #expect(button.image !== off)
        button.state = .off
        #expect(button.image === off)

        button.performClick(nil)
        #expect(button.image !== off)
        button.performClick(nil)
        #expect(button.image === off)
    }
}
