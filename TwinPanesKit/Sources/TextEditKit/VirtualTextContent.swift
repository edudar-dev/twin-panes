/// The rows a content cut around a byte; `rows[i]` starts at `window.rowStarts[i]`.
struct VirtualTextWindowRows: Sendable {
    let window: VirtualTextRowWindow
    let rows: [VirtualTextRow]
}

/// What the virtualized text surface shows (`docs/plans/M9b.md`, D-e, D-f). One content is
/// one text, of which only the extent grows: after an edit or another encoding the view is
/// given a new one. Requests read and decode off the main actor and answer on it, once.
///
/// A row's `id` must differ wherever its text does: a row cut short or long (a pinned one,
/// or one past the frontier) must not share the id of the exact row at the same byte.
@MainActor
protocol VirtualTextContent: AnyObject {
    var extent: VirtualTextExtent { get }
    /// Set by whoever shows the content, to be called after `extent` has changed.
    var onExtentChange: (@MainActor () -> Void)? { get set }

    /// Rows cut around `byte` without the index: `after` forwards from the row holding it
    /// and `before` ahead of that, as far as the text goes. A byte that started a row of an
    /// earlier answer starts a row again.
    func rows(
        around byte: UInt64, before: Int, after: Int,
        completion: @escaping @MainActor (Result<VirtualTextWindowRows, any Error>) -> Void)
}
