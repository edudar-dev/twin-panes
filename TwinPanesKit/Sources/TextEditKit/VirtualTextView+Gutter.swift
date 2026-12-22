import AppKit
import CoreText

/// What the gutter says beside one row in view.
struct VirtualTextGutterLabel: Equatable {
    let text: String
    /// The top of its row.
    let minY: Double
}

/// The line-number strip left of the text, drawn by the view itself and looking like the
/// editable text mode's `LineNumberRuler` (D77, docs/spec/editors.md#read-only-large-text-viewer).
extension VirtualTextView {
    /// Of the loaded rows in view, from the top one down.
    func gutterLabels() -> [VirtualTextGutterLabel] {
        (viewport?.visibleRows ?? []).enumerated().compactMap { index, row in
            row.map { VirtualTextGutterLabel(text: Self.text(of: $0.label), minY: rowTop(index)) }
        }
    }

    /// The strip runs the view's full height, into the corner left of the horizontal
    /// scroller; its labels stop where the rows do.
    func drawGutter(in context: CGContext) {
        let strip = NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
        NSColor.windowBackgroundColor.setFill()
        strip.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: strip.maxX - 1, y: 0, width: 1, height: strip.height).fill(using: .sourceOver)
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: CGRect(x: 0, y: 0, width: gutterWidth, height: textRect.height))
        Self.configureFontRendering(in: context)
        // CoreText lines, not `NSString.draw`, which took 1.8 ms of main-thread CPU for 80
        // labels instead of 0.6 ms (Debug).
        let font = LineNumbering.digitFont
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        context.setFillColor(colors.gutterText.cgColor)
        // The view is flipped.
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let digitHeight = Double(font.ascender - font.descender)
        let baseline = ((rowHeight - digitHeight) / 2 + Double(font.ascender)).rounded()
        let labelEnd = strip.maxX - LineNumbering.trailingPadding
        for label in gutterLabels() {
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: label.text, attributes: attributes))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            context.textPosition = CGPoint(x: labelEnd - width, y: label.minY + baseline)
            CTLineDraw(line, context)
        }
    }

    private static func text(of label: VirtualTextRowLabel) -> String {
        switch label {
        case .line(let number): String(number)
        case .continuation: "↪"
        case .pending: "~"
        }
    }
}
