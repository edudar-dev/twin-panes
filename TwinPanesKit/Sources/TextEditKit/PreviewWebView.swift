import WebKit

/// A locked-down preview web view (D78) with the handlers its configuration fixes at
/// creation, which a preview retargets when it adopts the view.
@MainActor
final class PreviewWebView {
    private static let scrollMessageName = "tpMdScroll"

    let webView: WKWebView
    let schemeHandler: MarkdownSchemeHandler
    private let messageRelay = ScriptMessageRelay()

    /// Called with a `tp-md:` image address that couldn't be served, and why.
    var onImageFailure: @MainActor @Sendable (String, String) -> Void {
        get { schemeHandler.onImageFailure }
        set { schemeHandler.onImageFailure = newValue }
    }
    /// Called with the body of each scroll message from the page.
    var onScrollMessage: @MainActor (Any) -> Void {
        get { messageRelay.handler }
        set { messageRelay.handler = newValue }
    }

    init(loader: MarkdownImageLoader) {
        schemeHandler = MarkdownSchemeHandler(loader: loader)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.setURLSchemeHandler(schemeHandler, forURLScheme: "tp-md")
        config.userContentController.add(
            messageRelay, contentWorld: .defaultClient, name: Self.scrollMessageName)
        webView = WKWebView(frame: .zero, configuration: config)
        webView.underPageBackgroundColor = .clear
        webView.setAccessibilityIdentifier("markdownPreview")
    }

    /// Breaks the configuration's hold on the handlers and leaves the view hierarchy.
    func discard() {
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: Self.scrollMessageName, contentWorld: .defaultClient)
        webView.navigationDelegate = nil
        webView.removeFromSuperview()
    }
}

private final class ScriptMessageRelay: NSObject, WKScriptMessageHandler {
    var handler: @MainActor (Any) -> Void = { _ in }

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        handler(message.body)
    }
}
