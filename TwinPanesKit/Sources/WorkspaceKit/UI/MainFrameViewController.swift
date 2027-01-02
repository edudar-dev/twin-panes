import AppKit
import TwinPanesCore

extension NSToolbarItem.Identifier {
    /// Toolbar identifier for toggling the operations activity popover.
    public static let toggleOperations = NSToolbarItem.Identifier("toggleOperations")
    /// Toolbar identifier for toggling the trailing preview pane.
    public static let togglePreviewPane = NSToolbarItem.Identifier("togglePreviewPane")
}

/// A panel divider that couldn't go where the user had it.
private struct PushedDivider {
    let wanted: Double
    let shown: Double
}

/// Renders a `MainFrameLayout`: panel slots with tab bars, optional sidebar and trailing
/// preview pane, the zoom overlay, bottom accessory, and per-panel status lines. Also
/// the responder for frame-level commands (close tab, zoom, tab switching).
///
/// The bottom drawer (M12) exists in the model but isn't drawn yet.
@MainActor
public final class MainFrameViewController: NSViewController, WorkspaceHost,
    CommandScopeProviding, NSMenuItemValidation, NSToolbarItemValidation, NSSplitViewDelegate,
    NSPopoverDelegate
{
    public let layout: MainFrameLayout
    private let closeCoordinator: CloseCoordinator
    private weak var workspace: WorkspaceRegistry?

    private var slotControllers: [SlotID: SlotViewController] = [:]
    private let zoomHost = ItemHostViewController()
    private let split = PanelSplitView()
    let dividerPercentage = DividerPercentageView()
    /// How long the percentage stays after resizing ends.
    var dividerPercentageLinger = Duration.seconds(1)
    private(set) var dividerPercentageHiding: Task<Void, Never>?
    /// The split controller hosting the sidebar and the panel area so AppKit gives the
    /// sidebar full-height system material and toolbar tracking.
    private let splitViewController = SidebarSplitViewController()
    /// Fills only under a named theme: the sidebar's material would otherwise keep
    /// system colors (on macOS 15 it blends with the desktop, not the window).
    private let sidebarHostController = ContainerViewController(
        view: ChromeFillView(system: .clear))
    private let contentController = ContainerViewController()
    private let previewHostController = ContainerViewController()
    private lazy var sidebarItem: NSSplitViewItem = {
        let item = NSSplitViewItem(sidebarWithViewController: sidebarHostController)
        item.canCollapse = true
        item.isCollapsed = true
        item.minimumThickness = 120
        item.maximumThickness = 400
        item.holdingPriority = .init(260)
        return item
    }()
    private lazy var contentItem: NSSplitViewItem = {
        let item = NSSplitViewItem(viewController: contentController)
        item.holdingPriority = .defaultLow
        return item
    }()
    // Regular split item (never `inspectorWithViewController:`), so `SidebarSplitViewController`
    // does not claim or validate `toggleInspector:` against the hex editor's Data Inspector.
    private lazy var previewItem: NSSplitViewItem = {
        let item = NSSplitViewItem(viewController: previewHostController)
        item.canCollapse = true
        item.isCollapsed = true
        item.minimumThickness = 220
        item.maximumThickness = 480
        item.holdingPriority = .init(260)
        return item
    }()
    private static let defaultSidebarWidth: CGFloat = 180
    private static let defaultPreviewWidth: CGFloat = 260
    /// The width to show the sidebar at: restored, or its last width before hiding.
    private var sidebarWidth = MainFrameViewController.defaultSidebarWidth
    private var wantsSidebarShown = true
    /// The width to show the preview pane at: restored, or its last width before hiding.
    private var previewWidth = MainFrameViewController.defaultPreviewWidth
    private var wantsPreviewShown = false
    private var isPlacingSidePanes = false
    private var lastNotifiedPreviewShown: Bool?
    private let zoomStatus = PanelStatusView()
    private let zoomStripe = PaneStripeView()
    private var token: ObservationToken?
    private var lastFocusedItemID: ItemID?
    /// Set once the divider is placed, when the window first appears.
    private var hasPlacedDivider = false
    private var restoredDividerFraction: Double?
    /// Set while a side pane leaves a panel too little room for the user's divider.
    private var pushedDivider: PushedDivider?
    /// Above the error that rounding the divider to a whole point makes.
    private static let dividerFractionTolerance = 0.005
    /// Each item's own host; items hold theirs weakly.
    private var itemHosts: [ItemID: ItemStatusHost] = [:]

    /// With a `dispatcher`, the frame shows the function-key bar (D51,
    /// docs/spec/workspace.md#single-main-frame-and-layout).
    public init(
        layout: MainFrameLayout, closeCoordinator: CloseCoordinator,
        dispatcher: CommandDispatcher? = nil, workspace: WorkspaceRegistry? = nil
    ) {
        self.layout = layout
        self.closeCoordinator = closeCoordinator
        self.workspace = workspace
        functionKeyBar = dispatcher.map(FunctionKeyBar.init(dispatcher:))
        super.init(nibName: nil, bundle: nil)
    }

    public let functionKeyBar: FunctionKeyBar?

    /// Whether the function-key bar shows; it starts hidden (D51), and the app keeps the
    /// choice for every window.
    public var isFunctionKeyBarShown = false {
        didSet { showFunctionKeyBar() }
    }
    private var functionKeyBarHeight: NSLayoutConstraint?
    private static let functionKeyBarShownHeight: CGFloat = 24

    private func showFunctionKeyBar() {
        guard let functionKeyBar else { return }
        functionKeyBar.isHidden = !isFunctionKeyBarShown
        functionKeyBarHeight?.constant =
            isFunctionKeyBarShown ? Self.functionKeyBarShownHeight : 0
        if isFunctionKeyBarShown { functionKeyBar.update(for: viewIfLoaded?.window) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    public var commandScopes: [BindingScope] { [.mainFrame] }

    // MARK: View

    public override func loadView() {
        let root = NSView()

        split.isVertical = true
        split.delegate = self
        split.dividerStyle = .thin
        split.onDoubleClick = { [weak self] in self?.equalizePanels(nil) }
        split.onDragEnd = { [weak self] in self?.hideDividerPercentageLater() }
        split.translatesAutoresizingMaskIntoConstraints = false
        for slot in [SlotID.leftPanel, .rightPanel] {
            let controller = SlotViewController(slot: slot, frame: self)
            slotControllers[slot] = controller
            contentController.addChild(controller)
            split.addArrangedSubview(controller.view)
        }
        // Outrank content hugging (250) while letting the surrounding side panes hold at 260.
        split.setHoldingPriority(.init(251), forSubviewAt: 0)
        split.setHoldingPriority(.init(251), forSubviewAt: 1)

        contentController.addChild(zoomHost)
        zoomHost.view.translatesAutoresizingMaskIntoConstraints = false
        zoomHost.view.isHidden = true

        zoomStatus.translatesAutoresizingMaskIntoConstraints = false
        zoomStatus.setAccessibilityIdentifier("zoomStatus")
        zoomStatus.isHidden = true

        let titlebarSeparator = NSBox(frame: NSRect(x: 0, y: 0, width: 100, height: 1))
        titlebarSeparator.boxType = .separator
        titlebarSeparator.translatesAutoresizingMaskIntoConstraints = false
        titlebarSeparator.setAccessibilityIdentifier("titlebarSeparator")

        let contentView = contentController.view
        contentView.addSubview(split)
        contentView.addSubview(zoomHost.view)
        contentView.addSubview(zoomStatus)
        contentView.addSubview(zoomStripe)
        contentView.addSubview(titlebarSeparator)
        accessoryHolder.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(accessoryHolder)
        contentView.addSubview(dividerPercentage)
        NSLayoutConstraint.activate([
            titlebarSeparator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            titlebarSeparator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            titlebarSeparator.topAnchor.constraint(
                equalTo: contentView.safeAreaLayoutGuide.topAnchor),
            titlebarSeparator.heightAnchor.constraint(equalToConstant: 1),
            split.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            split.topAnchor.constraint(equalTo: titlebarSeparator.bottomAnchor),
            split.bottomAnchor.constraint(equalTo: accessoryHolder.topAnchor),
            zoomHost.view.leadingAnchor.constraint(equalTo: split.leadingAnchor),
            zoomHost.view.trailingAnchor.constraint(equalTo: split.trailingAnchor),
            zoomHost.view.topAnchor.constraint(equalTo: split.topAnchor),
            zoomHost.view.bottomAnchor.constraint(equalTo: zoomStatus.topAnchor),
            zoomStripe.leadingAnchor.constraint(equalTo: zoomHost.view.leadingAnchor),
            zoomStripe.trailingAnchor.constraint(equalTo: zoomHost.view.trailingAnchor),
            zoomStripe.topAnchor.constraint(equalTo: zoomHost.view.topAnchor),
            zoomStripe.heightAnchor.constraint(equalToConstant: PaneStripeView.height),
            zoomStatus.leadingAnchor.constraint(equalTo: split.leadingAnchor),
            zoomStatus.trailingAnchor.constraint(equalTo: split.trailingAnchor),
            zoomStatus.bottomAnchor.constraint(equalTo: split.bottomAnchor),
        ])

        splitViewController.splitView.dividerStyle = .thin
        splitViewController.onResize = { [weak self] in self?.sidePanesDidResize() }
        splitViewController.onToggleSidebar = { [weak self] sender in
            self?.toggleSidebarShown(sender)
        }
        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(contentItem)
        splitViewController.addSplitViewItem(previewItem)
        addChild(splitViewController)
        splitViewController.view.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(splitViewController.view)
        let bar = functionKeyBar ?? NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bar)
        // Empty, it takes no height; a strip's content sets it, hugging its rows.
        let barHeight = bar.heightAnchor.constraint(equalToConstant: 0)
        functionKeyBarHeight = barHeight
        showFunctionKeyBar()
        NSLayoutConstraint.activate([
            splitViewController.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            splitViewController.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            splitViewController.view.topAnchor.constraint(equalTo: root.topAnchor),
            splitViewController.view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            accessoryHolder.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            accessoryHolder.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            accessoryHolder.bottomAnchor.constraint(equalTo: bar.topAnchor),
            emptyAccessoryHeight,
            bar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            bar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            bar.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            barHeight,
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 481),
            root.heightAnchor.constraint(greaterThanOrEqualToConstant: 320),
        ])
        view = root
        token = layout.observe { [weak self] in self?.render() }
        render()
    }

    /// Brings the view hierarchy in line with the layout. Hosts release items before
    /// others attach them, so an item is never shown twice.
    func render() {
        guard isViewLoaded else { return }
        let step = StepTiming.start("render frame")
        defer { step?.end() }
        let zoomed = layout.zoomedItem
        if zoomed == nil { zoomHost.release() } else { hideDividerPercentage() }
        for (slot, controller) in slotControllers {
            let selected = layout.selectedItem(in: slot)
            controller.update(
                items: layout.items(in: slot),
                showing: selected?.id == zoomed?.id ? nil : selected,
                isActive: layout.activePanel == slot, theme: theme)
        }
        // Single Pane Mode shows the active pane only, and no target.
        zoomStripe.style = zoomed == nil ? nil : PaneStripeStyle(role: .active, theme: theme)
        zoomHost.display(zoomed, headerStyle: PaneHeaderStyle(theme: theme))
        zoomHost.view.isHidden = zoomed == nil
        split.isHidden = zoomed != nil
        let items = layout.allItems
        itemHosts = Dictionary(
            uniqueKeysWithValues: items.map { item in
                (item.id, itemHosts[item.id] ?? ItemStatusHost(frame: self))
            })
        for item in items {
            item.host = itemHosts[item.id]
            item.onChange = { [weak self] in self?.render() }
        }
        refreshStatus()
        showBarStyle()
        showKeycapStyle()
        focusCurrentItemIfChanged()
        view.window?.invalidateRestorableState()
        onUpdate?()
    }

    /// The window's theme. The frame renders before it has a window, under System.
    private var theme: AppTheme { (viewIfLoaded?.window as? MainWindow)?.theme ?? .system }

    /// Hands the window theme's bar style to the footers and the Activity popover.
    private func showBarStyle() {
        let style = (viewIfLoaded?.window as? MainWindow).flatMap { BarStyle(theme: $0.theme) }
        for controller in slotControllers.values { controller.status.style = style }
        zoomStatus.style = style
        (operationsPopoverContent as? BarStyleShowing)?.showBarStyle(style)
    }

    /// Hands the window theme's keycap style to the function-key bar.
    private func showKeycapStyle() {
        functionKeyBar?.style = (viewIfLoaded?.window as? MainWindow).flatMap {
            KeycapStyle(theme: $0.theme)
        }

    }

    /// Moves keyboard focus back into the current item (e.g. after moving a tab in or
    /// bringing its window to the front).
    public func focusCurrentItem() {
        lastFocusedItemID = nil
        focusCurrentItemIfChanged()
    }

    /// Moves keyboard focus into the item that just became current.
    private func focusCurrentItemIfChanged() {
        let current = layout.zoomedItem ?? layout.focusedPanelItem
        // Re-hosting a view (zoom, moving tabs) drops its focus back to the window, so
        // also refocus when nothing inside the window has focus any more.
        let window = view.window
        let focusLost = window.map { $0.firstResponder == nil || $0.firstResponder === $0 } ?? false
        guard current?.id != lastFocusedItemID || focusLost else { return }
        lastFocusedItemID = current?.id
        guard let current, let window else { return }
        let step = StepTiming.start("focus item")
        defer { step?.end() }
        if let responderView = window.firstResponder as? NSView,
            responderView.isDescendant(of: current.viewController.view)
        {
            return
        }
        let target = current.preferredFirstResponder
        window.makeFirstResponder(target ?? current.viewController.view)
    }

    public func showStatus(_ message: String) {
        showStatus(message, trailing: "")
    }

    public func showStatus(_ message: String, trailing: String) {
        guard let item = layout.zoomedItem ?? layout.focusedPanelItem else { return }
        itemHosts[item.id]?.showStatus(message, trailing: trailing)
    }

    fileprivate func refreshStatus() {
        for (slot, controller) in slotControllers {
            let status = layout.selection[slot].flatMap { itemHosts[$0] }
            controller.status.update(
                message: status?.message ?? "", trailing: status?.trailing ?? "")
        }
        let status = layout.zoomedItemID.flatMap { itemHosts[$0] }
        zoomStatus.update(
            message: status?.message ?? "", trailing: status?.trailing ?? "")
        zoomStatus.isHidden = layout.zoomedItemID == nil
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        // The panels start as two equal halves (D6,
        // docs/spec/workspace.md#single-main-frame-and-layout), or where a
        // restored window had them. Earlier layouts run before the window has its size,
        // and the split gives later growth to one side.
        if !hasPlacedDivider {
            hasPlacedDivider = true
            view.layoutSubtreeIfNeeded()
            withSidePanesPlaced {}
            view.layoutSubtreeIfNeeded()
            let fraction = restoredDividerFraction ?? 0.5
            split.setPosition(usableSplitWidth * fraction, ofDividerAt: 0)
        }
        lastFocusedItemID = nil
        focusCurrentItemIfChanged()
        updateOperationsToolbarItem()
    }

    // MARK: Restoration (D47, docs/spec/workspace.md#state-restoration-vs-crash-recovery)

    /// The window's tabs, panel divider, sidebar, and preview state, to save.
    public var windowState: WindowState {
        var state = layout.savedState
        state.dividerFraction = placedDividerFraction ?? restoredDividerFraction
        if sidebar != nil {
            state.sidebarShown = isSidebarShown
            state.sidebarWidth = Double(
                isSidebarShown && hasPlacedDivider
                    ? displayedSidebarWidth : sidebarWidth)
        }
        if previewPane != nil {
            state.previewShown = isPreviewPaneShown
            let shownWidth =
                isPreviewPaneShown && hasPlacedDivider && displayedPreviewWidth >= 220
                ? min(displayedPreviewWidth, 480) : previewWidth
            state.previewWidth = Double(shownWidth)
        }
        return state
    }

    private var usableSplitWidth: CGFloat { split.bounds.width - split.dividerThickness }

    private var placedDividerFraction: Double? {
        guard hasPlacedDivider, usableSplitWidth > 0,
            let left = slotControllers[.leftPanel]?.view
        else { return nil }
        return Double(left.frame.width / usableSplitWidth)
    }

    public func splitViewDidResizeSubviews(_ notification: Notification) {
        if split.isDragging { showDividerPercentage() }
        if hasPlacedDivider { view.window?.invalidateRestorableState() }
    }

    private var displayedSidebarWidth: CGFloat {
        splitViewController.splitView.arrangedSubviews.first?.frame.width
            ?? sidebarHostController.view.frame.width
    }

    private var displayedPreviewWidth: CGFloat {
        splitViewController.splitView.arrangedSubviews.last?.frame.width
            ?? previewHostController.view.frame.width
    }

    private func sidePanesDidResize() {
        guard hasPlacedDivider, !isPlacingSidePanes else { return }
        if sidebar != nil {
            if !sidebarItem.isCollapsed {
                let width = displayedSidebarWidth
                if width >= 120 { sidebarWidth = min(width, 400) }
            }
            if isSidebarShown != wantsSidebarShown {
                wantsSidebarShown = isSidebarShown
                if !isSidebarShown { restoreFocusIfInside(sidebarHostController.view) }
            }
        }
        if previewPane != nil {
            if !previewItem.isCollapsed {
                let width = displayedPreviewWidth
                if width >= 220 { previewWidth = min(width, 480) }
            }
            if isPreviewPaneShown != lastNotifiedPreviewShown {
                wantsPreviewShown = isPreviewPaneShown
                if !isPreviewPaneShown { restoreFocusIfInside(previewHostController.view) }
                notifyPreviewVisibilityChange()
            }
        }
        view.window?.invalidateRestorableState()
    }

    /// Puts back saved tabs, panel divider, sidebar, and preview state. Call before the
    /// window first appears: the panel divider is placed then, instead of the even split.
    public func restore(_ state: WindowState, using restorer: ItemRestorer) {
        layout.restore(state, using: restorer)
        // Saved state is data from disk: keep the fraction a fraction.
        restoredDividerFraction = state.dividerFraction.flatMap {
            $0.isFinite ? min(max($0, 0), 1) : nil
        }
        // Saved state is data from disk: a width the window can show.
        if let width = state.sidebarWidth, width.isFinite {
            sidebarWidth = min(max(CGFloat(width), 120), 400)
        }
        if let shown = state.sidebarShown {
            wantsSidebarShown = shown
            if sidebar != nil { withSidePanesPlaced { sidebarItem.isCollapsed = !shown } }
        }
        if let width = state.previewWidth, width.isFinite {
            previewWidth = min(max(CGFloat(width), 220), 480)
        }
        if let shown = state.previewShown {
            wantsPreviewShown = shown
            if previewPane != nil {
                withSidePanesPlaced { previewItem.isCollapsed = !shown }
                notifyPreviewVisibilityChange()
            }
        } else if isPreviewPaneShown {
            withSidePanesPlaced {}
        }
    }

    // MARK: The sidebar (D48, docs/spec/browser.md#sidebar)

    private let accessoryHolder = NSView()
    private lazy var emptyAccessoryHeight = accessoryHolder.heightAnchor.constraint(
        equalToConstant: 0)

    /// A view controller shown under the panels, above the function-key bar, as tall as
    /// it needs: the file operations' progress strip (D53,
    /// docs/spec/browser.md#file-operations-queue-and-undo). The app
    /// supplies it, so WorkspaceKit doesn't know what it shows.
    public var bottomAccessory: NSViewController? {
        didSet {
            oldValue?.view.removeFromSuperview()
            oldValue?.removeFromParent()
            _ = view
            emptyAccessoryHeight.isActive = bottomAccessory == nil
            guard let bottomAccessory else { return }
            addChild(bottomAccessory)
            let content = bottomAccessory.view
            content.translatesAutoresizingMaskIntoConstraints = false
            accessoryHolder.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: accessoryHolder.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: accessoryHolder.trailingAnchor),
                content.topAnchor.constraint(equalTo: accessoryHolder.topAnchor),
                content.bottomAnchor.constraint(equalTo: accessoryHolder.bottomAnchor),
            ])
        }
    }

    /// A view controller shown at the leading edge, beside the panels; the app supplies
    /// it, so WorkspaceKit doesn't know what a sidebar holds.
    public var sidebar: NSViewController? {
        didSet {
            attachSidePane(
                sidebar, replacing: oldValue, in: sidebarHostController, item: sidebarItem,
                shown: wantsSidebarShown)
        }
    }

    public var isSidebarShown: Bool { sidebar != nil && !sidebarItem.isCollapsed }

    private func attachSidePane(
        _ pane: NSViewController?, replacing oldValue: NSViewController?,
        in host: NSViewController, item: NSSplitViewItem, shown: Bool
    ) {
        oldValue?.view.removeFromSuperview()
        oldValue?.removeFromParent()
        if let pane {
            _ = view
            host.addChild(pane)
            pane.view.translatesAutoresizingMaskIntoConstraints = false
            host.view.addSubview(pane.view)
            NSLayoutConstraint.activate([
                pane.view.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
                pane.view.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
                pane.view.topAnchor.constraint(equalTo: host.view.topAnchor),
                pane.view.bottomAnchor.constraint(equalTo: host.view.bottomAnchor),
            ])
        }
        withSidePanesPlaced { item.isCollapsed = pane == nil || !shown }
    }

    private func withSidePanesPlaced(_ update: () -> Void) {
        let ratio = hasPlacedDivider ? intendedDividerFraction : nil
        // A side pane moves the divider out from under the percentage.
        hideDividerPercentage()
        isPlacingSidePanes = true
        defer { isPlacingSidePanes = false }
        update()
        let splitView = splitViewController.splitView
        splitView.adjustSubviews()
        view.window?.layoutIfNeeded()
        let totalWidth = splitView.bounds.width
        let divider = splitView.dividerThickness
        let activeDividers = CGFloat((isSidebarShown ? 1 : 0) + (isPreviewPaneShown ? 1 : 0))
        let minContentWidth: CGFloat = 481
        var remaining = totalWidth - minContentWidth - activeDividers * divider
        var contentStart: CGFloat = 0
        if isSidebarShown {
            let reservedPreview = isPreviewPaneShown ? previewItem.minimumThickness : 0
            let maxSidebar = max(sidebarItem.minimumThickness, remaining - reservedPreview)
            let targetSidebar = min(sidebarWidth, maxSidebar)
            if totalWidth >= minContentWidth + divider + sidebarItem.minimumThickness {
                splitView.setPosition(targetSidebar, ofDividerAt: 0)
            }
            let actualSidebar =
                splitView.arrangedSubviews.first?.frame.width ?? targetSidebar
            remaining -= actualSidebar
            contentStart = actualSidebar + divider
        }
        if isPreviewPaneShown {
            let maxPreview = max(previewItem.minimumThickness, remaining)
            let targetPreview = min(previewWidth, maxPreview)
            let position = totalWidth - targetPreview - divider
            if position >= contentStart + minContentWidth {
                splitView.setPosition(position, ofDividerAt: 1)
            }
        }
        if let ratio {
            contentController.view.layoutSubtreeIfNeeded()
            if usableSplitWidth > 0 {
                split.setPosition(round(usableSplitWidth * ratio), ofDividerAt: 0)
                view.window?.layoutIfNeeded()
                rememberIfPushed(wanted: ratio)
            }
        }
    }

    /// The divider fraction the user chose: the one on screen, unless a side pane pushed
    /// the divider there and the user hasn't moved it since.
    private var intendedDividerFraction: Double? {
        guard let shown = placedDividerFraction else { return nil }
        guard let pushedDivider,
            abs(shown - pushedDivider.shown) <= Self.dividerFractionTolerance
        else { return shown }
        return pushedDivider.wanted
    }

    private func rememberIfPushed(wanted: Double) {
        guard let shown = placedDividerFraction,
            abs(shown - wanted) > Self.dividerFractionTolerance
        else {
            pushedDivider = nil
            return
        }
        pushedDivider = PushedDivider(wanted: wanted, shown: shown)
    }

    // MARK: Moving the panel divider (docs/spec/workspace.md#panel-divider)

    /// How far one keyboard move takes the divider, as a fraction of the panels' width.
    private static let dividerStep = 0.05

    @objc public func moveDividerLeft(_ sender: Any?) { moveDivider(by: -Self.dividerStep) }

    @objc public func moveDividerRight(_ sender: Any?) { moveDivider(by: Self.dividerStep) }

    @objc public func equalizePanels(_ sender: Any?) { placeDivider(at: 0.5) }

    private var canMoveDivider: Bool { layout.zoomedItem == nil && hasPlacedDivider }

    private func moveDivider(by step: Double) {
        guard let fraction = placedDividerFraction else { return }
        placeDivider(at: fraction + step)
    }

    /// Puts the divider where the user asked, which replaces any position a side pane
    /// pushed it from (D59). The split view holds the panels to their minimum widths.
    private func placeDivider(at fraction: Double) {
        guard canMoveDivider, usableSplitWidth > 0 else { return }
        split.setPosition(round(usableSplitWidth * fraction), ofDividerAt: 0)
        view.window?.layoutIfNeeded()
        pushedDivider = nil
        showDividerPercentage()
        hideDividerPercentageLater()
    }

    private func showDividerPercentage() {
        guard hasPlacedDivider, let fraction = placedDividerFraction,
            let left = slotControllers[.leftPanel]?.view
        else { return }
        dividerPercentageHiding?.cancel()
        let onDivider = NSPoint(
            x: left.frame.maxX + split.dividerThickness / 2, y: split.bounds.midY)
        dividerPercentage.show(
            leftFraction: fraction,
            centeredAt: split.convert(onDivider, to: dividerPercentage.superview))
    }

    private func hideDividerPercentageLater() {
        dividerPercentageHiding?.cancel()
        dividerPercentageHiding = Task { [weak self, linger = dividerPercentageLinger] in
            try? await Task.sleep(for: linger)
            // A cancelled sleep means a later resize took over.
            guard !Task.isCancelled else { return }
            self?.dividerPercentage.isHidden = true
        }
    }

    private func hideDividerPercentage() {
        dividerPercentageHiding?.cancel()
        dividerPercentage.isHidden = true
    }

    /// The panel slot under `windowPoint` (in window coordinates), or nil when the point
    /// lies over the sidebar, the preview pane, or outside the panels.
    public func panelSlot(at windowPoint: NSPoint) -> SlotID? {
        guard isViewLoaded else { return nil }
        if isPreviewPaneShown, contains(windowPoint, in: previewHostController.view) {
            return nil
        }
        if isSidebarShown, contains(windowPoint, in: sidebarHostController.view) {
            return nil
        }
        if let zoomed = layout.zoomedItem {
            return contains(windowPoint, in: zoomHost.view)
                ? (layout.slot(of: zoomed.id) ?? layout.activePanel) : nil
        }
        return slotControllers.first { contains(windowPoint, in: $0.value.view) }?.key
    }

    private func contains(_ windowPoint: NSPoint, in target: NSView) -> Bool {
        !target.isHidden && target.bounds.contains(target.convert(windowPoint, from: nil))
    }

    /// Called after every redraw of the layout: a tab, the selection, or an item's title
    /// changed. The app keeps the sidebar's highlight on the active panel's folder.
    public var onUpdate: (() -> Void)?

    /// A view controller shown at the trailing edge, beside the panels; the app supplies
    /// it, so WorkspaceKit doesn't know what a preview pane holds.
    public var previewPane: NSViewController? {
        didSet {
            attachSidePane(
                previewPane, replacing: oldValue, in: previewHostController, item: previewItem,
                shown: wantsPreviewShown)
            notifyPreviewVisibilityChange()
        }
    }

    /// Whether the trailing preview pane is currently visible.
    public var isPreviewPaneShown: Bool { previewPane != nil && !previewItem.isCollapsed }

    /// Called when the preview pane is attached, restored, toggled, or collapsed/expanded by drag.
    public var onPreviewVisibilityChange: ((Bool) -> Void)?

    /// Called when the owning window is about to close so external hosts can tear down resources.
    public var onWillClose: (() -> Void)?

    // MARK: Operations popover

    private lazy var operationsPopover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        return popover
    }()

    private enum PopoverReopen { case byUser, byOperation }

    /// While the popover fades out, `isShown` stays true and AppKit would take another
    /// close as a no-op, so a request to open it waits in `pendingReopen` for the end.
    private var isOperationsPopoverClosing = false
    private var pendingReopen: PopoverReopen?
    /// The `eventNumber` of the mouse-down that started a close. The popover is
    /// transient, so a click on the toolbar button closes it before the button's action
    /// runs on mouse-up, and that action must not open it again.
    private var closingClick: Int?

    /// Whether the operations popover fades in and out. AppKit drives the fade from the
    /// display link, so with the display off an animated close never finishes; tests turn
    /// this off.
    public var animatesOperationsPopover: Bool {
        get { operationsPopover.animates }
        set { operationsPopover.animates = newValue }
    }

    /// Content controller shown inside the toolbar's anchored activity popover.
    public var operationsPopoverContent: NSViewController? {
        didSet {
            if operationsPopoverContent == nil { hideOperationsPopover() }
            operationsPopover.contentViewController = operationsPopoverContent
            showBarStyle()
            updateOperationsToolbarItem()
        }
    }

    /// Visual state reflected on the toolbar's activity button.
    public var operationsIndicatorState: OperationsIndicatorState = .idle {
        didSet {
            guard operationsIndicatorState != oldValue else { return }
            updateOperationsToolbarItem()
        }
    }

    /// Whether the operations popover is on screen, fading out included.
    public var isOperationsPopoverShown: Bool { operationsPopover.isShown }

    /// Called right before the user opens the popover via the toolbar button.
    public var onOperationsPopoverUserOpen: (() -> Void)?

    /// Called after the popover closes (programmatically or when the user dismisses it).
    public var onOperationsPopoverClose: (() -> Void)?

    /// Opens the operations popover anchored to the toolbar button, if attached to a window.
    public func showOperationsPopover() {
        if isOperationsPopoverClosing {
            pendingReopen = pendingReopen ?? .byOperation
            return
        }
        guard operationsPopoverContent != nil, !operationsPopover.isShown,
            let window = viewIfLoaded?.window
        else { return }
        if let toolbarItem = operationsToolbarItem(in: window) {
            operationsPopover.show(relativeTo: toolbarItem)
        } else {
            let anchor = NSRect(
                x: max(view.bounds.maxX - 36, 0), y: max(view.bounds.maxY - 8, 0),
                width: 28, height: 8)
            operationsPopover.show(relativeTo: anchor, of: view, preferredEdge: .minY)
        }
    }

    /// Closes the operations popover if it is open.
    public func hideOperationsPopover() {
        pendingReopen = nil
        guard operationsPopover.isShown, !isOperationsPopoverClosing else { return }
        operationsPopover.performClose(nil)
    }

    /// Toggles the operations popover from the toolbar button.
    @objc public func toggleOperationsPopover(_ sender: Any?) {
        toggleOperationsPopover(during: NSApp.currentEvent)
    }

    /// The toggle as asked for while `event` is being handled.
    func toggleOperationsPopover(during event: NSEvent?) {
        // Checked first: a button held down longer than the fade acts after the close.
        if let closingClick, event?.type == .leftMouseUp, event?.eventNumber == closingClick {
            self.closingClick = nil
        } else if isOperationsPopoverClosing {
            pendingReopen = pendingReopen == .byUser ? nil : .byUser
        } else if operationsPopover.isShown {
            hideOperationsPopover()
        } else {
            openOperationsPopoverForUser()
        }
    }

    private func openOperationsPopoverForUser() {
        onOperationsPopoverUserOpen?()
        showOperationsPopover()
    }

    public func popoverWillClose(_ notification: Notification) {
        beginOperationsPopoverClose(during: NSApp.currentEvent)
    }

    /// The close as started while `event` was being handled.
    func beginOperationsPopoverClose(during event: NSEvent?) {
        guard !isOperationsPopoverClosing else { return }
        isOperationsPopoverClosing = true
        closingClick = event?.type == .leftMouseDown ? event?.eventNumber : nil
    }

    /// Ends a fade announced by `beginOperationsPopoverClose`, for tests: a real fade
    /// needs a lit display to finish.
    func finishOperationsPopoverClose() {
        operationsPopover.close()
    }

    public func popoverDidClose(_ notification: Notification) {
        isOperationsPopoverClosing = false
        let reopen = pendingReopen
        pendingReopen = nil
        onOperationsPopoverClose?()
        switch reopen {
        case .byUser: openOperationsPopoverForUser()
        case .byOperation: showOperationsPopover()
        case nil: break
        }
    }

    private func operationsToolbarItem(in window: NSWindow) -> NSToolbarItem? {
        window.toolbar?.items.first { $0.itemIdentifier == .toggleOperations }
    }

    private func updateOperationsToolbarItem() {
        guard let window = viewIfLoaded?.window, let item = operationsToolbarItem(in: window) else {
            return
        }
        item.image = OperationsToolbarIcon.image(for: operationsIndicatorState)
        item.toolTip = OperationsToolbarIcon.toolTip(for: operationsIndicatorState)
    }

    private func notifyPreviewVisibilityChange() {
        let shown = isPreviewPaneShown
        lastNotifiedPreviewShown = shown
        onPreviewVisibilityChange?(shown)
    }

    private func restoreFocusIfInside(_ container: NSView) {
        guard let responder = view.window?.firstResponder as? NSView,
            responder.isDescendant(of: container)
        else { return }
        lastFocusedItemID = nil
        focusCurrentItemIfChanged()
    }

    /// View › Show/Hide Preview (⇧⌘P).
    @objc public func togglePreviewPane(_ sender: Any?) {
        guard previewPane != nil else { return }
        if isPreviewPaneShown, hasPlacedDivider {
            let width = displayedPreviewWidth
            if width >= 220 { previewWidth = min(width, 480) }
        }
        wantsPreviewShown = !isPreviewPaneShown
        withSidePanesPlaced { previewItem.isCollapsed = !wantsPreviewShown }
        if !wantsPreviewShown { restoreFocusIfInside(previewHostController.view) }
        view.window?.invalidateRestorableState()
        notifyPreviewVisibilityChange()
    }

    /// View › Show/Hide Sidebar (⌃⌘S). Forwarded here from the sidebar split controller.
    @objc public func toggleSidebarShown(_ sender: Any?) {
        guard sidebar != nil else { return }
        if isSidebarShown, hasPlacedDivider {
            let width = displayedSidebarWidth
            if width >= 120 { sidebarWidth = min(width, 400) }
        }
        wantsSidebarShown = !isSidebarShown
        withSidePanesPlaced { sidebarItem.isCollapsed = !wantsSidebarShown }
        if !wantsSidebarShown { restoreFocusIfInside(sidebarHostController.view) }
        view.window?.invalidateRestorableState()
    }

    /// Makes the panel that holds `responder` the active one, so clicking or tabbing into
    /// a panel activates it (D46,
    /// docs/spec/workspace.md#focus-item-hosting-and-multi-window-behavior). Focus outside
    /// both panels, such as
    /// in the zoomed item or on the window itself, leaves the active panel as it is.
    public func followFocus(to responder: NSResponder?) {
        guard let view = responder as? NSView,
            let panel = slotControllers.first(where: { view.isDescendant(of: $0.value.view) })?
                .key,
            panel != layout.activePanel
        else { return }
        layout.activate(panel)
    }

    // MARK: Item management

    /// Asks the close workflow, then removes the item. A tab the layout won't remove
    /// (a panel's only browser) isn't asked about.
    public func closeItem(_ id: ItemID) {
        guard let item = layout.item(id), layout.canRemove(id) else { return }
        Task {
            guard await closeCoordinator.confirmClose([item]), layout.item(id) != nil,
                layout.canRemove(id)
            else { return }
            item.willClose()
            item.host = nil
            item.onChange = nil
            layout.remove(id)
        }
    }

    // MARK: Commands

    @objc public func closeTab(_ sender: Any?) {
        if let id = (layout.zoomedItem ?? layout.focusedPanelItem)?.id { closeItem(id) }
    }

    @objc public func toggleZoom(_ sender: Any?) {
        layout.toggleZoom()
        showStatus(layout.zoomedItem.map { "Single pane: \($0.title)" } ?? "Single pane mode off")
    }

    @objc public func exitZoom(_ sender: Any?) {
        layout.exitZoom()
        showStatus("Single pane mode off")
    }

    /// Makes the other panel active and focuses its tab (`panel.switch`, D46,
    /// docs/spec/workspace.md#focus-item-hosting-and-multi-window-behavior). Does nothing while
    /// an item is zoomed.
    @objc public func switchPanel(_ sender: Any?) {
        guard canSwitchPanel, let other = layout.activePanel.otherPanel else { return }
        layout.activate(other)
    }

    private var canSwitchPanel: Bool {
        layout.zoomedItem == nil
            && layout.activePanel.otherPanel.flatMap { layout.selectedItem(in: $0) } != nil
    }

    /// Moves the active panel's tab to the other panel, which becomes active, unless the
    /// layout won't let it go (a panel's only browser).
    @objc public func moveTabToOtherPanel(_ sender: Any?) {
        guard let (item, other) = movableTab else { return }
        layout.move(item.id, to: other)
    }

    /// The tab Move Tab to Other Panel would move, and where to.
    private var movableTab: (any WorkspaceItem, SlotID)? {
        guard layout.zoomedItem == nil, let item = layout.focusedPanelItem,
            let other = layout.activePanel.otherPanel, layout.canMove(item.id, to: other)
        else { return nil }
        return (item, other)
    }

    /// Called by Window › Move Tab to New Window with the active/zoomed movable tab's ID.
    public var onMoveTabToNewWindow: ((ItemID) -> Void)?

    /// Moves the active or zoomed tab into a new main window, unless the layout won't let
    /// it go (a panel's only browser).
    @objc public func moveTabToNewWindow(_ sender: Any?) {
        guard let item = movableTabToNewWindow else { return }
        onMoveTabToNewWindow?(item.id)
    }

    private var movableTabToNewWindow: (any WorkspaceItem)? {
        guard onMoveTabToNewWindow != nil,
            let item = layout.zoomedItem ?? layout.focusedPanelItem,
            layout.canRemove(item.id)
        else { return nil }
        return item
    }

    // MARK: Dragging and moving tabs across windows

    private func sourceLayout(for id: ItemID) -> MainFrameLayout? {
        if layout.item(id) != nil { return layout }
        return workspace?.layout(containing: id)
    }

    /// Moves `id` from `source` into `slot` of this frame's layout at `index` without
    /// recreating the item or losing its status, grants, session, or undo history.
    /// Returns the moved item, or nil when `source` cannot give it up.
    @discardableResult
    public func acceptTab(
        _ id: ItemID, from source: MainFrameLayout, in slot: SlotID, at index: Int? = nil
    ) -> (any WorkspaceItem)? {
        guard slot.isPanel, source !== layout, source.canRemove(id),
            let existing = source.item(id)
        else { return nil }
        let savedStatus = (existing.host as? ItemStatusHost).map { ($0.message, $0.trailing) }
        if layout.zoomedItem != nil { layout.exitZoom() }
        guard let item = source.remove(id) else { return nil }
        if let (message, trailing) = savedStatus {
            itemHosts[item.id] = ItemStatusHost(frame: self, message: message, trailing: trailing)
        }
        layout.insert(item, in: slot, at: index, select: true)
        focusCurrentItem()
        return item
    }

    /// Whether a dragged tab can land on `slot`'s tab bar: either from this window
    /// (when `layout.canMove` allows it) or from another registered window (when that
    /// window's layout lets it go).
    func canDropTab(_ id: ItemID, in slot: SlotID) -> Bool {
        guard slot.isPanel, let source = sourceLayout(for: id) else { return false }
        if source === layout { return layout.canMove(id, to: slot) }
        return layout.zoomedItem == nil && source.canRemove(id)
    }

    /// Moves a dropped tab into `slot` at `insertion`, an index into the slot's tabs as
    /// the tab bar shows them during the drag. For same-window moves the dragged tab is
    /// still in its place during the drag.
    func dropTab(_ id: ItemID, in slot: SlotID, at insertion: Int) {
        guard canDropTab(id, in: slot), let source = sourceLayout(for: id) else { return }
        if source === layout {
            // `move` takes the tab out before putting it back, so a tab moving right
            // within its own bar lands one place earlier than the bar's index.
            let current = layout.items(in: slot).firstIndex { $0.id == id }
            let index = current.map { $0 < insertion ? insertion - 1 : insertion } ?? insertion
            layout.move(id, to: slot, at: index)
        } else {
            guard acceptTab(id, from: source, in: slot, at: insertion) != nil else { return }
            if let window = viewIfLoaded?.window, window.isVisible {
                window.makeKeyAndOrderFront(nil)
                focusCurrentItem()
            }
        }
    }

    /// Merges every source frame's panel and drawer tabs into this frame in order,
    /// preserving each moved tab's last status text and clearing zoom on all frames.
    public func merge(from sources: [MainFrameViewController]) {
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(self)]
        let validSources = sources.filter { seen.insert(ObjectIdentifier($0)).inserted }
        guard !validSources.isEmpty else { return }
        for source in validSources {
            for (id, host) in source.itemHosts {
                guard let slot = source.layout.slot(of: id), slot != .preview else { continue }
                itemHosts[id] = ItemStatusHost(
                    frame: self, message: host.message, trailing: host.trailing)
            }
        }
        layout.merge(from: validSources.map(\.layout))
    }

    @objc public func selectNextTab(_ sender: Any?) { layout.selectAdjacentTab(1) }
    @objc public func selectPreviousTab(_ sender: Any?) { layout.selectAdjacentTab(-1) }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(closeTab(_:)):
            return (layout.zoomedItem ?? layout.focusedPanelItem).map { layout.canRemove($0.id) }
                ?? false
        case #selector(toggleZoom(_:)):
            menuItem.title =
                layout.zoomedItem == nil ? "Enter Single Pane Mode" : "Exit Single Pane Mode"
            return layout.focusedPanelItem != nil || layout.zoomedItem != nil
        case #selector(switchPanel(_:)):
            return canSwitchPanel
        case #selector(moveTabToOtherPanel(_:)):
            return movableTab != nil
        case #selector(moveTabToNewWindow(_:)):
            return movableTabToNewWindow != nil
        case #selector(toggleSidebarShown(_:)):
            menuItem.title = isSidebarShown ? "Hide Sidebar" : "Show Sidebar"
            return sidebar != nil
        case #selector(togglePreviewPane(_:)):
            menuItem.title = isPreviewPaneShown ? "Hide Preview" : "Show Preview"
            return previewPane != nil
        case #selector(moveDividerLeft(_:)), #selector(moveDividerRight(_:)),
            #selector(equalizePanels(_:)):
            return canMoveDivider
        case #selector(exitZoom(_:)):
            return layout.zoomedItem != nil
        case #selector(selectNextTab(_:)), #selector(selectPreviousTab(_:)):
            return layout.zoomedItem == nil && layout.items(in: layout.activePanel).count > 1
        default:
            return true
        }
    }

    public func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.itemIdentifier == .toggleSidebar
            || item.action == #selector(toggleSidebarShown(_:))
        {
            item.toolTip = isSidebarShown ? "Hide Sidebar" : "Show Sidebar"
            return sidebar != nil
        }
        if item.itemIdentifier == .toggleOperations
            || item.action == #selector(toggleOperationsPopover(_:))
        {
            item.toolTip = OperationsToolbarIcon.toolTip(for: operationsIndicatorState)
            return operationsPopoverContent != nil
        }
        if item.itemIdentifier == .togglePreviewPane
            || item.action == #selector(togglePreviewPane(_:))
        {
            item.toolTip = isPreviewPaneShown ? "Hide Preview" : "Show Preview"
            return previewPane != nil
        }
        return true
    }
}

/// One panel slot: its tab bar, selected item's view, and status line.
@MainActor
final class SlotViewController: NSViewController, CommandScopeProviding {
    let slot: SlotID
    private weak var frame: MainFrameViewController?
    private let tabBar = TabBarView()
    private let host = ItemHostViewController()
    private let stripe = PaneStripeView()
    let status = PanelStatusView()

    init(slot: SlotID, frame: MainFrameViewController) {
        self.slot = slot
        self.frame = frame
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var commandScopes: [BindingScope] { [.slot(slot)] }

    /// The narrowest a panel gets.
    private static let minimumWidth: CGFloat = 240

    override func loadView() {
        // The split view sizes its panels by frame, through autoresizing constraints; a
        // panel that started at zero size would contradict its own minimums until then.
        let root = NSView(
            frame: NSRect(x: 0, y: 0, width: Self.minimumWidth, height: TabBarView.height))
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tabBar)
        root.addSubview(host.view)
        // Over the tab bar's top edge, so a theme switch moves nothing.
        root.addSubview(stripe)
        status.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(status)
        NSLayoutConstraint.activate([
            tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabBar.topAnchor.constraint(equalTo: root.topAnchor),
            stripe.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stripe.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stripe.topAnchor.constraint(equalTo: root.topAnchor),
            stripe.heightAnchor.constraint(equalToConstant: PaneStripeView.height),
            host.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            host.view.bottomAnchor.constraint(equalTo: status.topAnchor),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            status.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumWidth),
        ])
        root.setAccessibilityIdentifier(slot.rawValue)
        tabBar.onSelect = { [weak self] id in self?.frame?.layout.select(id) }
        tabBar.onClose = { [weak self] id in self?.frame?.closeItem(id) }
        tabBar.canDrop = { [weak self] id in
            guard let self, let frame else { return false }
            return frame.canDropTab(id, in: slot)
        }
        tabBar.onDrop = { [weak self] id, insertion in
            guard let self else { return }
            frame?.dropTab(id, in: slot, at: insertion)
        }
        view = root
    }

    func update(
        items: [any WorkspaceItem], showing: (any WorkspaceItem)?, isActive: Bool,
        theme: AppTheme
    ) {
        _ = view
        stripe.style = PaneStripeStyle(role: isActive ? .active : .target, theme: theme)
        StepTiming.measure("tab bar") {
            tabBar.update(
                items: items, selected: frame?.layout.selection[slot], isActivePanel: isActive,
                canClose: { [weak self] id in self?.frame?.layout.canRemove(id) ?? false })
        }
        host.display(showing, headerStyle: PaneHeaderStyle(theme: theme))
    }
}

/// Keeps each tab's latest status so selection, moving tabs, and zoom can restore it.
@MainActor
private final class ItemStatusHost: WorkspaceHost {
    private(set) var message = ""
    private(set) var trailing = ""
    private weak var frame: MainFrameViewController?

    init(frame: MainFrameViewController, message: String = "", trailing: String = "") {
        self.frame = frame
        self.message = message
        self.trailing = trailing
    }

    func showStatus(_ message: String) {
        showStatus(message, trailing: "")
    }

    func showStatus(_ message: String, trailing: String) {
        self.message = message
        self.trailing = trailing
        frame?.refreshStatus()
    }
}

@MainActor
final class SidebarSplitView: NSSplitView {
    /// Clips the trailing preview-pane divider so it starts below the unified toolbar
    /// rather than cutting through the titlebar; the leading sidebar divider stays full height.
    func clippedDividerRect(for rect: NSRect) -> NSRect {
        guard isVertical, arrangedSubviews.count >= 3,
            !arrangedSubviews[2].isHidden,
            rect.minX >= arrangedSubviews[1].frame.maxX - 1
        else { return rect }
        let top = safeAreaInsets.top
        guard top > 0, rect.height > top else { return rect }
        return NSRect(
            x: rect.minX, y: rect.minY + top, width: rect.width, height: rect.height - top)
    }

    override func drawDivider(in rect: NSRect) {
        super.drawDivider(in: clippedDividerRect(for: rect))
    }
}

private final class SidebarSplitViewController: NSSplitViewController {
    var onResize: (() -> Void)?
    var onToggleSidebar: ((Any?) -> Void)?

    init() {
        super.init(nibName: nil, bundle: nil)
        let custom = SidebarSplitView()
        custom.isVertical = true
        splitView = custom
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        onResize?()
    }

    @objc override func toggleSidebar(_ sender: Any?) {
        onToggleSidebar?(sender)
    }

    /// D59: the preview pane is a regular item, so there is no inspector to toggle. macOS 15
    /// still validates `toggleInspector:` here (macOS 26 doesn't), which would enable the
    /// hex editor's Show Inspector with no editor focused.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        guard item.action != #selector(toggleInspector(_:)) else { return false }
        return super.validateUserInterfaceItem(item)
    }
}

@MainActor
private final class ContainerViewController: NSViewController {
    private let container: NSView

    init(view: NSView = NSView()) {
        container = view
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() { view = container }
}
