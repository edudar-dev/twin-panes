import AppKit
import CoreText
import TwinPanesCore
import WorkspaceKit

extension VirtualTextView {
    /// Of the find highlight color over the text background. In full, as the editable text
    /// mode has it, Dark Mode's white text can't be read on it.
    private static let highlightStrength: CGFloat = 0.4

    /// Colors are set here and not in the shaped lines, so that an appearance change is
    /// only a redraw (D77, docs/spec/editors.md#read-only-large-text-viewer).
    override func draw(_ dirtyRect: NSRect) {
        let step = StepTiming.start("draw virtual text")
        defer { step?.end() }
        NSColor.textBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
        guard let viewport, let context = NSGraphicsContext.current?.cgContext else { return }
        if showsGutter { drawGutter(in: context) }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: textRect)

        // Resolved once a frame: a palette color is made anew each time it is asked for,
        // and a colored view has thousands of runs.
        var colors: [VirtualTextColorRole?: CGColor] = [:]
        let originX = textRect.minX + inset.left - horizontalOffset
        let visibleX = CGFloat(textRect.minX - originX)..<CGFloat(textRect.maxX - originX)
        // Only cache hits: drawing never waits for a read or for shaping.
        let rows = viewport.visibleRows.enumerated().compactMap { index, row in
            row.flatMap { row in
                viewport.lines.line(for: row.id).map { line in
                    // Until the shaper has measured them, the line holds the previous ones.
                    let highlights =
                        line.highlightedUnits == row.highlights
                        ? line.visibleHighlights(in: visibleX) : []
                    return (
                        top: rowTop(index), glyphs: line.visibleGlyphs(in: visibleX),
                        highlights: highlights, selection: selectionExtents(of: row, in: line),
                        caret: caretRect(in: row, line: line, top: rowTop(index))
                    )
                }
            }
        }
        // Opaque, so that it covers a placeholder's tint.
        let findHighlight = TextModeViewController.findHighlight
        let highlight =
            NSColor.textBackgroundColor.blended(
                withFraction: Self.highlightStrength, of: findHighlight) ?? findHighlight
        // Every background before any glyph, so that none covers a mark reaching out of its
        // run or row.
        for row in rows {
            func fill(_ extent: Range<CGFloat>, _ color: NSColor) {
                color.setFill()
                NSRect(
                    x: originX + extent.lowerBound, y: row.top,
                    width: extent.upperBound - extent.lowerBound, height: rowHeight
                ).fill(using: .sourceOver)
            }
            for (run, _) in row.glyphs where run.role == .placeholder {
                fill(run.xExtent, TextModeViewController.placeholderBackground)
            }
            for extent in row.highlights {
                fill(extent, highlight)
            }
            for extent in row.selection {
                fill(extent, selectionColor)
            }
        }
        for row in rows {
            if let caret = row.caret {
                NSColor.textColor.setFill()
                caret.offsetBy(dx: originX, dy: 0).fill(using: .sourceOver)
            }
            for (run, glyphs) in row.glyphs {
                context.saveGState()
                // The view is flipped: flip back around the baseline and keep the text
                // matrix plain, as `HexView` does.
                context.textMatrix = .identity
                context.translateBy(x: 0, y: row.top + baselineOffset)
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
