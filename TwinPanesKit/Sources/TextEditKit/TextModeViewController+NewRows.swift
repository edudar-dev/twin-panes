import AppKit

extension TextModeViewController: NewRowSurface {
    var markHost: NSView { view }

    var visibleOffsets: Range<UInt64>? {
        guard isViewLoaded, let layout = textView.textLayoutManager,
            let content = layout.textContentManager, textLength > 0
        else { return nil }
        layout.textViewportLayoutController.layoutViewport()
        let visible = textView.visibleRect.offsetBy(
            dx: 0, dy: -textView.textContainerOrigin.y)
        func offset(atY y: CGFloat, end: Bool) -> Int? {
            guard let fragment = layout.textLayoutFragment(for: CGPoint(x: 0, y: max(0, y)))
            else { return nil }
            let location =
                end ? fragment.rangeInElement.endLocation : fragment.rangeInElement.location
            return content.offset(from: layout.documentRange.location, to: location)
        }
        let top = offset(atY: visible.minY, end: false) ?? 0
        let bottom = offset(atY: visible.maxY - 1, end: true) ?? textLength
        return top < bottom ? UInt64(top)..<UInt64(bottom) : nil
    }

    func markFrame(of rows: Range<UInt64>) -> NSRect? {
        guard let scrollView = view as? NSScrollView, let visible = visibleOffsets,
            let layout = textView.textLayoutManager, let content = layout.textContentManager
        else { return nil }
        let shown = rows.clamped(to: visible)
        let origin = layout.documentRange.location
        guard !shown.isEmpty,
            let start = content.location(origin, offsetBy: Int(shown.lowerBound))
        else { return nil }
        var extent: ClosedRange<CGFloat>?
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            let first = content.offset(from: origin, to: fragment.rangeInElement.location)
            guard first < shown.upperBound else { return false }
            let frame = fragment.layoutFragmentFrame
            // The empty line after a final newline is no row of the text.
            for line in fragment.textLineFragments where line.characterRange.length > 0 {
                let top = frame.minY + line.typographicBounds.minY
                let bottom = frame.minY + line.typographicBounds.maxY
                let lineStart = first + line.characterRange.location
                guard lineStart < shown.upperBound,
                    lineStart + line.characterRange.length > shown.lowerBound
                else { continue }
                extent =
                    min(
                        top, extent?.lowerBound ?? top)...max(
                        bottom, extent?.upperBound ?? bottom)
            }
            return true
        }
        guard let extent else { return nil }
        let textStart = textView.textContainerOrigin.x
        let inView = textView.convert(
            NSRect(
                x: textStart, y: extent.lowerBound + textView.textContainerOrigin.y, width: 1,
                height: extent.upperBound - extent.lowerBound), to: scrollView)
        let clip = scrollView.contentView.frame
        let frame = NSRect(
            x: inView.minX, y: inView.minY, width: clip.maxX - inView.minX,
            height: inView.height
        ).intersection(clip)
        return frame.isEmpty ? nil : frame
    }

    func addMarks(_ overlay: NSView) {
        guard let scrollView = view as? NSScrollView else { return }
        scrollView.addSubview(overlay, positioned: .above, relativeTo: scrollView.contentView)
    }
}
