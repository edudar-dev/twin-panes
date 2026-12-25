import AppKit
import Testing

/// The button has a size, is inside `surface`, centered and near its bottom edge.
@MainActor func expectAtBottom(
    _ button: NSButton, of surface: NSView, sourceLocation: SourceLocation = #_sourceLocation
) {
    let maxGap: CGFloat = 24
    let frame = button.frame
    #expect(frame.width > 0 && frame.height > 0, sourceLocation: sourceLocation)
    #expect(surface.bounds.contains(frame), sourceLocation: sourceLocation)
    #expect(abs(frame.midX - surface.bounds.midX) <= 1, sourceLocation: sourceLocation)
    let gap = surface.isFlipped ? surface.bounds.maxY - frame.maxY : frame.minY
    #expect(gap > 0 && gap <= maxGap, sourceLocation: sourceLocation)
}
