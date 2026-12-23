import AppKit

/// Clicks and drags, found in the rows already loaded: a drag never waits for a read
/// (D77, docs/spec/editors.md#read-only-large-text-viewer). A click in the gutter selects its row; dragging from there
/// goes on by rows. A triple-click selects a visual row, which for a long line is one of its
/// pieces, as a logical line may reach rows that are not loaded.
extension VirtualTextView {
    /// Per tick, as a share of how far the pointer is beyond the text, and at least this
    /// many points.
    private static let autoscrollGain = 0.25
    private static let autoscrollMinimumStep = 2.0
    private static let autoscrollInterval = 1.0 / 30

    private struct Hit {
        let row: VirtualTextRow
        /// The caret place nearest the point, as a UTF-16 offset into the row.
        let caretUnit: Int
        /// The character under the point.
        let characterUnit: Int
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pointerDown(
            at: convert(event.locationInWindow, from: nil), clickCount: event.clickCount,
            extendsSelection: event.modifierFlags.contains(.shift))
    }

    override func mouseDragged(with event: NSEvent) {
        pointerDragged(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) { pointerUp() }

    func pointerDown(at point: CGPoint, clickCount: Int, extendsSelection: Bool) {
        onUserNavigation?()
        let granularity: VirtualTextGranularity =
            point.x < gutterWidth ? .row : VirtualTextGranularity(clickCount: clickCount)
        guard let target = bytes(at: point, granularity: granularity) else { return }
        // Shift keeps the anchor and still goes by words or rows from there.
        let origin = extendsSelection ? selection.anchor..<selection.anchor : target
        dragState = VirtualTextDragState(
            origin: origin, granularity: granularity, lastPoint: point)
        selection = .spanning(origin: origin, to: target)
    }

    func pointerDragged(to point: CGPoint) {
        guard var state = dragState else { return }
        state.lastPoint = point
        dragState = state
        extendDrag(to: point)
        if autoscrollDistance(of: point) != .zero, autoscrollTimer == nil {
            autoscrollTimer = Timer.scheduledTimer(
                withTimeInterval: Self.autoscrollInterval, repeats: true
            ) { [weak self] timer in
                guard let self else { return timer.invalidate() }
                MainActor.assumeIsolated { self.autoscrollStep() }
            }
        }
    }

    func pointerUp() {
        dragState = nil
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
    }

    /// Scrolls one step towards where the pointer is held beyond the text, and takes the
    /// selection on to what has come under it.
    func autoscrollStep() {
        guard let state = dragState else { return pointerUp() }
        let distance = autoscrollDistance(of: state.lastPoint)
        guard distance != .zero else {
            autoscrollTimer?.invalidate()
            autoscrollTimer = nil
            return
        }
        if distance.height != 0 {
            onUserNavigation?()
            viewport?.move { $0.scroll(by: Self.autoscrollStep(distance.height)) }
            scrollers.reveal(.vertical)
        }
        if distance.width != 0 {
            scrollHorizontally(to: horizontalOffset + Self.autoscrollStep(distance.width))
            scrollers.reveal(.horizontal)
        }
        extendDrag(to: state.lastPoint)
    }

    private func extendDrag(to point: CGPoint) {
        guard let state = dragState,
            let target = bytes(at: point, granularity: state.granularity)
        else { return }
        selection = .spanning(origin: state.origin, to: target)
    }

    /// How far `point` is outside the text, in each direction.
    private func autoscrollDistance(of point: CGPoint) -> CGSize {
        func outside(_ value: CGFloat, _ range: Range<CGFloat>) -> CGFloat {
            value < range.lowerBound
                ? value - range.lowerBound
                : value >= range.upperBound ? value - range.upperBound : 0
        }
        return CGSize(
            width: outside(point.x, textRect.minX..<textRect.maxX),
            height: outside(point.y, 0..<textRect.height))
    }

    private static func autoscrollStep(_ distance: CGFloat) -> Double {
        let size = max(autoscrollMinimumStep, abs(Double(distance)) * autoscrollGain)
        return distance < 0 ? -size : size
    }

    /// What `granularity` selects around `point`. Past the rows a point counts as the
    /// nearest, so that dragging beyond the text reaches its ends.
    private func bytes(at point: CGPoint, granularity: VirtualTextGranularity) -> Range<UInt64>? {
        guard let hit = hit(at: point) else { return nil }
        let offsets = hit.row.byteOffsets
        switch granularity {
        case .character:
            return offsets[hit.caretUnit]..<offsets[hit.caretUnit]
        case .word:
            if let range = content?.wordRange(at: offsets[hit.characterUnit]) { return range }
            let units = VirtualTextWords.range(around: hit.characterUnit, in: hit.row.text)
            return offsets[units.lowerBound]..<offsets[units.upperBound]
        case .row:
            return hit.row.bytes
        }
    }

    private func hit(at point: CGPoint) -> Hit? {
        guard let viewport else { return nil }
        let rows = viewport.visibleRows
        guard !rows.isEmpty else { return nil }
        let index = Int(((point.y - rowTop(0)) / rowHeight).rounded(.down))
        guard let row = rows[min(max(0, index), rows.count - 1)], !row.byteOffsets.isEmpty,
            let line = viewport.lines.line(for: row.id)
        else { return nil }
        let x = point.x - textRect.minX - inset.left + horizontalOffset
        let limit = row.contentUnitCount
        return Hit(
            row: row, caretUnit: line.caretUnit(nearestToX: x, in: row.text, limit: limit),
            characterUnit: line.characterUnit(atX: x, in: row.text, limit: limit))
    }
}
