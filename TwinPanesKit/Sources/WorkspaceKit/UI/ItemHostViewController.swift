import AppKit
import TwinPanesCore

/// Shows one item's view controller at a time. Used for each slot's content and for
/// the zoom overlay. Attaching an item that another host is showing moves it here
/// without recreating it (re-parenting, D7,
/// docs/spec/workspace.md#focus-item-hosting-and-multi-window-behavior).
@MainActor
final class ItemHostViewController: NSViewController {
    private(set) var current: (any WorkspaceItem)?
    /// Above an item without a path header of its own, while the panes show their roles.
    private let header = PaneHeaderView()
    private var itemTop: NSLayoutConstraint?

    override func loadView() {
        view = NSView()
        header.isHidden = true
        view.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.topAnchor.constraint(equalTo: view.topAnchor),
            header.heightAnchor.constraint(equalToConstant: PaneHeaderView.height),
        ])
    }

    /// Shows `item`, marked with the pane's role if the theme restyles the panes.
    func display(_ item: (any WorkspaceItem)?, paneStyle: PaneRoleStyle?) {
        attach(item)
        showPaneRole(paneStyle)
    }

    private func attach(_ item: (any WorkspaceItem)?) {
        if let current, current.id == item?.id, current.viewController.parent === self {
            return
        }
        if let current, current.viewController.parent === self {
            current.viewController.view.removeFromSuperview()
            current.viewController.removeFromParent()
        }
        current = item
        guard let item else { return }
        let step = StepTiming.start("attach item view")
        defer { step?.end() }
        let child = item.viewController
        child.removeFromParent()
        addChild(child)
        let childView = child.view
        childView.removeFromSuperview()
        childView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(childView)
        let top = childView.topAnchor.constraint(equalTo: view.topAnchor)
        itemTop = top
        NSLayoutConstraint.activate([
            childView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            childView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            top,
            childView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// The item's own path header shows the role where it has one; else this host's does.
    private func showPaneRole(_ style: PaneRoleStyle?) {
        let ownHeader = current as? any PaneRoleShowing
        ownHeader?.showPaneRole(style)
        if let current, ownHeader == nil, let style {
            header.show(path: current.paneFile?.path ?? current.title, style: style)
            header.isHidden = false
            itemTop?.constant = PaneHeaderView.height
        } else {
            header.isHidden = true
            itemTop?.constant = 0
        }
        (current as? any PaneHeaderAdapting)?.isUnderPaneHeader = !header.isHidden
    }

    /// Releases the item if this host still shows it.
    func release() { display(nil, paneStyle: nil) }
}
