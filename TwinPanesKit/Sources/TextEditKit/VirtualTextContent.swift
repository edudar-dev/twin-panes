/// A row of the exact rows and the byte it is shown from.
struct VirtualTextRowPosition: Equatable, Sendable {
    let number: UInt64
    let start: UInt64
}

/// The rows a content cut around a byte; `rows[i]` starts at `window.rowStarts[i]`.
struct VirtualTextWindowRows: Sendable {
    let window: VirtualTextRowWindow
    let rows: [VirtualTextRow]
}

/// What the virtualized text surface shows (D77, docs/spec/editors.md#read-only-large-text-viewer). One content is
/// one text, of which only the extent grows and the highlights change: after an edit or
/// another encoding the view is given a new one. Requests read and decode off the main
/// actor and answer on it, once.
///
/// Each row brings its gutter label. A pinned row keeps its exact row's, though it is shown
/// from further in.
///
/// A row's `id` must differ wherever its text does: a row cut short or long (a pinned one,
/// or one past the frontier) must not share the id of the exact row at the same byte.
@MainActor
protocol VirtualTextContent: AnyObject {
    var extent: VirtualTextExtent { get }
    /// Set by whoever shows the content, to be called after `extent` has changed.
    var onExtentChange: (@MainActor () -> Void)? { get set }
    /// Set likewise, to be called after rows' highlights have changed. The rows shown are
    /// then asked for again, and requests from then on are answered with the new ones.
    var onHighlightsChange: (@MainActor () -> Void)? { get set }

    /// The exact rows `numbers`, all below `extent.rowCount`. The row `pinned.number`
    /// begins at `pinned.start`, a byte inside it, and ends where it always does.
    func rows(
        _ numbers: Range<UInt64>, pinned: VirtualTextRowPosition?,
        completion: @escaping @MainActor (Result<[VirtualTextRow], any Error>) -> Void)

    /// Rows cut around `byte` without the index: `after` forwards from the row holding it
    /// and `before` ahead of that, as far as the text goes. A byte that started a row of an
    /// earlier answer starts a row again.
    func rows(
        around byte: UInt64, before: Int, after: Int,
        completion: @escaping @MainActor (Result<VirtualTextWindowRows, any Error>) -> Void)

    /// Returns a preindexed source word range, when the content has one.
    func wordRange(at byte: UInt64) -> Range<UInt64>?

    /// Source-word movement when preindexed, including whitespace skipping.
    func wordStart(before byte: UInt64) -> UInt64?
    func wordEnd(after byte: UInt64) -> UInt64?

    /// Returns a known row start without I/O, when the content has an in-memory index.
    func byteStart(of row: UInt64) -> UInt64?

    /// The exact row holding `byte` and where it starts; nil if the index isn't there.
    func locate(
        _ byte: UInt64,
        completion: @escaping @MainActor (Result<VirtualTextRowPosition?, any Error>) -> Void)

    /// The text of the source `bytes`, a non-empty range inside `extent.textBytes` of at
    /// most the view’s copy limit, for Copy. What does not decode, a character cut
    /// by either end included, becomes a plain `U+FFFD`, as in Hex's Copy.
    func copyText(
        of bytes: Range<UInt64>,
        completion: @escaping @MainActor (Result<String, any Error>) -> Void)
}

extension VirtualTextContent {
    func wordRange(at byte: UInt64) -> Range<UInt64>? { nil }
    func wordStart(before byte: UInt64) -> UInt64? { nil }
    func wordEnd(after byte: UInt64) -> UInt64? { nil }
    func byteStart(of row: UInt64) -> UInt64? { nil }
}
