import AppKit
import TwinPanesCore
import WebKit

/// Hardened `WKWebView` Markdown preview with debounced off-main rendering, block-level
/// DOM patching, bidirectional scroll sync, `WKWebView.find`, and local-image grant banner.
@MainActor
public final class MarkdownPreviewView: NSView, WKNavigationDelegate {
    private static let renderDebounce: Duration = .milliseconds(200)
    private nonisolated static let renderQueue = DispatchQueue(
        label: "TwinPanes.MarkdownPreview", qos: .userInitiated)

    public var onOpenExternalURL: (@MainActor (URL) -> Void)? = { NSWorkspace.shared.open($0) }
    public var onOpenRelativeLink: (@MainActor (String) -> Void)?
    public var onRequestFolderGrant: (@MainActor () -> Void)?
    public var onPreviewScrollToLine: (@MainActor (Double) -> Void)?
    public var hasParentFolderGrant: (@MainActor () -> Bool)?
    public var theme: AppTheme = .system {
        didSet {
            guard theme != oldValue else { return }
            applyThemeToLoadedPage()
        }
    }

    private let spare: MarkdownWebViewSpare?
    private var parentFolder: URL
    private var imageLoader: MarkdownImageLoader
    private var page: PreviewWebView?
    private var webView: WKWebView? { page?.webView }
    /// The latest full page load; a spare's own blank load must not count as it.
    private var pageLoad: WKNavigation?

    private let rootStack = NSStackView()
    private let banner = NSView()
    private let bannerLabel = NSTextField(
        labelWithString: "Images next to this file need access to its folder")
    private let grantButton = NSButton(
        title: "Grant Access…", target: nil, action: nil)

    private var latestSource = ""
    private var revision = 0
    private var deadline: ContinuousClock.Instant?
    private var renderTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var renderTaskID = 0
    private var renderedBlocks: [MarkdownHTML.Block] = []
    private var hasRelativeImages = false
    private var hasCompletedInitialLoad = false
    private var pageLoadWaiters: [CheckedContinuation<Void, Never>] = []
    private var needsFullReload = true
    private var pendingScrollLine: Double?
    private var lastPatchWallSeconds: Double = 0
    private var failedImageCount = 0

    /// Count of block-level DOM patches vs full page loads (exposed for tests/smoke).
    public private(set) var domPatchCount = 0
    public private(set) var fullLoadCount = 0
    public var isWebViewCreated: Bool { webView != nil }
    public var isGrantBannerVisible: Bool { !banner.isHidden }
    public var lastRenderDurationSeconds: Double { lastPatchWallSeconds }
    public var lastFailedImageCount: Int { failedImageCount }

    public init(
        parentFolder: URL,
        spare: MarkdownWebViewSpare? = nil,
        grantAccess: @escaping @Sendable (URL) -> (allowed: Bool, scope: SecurityScope?) = { _ in
            (false, nil)
        }
    ) {
        self.spare = spare
        self.parentFolder = parentFolder
        self.imageLoader = MarkdownImageLoader(
            parentFolder: parentFolder, grantAccess: grantAccess)
        super.init(frame: .zero)
        configureBanner()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override public var acceptsFirstResponder: Bool { true }

    override public func becomeFirstResponder() -> Bool {
        if let webView, let window { return window.makeFirstResponder(webView) }
        return super.becomeFirstResponder()
    }

    override public func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBannerAppearance()
    }

    private func updateBannerAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            banner.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        }
    }

    private func configureBanner() {
        rootStack.orientation = .vertical
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        banner.wantsLayer = true
        updateBannerAppearance()
        banner.isHidden = true
        banner.setContentHuggingPriority(.required, for: .vertical)
        bannerLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        bannerLabel.textColor = .secondaryLabelColor
        bannerLabel.lineBreakMode = .byTruncatingTail
        bannerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        grantButton.controlSize = .small
        grantButton.bezelStyle = .rounded
        grantButton.target = self
        grantButton.action = #selector(requestGrant(_:))
        grantButton.setAccessibilityIdentifier("markdownGrantAccess")

        let row = NSStackView(views: [bannerLabel, NSView(), grantButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        banner.addSubview(row)
        banner.addSubview(sep)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: banner.topAnchor),
            row.leadingAnchor.constraint(equalTo: banner.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: banner.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: sep.topAnchor),
            sep.leadingAnchor.constraint(equalTo: banner.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: banner.trailingAnchor),
            sep.bottomAnchor.constraint(equalTo: banner.bottomAnchor),
            sep.heightAnchor.constraint(equalToConstant: 1),
        ])
        rootStack.addArrangedSubview(banner)
    }

    private func ensureWebView() -> WKWebView {
        if let webView { return webView }
        let page = spare?.take() ?? PreviewWebView(loader: imageLoader)
        page.schemeHandler.updateLoader(imageLoader)
        page.onImageFailure = { [weak self] urlString, reason in
            self?.handleFailedImage(urlString: urlString, reason: reason)
        }
        page.onScrollMessage = { [weak self] message in self?.handleScrollMessage(message) }
        let wv = page.webView
        wv.frame = bounds
        wv.navigationDelegate = self
        rootStack.addArrangedSubview(wv)
        self.page = page
        updateBannerVisibility()
        return wv
    }

    public func updateDocumentLocation(
        parentFolder: URL,
        grantAccess: @escaping @Sendable (URL) -> (allowed: Bool, scope: SecurityScope?)
    ) {
        let locationChanged = self.parentFolder != parentFolder
        self.parentFolder = parentFolder
        self.imageLoader = MarkdownImageLoader(
            parentFolder: parentFolder, grantAccess: grantAccess)
        page?.schemeHandler.updateLoader(imageLoader)
        if locationChanged { needsFullReload = true }
        updateBannerVisibility()
    }

    /// Schedules a debounced off-main render of `source` (200 ms), dropping stale results.
    public func update(source: String, immediate: Bool = false) {
        latestSource = source
        revision += 1
        deadline = immediate ? .now : (.now + Self.renderDebounce)
        if immediate {
            debounceTask?.cancel()
            debounceTask = nil
        }
        if renderTask == nil {
            renderTaskID += 1
            let taskID = renderTaskID
            renderTask = Task { [weak self] in await self?.runRenderLoop(taskID: taskID) }
        }
    }

    public func finishUpdates() async {
        await renderTask?.value
    }

    /// Returns once the pending render has issued its full page load and WebKit has finished
    /// (or abandoned) that load; returns at once when the page is already loaded.
    public func waitForPageLoad() async {
        await finishUpdates()
        guard webView != nil, !hasCompletedInitialLoad else { return }
        await withCheckedContinuation { pageLoadWaiters.append($0) }
    }

    private func resumePageLoadWaiters() {
        let waiters = pageLoadWaiters
        pageLoadWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// Reloads the preview (for example after the user grants folder access).
    public func reloadAfterGrantChange() {
        imageLoader.resetBudget()
        failedImageCount = 0
        needsFullReload = true
        updateBannerVisibility()
        update(source: latestSource, immediate: true)
    }

    public func hidePreview() {
        cancelPendingRenderWork()
        imageLoader.resetBudget()
        if hasRelativeImages {
            needsFullReload = true
        }
        webView?.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast
        ) {}
    }

    public func tearDown() {
        cancelPendingRenderWork()
        page?.discard()
        page = nil
        pageLoad = nil
        renderedBlocks = []
        hasRelativeImages = false
        failedImageCount = 0
        pendingScrollLine = nil
        hasCompletedInitialLoad = false
        needsFullReload = true
        imageLoader.resetBudget()
        updateBannerVisibility()
        resumePageLoadWaiters()
    }

    private func cancelPendingRenderWork() {
        revision += 1
        renderTaskID += 1
        deadline = nil
        debounceTask?.cancel()
        debounceTask = nil
        renderTask?.cancel()
        renderTask = nil
    }

    public func scrollToSourceLine(_ line: Double) {
        guard hasCompletedInitialLoad, let webView,
            let target = MarkdownPreviewPatch.scrollTarget(forLine: line, in: renderedBlocks)
        else {
            pendingScrollLine = line
            return
        }
        pendingScrollLine = nil
        Task { [weak webView] in
            guard let webView else { return }
            _ = try? await webView.callAsyncJavaScript(
                """
                const el = document.getElementById(id);
                if (!el) return;
                const next = nextId ? document.getElementById(nextId) : null;
                const top = el.offsetTop;
                const span = next ? Math.max(0, next.offsetTop - top) : el.offsetHeight;
                const prevY = window.scrollY;
                window.__tpMdSuppressScroll = true;
                window.scrollTo(0, top + span * fraction);
                if (Math.abs(window.scrollY - prevY) < 0.5) {
                    window.__tpMdSuppressScroll = false;
                }
                """,
                arguments: [
                    "id": target.id,
                    "nextId": target.nextID ?? "",
                    "fraction": target.fraction,
                ],
                in: nil, contentWorld: .defaultClient)
        }
    }

    public func find(_ text: String, backwards: Bool, ignoresCase: Bool) async -> Bool {
        guard let webView, !text.isEmpty else { return false }
        let config = WKFindConfiguration()
        config.backwards = backwards
        config.caseSensitive = !ignoresCase
        config.wraps = true
        return (try? await webView.find(text, configuration: config).matchFound) ?? false
    }

    public func clearFindSelection() async {
        guard let webView else { return }
        _ = try? await webView.callAsyncJavaScript(
            "window.getSelection()?.removeAllRanges();",
            arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    /// Evaluates JS in `.defaultClient` (used by smoke tests to inspect rendered DOM state).
    public func evaluatePreviewScript(_ script: String) async -> Any? {
        guard let webView else { return nil }
        return try? await webView.callAsyncJavaScript(
            script, arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    @objc private func requestGrant(_ sender: Any?) {
        onRequestFolderGrant?()
    }

    private func updateBannerVisibility() {
        let granted = hasParentFolderGrant?() ?? false
        banner.isHidden = !(hasRelativeImages && !granted)
    }

    private func runRenderLoop(taskID: Int) async {
        defer {
            if renderTaskID == taskID {
                renderTask = nil
                debounceTask = nil
            }
        }
        while !Task.isCancelled, renderTaskID == taskID, let pending = deadline {
            if pending > .now {
                let sleepTask = Task<Void, Never> {
                    try? await Task.sleep(until: pending, clock: .continuous)
                }
                debounceTask = sleepTask
                await sleepTask.value
                debounceTask = nil
                guard !Task.isCancelled, renderTaskID == taskID else { return }
                if let current = deadline, current > .now { continue }
            }
            deadline = nil
            await renderNow(latestSource, revision: revision)
        }
    }

    private func renderNow(_ source: String, revision targetRevision: Int) async {
        let clock = ContinuousClock()
        let start = clock.now
        let result = await Self.renderOffMain(source)
        guard !Task.isCancelled, targetRevision == revision else { return }
        hasRelativeImages = result.hasRelativeImages
        updateBannerVisibility()
        let wv = ensureWebView()
        if needsFullReload || !hasCompletedInitialLoad {
            needsFullReload = false
            hasCompletedInitialLoad = false
            imageLoader.resetBudget()
            failedImageCount = 0
            renderedBlocks = result.blocks
            fullLoadCount += 1
            pageLoad = wv.loadHTMLString(
                MarkdownHTML.fullPageHTML(bodyHTML: result.bodyHTML, theme: theme),
                baseURL: MarkdownHTML.baseURL)
        } else {
            await applyPatch(
                MarkdownPreviewPatch.plan(from: renderedBlocks, to: result.blocks),
                newBlocks: result.blocks, in: wv, revision: targetRevision)
        }
        lastPatchWallSeconds = clock.now - start > .zero ? durationSeconds(clock.now - start) : 0
    }

    private func applyPatch(
        _ plan: MarkdownPreviewPatch.Plan, newBlocks: [MarkdownHTML.Block], in wv: WKWebView,
        revision targetRevision: Int
    ) async {
        guard !Task.isCancelled, targetRevision == revision, wv === self.webView else { return }
        do {
            switch plan {
            case .none:
                return
            case .patchBlocks(let patches):
                let ids = patches.map(\.id)
                let htmls = patches.map(\.html)
                _ = try await wv.callAsyncJavaScript(
                    """
                    for (let i = 0; i < ids.length; i++) {
                        const el = document.getElementById(ids[i]);
                        if (el) el.outerHTML = htmls[i];
                    }
                    """,
                    arguments: ["ids": ids, "htmls": htmls],
                    in: nil, contentWorld: .defaultClient)
            case .replaceAll(let bodyHTML):
                _ = try await wv.callAsyncJavaScript(
                    """
                    const y = window.scrollY;
                    const main = document.getElementById('tp-md-content');
                    if (main) { main.innerHTML = body; window.scrollTo(0, y); }
                    """,
                    arguments: ["body": bodyHTML],
                    in: nil, contentWorld: .defaultClient)
            }
            guard !Task.isCancelled, wv === self.webView, !needsFullReload else { return }
            domPatchCount += 1
            renderedBlocks = newBlocks
        } catch {
            if wv === self.webView { needsFullReload = true }
        }
    }

    private func handleFailedImage(urlString: String, reason: String) {
        failedImageCount += 1
        guard let webView else { return }
        Task {
            _ = try? await webView.callAsyncJavaScript(
                """
                const imgs = document.querySelectorAll('img[data-tp-md-local="1"]');
                for (const img of imgs) {
                    if (img.getAttribute('src') === targetSrc || img.src === targetSrc) {
                        const span = document.createElement('span');
                        span.className = 'tp-md-img-placeholder';
                        span.dataset.reason = reason;
                        const alt = img.getAttribute('alt') || '';
                        span.textContent = alt ? `${alt} (${reason})` : reason;
                        img.replaceWith(span);
                    }
                }
                """,
                arguments: ["targetSrc": urlString, "reason": reason],
                in: nil, contentWorld: .defaultClient)
        }
    }

    private func handleScrollMessage(_ body: Any) {
        guard let line = (body as? NSNumber)?.doubleValue else { return }
        onPreviewScrollToLine?(line)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigation === pageLoad else { return }
        hasCompletedInitialLoad = true
        applyThemeToLoadedPage()
        installScrollListener(in: webView)
        if let pendingScrollLine { scrollToSourceLine(pendingScrollLine) }
        resumePageLoadWaiters()
        // Refilled only now, so building it doesn't delay this preview.
        spare?.prepare()
    }

    private func applyThemeToLoadedPage() {
        guard hasCompletedInitialLoad, let webView else { return }
        let themeValue = theme == .system ? "" : theme.rawValue
        Task { [weak webView] in
            guard let webView else { return }
            _ = try? await webView.callAsyncJavaScript(
                """
                if (theme) {
                    document.documentElement.dataset.tpTheme = theme;
                } else {
                    delete document.documentElement.dataset.tpTheme;
                }
                """,
                arguments: ["theme": themeValue],
                in: nil, contentWorld: .defaultClient)
        }
    }

    public func webView(
        _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error
    ) {
        guard navigation === pageLoad else { return }
        resumePageLoadWaiters()
    }

    public func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        guard navigation === pageLoad else { return }
        resumePageLoadWaiters()
    }

    public func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        if !hasCompletedInitialLoad && navigationAction.navigationType == .other {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        guard navigationAction.navigationType == .linkActivated,
            let url = navigationAction.request.url
        else { return }
        routeClickedLink(url)
    }

    func routeClickedLink(_ url: URL) {
        if url.scheme == "tp-md", url.host == "doc",
            let fragment = url.fragment(percentEncoded: false), !fragment.isEmpty
        {
            scrollToAnchor(fragment)
            return
        }
        if url.scheme == "tp-md", url.host == "link",
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let target = components.queryItems?.first(where: { $0.name == "to" })?.value
        {
            onOpenRelativeLink?(target)
            return
        }
        if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
            onOpenExternalURL?(url)
        }
    }

    private func scrollToAnchor(_ anchor: String) {
        guard let webView else { return }
        Task {
            _ = try? await webView.callAsyncJavaScript(
                """
                const el = document.getElementById(anchor) || document.getElementById(anchor.toLowerCase());
                if (el) el.scrollIntoView();
                """,
                arguments: ["anchor": anchor],
                in: nil, contentWorld: .defaultClient)
        }
    }

    private func installScrollListener(in webView: WKWebView) {
        Task {
            _ = try? await webView.callAsyncJavaScript(
                """
                if (!window.__tpMdScrollInstalled) {
                    window.__tpMdScrollInstalled = true;
                    window.addEventListener('scroll', () => {
                        if (window.__tpMdSuppressScroll) {
                            window.__tpMdSuppressScroll = false;
                            return;
                        }
                        const main = document.getElementById('tp-md-content');
                        if (!main || main.children.length === 0) return;
                        const y = window.scrollY;
                        const children = main.children;
                        let lo = 0, hi = children.length - 1;
                        while (lo < hi) {
                            const mid = (lo + hi + 1) >> 1;
                            if (children[mid].offsetTop <= y) lo = mid; else hi = mid - 1;
                        }
                        const cur = children[lo];
                        const next = lo + 1 < children.length ? children[lo + 1] : null;
                        const curLine = parseFloat(cur.dataset.line || '1');
                        let line = curLine;
                        if (next) {
                            const nextLine = parseFloat(next.dataset.line || String(curLine));
                            const span = Math.max(1, next.offsetTop - cur.offsetTop);
                            const frac = Math.min(1, Math.max(0, (y - cur.offsetTop) / span));
                            line = curLine + (nextLine - curLine) * frac;
                        }
                        window.webkit.messageHandlers.tpMdScroll.postMessage(line);
                    }, { passive: true });
                }
                """,
                arguments: [:], in: nil, contentWorld: .defaultClient)
        }
    }

    private nonisolated static func renderOffMain(
        _ source: String
    ) async
        -> MarkdownHTML
        .DocumentResult
    {
        await withCheckedContinuation { continuation in
            renderQueue.async { continuation.resume(returning: MarkdownHTML.render(source)) }
        }
    }

    private func durationSeconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
}
