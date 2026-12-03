import AppKit
import HexViewKit

/// The find bar and the inspector, built the first time something asks for them: building
/// and laying out their controls took about half the CPU time of opening a tab
/// (PLAN.md §9). Code that only needs to know about a panel, or to update one that exists,
/// uses `isFindBarShown`, `isInspectorShown`, `builtFindBar` or `builtInspector`.
extension HexEditorViewController {
    private static let findBarFrame = NSRect(x: 0, y: 0, width: 600, height: 32)
    private static let inspectorWidth: CGFloat = 280
    private static let inspectorFrame = NSRect(x: 0, y: 0, width: inspectorWidth, height: 400)

    /// The find bar; built hidden, in place, if it wasn't yet.
    var findBar: FindBarView { builtFindBar ?? buildFindBar() }
    /// The inspector; built hidden, in place, if it wasn't yet.
    var inspector: InspectorView { builtInspector ?? buildInspector() }

    var isFindBarShown: Bool { builtFindBar?.isHidden == false }
    var isInspectorShown: Bool { builtInspector?.isHidden == false }

    private func buildFindBar() -> FindBarView {
        loadViewIfNeeded()
        let bar = FindBarView(frame: Self.findBarFrame)
        builtFindBar = bar
        bar.isHidden = true
        configureFindBar()
        bar.isTextMode = item?.mode == .text
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        hexBelowFindBar = hexView.topAnchor.constraint(equalTo: bar.bottomAnchor)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        return bar
    }

    private func buildInspector() -> InspectorView {
        loadViewIfNeeded()
        let panel = InspectorView(frame: Self.inspectorFrame)
        builtInspector = panel
        panel.isHidden = true
        let divider = NSBox()
        divider.boxType = .separator
        divider.isHidden = true
        inspectorDivider = divider
        for child in [divider, panel] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        hexToInspector = hexView.trailingAnchor.constraint(equalTo: divider.leadingAnchor)
        NSLayoutConstraint.activate([
            divider.topAnchor.constraint(equalTo: hexView.topAnchor),
            divider.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.trailingAnchor.constraint(equalTo: panel.leadingAnchor),
            panel.topAnchor.constraint(equalTo: hexView.topAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.widthAnchor.constraint(equalToConstant: Self.inspectorWidth),
        ])
        return panel
    }
}
