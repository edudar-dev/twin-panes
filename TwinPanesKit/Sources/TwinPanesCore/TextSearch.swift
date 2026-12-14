import Foundation

/// Find and replace in the text mode (D12, docs/spec/editors.md#in-file-find-and-replace):
/// literal, whole-word and
/// regular-expression searches, every range in UTF-16 offsets of the text.
///
/// The calls are synchronous, scale with the text and run on the caller's thread: run them
/// on the search pool with `Searcher.run(_:)` and pass its cancellation token. The text is
/// a `String`, an immutable copy that can cross to the pool. A regex's `^` and `$` match
/// at line starts and ends.
public struct TextSearch: Sendable {
    public struct Options: Equatable, Sendable {
        public var ignoresCase: Bool
        /// A match must not have a word character just before or after it.
        public var matchesWholeWords: Bool
        public var isRegularExpression: Bool

        public init(
            ignoresCase: Bool = false, matchesWholeWords: Bool = false,
            isRegularExpression: Bool = false
        ) {
            self.ignoresCase = ignoresCase
            self.matchesWholeWords = matchesWholeWords
            self.isRegularExpression = isRegularExpression
        }
    }

    public struct Match: Equatable, Sendable {
        public let range: Range<Int>
        /// The search went past the end (or start) of the text and continued from the
        /// other end.
        public let wrapped: Bool
    }

    public struct AllMatches: Equatable, Sendable {
        public let ranges: [Range<Int>]
        /// More matches exist than `ranges` holds.
        public let isTruncated: Bool
    }

    /// One match of Replace All and the text that replaces it.
    public struct Replacement: Equatable, Sendable {
        public let range: Range<Int>
        public let text: String
    }

    public enum PatternError: Error, Equatable {
        case empty
        /// Not a valid regular expression; carries the system's explanation.
        case invalid(String)
    }

    private let expression: NSRegularExpression
    private let isRegularExpression: Bool

    public init(_ pattern: String, options: Options) throws(PatternError) {
        guard !pattern.isEmpty else { throw .empty }
        var source =
            options.isRegularExpression
            ? pattern : NSRegularExpression.escapedPattern(for: pattern)
        if options.matchesWholeWords { source = "(?<!\\w)(?:\(source))(?!\\w)" }
        var regexOptions: NSRegularExpression.Options = [.anchorsMatchLines]
        if options.ignoresCase { regexOptions.insert(.caseInsensitive) }
        do {
            expression = try NSRegularExpression(pattern: source, options: regexOptions)
        } catch {
            throw .invalid(error.localizedDescription)
        }
        isRegularExpression = options.isRegularExpression
    }

    /// Forward: the first match starting at or after the end of `selection`, other than
    /// `selection` itself, so Find Next steps past an empty match at the cursor. Backward:
    /// the last match starting before `selection`. With `wraps`, continues from the other
    /// end of the text. Throws `CancellationError` once `cancellation` is set.
    public func next(
        after selection: Range<Int>, in text: String, direction: Searcher.Direction,
        wraps: Bool = true, cancellation: SearchCancellation = .init()
    ) throws -> Match? {
        let found: Range<Int>?
        switch direction {
        case .forward:
            found = try first(in: text, from: selection.upperBound, cancellation) {
                $0 != selection
            }
        case .backward:
            found = try last(in: text, cancellation) { $0.lowerBound < selection.lowerBound }
        }
        if let found { return Match(range: found, wrapped: false) }
        guard wraps else { return nil }
        let wrapped =
            direction == .forward
            ? try first(in: text, from: 0, cancellation) { _ in true }
            : try last(in: text, cancellation) { _ in true }
        return wrapped.map { Match(range: $0, wrapped: true) }
    }

    /// Every non-overlapping match from the start of the text, up to `limit`.
    public func all(
        in text: String, limit: Int = Searcher.defaultLimit,
        cancellation: SearchCancellation = .init()
    ) throws -> AllMatches {
        var ranges: [Range<Int>] = []
        var truncated = false
        try enumerate(in: text, from: 0, cancellation) { match in
            guard ranges.count < limit else {
                truncated = true
                return false
            }
            ranges.append(match.unitRange)
            return true
        }
        return AllMatches(ranges: ranges, isTruncated: truncated)
    }

    /// Every match with its replacement, for Replace All. A regular expression's `template`
    /// takes `$1`-style references to its groups; otherwise `template` is inserted as typed.
    /// A pattern that matches empty text replaces each empty position once.
    public func replacements(
        in text: String, template: String, cancellation: SearchCancellation = .init()
    ) throws -> [Replacement] {
        var replacements: [Replacement] = []
        try enumerate(in: text, from: 0, cancellation) { match in
            replacements.append(
                Replacement(range: match.unitRange, text: replace(match, in: text, template)))
            return true
        }
        return replacements
    }

    /// What `template` turns the match at `range` into, or nil when a search from the start
    /// of `range` doesn't match exactly `range` (the text or the selection moved on).
    public func replacement(
        forMatchAt range: Range<Int>, in text: String, template: String
    ) -> String? {
        let length = (text as NSString).length
        guard range.upperBound <= length,
            let match = expression.firstMatch(
                in: text, options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds],
                range: NSRange(range.lowerBound..<length)),
            match.unitRange == range
        else { return nil }
        return replace(match, in: text, template)
    }

    private func replace(
        _ match: NSTextCheckingResult, in text: String, _ template: String
    ) -> String {
        let escaped =
            isRegularExpression ? template : NSRegularExpression.escapedTemplate(for: template)
        return expression.replacementString(for: match, in: text, offset: 0, template: escaped)
    }

    private func first(
        in text: String, from start: Int, _ cancellation: SearchCancellation,
        where accepts: (Range<Int>) -> Bool
    ) throws -> Range<Int>? {
        var found: Range<Int>?
        try enumerate(in: text, from: start, cancellation) { match in
            let range = match.unitRange
            if accepts(range) { found = range }
            return found == nil
        }
        return found
    }

    /// The last match from the start of the text that `accepts` takes; stops at the first
    /// one it refuses.
    private func last(
        in text: String, _ cancellation: SearchCancellation,
        where accepts: (Range<Int>) -> Bool
    ) throws -> Range<Int>? {
        var found: Range<Int>?
        try enumerate(in: text, from: 0, cancellation) { match in
            let range = match.unitRange
            guard accepts(range) else { return false }
            found = range
            return true
        }
        return found
    }

    /// Calls `body` with each match from `start` on until it returns false. Bounds are
    /// transparent and unanchored, so lookbehind, `\b` and `^` see the text before `start`.
    private func enumerate(
        in text: String, from start: Int, _ cancellation: SearchCancellation,
        _ body: (NSTextCheckingResult) -> Bool
    ) throws {
        if cancellation.isCancelled { throw CancellationError() }
        let length = (text as NSString).length
        guard start <= length else { return }
        var cancelled = false
        // `.reportProgress` calls back now and then with no match, so a long stretch
        // without matches still notices cancellation.
        expression.enumerateMatches(
            in: text, options: [.reportProgress, .withTransparentBounds, .withoutAnchoringBounds],
            range: NSRange(start..<length)
        ) { match, _, stop in
            if cancellation.isCancelled {
                cancelled = true
                stop.pointee = true
            } else if let match, !body(match) {
                stop.pointee = true
            }
        }
        if cancelled { throw CancellationError() }
    }
}

extension NSTextCheckingResult {
    /// A match's range is always found, never `NSNotFound`.
    fileprivate var unitRange: Range<Int> { range.lowerBound..<range.upperBound }
}
