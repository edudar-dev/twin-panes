import AppKit

/// The row of column titles under a browser's path row. An editor under a theme that
/// restyles the panes makes its controls' row as tall, so the lines under them meet
/// across the panels.
@MainActor
public enum ColumnHeader {
    private static let systemHeight: CGFloat = 28
    public static let height = NSTableView().headerView?.frame.height ?? systemHeight
}
