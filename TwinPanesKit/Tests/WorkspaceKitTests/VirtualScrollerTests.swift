import AppKit
import Testing

@testable import WorkspaceKit

@MainActor
@Suite struct VirtualScrollerTests {
    private final class HostView: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.textBackgroundColor.setFill()
            bounds.fill()
        }
    }

    private func makeHostAndScroller(
        style: NSScroller.Style
    ) -> (
        host: HostView,
        scroller: VirtualScroller
    ) {
        let host = HostView(frame: NSRect(x: 0, y: 0, width: 120, height: 180))
        let thickness = NSScroller.scrollerWidth(for: .regular, scrollerStyle: style)
        let scroller = VirtualScroller(
            frame: NSRect(
                x: host.bounds.width - thickness, y: 0, width: thickness,
                height: host.bounds.height))
        scroller.scrollerStyle = style
        scroller.isEnabled = true
        scroller.knobProportion = 0.25
        scroller.alphaValue = style == .legacy ? 1 : 0
        host.addSubview(scroller)
        return (host, scroller)
    }

    @Test func overlayHitTestPassesThroughWhenIdleOrDisabled() {
        let (host, scroller) = makeHostAndScroller(style: .overlay)
        let point = NSPoint(x: scroller.frame.midX, y: scroller.frame.midY)

        #expect(host.hitTest(point) === host)
        #expect(scroller.hitTest(point) == nil)

        scroller.isOverlayVisible = true
        scroller.alphaValue = 1
        #expect(host.hitTest(point) === scroller)

        scroller.isEnabled = false
        #expect(host.hitTest(point) === host)

        scroller.isEnabled = true
        scroller.alphaValue = 0.005
        #expect(host.hitTest(point) === host)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func overlayScrollerDrawsAdaptivelyOnlyWhenVisible(appearance: NSAppearance.Name) throws {
        let (host, scroller) = makeHostAndScroller(style: .overlay)
        host.appearance = NSAppearance(named: appearance)

        func inkCount() throws -> Int {
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let scale = Double(rep.pixelsWide) / host.bounds.width
            let bg = try #require(rep.colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
            let rect = scroller.frame
            var count = 0
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let diff =
                        abs(c.redComponent - bg.redComponent)
                        + abs(c.greenComponent - bg.greenComponent)
                        + abs(c.blueComponent - bg.blueComponent)
                    if diff > 0.05 { count += 1 }
                }
            }
            return count
        }

        #expect(try inkCount() == 0)

        scroller.isOverlayVisible = true
        scroller.alphaValue = 1
        scroller.refreshOverlayPaint()
        let revealed = try inkCount()
        #expect(revealed > 20)

        scroller.isHovered = true
        scroller.refreshOverlayPaint()
        #expect(try inkCount() > revealed)

        scroller.isHovered = false
        scroller.isOverlayVisible = false
        scroller.alphaValue = 0
        #expect(try inkCount() == 0)
    }

    @Test func expandedOverlayTestPartMapsHoveredAndDraggedStripAcrossBothAxes() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
            styleMask: [.titled], backing: .buffered, defer: false)
        let host = HostView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        window.contentView = host

        let thickness = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay)
        let vertical = VirtualScroller(
            frame: NSRect(
                x: host.bounds.width - thickness, y: 0, width: thickness,
                height: host.bounds.height))
        let horizontal = VirtualScroller(
            frame: NSRect(
                x: 0, y: host.bounds.height - thickness, width: host.bounds.width,
                height: thickness))
        for bar in [vertical, horizontal] {
            bar.scrollerStyle = .overlay
            bar.isEnabled = true
            bar.knobProportion = 0.25
            bar.doubleValue = 0.2
            bar.isOverlayVisible = true
            bar.alphaValue = 1
            host.addSubview(bar)
        }
        host.layoutSubtreeIfNeeded()

        let vKnob = vertical.rect(for: .knob)
        let vSlot = vertical.rect(for: .knobSlot)
        let vExpandedKnobPt = vertical.convert(
            NSPoint(x: vKnob.minX - 2, y: vKnob.midY), to: nil)
        let vExpandedTrackPt = vertical.convert(
            NSPoint(x: vSlot.minX - 3.5, y: vSlot.maxY - 8), to: nil)
        let vOutsidePt = vertical.convert(
            NSPoint(x: vSlot.minX - 5, y: vKnob.midY), to: nil)

        #expect(vertical.testPart(vExpandedKnobPt) == .noPart)
        #expect(vertical.testPart(vExpandedTrackPt) == .noPart)

        vertical.isHovered = true
        #expect(vertical.testPart(vExpandedKnobPt) == .knob)
        #expect(vertical.testPart(vExpandedTrackPt) == .incrementPage)
        #expect(vertical.testPart(vOutsidePt) == .noPart)

        vertical.isHovered = false
        vertical.isDragging = true
        #expect(vertical.testPart(vExpandedKnobPt) == .knob)

        let hKnob = horizontal.rect(for: .knob)
        let hSlot = horizontal.rect(for: .knobSlot)
        let hExpandedKnobPt = horizontal.convert(
            NSPoint(x: hKnob.midX, y: hKnob.minY - 2), to: nil)
        let hExpandedTrackPt = horizontal.convert(
            NSPoint(x: hSlot.maxX - 8, y: hSlot.minY - 3.5), to: nil)
        let hOutsidePt = horizontal.convert(
            NSPoint(x: hKnob.midX, y: hSlot.minY - 5), to: nil)

        #expect(horizontal.testPart(hExpandedKnobPt) == .noPart)
        horizontal.isHovered = true
        #expect(horizontal.testPart(hExpandedKnobPt) == .knob)
        #expect(horizontal.testPart(hExpandedTrackPt) == .incrementPage)
        #expect(horizontal.testPart(hOutsidePt) == .noPart)
    }
}
