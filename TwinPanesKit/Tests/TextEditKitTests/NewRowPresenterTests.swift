import AppKit
import Testing
import TwinPanesCore

@testable import TextEditKit

private let rowHeight: CGFloat = 10
private let fade = NewRowMarks.fadeDuration

/// One offset is one row.
@MainActor
private final class FakeSurface: NewRowSurface {
    let markHost: NSView = FlippedHost(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    var visibleOffsets: Range<UInt64>? = 0..<10

    func markFrame(of rows: Range<UInt64>) -> NSRect? {
        guard let visibleOffsets else { return nil }
        let shown = rows.clamped(to: visibleOffsets)
        guard !shown.isEmpty else { return nil }
        return NSRect(
            x: 0, y: CGFloat(shown.lowerBound - visibleOffsets.lowerBound) * rowHeight,
            width: markHost.bounds.width, height: CGFloat(shown.count) * rowHeight)
    }
}

private final class FlippedHost: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class Clock {
    var seconds = 100.0
    var isAttended = true
}

@Suite @MainActor struct NewRowPresenterTests {
    private let surface = FakeSurface()
    private let clock = Clock()

    private func makePresenter() -> NewRowPresenter {
        let presenter = NewRowPresenter()
        presenter.surface = surface
        presenter.now = { [clock] in clock.seconds }
        presenter.isAttended = { [clock] _ in clock.isAttended }
        presenter.reducesMotion = { false }
        return presenter
    }

    @Test func appendedRowsAreTintedUnderASeparator() {
        let presenter = makePresenter()
        presenter.append(4..<6)

        let overlay = presenter.overlay
        #expect(overlay.superview === surface.markHost)
        #expect(overlay.tintLayers.map(\.frame) == [NSRect(x: 0, y: 40, width: 200, height: 20)])
        #expect(overlay.separatorLayers.map(\.frame.minY) == [40])
        #expect(presenter.isTiming)
        #expect(overlay.hitTest(NSPoint(x: 5, y: 45)) == nil)
    }

    @Test func marksFadeAndLeaveNothing() {
        let presenter = makePresenter()
        presenter.append(4..<6)
        clock.seconds += fade / 2
        presenter.refresh()
        #expect(presenter.overlay.tintLayers.map(\.opacity) == [0.5])

        clock.seconds += fade
        presenter.refresh()
        #expect(presenter.overlay.superview == nil && presenter.overlay.tintLayers.isEmpty)
        #expect(!presenter.isTiming)
    }

    @Test func anUnattendedWindowHoldsTheMarksWithoutATimer() {
        let presenter = makePresenter()
        clock.isAttended = false
        presenter.append(4..<6)
        clock.seconds += 10 * fade
        presenter.refresh()
        #expect(presenter.overlay.tintLayers.map(\.opacity) == [1])
        #expect(!presenter.isTiming)

        clock.isAttended = true
        presenter.refresh()
        #expect(presenter.isTiming)
    }

    @Test func aSeparatorScrolledOutOfViewIsNotDrawn() {
        let presenter = makePresenter()
        clock.isAttended = false
        presenter.append(4..<8)
        surface.visibleOffsets = 6..<16
        presenter.refresh()

        #expect(presenter.overlay.separatorLayers.isEmpty)
        #expect(presenter.overlay.tintLayers.map(\.frame.height) == [2 * rowHeight])
    }

    @Test func aFadeFinishesAfterTheWindowIsLeft() {
        let presenter = makePresenter()
        presenter.append(4..<6)
        clock.isAttended = false
        clock.seconds += fade / 2
        presenter.refresh()
        #expect(presenter.isTiming)
    }

    @Test func aReleasedViewStopsTheTimer() {
        let presenter = makePresenter()
        var shortLived: FakeSurface? = FakeSurface()
        presenter.surface = shortLived
        presenter.append(4..<6)
        #expect(presenter.isTiming)
        shortLived = nil
        presenter.refresh()
        #expect(!presenter.isTiming)
    }

    @Test func resetRemovesTheMarks() {
        let presenter = makePresenter()
        presenter.append(4..<6)
        presenter.reset()
        #expect(presenter.overlay.superview == nil && !presenter.isTiming)
    }
}
