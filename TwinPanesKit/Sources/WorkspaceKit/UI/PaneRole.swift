import AppKit
import TwinPanesCore

/// The part a panel plays: the one commands act on, or the one they copy and move to.
public enum PaneRole: Equatable, Sendable {
    case active
    case target
}

/// What the stripe at a pane's top is drawn with, which marks its role under a theme that
/// restyles the panes (docs/spec/workspace.md#pane-roles).
struct PaneStripeStyle: Equatable, Sendable {
    let role: PaneRole
    let color: NSColor
    /// How much of `color` shows: all of it on the active pane, less on the target.
    let opacity: CGFloat
}

/// How a pane's header is set. Only a theme that restyles the panes changes it: paths are
/// monospaced, and an item without a path header gets one (#233).
public enum PaneHeaderStyle: Equatable, Sendable {
    case standard
    case restyled

    public init(theme: AppTheme) {
        self = theme.restylesPanes ? .restyled : .standard
    }
}

/// An item whose view has a path header of its own, such as a browser with its path bar.
@MainActor
public protocol PaneHeaderStyling: AnyObject {
    func showHeaderStyle(_ style: PaneHeaderStyle)
}

/// An item without a path header of its own that says less while the pane's header row,
/// which names its file, sits above it.
@MainActor
public protocol PaneHeaderAdapting: AnyObject {
    var isUnderPaneHeader: Bool { get set }
}
