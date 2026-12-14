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
}
