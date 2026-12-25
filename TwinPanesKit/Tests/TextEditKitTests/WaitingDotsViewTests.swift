import AppKit
import Testing

@testable import TextEditKit

@Suite @MainActor struct WaitingDotsViewTests {
    private let surface = FlippedView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))

    private func makeDots(reducesMotion: Bool = false) -> WaitingDotsView {
        let dots = WaitingDotsView()
        dots.reducesMotion = { reducesMotion }
        dots.isOnScreen = { _ in true }
        return dots
    }

    @Test func showingPlacesAndAnimatesAndHidingStops() {
        let dots = makeDots()
        dots.show(under: 40, in: surface)
        #expect(dots.superview === surface && !dots.isHidden && dots.isAnimating)
        #expect(dots.frame.minY == 40 && dots.frame.height == WaitingDotsView.stripHeight)
        #expect(dots.layer?.sublayers?.count == 3)
        #expect(dots.layer?.sublayers?.allSatisfy { $0.animationKeys()?.isEmpty == false } == true)

        dots.hide()
        #expect(dots.isHidden && !dots.isAnimating)
        #expect(dots.layer?.sublayers?.allSatisfy { $0.animationKeys() == nil } == true)
    }

    @Test func reduceMotionShowsTheDotsStill() {
        let dots = makeDots(reducesMotion: true)
        dots.show(under: 40, in: surface)
        #expect(!dots.isHidden && !dots.isAnimating)
    }

    @Test func turningReduceMotionOnStopsAShownPulse() {
        let dots = makeDots()
        dots.show(under: 40, in: surface)
        dots.reducesMotion = { true }
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        #expect(!dots.isAnimating)
    }

    @Test func nothingAnimatesOffScreen() {
        let dots = makeDots()
        dots.isOnScreen = { _ in false }
        dots.show(under: 40, in: surface)
        #expect(!dots.isAnimating)
    }

    @Test func hidingAParentStopsThePulse() {
        let dots = makeDots()
        dots.show(under: 40, in: surface)
        surface.isHidden = true
        #expect(!dots.isAnimating)
        surface.isHidden = false
        #expect(dots.isAnimating)
    }

    @Test func theDotsTakeNoClicks() {
        let dots = makeDots()
        dots.show(under: 40, in: surface)
        #expect(dots.hitTest(NSPoint(x: dots.frame.midX, y: dots.frame.midY)) == nil)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
