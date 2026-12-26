import AppKit
import TwinPanesCore
import WorkspaceKit

/// The path bar (D43, docs/spec/browser.md#path-bar-completion-and-navigation): a path control whose folders can be clicked,
/// and the editable path field in its place while the user types a path. ⇧⌘G or a click
/// on the bar's empty part edits; Return goes there, Escape or leaving the field doesn't.
extension BrowserViewController: NSTextFieldDelegate {
    func configurePathBar() {
        pathControl.pathStyle = .standard
        pathControl.controlSize = .small
        pathControl.font = pathFont
        pathField.font = pathFont
        pathControl.target = self
        pathControl.action = #selector(pathBarClicked(_:))
        pathControl.setAccessibilityIdentifier("browserPathBar")
        // Items set by hand ask for their full width; the bar truncates rather than
        // widening the tab (which squeezed the other panel's layout).
        pathControl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathControl.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pathField.isHidden = true
    }

    var isEditingPath: Bool { !pathField.isHidden }

    /// Marks the path bar as its pane's header, or unmarks it.
    func showPaneRole(_ style: PaneRoleStyle?) {
        let restyles = (style == nil) != (roleBadge.style == nil)
        roleBadge.style = style
        if restyles { applyPathFont() }
    }

    /// The path is monospaced under a theme that restyles the panes.
    private var pathFont: NSFont {
        let size = NSFont.smallSystemFontSize
        return roleBadge.style == nil
            ? .systemFont(ofSize: size) : .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    private func applyPathFont() {
        pathControl.font = pathFont
        pathField.font = pathFont
        // Squeezed past its icons, the bar would draw into the role label.
        pathControl.clipsToBounds = roleBadge.style != nil
        // New items, so none keeps the font it had.
        showPathItems()
    }

    /// The folders of `folder`'s path as the bar's items, each with the cached folder
    /// icon: setting the control's `url` looks up every folder's own icon, 50-90 ms per
    /// navigation on a busy system.
    func showPath(_ folder: URL) {
        let step = StepTiming.start("path bar")
        defer { step?.end() }
        let parts = folder.standardizedFileURL.pathComponents
        pathURLs = parts.indices.map { i in
            URL(
                fileURLWithPath: NSString.path(withComponents: Array(parts[...i])),
                isDirectory: true)
        }
        showPathItems()
    }

    private func showPathItems() {
        let items = pathURLs.map { url in
            let item = NSPathControlItem()
            item.title = url.path == "/" ? "/" : url.lastPathComponent
            item.image = IconCache.shared.folder
            return item
        }
        pathControl.componentFont = roleBadge.style == nil ? nil : pathFont
        pathControl.show(pathURLs, items: items)
    }

    @objc func pathBarClicked(_ sender: NSPathControl) {
        guard let clicked = sender.clickedPathItem else { return editPath() }
        if let folder = pathControl.folder(of: clicked) {
            goToPathComponent(folder)
        } else {
            showCollapsedPathMenu()
        }
    }

    private func showCollapsedPathMenu() {
        guard let rect = pathControl.ellipsisRect else { return }
        let below = NSPoint(x: rect.minX, y: pathControl.isFlipped ? rect.maxY : rect.minY)
        collapsedPathMenu().popUp(positioning: nil, at: below, in: pathControl)
    }

    /// The folders the path bar's ellipsis stands for, to choose one to go to.
    func collapsedPathMenu() -> NSMenu {
        let menu = NSMenu()
        for folder in pathControl.collapsedFolders {
            let item = NSMenuItem(
                title: folder.lastPathComponent, action: #selector(collapsedFolderChosen(_:)),
                keyEquivalent: "")
            item.target = self
            item.representedObject = folder
            item.image = IconCache.shared.folder
            menu.addItem(item)
        }
        return menu
    }

    @objc private func collapsedFolderChosen(_ sender: NSMenuItem) {
        guard let folder = sender.representedObject as? URL else { return }
        goToPathComponent(folder)
    }

    /// A folder of the path was clicked: go there, selecting the folder you were in
    /// (or the one leading to it).
    func goToPathComponent(_ url: URL) {
        guard let item else { return }
        if url.standardizedFileURL.path == item.folder.standardizedFileURL.path {
            view.window?.makeFirstResponder(tableView)
            return
        }
        let here = item.folder.standardizedFileURL.pathComponents
        let there = url.standardizedFileURL.pathComponents
        let selecting = here.count > there.count ? here[there.count] : nil
        item.go(to: url, selecting: selecting)
        view.window?.makeFirstResponder(tableView)
    }

    /// Swaps the field in, with the whole path selected.
    func editPath() {
        guard let item else { return }
        if !isEditingPath {
            completionNames = CompletionNames(grants: item.grants)
            pathField.stringValue = item.folder.path
            pathField.isHidden = false
            pathControl.isHidden = true
        }
        if pathField.currentEditor() == nil {
            view.window?.makeFirstResponder(pathField)
        }
        pathField.currentEditor()?.selectAll(nil)
    }

    func showPathBar() {
        completionNames = nil
        pathSuggestions.endListing()
        pendingCompletion?.cancel()
        pendingCompletion = nil
        pathField.isHidden = true
        pathControl.isHidden = false
    }

    func controlTextDidEndEditing(_ notification: Notification) { showPathBar() }

    func control(
        _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
    ) -> Bool {
        if selector == #selector(insertTab(_:)) { return completePath(in: textView) }
        guard selector == #selector(cancelOperation(_:)) else { return false }
        view.window?.makeFirstResponder(tableView)
        showPathBar()
        return true
    }
}

extension BrowserItem: PaneRoleShowing {
    public func showPaneRole(_ style: PaneRoleStyle?) {
        controller.showPaneRole(style)
    }

    /// The menu a click on the path bar's ellipsis shows, empty while the whole path
    /// fits. For the smoke test.
    public func collapsedPathMenu() -> NSMenu { controller.collapsedPathMenu() }

    /// Navigates as if the path's folder at `index`, the root first, was clicked in the
    /// path bar; returns `false` if `index` is out of range. For the smoke test (synthetic mouse clicks don't drive
    /// `NSPathCell`'s tracking loop reliably across macOS CI).
    @discardableResult
    public func clickPathBarComponent(at index: Int) -> Bool {
        guard controller.pathURLs.indices.contains(index) else { return false }
        controller.goToPathComponent(controller.pathURLs[index])
        return true
    }
}
