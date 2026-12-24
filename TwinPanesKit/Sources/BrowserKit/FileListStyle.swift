import AppKit
import WorkspaceKit

/// How the file list is set under a theme that restyles the panes (#233,
/// docs/spec/browser.md#folder-listing-sorting-and-live-updates): in monospaced type.
/// The other themes keep the system font.
extension BrowserColors {
    /// The font of every name and detail.
    var cellFont: NSFont { theme.restylesPanes ? FileCell.monospacedFont : FileCell.font }
}

/// The ".." row's name cell: real subviews, and so an accessible label, for the one row.
final class ParentCell: NSTableCellView {
    var colors = BrowserColors.system {
        didSet {
            textField?.font = colors.cellFont
            textField?.textColor = colors.text
        }
    }
}
