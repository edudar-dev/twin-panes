import AppKit
import WorkspaceKit

/// How the file list is set under a theme that restyles the panes (#233,
/// docs/spec/browser.md#folder-listing-sorting-and-live-updates): monospaced type and
/// small uppercase column labels. The other themes keep AppKit's own.
extension BrowserColors {
    /// The font of every name and detail.
    var cellFont: NSFont { theme.restylesPanes ? FileCell.monospacedFont : FileCell.font }
}

@MainActor
private enum ColumnLabel {
    static let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
    /// Extra points between letters, which small capitals need to stay apart.
    static let tracking = 0.5
}

extension NSTableColumn {
    /// Shows `title` in the header, as this theme sets column labels.
    func showTitle(_ title: String, in colors: BrowserColors) {
        guard colors.theme.restylesPanes else {
            self.title = title
            return
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        headerCell.attributedStringValue = NSAttributedString(
            string: title.uppercased(),
            attributes: [
                .font: ColumnLabel.font, .foregroundColor: colors.secondaryText,
                .kern: ColumnLabel.tracking, .paragraphStyle: paragraph,
            ])
    }
}

/// The ".." row's name cell: real subviews, and so an accessible label, for the one row.
final class ParentCell: NSTableCellView {
    var colors = BrowserColors.system {
        didSet { showStyle() }
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { showStyle() }
    }

    private func showStyle() {
        textField?.font = colors.cellFont
        // ".." is a folder: its color, but the selection's on the active one.
        textField?.textColor =
            colors.folderText.map { backgroundStyle == .emphasized ? colors.selectionText : $0 }
            ?? colors.text
    }
}
