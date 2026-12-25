import AppKit

/// Stable identifier of a user action (`editor.find.next`, `workspace.zoom`…). Key
/// bindings, the F-key bar and the item switcher refer to commands by ID (D21).
public struct CommandID: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral,
    CustomStringConvertible
{
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public var description: String { rawValue }
}

/// Relationship between two `BindingScope`s in the focus chain.
public enum ScopeRelationship: Equatable, Sendable {
    /// Identical scope.
    case same
    /// First scope is more specific than the second and shadows it when active.
    case narrower
    /// First scope is broader than the second and is shadowed when the second is active.
    case broader
    /// Different parts of the same item kind that can coexist in one focus chain
    /// (for example `item.editor.findBar` inside `item.editor.markdown`).
    case overlappingSibling
    /// Scopes can never appear in the same focus chain.
    case disjoint

    public var overlaps: Bool { self != .disjoint }
}

/// Where a binding applies. Resolution walks the focus chain from the most specific
/// scope to `.app` (D21, docs/spec/workspace.md#command-registry-and-responder-chain):
/// focused view → item → slot → main frame → app.
public struct BindingScope: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    public static let app = BindingScope(rawValue: "app")
    public static let mainFrame = BindingScope(rawValue: "mainFrame")
    public static func slot(_ slot: SlotID) -> BindingScope {
        BindingScope(rawValue: "slot.\(slot.rawValue)")
    }
    /// An item kind (`item.browser`) or a part of one (`item.browser.fileList`).
    public static func item(_ kind: ItemKind, part: String? = nil) -> BindingScope {
        BindingScope(rawValue: "item.\(kind.rawValue)" + (part.map { ".\($0)" } ?? ""))
    }

    /// Human-readable context name shown in Settings and conflict messages.
    public var displayName: String {
        switch rawValue {
        case "app": return "Global"
        case "mainFrame": return "Window"
        case "item.browser": return "Browser"
        case "item.browser.fileList": return "Browser (File List)"
        case "item.browser.pathField": return "Browser (Path Field)"
        case "item.editor": return "Editor"
        case "item.editor.markdown": return "Editor (Markdown)"
        case "item.editor.findBar": return "Editor (Find Bar)"
        case "item.quickView": return "Quick View"
        default:
            if rawValue.hasPrefix("slot.") {
                return "Panel (\(rawValue.dropFirst("slot.".count)))"
            }
            if rawValue.hasPrefix("item.") {
                let rest = String(rawValue.dropFirst("item.".count))
                let parts = rest.split(separator: ".", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    return "\(parts[0].capitalized) (\(parts[1]))"
                }
                return rest.capitalized
            }
            return rawValue
        }
    }

    /// Stable ordering of contexts in the Settings command list.
    public var displayOrder: Int {
        switch rawValue {
        case "app": return 0
        case "mainFrame": return 1
        case "item.browser": return 2
        case "item.browser.fileList": return 3
        case "item.browser.pathField": return 4
        case "item.editor": return 5
        case "item.editor.markdown": return 6
        case "item.editor.findBar": return 7
        case "item.quickView": return 8
        default: return 9
        }
    }

    /// Whether unmodified navigation/editing keys (`Tab`, `↩`, `⌫`, arrows) are safe
    /// in this scope without interfering with text entry.
    public var allowsUnmodifiedNavigationKeys: Bool {
        rawValue == "item.browser.fileList"
    }

    /// Compares whether `self` and `other` can coexist in a single `FocusChain`.
    public func relationship(to other: BindingScope) -> ScopeRelationship {
        if self == other { return .same }
        if self == .app { return .broader }
        if other == .app { return .narrower }
        if self == .mainFrame { return .broader }
        if other == .mainFrame { return .narrower }

        let selfIsSlot = rawValue.hasPrefix("slot.")
        let otherIsSlot = other.rawValue.hasPrefix("slot.")
        if selfIsSlot && otherIsSlot { return .disjoint }
        if selfIsSlot { return .broader }
        if otherIsSlot { return .narrower }

        guard let a = itemComponents, let b = other.itemComponents else {
            return .overlappingSibling
        }
        guard a.kind == b.kind else { return .disjoint }
        switch (a.part, b.part) {
        case (nil, .some): return .broader
        case (.some, nil): return .narrower
        case (.some(let p1), .some(let p2)):
            if a.kind == "browser" && Set([p1, p2]) == ["fileList", "pathField"] {
                return .disjoint
            }
            return .overlappingSibling
        case (nil, nil):
            return .same
        }
    }

    /// Whether `self` and `other` can both be active in the same focus chain.
    public func overlaps(with other: BindingScope) -> Bool {
        relationship(to: other).overlaps
    }

    private var itemComponents: (kind: String, part: String?)? {
        guard rawValue.hasPrefix("item.") else { return nil }
        let rest = String(rawValue.dropFirst("item.".count))
        let parts = rest.split(separator: ".", maxSplits: 1).map(String.init)
        guard let kind = parts.first, !kind.isEmpty else { return nil }
        return (kind, parts.count > 1 ? parts[1] : nil)
    }
}

/// A catalog entry: what the command is called and which AppKit action it sends.
/// Routing is AppKit's: the action goes through the responder chain, enablement comes
/// from `NSUserInterfaceValidations` / `NSMenuItemValidation`.
public struct Command {
    public let id: CommandID
    public let title: String
    public let action: Selector
    /// Default context used when the command has no default bindings or is displayed
    /// in Settings.
    public let defaultScope: BindingScope
    /// Whether this command is shown in user-facing key-binding settings.
    public let isUserConfigurable: Bool
    /// Whether a function-key bar drawn as keycaps marks this command's key in the accent
    /// color.
    public let isAccented: Bool

    public init(
        _ id: CommandID, title: String, action: Selector, defaultScope: BindingScope = .app,
        isUserConfigurable: Bool = true, isAccented: Bool = false
    ) {
        self.id = id
        self.title = title
        self.action = action
        self.defaultScope = defaultScope
        self.isUserConfigurable = isUserConfigurable
        self.isAccented = isAccented
    }
}
