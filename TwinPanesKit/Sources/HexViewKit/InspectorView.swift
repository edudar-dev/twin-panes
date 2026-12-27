import AppKit
import TwinPanesCore
import WorkspaceKit

/// The data inspector panel (docs/spec/editors.md#hex-mode): the bytes at the cursor decoded as
/// integers, floats, characters and timestamps, in the chosen byte order.
@MainActor
public final class InspectorView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    public private(set) var endianness: Inspector.Endianness = .little
    private(set) var rows: [Inspector.Row] = []
    private var bytes = Data()

    private static let orderLabels = ["Little Endian", "Big Endian"]
    /// The type and value columns' widths while there is room for them.
    private static let columnWidths = (name: CGFloat(120), value: CGFloat(200))
    /// The type column's share of a panel too narrow for both.
    private static let narrowNameFraction: CGFloat = 0.45
    /// The width the columns were last fitted to.
    private var fittedWidth: CGFloat = 0
    /// For a panel too narrow for the full names.
    private static let shortOrderLabels = ["Little", "Big"]
    let order = NSSegmentedControl(
        labels: InspectorView.orderLabels, trackingMode: .selectOne, target: nil, action: nil)
    /// The width the full names take, measured before any narrowing.
    private lazy var fullOrderWidth = order.intrinsicContentSize.width
    let table = NSTableView()

    /// The editor's theme, so the panel is part of the themed window. A custom editor
    /// background is left out: the labels keep system colors and could not be read on it.
    public var colors = EditorColors.system {
        didSet {
            let isSystem = colors.theme == .system
            let background =
                isSystem
                ? .controlBackgroundColor
                : EditorColors(theme: colors.theme, overrides: EditorColorOverrides()).background
            table.usesAlternatingRowBackgroundColors = isSystem
            table.backgroundColor = background
            table.enclosingScrollView?.backgroundColor = background
            table.reloadData()
        }
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        order.target = self
        order.action = #selector(orderChanged(_:))
        order.selectedSegment = 0
        order.controlSize = .small
        // The panel narrows first; `layout()` then shortens the names.
        order.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        order.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        order.setAccessibilityIdentifier("inspectorByteOrder")

        for (id, title, width) in [
            ("name", "Type", Self.columnWidths.name), ("value", "Value", Self.columnWidths.value),
        ] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.style = .plain
        table.rowSizeStyle = .small
        table.usesAlternatingRowBackgroundColors = true
        table.selectionHighlightStyle = .none
        table.setAccessibilityIdentifier("inspectorTable")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true

        for view in [order, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            order.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            order.centerXAnchor.constraint(equalTo: centerXAnchor),
            scroll.topAnchor.constraint(equalTo: order.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        show(Data())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override public func layout() {
        nameByteOrder(bounds.width < fullOrderWidth ? Self.shortOrderLabels : Self.orderLabels)
        super.layout()
        fitColumns()
    }

    /// Keeps the values on show as the panel narrows. Only a change of width moves the
    /// columns, so a column the user resized stays put.
    private func fitColumns() {
        guard bounds.width != fittedWidth, table.tableColumns.count == 2 else { return }
        fittedWidth = bounds.width
        let name = min(Self.columnWidths.name, (bounds.width * Self.narrowNameFraction).rounded())
        let rest = bounds.width - name - 2 * table.intercellSpacing.width
        table.tableColumns[0].width = name
        table.tableColumns[1].width = min(Self.columnWidths.value, max(rest, 0))
    }

    private func nameByteOrder(_ labels: [String]) {
        for (segment, label) in labels.enumerated() where order.label(forSegment: segment) != label
        {
            order.setLabel(label, forSegment: segment)
        }
    }

    /// Decodes `bytes` (up to `Inspector.byteCount` from the cursor).
    public func show(_ bytes: Data) {
        self.bytes = bytes
        rows = Inspector.rows(for: bytes, endianness: endianness)
        table.reloadData()
    }

    @objc func orderChanged(_ sender: NSSegmentedControl) {
        endianness = sender.selectedSegment == 1 ? .big : .little
        show(bytes)
    }

    // MARK: Table

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(
        _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
    ) -> NSView? {
        let entry = rows[row]
        let isName = tableColumn?.identifier.rawValue == "name"
        let label = NSTextField(labelWithString: isName ? entry.name : entry.value ?? "—")
        label.font =
            isName
            ? .systemFont(ofSize: NSFont.smallSystemFontSize)
            : .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        label.textColor =
            isName ? .secondaryLabelColor : entry.value == nil ? .tertiaryLabelColor : .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.isSelectable = !isName && entry.value != nil
        return label
    }
}
