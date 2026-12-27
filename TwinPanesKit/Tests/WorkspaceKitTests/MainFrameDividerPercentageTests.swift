import AppKit
import Testing

@testable import WorkspaceKit

/// The split percentage on the panel divider (docs/spec/workspace.md#panel-divider).
@MainActor
@Suite struct MainFrameDividerPercentageTests {
    private func placedFrame() throws -> (MainWindowController, NSSplitView) {
        let placed = try MainFrameDividerTests().placedFrame()
        placed.0.frameController.dividerPercentageLinger = .zero
        return placed
    }

    @Test func theTextSplitsOneHundred() {
        #expect(DividerPercentageView.text(leftFraction: 0.4) == "40% / 60%")
        #expect(DividerPercentageView.text(leftFraction: 0.555) == "56% / 44%")
        #expect(DividerPercentageView.text(leftFraction: 0.5) == "50% / 50%")
    }

    @Test func aMoveShowsThePercentageOnTheDividerUntilItLingersOut() async throws {
        let (controller, split) = try placedFrame()
        let frame = controller.frameController
        let badge = frame.dividerPercentage
        #expect(badge.isHidden)

        frame.moveDividerRight(nil)
        #expect(!badge.isHidden)
        #expect(badge.text == "35% / 65%")
        let dividerX = split.convert(
            NSPoint(x: split.arrangedSubviews[0].frame.maxX, y: split.bounds.midY),
            to: badge.superview
        ).x
        #expect(abs(badge.frame.midX - dividerX) <= split.dividerThickness)
        #expect(badge.frame.width > 0 && badge.hitTest(NSPoint(x: badge.frame.midX, y: 0)) == nil)

        await frame.dividerPercentageHiding?.value
        #expect(badge.isHidden)
    }

    @Test func draggingShowsThePercentageAndProgrammaticResizesDoNot() async throws {
        let (controller, split) = try placedFrame()
        let frame = controller.frameController
        let window = try #require(controller.window)
        split.setPosition(split.bounds.width / 2, ofDividerAt: 0)
        window.layoutIfNeeded()
        #expect(frame.dividerPercentage.isHidden)

        // A real drag needs posted events, which end the test process; the smoke test
        // covers it.
        let panels = try #require(split as? PanelSplitView)
        panels.trackDrag {
            split.setPosition(split.arrangedSubviews[0].frame.width - 100, ofDividerAt: 0)
            window.layoutIfNeeded()
        }

        #expect(try #require(frame.windowState.dividerFraction) < 0.45)
        #expect(!frame.dividerPercentage.isHidden)
        await frame.dividerPercentageHiding?.value
        #expect(frame.dividerPercentage.isHidden)
    }

    @Test func singlePaneModeHidesThePercentage() throws {
        let (controller, _) = try placedFrame()
        let frame = controller.frameController
        frame.dividerPercentageLinger = .seconds(60)
        frame.equalizePanels(nil)
        frame.toggleZoom(nil)
        #expect(frame.dividerPercentage.isHidden)
    }
}
