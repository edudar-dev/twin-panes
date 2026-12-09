import AppKit
import CoreText
import WorkspaceKit

extension VirtualTextView {
    /// Colors are set here and not in the shaped lines, so that an appearance change is
    /// only a redraw (`docs/plans/M9b.md`, D-f).
    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
        guard let viewport, let context = NSGraphicsContext.current?.cgContext else { return }
        drawGutter(in: context)
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: textRect)

        // Resolved once a frame: a palette color is made anew each time it is asked for,
        // and a colored view has thousands of runs.
        var colors: [VirtualTextColorRole?: CGColor] = [:]
        let originX = textRect.minX + inset.left - horizontalOffset
        let visibleX = CGFloat(textRect.minX - originX)..<CGFloat(textRect.maxX - originX)
        for (index, row) in viewport.visibleRows.enumerated() {
            // Only cache hits: drawing never waits for a read or for shaping.
            guard let row, let line = viewport.lines.line(for: row.id) else { continue }
            let top = rowTop(index)
            for (run, glyphs) in line.visibleGlyphs(in: visibleX) {
                if run.role == .placeholder {
                    TextModeViewController.placeholderBackground.setFill()
                    NSRect(
                        x: originX + run.xExtent.lowerBound, y: top,
                        width: run.xExtent.upperBound - run.xExtent.lowerBound,
                        height: rowHeight
                    ).fill(using: .sourceOver)
                }
                context.saveGState()
                // The view is flipped: flip back around the baseline and keep the text
                // matrix plain, as `HexView` does.
                context.textMatrix = .identity
                context.translateBy(x: 0, y: top + baselineOffset)
                context.scaleBy(x: 1, y: -1)
                context.textPosition = CGPoint(x: originX, y: 0)
                let color = colors[run.role] ?? Self.textColor(for: run.role).cgColor
                colors[run.role] = color
                context.setFillColor(color)
                CTRunDraw(
                    run.glyphs, context,
                    CFRange(location: glyphs.lowerBound, length: glyphs.count))
                context.restoreGState()
            }
        }
    }

    private static func textColor(for role: VirtualTextColorRole?) -> NSColor {
        switch role {
        case .syntax(let kind): StructuredSyntaxPalette.color(for: kind)
        case .placeholder, nil: .textColor
        }
    }
}
