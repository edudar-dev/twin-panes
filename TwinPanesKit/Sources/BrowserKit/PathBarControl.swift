import AppKit

/// A path control that keeps the current folder visible: when the whole path does not
/// fit, the folders after the root collapse into an ellipsis, as few of them as the width
/// requires. AppKit on its own shrinks folders to their icons, the current one included.
final class PathBarControl: NSPathControl {
    private static let ellipsisTitle = "…"

    /// The path's folders, the root first.
    private var folders: [URL] = []
    private var folderItems: [NSPathControlItem] = []
    /// The width each of `folderItems` asks for, and the ellipsis's.
    private var itemWidths: [CGFloat] = []
    private var ellipsisWidth: CGFloat = 0
    /// How many folders after the root the ellipsis stands for.
    private var collapsedCount = 0

    /// The font of the components, or nil for AppKit's own.
    var componentFont: NSFont?

    /// Shows `items`, one for each of `folders`, as far as they fit.
    func show(_ folders: [URL], items: [NSPathControlItem]) {
        self.folders = folders
        folderItems = items
        measure()
        collapsedCount = fittingCollapsedCount()
        showItems()
    }

    /// The folder `item` stands for, or nil for the ellipsis.
    func folder(of item: NSPathControlItem) -> URL? {
        guard let index = folderItems.firstIndex(where: { $0 === item }) else { return nil }
        return folders[index]
    }

    /// The folders the ellipsis stands for, the root-most first.
    var collapsedFolders: [URL] { Array(folders.dropFirst().prefix(collapsedCount)) }

    /// Where the ellipsis is drawn, if the path is collapsed.
    var ellipsisRect: NSRect? {
        guard collapsedCount > 0, let cell = cell as? NSPathCell,
            cell.pathComponentCells.indices.contains(1)
        else { return nil }
        return cell.rect(of: cell.pathComponentCells[1], withFrame: bounds, in: self)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let count = fittingCollapsedCount()
        guard count != collapsedCount else { return }
        collapsedCount = count
        showItems()
    }

    private func measure() {
        var measured = folderItems
        let ellipsisIndex = min(1, measured.count)
        measured.insert(ellipsisItem(), at: ellipsisIndex)
        setItems(measured)
        guard let cell = cell as? NSPathCell else { return }
        // A component's size leaves out its chevron until the whole cell has been sized.
        _ = cell.cellSize
        // The cell lays each component out on whole points, so their widths round up.
        var widths = cell.pathComponentCells.map { $0.cellSize.width.rounded(.up) }
        ellipsisWidth =
            widths.indices.contains(ellipsisIndex) ? widths.remove(at: ellipsisIndex) : 0
        itemWidths = widths
    }

    /// The fewest folders to collapse for the rest to fit. A bar not yet laid out has no
    /// width to fit, and a path of a root and a current folder has nothing to collapse.
    private func fittingCollapsedCount() -> Int {
        var width = itemWidths.reduce(0, +)
        let collapsible = itemWidths.count - 2
        guard bounds.width > 0, collapsible > 0, width > bounds.width else { return 0 }
        width += ellipsisWidth
        var count = 0
        repeat {
            count += 1
            width -= itemWidths[count]
        } while width > bounds.width && count < collapsible
        return count
    }

    private func showItems() {
        var shown = folderItems
        if collapsedCount > 0 {
            shown.replaceSubrange(1...collapsedCount, with: [ellipsisItem()])
        }
        setItems(shown)
    }

    private func ellipsisItem() -> NSPathControlItem {
        let item = NSPathControlItem()
        item.title = Self.ellipsisTitle
        return item
    }

    private func setItems(_ items: [NSPathControlItem]) {
        pathItems = items
        // New items take AppKit's own font, not the control's.
        guard let componentFont else { return }
        (cell as? NSPathCell)?.pathComponentCells.forEach { $0.font = componentFont }
    }
}
