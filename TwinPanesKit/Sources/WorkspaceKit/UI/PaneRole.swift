import AppKit

/// The part a panel plays: the one commands act on, or the one they copy and move to.
public enum PaneRole: Equatable, Sendable {
    case active
    case target
}

/// How a theme that restyles the panes marks one pane (#233,
/// docs/spec/workspace.md#pane-roles).
public struct PaneRoleStyle: Equatable, Sendable {
    public let role: PaneRole
    /// The stripe at the pane's top: orange when active, muted indigo in the target.
    public let stripe: NSColor
}
