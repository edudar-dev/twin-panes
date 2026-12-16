import WebKit

/// Keeps one preview web view loaded ahead of use, so a tab's first preview doesn't wait for
/// WebKit to start. One instance serves the whole app.
@MainActor
public final class MarkdownWebViewSpare {
    private(set) var spare: PreviewWebView?
    public var isReady: Bool { spare != nil }

    public init() {}

    /// Builds the spare unless one is waiting. It loads an empty page to start WebKit, and
    /// its loader denies every image until a preview replaces it.
    public func prepare() {
        guard spare == nil else { return }
        let made = PreviewWebView(
            loader: MarkdownImageLoader(parentFolder: FileManager.default.temporaryDirectory))
        made.webView.loadHTMLString(
            MarkdownHTML.fullPageHTML(bodyHTML: ""), baseURL: MarkdownHTML.baseURL)
        spare = made
    }

    /// Hands the spare over; nil when none is waiting.
    func take() -> PreviewWebView? {
        defer { spare = nil }
        return spare
    }
}
