import AppKit
import CoreText
import TwinPanesCore
import WorkspaceKit

extension VirtualTextView {
    /// A part of a match left beside a selection is not drawn if narrower than this: it is
    /// the rounding between two measures of the same edge.
    private static let negligibleMatchWidth: CGFloat = 0.5

    /// Colors are set here and not in the shaped lines, so that an appearance change is
    /// only a redraw (D77, docs/spec/editors.md#read-only-large-text-viewer).
    override func draw(_ dirtyRect: NSRect) {
        let step = StepTiming.start("draw virtual text")
        defer { step?.end() }
        colors.background.setFill()
        dirtyRect.intersection(bounds).fill()
        guard let viewport, let context = NSGraphicsContext.current?.cgContext else { return }
        if showsGutter { drawGutter(in: context) }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: textRect)
        Self.configureFontRendering(in: context)

        // Resolved once a frame: a palette color is made anew each time it is asked for,
        // and a colored view has thousands of runs.
        var roleColors: [VirtualTextColorRole?: CGColor] = [:]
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
        // Where the highlight shows. A selection over it keeps the normal colors, and nothing
        // is painted under one, or the match's antialiased edge would show around it.
        let matched = rows.flatMap { row in
            row.highlights.flatMap { Self.parts(of: $0, outside: row.selection) }.map { extent in
                NSRect(
                    x: originX + extent.lowerBound, y: row.top,
                    width: extent.upperBound - extent.lowerBound, height: rowHeight)
            }
        }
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
            for extent in row.selection {
                fill(extent, selectionColor)
            }
        }
        // Opaque, so that its text color reads on it in every theme and appearance, and
        // so that it covers a placeholder's tint.
        colors.findHighlight.setFill()
        for rect in matched {
            rect.fill(using: .sourceOver)
        }
        /// The carets and glyphs, in `matchColor` if given and else in their own colors.
        func drawText(in matchColor: NSColor?) {
            for row in rows {
                if let caret = row.caret {
                    (matchColor ?? colors.text).setFill()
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
                    let color = roleColors[run.role] ?? textColor(for: run.role).cgColor
                    roleColors[run.role] = color
                    context.setFillColor(matchColor?.cgColor ?? color)
                    CTRunDraw(
                        run.glyphs, context,
                        CFRange(location: glyphs.lowerBound, length: glyphs.count))
                    context.restoreGState()
                }
            }
        }
        guard !matched.isEmpty else { return drawText(in: nil) }
        // Drawn twice, outside the highlight and inside it, so that a glyph reaching
        // across its edge changes color exactly there.
        context.saveGState()
        context.addRect(bounds)
        context.addRects(matched)
        context.clip(using: .evenOdd)
        drawText(in: nil)
        context.restoreGState()
        context.clip(to: matched)
        drawText(in: colors.findHighlightText)
    }

    /// What is left of `extent` once `covers` are taken out of it.
    private static func parts(
        of extent: Range<CGFloat>, outside covers: [Range<CGFloat>]
    ) -> [Range<CGFloat>] {
        covers.reduce([extent]) { parts, cover in
            parts.flatMap { part in
                let before = part.clamped(
                    to: part.lowerBound..<max(part.lowerBound, cover.lowerBound))
                let after = part.clamped(
                    to: min(part.upperBound, cover.upperBound)..<part.upperBound)
                return [before, after].filter {
                    $0.upperBound - $0.lowerBound >= negligibleMatchWidth
                }
            }
        }
    }

    private func textColor(for role: VirtualTextColorRole?) -> NSColor {
        switch role {
        case .syntax(let kind): colors.syntaxColor(for: kind)
        case .placeholder, nil: colors.text
        }
    }

    /// Configures CoreText font antialiasing, smoothing, and subpixel positioning to match
    /// AppKit TextKit 2 (`NSTextView`) rendering across opaque layers and offscreen bitmaps.
    static func configureFontRendering(in context: CGContext) {
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(true)
        context.setShouldSmoothFonts(true)
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsFontSubpixelQuantization(true)
        context.setShouldSubpixelQuantizeFonts(true)
    }
}
