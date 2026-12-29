import AppKit
import TwinPanesCore
import WorkspaceKit

/// Which syntax tokenizer colors an editable Text view
/// (docs/spec/editors.md#editable-text-mode).
public enum SyntaxHighlightMode: Equatable, Sendable {
    case markdown
    case structured(StructuredFormat)

    nonisolated func tokenize(_ text: String) -> [SyntaxToken] {
        switch self {
        case .markdown: MarkdownSource.tokens(in: text)
        case .structured(let format): StructuredTokenizer.tokenize(text, format: format)
        }
    }
}

/// Shared viewport-only syntax highlighter for Markdown source mode and structured formats
/// in editable Text mode. Owns one running off-main tokenize pass and at most one pending
/// debounced refresh, shifting existing tokens across edits so colors stay steady while typing.
@MainActor
final class SyntaxHighlighter {
    /// Returns at `deadline`, or early once its task is cancelled.
    typealias Pause = @Sendable (_ deadline: ContinuousClock.Instant) async -> Void

    nonisolated static let typingPause: Pause = { deadline in
        // Cancellation is how `highlightNow` ends the pause, not a failure.
        try? await Task.sleep(until: deadline, clock: .continuous)
    }

    private static let debounce: Duration = .milliseconds(160)
    private nonisolated static let parser = DispatchQueue(
        label: "TwinPanes.SyntaxHighlighter", qos: .userInitiated)

    private weak var textView: NSTextView?
    private var parse: @Sendable (String) -> [SyntaxToken]
    private let pause: Pause
    private var revision = 0
    /// What the next parse waits for.
    private enum Request: Equatable {
        case immediate
        case afterTyping(ContinuousClock.Instant)
    }
    private var request: Request?
    private var typingWait: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private(set) var tokens: [SyntaxToken] = []
    private var paintedViewport: NSTextRange?
    private var viewportRefresh: Task<Void, Never>?
    /// Find All's highlighted units, sorted: their text keeps the find color, not the
    /// syntax color, so a match stays readable on the find background.
    var findHighlights: @MainActor () -> [Range<Int>] = { [] }
    /// Foreground color painted over Find All matches, adapting to custom Find Highlight colors.
    var findHighlightTextColor: @MainActor () -> NSColor = {
        TextModeViewController.findHighlightText
    }
    /// Active syntax theme; changing it repaints the viewport without re-tokenizing.
    private(set) var theme: AppTheme = .system
    /// Called right after a paint, before any display pass can clear the redraw flags.
    var didPaint: @MainActor () -> Void = {}

    init(
        textView: NSTextView,
        parse: @escaping @Sendable (String) -> [SyntaxToken] = MarkdownSource.tokens,
        pause: @escaping Pause = SyntaxHighlighter.typingPause
    ) {
        self.textView = textView
        self.parse = parse
        self.pause = pause
        textView.textLayoutManager?.renderingAttributesValidator = { [weak self] layout, fragment in
            self?.render(in: fragment.rangeInElement, using: layout)
        }
    }

    convenience init(
        textView: NSTextView,
        mode: SyntaxHighlightMode,
        pause: @escaping Pause = SyntaxHighlighter.typingPause
    ) {
        self.init(textView: textView, parse: { mode.tokenize($0) }, pause: pause)
    }

    /// Swaps the tokenizer (for example after Save As changes file type).
    func setTokenizer(_ parse: @escaping @Sendable (String) -> [SyntaxToken]) {
        self.parse = parse
    }

    /// Updates the syntax palette and repaints the visible viewport without re-tokenizing.
    func setTheme(_ newTheme: AppTheme) {
        guard newTheme != theme else { return }
        theme = newTheme
        paintedViewport = nil
        if let layout = textView?.textLayoutManager {
            layout.removeRenderingAttribute(.foregroundColor, for: layout.documentRange)
        }
        paintViewport(force: true)
    }

    /// Drops the cached viewport range after an external clear of rendering attributes so
    /// the next scroll repaints previously visited fragments.
    func clearPaintedViewport() {
        paintedViewport = nil
    }

    /// Drops old ranges before a full reload, mode change, or input-method composition.
    func invalidate() {
        revision += 1
        request = nil
        guard !tokens.isEmpty else { return }
        tokens = []
        paintedViewport = nil
        if let layout = textView?.textLayoutManager {
            layout.removeRenderingAttribute(.foregroundColor, for: layout.documentRange)
        }
        redrawText()
    }

    /// Shifts existing tokens across an edit so colors stay steady while the debounced
    /// re-tokenize runs. Bumps `revision` so any in-flight parse for pre-edit text is dropped.
    func shiftTokens(editedRange: NSRange, changeInLength delta: Int) {
        revision += 1
        request = nil
        guard !tokens.isEmpty else { return }
        tokens = Self.shift(tokens, editedRange: editedRange, changeInLength: delta)
        paintedViewport = nil
    }

    /// Pure token shifter preserving sorted, non-overlapping UTF-16 ranges:
    /// - tokens ending at or before the edit stay unchanged;
    /// - tokens starting at or after the edit end shift by `delta`;
    /// - a token enclosing an interior or right-edge edit stretches/shrinks by `delta`;
    /// - tokens covered by or crossing the start of the edit are dropped.
    nonisolated static func shift(
        _ tokens: [SyntaxToken], editedRange: NSRange, changeInLength delta: Int
    ) -> [SyntaxToken] {
        guard !tokens.isEmpty else { return [] }
        let editStart = editedRange.location
        let editEnd = NSMaxRange(editedRange)
        var shifted: [SyntaxToken] = []
        shifted.reserveCapacity(tokens.count)
        for token in tokens {
            let tokStart = token.range.location
            let tokEnd = NSMaxRange(token.range)
            if tokEnd <= editStart {
                shifted.append(token)
            } else if tokStart >= editEnd {
                shifted.append(
                    SyntaxToken(
                        range: NSRange(location: tokStart + delta, length: token.range.length),
                        kind: token.kind))
            } else if tokStart < editStart && editEnd <= tokEnd {
                let newLength = token.range.length + delta
                if newLength > 0 {
                    shifted.append(
                        SyntaxToken(
                            range: NSRange(location: tokStart, length: newLength),
                            kind: token.kind))
                }
            }
        }
        return shifted
    }

    /// Request styling for the edited text after the debounce.
    func schedule() {
        enqueue(.afterTyping(.now + Self.debounce))
    }

    /// Request styling for newly shown text, which nobody is typing into yet: no debounce.
    func highlightNow() {
        enqueue(.immediate)
        typingWait?.cancel()
    }

    /// The immutable string is captured when processing starts, so replaced pending
    /// requests retain no copies.
    private func enqueue(_ next: Request) {
        revision += 1
        request = next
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

    private func paintViewport(force: Bool = false) {
        guard force || !tokens.isEmpty, let layout = textView?.textLayoutManager else { return }
        let viewport =
            layout.textViewportLayoutController.viewportRange
            ?? layout.textLayoutFragment(for: layout.documentRange.location)?.rangeInElement
        guard let viewport, force || viewport != paintedViewport else { return }
        paintedViewport = viewport
        render(in: viewport, using: layout)
        redrawText()
        didPaint()
    }

    /// TextKit 2 draws each paragraph in its own subview, and marking the text view alone
    /// leaves them showing their old colors (#201). Only the viewport has subviews.
    static func redrawText(in textView: NSTextView?) {
        func mark(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(mark)
        }
        textView.map(mark)
    }

    private func redrawText() {
        Self.redrawText(in: textView)
    }

    private func parsePendingSource() async {
        defer { work = nil }
        while let pending = request {
            if case .afterTyping(let deadline) = pending {
                let pause = pause
                let wait = Task { await pause(deadline) }
                typingWait = wait
                await wait.value
                // A later keystroke or newly shown text replaced the request meanwhile.
                guard pending == request else { continue }
            }
            request = nil
            guard let snapshot = textView?.string else { return }
            let requestedRevision = revision
            let parse = self.parse
            let result = await Self.parse(snapshot, with: parse)
            guard requestedRevision == revision else { continue }
            tokens = result
            paintedViewport = nil
            if let layout = textView?.textLayoutManager {
                layout.removeRenderingAttribute(.foregroundColor, for: layout.documentRange)
            }
            paintViewport(force: true)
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
    func render(in fragment: NSTextRange, using layout: NSTextLayoutManager) {
        guard let content = layout.textContentManager else { return }
        layout.removeRenderingAttribute(.foregroundColor, for: fragment)
        let start = content.offset(from: layout.documentRange.location, to: fragment.location)
        let end = content.offset(from: fragment.location, to: fragment.endLocation) + start
        if !tokens.isEmpty {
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
                        .foregroundColor,
                        value: StructuredSyntaxPalette.color(for: token.kind, theme: theme),
                        for: range)
                }
                index += 1
            }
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
                    .foregroundColor, value: findHighlightTextColor(), for: range)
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
