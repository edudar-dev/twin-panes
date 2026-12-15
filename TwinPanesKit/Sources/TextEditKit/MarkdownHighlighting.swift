import AppKit
import TwinPanesCore
import WorkspaceKit

/// Owns one running parse and at most one pending refresh for this text view.
@MainActor
final class MarkdownHighlighting {
    private static let debounce: Duration = .milliseconds(160)
    private nonisolated static let parser = DispatchQueue(
        label: "TwinPanes.MarkdownSource", qos: .userInitiated)

    private weak var textView: NSTextView?
    private let parse: @Sendable (String) -> [SyntaxToken]
    private var revision = 0
    private var deadline: ContinuousClock.Instant?
    private var work: Task<Void, Never>?
    private var tokens: [SyntaxToken] = []
    private var paintedViewport: NSTextRange?
    private var viewportRefresh: Task<Void, Never>?
    /// Find All's highlighted units, sorted: their text keeps the find color, not the
    /// syntax color, so a match stays readable on the find background.
    var findHighlights: @MainActor () -> [Range<Int>] = { [] }

    init(
        textView: NSTextView,
        parse: @escaping @Sendable (String) -> [SyntaxToken] = MarkdownSource.tokens
    ) {
        self.textView = textView
        self.parse = parse
        textView.textLayoutManager?.renderingAttributesValidator = { [weak self] layout, fragment in
            self?.render(in: fragment.rangeInElement, using: layout)
        }
    }

    /// Drops old ranges before the text changes, including while an input method composes.
    func invalidate() {
        revision += 1
        deadline = nil
        guard !tokens.isEmpty else { return }
        tokens = []
        paintedViewport = nil
        if let layout = textView?.textLayoutManager {
            layout.removeRenderingAttribute(.foregroundColor, for: layout.documentRange)
        }
        textView?.needsDisplay = true
    }

    /// Request styling for the current text after the debounce. Capture the immutable
    /// string when processing starts so replaced pending requests retain no copies.
    func schedule() {
        revision += 1
        deadline = .now + Self.debounce
        guard work == nil else { return }
        work = Task { [weak self] in await self?.parsePendingSource() }
    }

    func finish() async {
        await work?.value
        await viewportRefresh?.value
    }

    func viewportChanged() {
        guard !tokens.isEmpty, viewportRefresh == nil else { return }
        viewportRefresh = Task { [weak self] in
            self?.paintViewport()
            self?.viewportRefresh = nil
        }
    }

    private func paintViewport() {
        guard !tokens.isEmpty, let layout = textView?.textLayoutManager else { return }
        let viewport =
            layout.textViewportLayoutController.viewportRange
            ?? layout.textLayoutFragment(for: layout.documentRange.location)?.rangeInElement
        guard let viewport, viewport != paintedViewport else { return }
        paintedViewport = viewport
        render(in: viewport, using: layout)
        textView?.needsDisplay = true
    }

    private func parsePendingSource() async {
        defer { work = nil }
        while let pending = deadline {
            do {
                try await Task.sleep(until: pending, clock: .continuous)
            } catch {
                return
            }
            guard pending == deadline else { continue }
            deadline = nil
            guard let snapshot = textView?.string else { return }
            let requestedRevision = revision
            let result = await Self.parse(snapshot, with: parse)
            guard requestedRevision == revision else { continue }
            tokens = result
            paintViewport()
        }
    }

    private nonisolated static func parse(
        _ snapshot: String, with parse: @Sendable @escaping (String) -> [SyntaxToken]
    ) async -> [SyntaxToken] {
        await withCheckedContinuation { continuation in
            parser.async { continuation.resume(returning: parse(snapshot)) }
        }
    }

    /// TextKit asks for one layout fragment at a time. Only its intersecting spans
    /// become rendering attributes, leaving storage and Find backgrounds alone.
    private func render(in fragment: NSTextRange, using layout: NSTextLayoutManager) {
        guard !tokens.isEmpty, let content = layout.textContentManager else { return }
        let start = content.offset(from: layout.documentRange.location, to: fragment.location)
        let end = content.offset(from: fragment.location, to: fragment.endLocation) + start
        var index = firstToken(endingAfter: start)
        while index < tokens.count, tokens[index].range.location < end {
            let token = tokens[index]
            let lower = max(start, token.range.location)
            let upper = min(end, NSMaxRange(token.range))
            if let from = content.location(fragment.location, offsetBy: lower - start),
                let to = content.location(from, offsetBy: upper - lower),
                let range = NSTextRange(location: from, end: to)
            {
                layout.addRenderingAttribute(
                    .foregroundColor, value: StructuredSyntaxPalette.color(for: token.kind),
                    for: range)
            }
            index += 1
        }
        paintFindHighlightText(from: start, to: end, in: fragment, using: layout)
    }

    /// Puts the find text color back over the highlights that meet the fragment.
    private func paintFindHighlightText(
        from start: Int, to end: Int, in fragment: NSTextRange, using layout: NSTextLayoutManager
    ) {
        let highlights = findHighlights()
        guard let content = layout.textContentManager else { return }
        var low = 0
        var high = highlights.count
        while low < high {
            let middle = low + (high - low) / 2
            if highlights[middle].upperBound <= start {
                low = middle + 1
            } else {
                high = middle
            }
        }
        while low < highlights.count, highlights[low].lowerBound < end {
            let lower = max(start, highlights[low].lowerBound)
            let upper = min(end, highlights[low].upperBound)
            if let from = content.location(fragment.location, offsetBy: lower - start),
                let to = content.location(from, offsetBy: upper - lower),
                let range = NSTextRange(location: from, end: to)
            {
                layout.addRenderingAttribute(
                    .foregroundColor, value: TextModeViewController.findHighlightText, for: range)
            }
            low += 1
        }
    }

    private func firstToken(endingAfter offset: Int) -> Int {
        var low = 0
        var high = tokens.count
        while low < high {
            let middle = low + (high - low) / 2
            if NSMaxRange(tokens[middle].range) <= offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}
