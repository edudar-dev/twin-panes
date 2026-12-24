import AppKit
import TwinPanesCore

/// Shows one item's view controller at a time. Used for each slot's content and for
/// the zoom overlay. Attaching an item that another host is showing moves it here
/// without recreating it (re-parenting, D7,
/// docs/spec/workspace.md#focus-item-hosting-and-multi-window-behavior).
@MainActor
final class ItemHostViewController: NSViewController {
    private(set) var current: (any WorkspaceItem)?

    override func loadView() {
        view = NSView()
    }

    /// Shows `item`, marked with the pane's role if the theme restyles the panes and the
    /// item's view has a path header to show it in.
    func display(_ item: (any WorkspaceItem)?, paneStyle: PaneRoleStyle?) {
        attach(item)
        (current as? any PaneRoleShowing)?.showPaneRole(paneStyle)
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
        NSLayoutConstraint.activate([
            childView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            childView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            childView.topAnchor.constraint(equalTo: view.topAnchor),
            childView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// Releases the item if this host still shows it.
    func release() { display(nil, paneStyle: nil) }
}
