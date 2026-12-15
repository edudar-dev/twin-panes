import AppKit
import TextEditKit

/// Markdown preview layout switching and host integration (`Source | Split | Preview`,
/// `⇧⌘P`, and grant reload; D-d, D-e, D-g, docs/spec/editors.md).
extension EditorItem {
    public var isMarkdownPreviewOnly: Bool {
        mode == .text && isMarkdownType && viewerReason == nil && markdownLayout == .preview
    }

    public var isMarkdownPreviewVisible: Bool {
        mode == .text && isMarkdownType && viewerReason == nil && markdownLayout != .source
    }

    /// Sets the Markdown layout (`Source | Split | Preview`) when eligible, or falls back to
    /// `Source` when unavailable (> 3 MiB or over-long lines).
    public func setMarkdownLayout(_ newLayout: MarkdownLayout) {
        let target: MarkdownLayout = canUseMarkdownPreview ? newLayout : .source
        _ = controller.view
        let previous = markdownLayout
        markdownLayout = target
        controller.syncMarkdownLayout(target)
        if previous != target {
            updateTextEditability()
            updateStatus()
            controller.view.window?.invalidateRestorableState()
        }
    }

    /// Toggles between `Source` and the tab's remembered preview layout (`Split` initially).
    public func toggleMarkdownPreview() {
        guard canUseMarkdownPreview else {
            NSSound.beep()
            return
        }
        _ = controller.view
        if let md = controller.markdownController {
            md.togglePreview()
        } else {
            setMarkdownLayout(markdownLayout == .source ? .split : .source)
        }
    }

    /// Returns a tab whose file stopped being Markdown (Save As to another type) to plain
    /// Source: the preview is torn down and the Markdown-only controls and highlighting go.
    func leaveMarkdownIfNoLongerMarkdown() {
        guard !isMarkdownType else { return }
        controller.markdownController?.tearDownPreview()
        markdownLayout = .source
        updateTextEditability()
        controller.syncMode()
        updateStatus()
    }

    /// Reloads the Markdown preview after the user grants access to its parent folder.
    public func reloadMarkdownAfterGrantChange() {
        controller.updateMarkdownDocumentLocation()
        controller.markdownController?.reloadAfterGrantChange()
    }

    /// Reloads the preview when a Markdown file lies inside `folder`, the folder the user just
    /// granted. Other tabs showing files under it pick up the new access the same way.
    public func reloadMarkdownIfGrantCovers(_ folder: URL) {
        guard isMarkdownType else { return }
        let folderComponents = folder.resolvingSymlinksInPath().pathComponents
        let parentComponents = url.deletingLastPathComponent().resolvingSymlinksInPath()
            .pathComponents
        guard parentComponents.starts(with: folderComponents) else { return }
        reloadMarkdownAfterGrantChange()
    }

    /// Waits for any debounced or in-flight Markdown preview render to complete.
    public func finishMarkdownPreviewUpdates() async {
        await controller.markdownController?.finishPreviewUpdates()
    }
}
