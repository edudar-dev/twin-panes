import AppKit
import TwinPanesCore

/// The part a panel plays: the one commands act on, or the one they copy and move to.
public enum PaneRole: Equatable, Sendable {
    case active
    case target

    /// The word a pane header names the role with.
    public var label: String {
        switch self {
        case .active: "ACTIVE"
        case .target: "TARGET"
        }
    }
}

/// How a theme that restyles the panes marks one pane (#233,
/// docs/spec/workspace.md#pane-roles).
public struct PaneRoleStyle: Equatable, Sendable {
    public let role: PaneRole
    /// The role dot: orange for the active pane, indigo for the target.
    public let dot: NSColor
    /// The stripe at the pane's top, muted in the target.
    public let stripe: NSColor
    /// The role label: the dot's hue, moved toward the text color to read at its size.
    public let ink: NSColor
}

/// An item whose view has a path header of its own, such as a browser with its path bar,
/// and so shows the pane's role there.
@MainActor
public protocol PaneRoleShowing: AnyObject {
    /// `nil` under a theme that doesn't restyle the panes.
    func showPaneRole(_ style: PaneRoleStyle?)
}

/// An item without a path header of its own that says less while the pane's header row,
/// which names its file, sits above it.
@MainActor
public protocol PaneHeaderAdapting: AnyObject {
    var isUnderPaneHeader: Bool { get set }
}
