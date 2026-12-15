import AppKit
import Synchronization
import Testing

@testable import WorkspaceKit

@MainActor
@Suite struct VirtualScrollersTests {
    private final class ScrollerHostView: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.textBackgroundColor.setFill()
            bounds.fill()
        }
    }

    private final class FixedMouseWindow: NSWindow {
        var pointerLocation: NSPoint = .zero
        override var mouseLocationOutsideOfEventStream: NSPoint { pointerLocation }
    }

    private func makeSubject(
        initialStyle: NSScroller.Style,
        center: NotificationCenter = NotificationCenter()
    ) -> (
        host: ScrollerHostView,
        scrollers: VirtualScrollers,
        setStyle: @MainActor (NSScroller.Style) -> Void,
        firePendingTimers: @MainActor () -> Bool
    ) {
        final class PendingTimer: Sendable {
            let cancelled = Mutex(false)
            let action: @MainActor () -> Void
            init(_ action: @escaping @MainActor () -> Void) { self.action = action }
        }
        @MainActor final class State {
            var style: NSScroller.Style
            var pending: [PendingTimer] = []
            init(style: NSScroller.Style) { self.style = style }
        }
        let state = State(style: initialStyle)
        let scrollers = VirtualScrollers(
            notificationCenter: center,
            styleProvider: { state.style },
            hideDelay: 0.8,
            animateTransitions: false,
            scheduleTimer: { _, action in
                let timer = PendingTimer(action)
                state.pending.append(timer)
                return { timer.cancelled.withLock { $0 = true } }
            }
        )
        let host = ScrollerHostView(frame: NSRect(x: 0, y: 0, width: 240, height: 200))
        let thickness = scrollers.scrollerThickness
        scrollers.vertical.frame = NSRect(
            x: host.bounds.width - thickness, y: 0, width: thickness, height: host.bounds.height)
        scrollers.horizontal.frame = NSRect(
            x: 0, y: host.bounds.height - thickness, width: host.bounds.width - thickness,
            height: thickness)
        scrollers.vertical.isEnabled = true
        scrollers.vertical.knobProportion = 0.25
        scrollers.horizontal.isEnabled = true
        scrollers.horizontal.knobProportion = 0.3
        scrollers.attach(
            to: host,
            verticalAction: #selector(NSView.scroll(_:)),
            horizontalAction: #selector(NSView.scroll(_:)))
        scrollers.updateTrackingAreas(in: host)
        return (
            host,
            scrollers,
            { state.style = $0 },
            {
                let callbacks = state.pending
                state.pending.removeAll()
                var fired = false
                for item in callbacks where !item.cancelled.withLock({ $0 }) {
                    item.action()
                    fired = true
                }
                return fired
            }
        )
    }

    @Test func adoptsInitialStyleAndSwitchesLiveOnNotification() {
        let center = NotificationCenter()
        let subject = makeSubject(initialStyle: .legacy, center: center)
        var styleChanges = 0
        subject.scrollers.onStyleChange = { styleChanges += 1 }

        #expect(subject.scrollers.style == .legacy)
        #expect(subject.scrollers.vertical.scrollerStyle == .legacy)
        #expect(subject.scrollers.horizontal.scrollerStyle == .legacy)
        #expect(subject.scrollers.vertical.alphaValue == 1)
        #expect(subject.scrollers.reservedWidth == subject.scrollers.scrollerThickness)
        #expect(
            subject.scrollers.reservedHeight(hasHorizontalOverflow: true)
                == subject.scrollers.scrollerThickness)
        #expect(subject.scrollers.reservedHeight(hasHorizontalOverflow: false) == 0)

        subject.setStyle(.overlay)
        center.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)

        #expect(styleChanges == 1)
        #expect(subject.scrollers.style == .overlay)
        #expect(subject.scrollers.vertical.scrollerStyle == .overlay)
        #expect(subject.scrollers.horizontal.scrollerStyle == .overlay)
        #expect(subject.scrollers.vertical.alphaValue == 0)
        #expect(subject.scrollers.horizontal.alphaValue == 0)
        #expect(!subject.scrollers.vertical.isOverlayVisible)
        #expect(subject.scrollers.reservedWidth == 0)
        #expect(subject.scrollers.reservedHeight(hasHorizontalOverflow: true) == 0)

        subject.scrollers.reveal(.vertical)
        #expect(subject.scrollers.vertical.alphaValue == 1)

        subject.setStyle(.legacy)
        center.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)

        #expect(styleChanges == 2)
        #expect(subject.scrollers.style == .legacy)
        #expect(subject.scrollers.vertical.alphaValue == 1)
        #expect(subject.scrollers.horizontal.alphaValue == 1)
        #expect(!subject.scrollers.vertical.isOverlayVisible)
    }

    @Test func hoverAndDragPreventAutoHideUntilReleased() {
        let subject = makeSubject(initialStyle: .overlay)

        subject.scrollers.setHovered(true, for: .vertical)
        #expect(subject.scrollers.vertical.isHovered)
        #expect(subject.scrollers.vertical.isOverlayVisible)
        #expect(subject.scrollers.vertical.alphaValue == 1)

        // While hovered, firing any stale timer does not hide it.
        _ = subject.firePendingTimers()
        #expect(subject.scrollers.vertical.isOverlayVisible)
        #expect(subject.scrollers.vertical.alphaValue == 1)

        // Dragging while hovered keeps it visible; leaving hover while dragging keeps it visible.
        subject.scrollers.setDragging(true, for: .vertical)
        subject.scrollers.setHovered(false, for: .vertical)
        #expect(subject.scrollers.vertical.isOverlayVisible)
        _ = subject.firePendingTimers()
        #expect(subject.scrollers.vertical.isOverlayVisible)

        // Ending the drag schedules idle auto-hide.
        subject.scrollers.setDragging(false, for: .vertical)
        #expect(subject.scrollers.vertical.isOverlayVisible)
        _ = subject.firePendingTimers()
        #expect(!subject.scrollers.vertical.isOverlayVisible)
        #expect(subject.scrollers.vertical.alphaValue == 0)
    }

    @Test func releasingDragOutsideTrackInWindowClearsStaleHoverAndAutoHides() {
        let subject = makeSubject(initialStyle: .overlay)
        let window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 240, height: 200),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = subject.host

        subject.scrollers.setHovered(true, for: .vertical)
        subject.scrollers.setDragging(true, for: .vertical)
        subject.scrollers.setDragging(false, for: .vertical)

        #expect(!subject.scrollers.vertical.isHovered)
        _ = subject.firePendingTimers()
        #expect(!subject.scrollers.vertical.isOverlayVisible)
        #expect(subject.scrollers.vertical.alphaValue == 0)
    }

    @Test func disablingAxisHidesOverlayScrollerAndClearsHover() {
        let subject = makeSubject(initialStyle: .overlay)
        subject.scrollers.setHovered(true, for: .horizontal)
        #expect(subject.scrollers.horizontal.isOverlayVisible)

        subject.scrollers.horizontal.isHidden = true
        subject.scrollers.syncAvailability()

        #expect(!subject.scrollers.horizontal.isOverlayVisible)
        #expect(!subject.scrollers.horizontal.isHovered)
        #expect(subject.scrollers.horizontal.alphaValue == 0)
    }

    @Test func trackingAreasMatchOverlayFramesAndClearWhenLegacyOrDisabled() throws {
        let center = NotificationCenter()
        let subject = makeSubject(initialStyle: .overlay, center: center)
        let window = FixedMouseWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 240, height: 200),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = subject.host

        // Put the pointer inside the vertical scroller while it is still unhovered.
        window.pointerLocation = subject.host.convert(
            NSPoint(
                x: subject.scrollers.vertical.frame.midX,
                y: subject.scrollers.vertical.frame.midY),
            to: nil)
        subject.scrollers.vertical.frame.size.height = 190
        subject.scrollers.updateTrackingAreas(in: subject.host)

        #expect(subject.host.trackingAreas.count == 2)
        for area in subject.host.trackingAreas {
            #expect(!area.options.contains(.inVisibleRect))
            #expect(!area.options.contains(.assumeInside))
            #expect(area.options.contains(.mouseEnteredAndExited))
        }
        let rects = Set(subject.host.trackingAreas.map(\.rect))
        #expect(
            rects == [subject.scrollers.vertical.frame, subject.scrollers.horizontal.frame])

        // Once hovered, rebuilding the tracking area while inside inserts `.assumeInside`.
        subject.scrollers.setHovered(true, for: .vertical)
        subject.scrollers.vertical.frame.size.height = 180
        subject.scrollers.updateTrackingAreas(in: subject.host)
        let verticalArea = try #require(
            subject.host.trackingAreas.first { $0.rect == subject.scrollers.vertical.frame })
        #expect(verticalArea.options.contains(.assumeInside))

        // Leaving the frame clears stale hover on rebuild.
        window.pointerLocation = NSPoint(x: 10, y: 10)
        subject.scrollers.vertical.frame.size.height = 185
        subject.scrollers.updateTrackingAreas(in: subject.host)
        #expect(!subject.scrollers.vertical.isHovered)

        // Hiding an axis removes only its tracking area; switching to legacy removes all.
        subject.scrollers.horizontal.isHidden = true
        subject.scrollers.updateTrackingAreas(in: subject.host)
        #expect(subject.host.trackingAreas.map(\.rect) == [subject.scrollers.vertical.frame])

        subject.scrollers.vertical.isEnabled = false
        subject.scrollers.updateTrackingAreas(in: subject.host)
        #expect(subject.host.trackingAreas.isEmpty)

        subject.scrollers.vertical.isEnabled = true
        subject.scrollers.horizontal.isHidden = false
        subject.scrollers.updateTrackingAreas(in: subject.host)
        #expect(subject.host.trackingAreas.count == 2)

        subject.setStyle(.legacy)
        center.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        subject.scrollers.updateTrackingAreas(in: subject.host)
        #expect(subject.host.trackingAreas.isEmpty)

        let unrelatedEnter = try #require(
            NSEvent.enterExitEvent(
                with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                trackingNumber: 0, userData: nil))
        let unrelatedExit = try #require(
            NSEvent.enterExitEvent(
                with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                trackingNumber: 0, userData: nil))
        #expect(!subject.scrollers.handleMouseEntered(with: unrelatedEnter))
        #expect(!subject.scrollers.handleMouseExited(with: unrelatedExit))
    }
}
