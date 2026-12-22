import AppKit

/// A command paired with one context (`BindingScope`) and its active/default shortcuts.
public struct CommandBindingEntry: Equatable, Sendable {
    public let commandID: CommandID
    public let title: String
    public let scope: BindingScope
    public let chords: [KeyChord]
    public let defaultChords: [KeyChord]

    public var isCustomized: Bool { chords != defaultChords }

    public init(
        commandID: CommandID, title: String, scope: BindingScope, chords: [KeyChord],
        defaultChords: [KeyChord]
    ) {
        self.commandID = commandID
        self.title = title
        self.scope = scope
        self.chords = chords
        self.defaultChords = defaultChords
    }
}

/// An overlapping shortcut conflict detected before assigning a `KeyChord`.
public struct BindingConflict: Equatable, Sendable {
    public let chord: KeyChord
    /// The conflicting registry command ID, or `nil` when `isStandardMenuShortcut` is `true`.
    public let conflictingCommandID: CommandID?
    public let conflictingCommandTitle: String
    public let conflictingScope: BindingScope
    public let relationship: ScopeRelationship
    /// `true` when the chord belongs to a standard AppKit main-menu item outside
    /// `CommandRegistry` (such as Copy `⌘C` or Undo `⌘Z`). Assigning over it shadows
    /// the standard menu action while the target scope has focus rather than unbinding it.
    public let isStandardMenuShortcut: Bool

    public init(
        chord: KeyChord, conflictingCommandID: CommandID?, conflictingCommandTitle: String,
        conflictingScope: BindingScope, relationship: ScopeRelationship,
        isStandardMenuShortcut: Bool = false
    ) {
        self.chord = chord
        self.conflictingCommandID = conflictingCommandID
        self.conflictingCommandTitle = conflictingCommandTitle
        self.conflictingScope = conflictingScope
        self.relationship = relationship
        self.isStandardMenuShortcut = isStandardMenuShortcut
    }

    /// Plain-language explanation of the conflict and what replacing it will do.
    public func explanation(assigningTo targetTitle: String, in targetScope: BindingScope) -> String
    {
        if isStandardMenuShortcut {
            if relationship == .same {
                return
                    "\(chord) is the standard menu shortcut for “\(conflictingCommandTitle)”. Assigning it to “\(targetTitle)” in \(targetScope.displayName) will shadow “\(conflictingCommandTitle)” across the app."
            }
            return
                "\(chord) is the standard menu shortcut for “\(conflictingCommandTitle)”. Assigning it to “\(targetTitle)” in \(targetScope.displayName) will shadow “\(conflictingCommandTitle)” while \(targetScope.displayName) has focus."
        }
        switch relationship {
        case .same:
            return
                "\(chord) is already assigned to “\(conflictingCommandTitle)” in \(conflictingScope.displayName). Replacing will remove \(chord) from “\(conflictingCommandTitle)”."
        case .narrower:
            return
                "\(chord) is already assigned to “\(conflictingCommandTitle)” in \(conflictingScope.displayName), which would be shadowed while \(targetScope.displayName) has focus. Replacing will remove \(chord) from “\(conflictingCommandTitle)”."
        case .broader:
            return
                "\(chord) is already assigned to “\(conflictingCommandTitle)” in \(conflictingScope.displayName), which would shadow “\(targetTitle)” there. Replacing will remove \(chord) from “\(conflictingCommandTitle)”."
        case .overlappingSibling, .disjoint:
            return
                "\(chord) is already assigned to “\(conflictingCommandTitle)” in \(conflictingScope.displayName), which overlaps with \(targetScope.displayName). Replacing will remove \(chord) from “\(conflictingCommandTitle)”."
        }
    }
}

/// The command catalog plus key bindings per scope (D21,
/// docs/spec/workspace.md#command-registry-and-responder-chain).
///
/// The registry answers two questions: "which commands could this key mean, given the
/// focus chain?" (for `CommandDispatcher`) and "which key should this menu item show,
/// given the focus chain?" (for `MenuBindingUpdater`). It never performs anything.
@MainActor
public final class CommandRegistry {
    private struct Observer {
        weak var owner: AnyObject?
        let handler: @MainActor () -> Void
    }

    private var commands: [CommandID: Command] = [:]
    private var bindings: [BindingScope: [KeyChord: CommandID]] = [:]
    /// Insertion order of bindings per scope, so the first chord bound to a command is
    /// its primary shortcut in menus.
    private var bindingOrder: [BindingScope: [KeyChord]] = [:]

    private var defaultBindingsMap: [BindingScope: [KeyChord: CommandID]]?
    private var defaultBindingOrder: [BindingScope: [KeyChord]]?
    /// Standard AppKit main-menu shortcuts registered outside the command catalog
    /// (such as Copy `⌘C`, Paste `⌘V`, Undo `⌘Z`, Hide `⌘H`, and Minimize `⌘M`).
    public private(set) var standardMenuShortcuts: [KeyChord: String] = [:]
    private var observers: [Observer] = []
    private var suppressNotifications = false

    public init() {}

    // MARK: Catalog

    public func register(_ command: Command) {
        precondition(commands[command.id] == nil, "command \(command.id) registered twice")
        commands[command.id] = command
    }

    public func command(_ id: CommandID) -> Command? { commands[id] }

    public var allCommands: [Command] { commands.values.sorted { $0.id.rawValue < $1.id.rawValue } }

    /// Registers a standard (non-registry) main-menu shortcut so conflict detection
    /// warns before a custom binding silently shadows it via pre-menu interception.
    public func registerStandardMenuShortcut(_ chord: KeyChord, title: String) {
        standardMenuShortcuts[chord] = title
    }

    /// Clears all registered standard main-menu shortcuts.
    public func clearStandardMenuShortcuts() {
        standardMenuShortcuts.removeAll()
    }

    // MARK: Defaults & Observation

    /// Captures the currently registered bindings as the default baseline for reset and
    /// override diffing. Safe to call once after registering all default bindings.
    public func snapshotDefaults() {
        defaultBindingsMap = bindings
        defaultBindingOrder = bindingOrder
    }

    /// Calls `handler` on the main actor whenever bindings change, while `owner` is alive.
    public func observe(_ owner: AnyObject, _ handler: @escaping @MainActor () -> Void) {
        observers.removeAll { $0.owner == nil }
        observers.append(Observer(owner: owner, handler: handler))
    }

    private func notifyObservers() {
        guard !suppressNotifications else { return }
        observers.removeAll { $0.owner == nil }
        for observer in observers where observer.owner != nil { observer.handler() }
    }

    private func batchUpdates(_ body: () -> Void) {
        let wasSuppressed = suppressNotifications
        suppressNotifications = true
        body()
        suppressNotifications = wasSuppressed
        if !wasSuppressed { notifyObservers() }
    }

    // MARK: Bindings

    /// Binds `chord` to `id` in `scope`, replacing any earlier binding of that chord there.
    public func bind(_ chord: KeyChord, to id: CommandID, in scope: BindingScope = .app) {
        precondition(commands[id] != nil, "binding unknown command \(id)")
        bindings[scope, default: [:]][chord] = id
        var order = bindingOrder[scope, default: []]
        if !order.contains(chord) {
            order.append(chord)
            bindingOrder[scope] = order
        }
        notifyObservers()
    }

    public func unbind(_ chord: KeyChord, in scope: BindingScope) {
        guard bindings[scope]?[chord] != nil else { return }
        bindings[scope]?[chord] = nil
        bindingOrder[scope]?.removeAll { $0 == chord }
        if bindings[scope]?.isEmpty == true {
            bindings[scope] = nil
            bindingOrder[scope] = nil
        }
        notifyObservers()
    }

    /// All chords currently bound to `id` in `scope`, in priority order.
    public func bindings(for id: CommandID, in scope: BindingScope) -> [KeyChord] {
        (bindingOrder[scope] ?? []).filter { bindings[scope]?[$0] == id }
    }

    /// All default chords for `id` in `scope` from the last `snapshotDefaults()` call.
    public func defaultBindings(for id: CommandID, in scope: BindingScope) -> [KeyChord] {
        let map = defaultBindingsMap ?? bindings
        let order = defaultBindingOrder ?? bindingOrder
        return (order[scope] ?? []).filter { map[scope]?[$0] == id }
    }

    /// Lists every `(command, scope)` entry for Settings discovery and editing, sorted by
    /// context and readable command title.
    public func allEntries(includeNonConfigurable: Bool = false) -> [CommandBindingEntry] {
        var entries: [CommandBindingEntry] = []
        let defaultsMap = defaultBindingsMap ?? bindings
        for command in commands.values {
            guard includeNonConfigurable || command.isUserConfigurable else { continue }
            var scopes = Set<BindingScope>()
            for (scope, map) in defaultsMap where map.values.contains(command.id) {
                scopes.insert(scope)
            }
            for (scope, map) in bindings where map.values.contains(command.id) {
                scopes.insert(scope)
            }
            if scopes.isEmpty {
                scopes.insert(command.defaultScope)
            }
            for scope in scopes {
                entries.append(
                    CommandBindingEntry(
                        commandID: command.id,
                        title: command.title,
                        scope: scope,
                        chords: bindings(for: command.id, in: scope),
                        defaultChords: defaultBindings(for: command.id, in: scope)))
            }
        }
        return entries.sorted { lhs, rhs in
            if lhs.scope.displayOrder != rhs.scope.displayOrder {
                return lhs.scope.displayOrder < rhs.scope.displayOrder
            }
            if lhs.scope.displayName != rhs.scope.displayName {
                return lhs.scope.displayName.localizedCaseInsensitiveCompare(rhs.scope.displayName)
                    == .orderedAscending
            }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.commandID.rawValue < rhs.commandID.rawValue
        }
    }

    /// Detects existing bindings in overlapping scopes that would conflict with assigning
    /// `chord` to `id` in `scope`.
    public func conflicts(
        assigning chord: KeyChord, to id: CommandID, in scope: BindingScope
    ) -> [BindingConflict] {
        var result: [BindingConflict] = []
        for (existingScope, map) in bindings {
            let relationship = scope.relationship(to: existingScope)
            guard relationship.overlaps, let existingID = map[chord] else { continue }
            if existingID == id && existingScope == scope { continue }
            guard let existingCommand = commands[existingID] else { continue }
            result.append(
                BindingConflict(
                    chord: chord,
                    conflictingCommandID: existingID,
                    conflictingCommandTitle: existingCommand.title,
                    conflictingScope: existingScope,
                    relationship: relationship))
        }
        if let standardTitle = standardMenuShortcuts[chord] {
            let relationship = scope.relationship(to: .app)
            if relationship.overlaps {
                result.append(
                    BindingConflict(
                        chord: chord,
                        conflictingCommandID: nil,
                        conflictingCommandTitle: standardTitle,
                        conflictingScope: .app,
                        relationship: relationship,
                        isStandardMenuShortcut: true))
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.conflictingScope.displayOrder != rhs.conflictingScope.displayOrder {
                return lhs.conflictingScope.displayOrder < rhs.conflictingScope.displayOrder
            }
            return lhs.conflictingCommandTitle.localizedCaseInsensitiveCompare(
                rhs.conflictingCommandTitle) == .orderedAscending
        }
    }

    /// Detects conflicts that would arise from restoring `id`'s default bindings in `scope`,
    /// excluding untouched built-in cross-scope factory defaults (such as `⇧⌘P` in `.app` and
    /// `item.editor.markdown`, or `Esc` in `.mainFrame` and `item.editor.findBar`).
    public func conflicts(restoring id: CommandID, in scope: BindingScope) -> [BindingConflict] {
        var result: [BindingConflict] = []
        for chord in defaultBindings(for: id, in: scope) {
            for conflict in conflicts(assigning: chord, to: id, in: scope) {
                let isBuiltInCrossScopeDefault =
                    conflict.relationship != .same
                    && (conflict.conflictingCommandID.map {
                        defaultBindings(for: $0, in: conflict.conflictingScope).contains(
                            conflict.chord)
                    } ?? false)
                if !isBuiltInCrossScopeDefault {
                    result.append(conflict)
                }
            }
        }
        return result
    }

    /// Replaces all bindings for `id` in `scope` with `chords` (preserving order and
    /// deduplicating). Does not alter other scopes.
    public func setBindings(_ chords: [KeyChord], for id: CommandID, in scope: BindingScope) {
        precondition(commands[id] != nil, "binding unknown command \(id)")
        batchUpdates {
            let existing = bindings(for: id, in: scope)
            for chord in existing { unbind(chord, in: scope) }
            var seen = Set<KeyChord>()
            for chord in chords where seen.insert(chord).inserted {
                unbind(chord, in: scope)
                bind(chord, to: id, in: scope)
            }
        }
    }

    /// Assigns `chord` as the binding for `id` in `scope`, optionally clearing `chord` from
    /// any conflicting commands in overlapping scopes.
    public func assign(
        _ chord: KeyChord, to id: CommandID, in scope: BindingScope, resolvingConflicts: Bool = true
    ) {
        precondition(commands[id] != nil, "binding unknown command \(id)")
        batchUpdates {
            if resolvingConflicts {
                for conflict in conflicts(assigning: chord, to: id, in: scope)
                where !conflict.isStandardMenuShortcut {
                    unbind(chord, in: conflict.conflictingScope)
                }
            }
            setBindings([chord], for: id, in: scope)
        }
    }

    /// Removes all bindings for `id` in `scope`.
    public func removeBindings(for id: CommandID, in scope: BindingScope) {
        setBindings([], for: id, in: scope)
    }

    /// Restores default bindings for `id` in `scope`, optionally clearing conflicting
    /// user-reassigned or same-scope bindings on those default chords while keeping untouched
    /// built-in cross-scope factory defaults intact.
    public func resetBindings(
        for id: CommandID, in scope: BindingScope, resolvingConflicts: Bool = true
    ) {
        let defaults = defaultBindings(for: id, in: scope)
        batchUpdates {
            if resolvingConflicts {
                for conflict in conflicts(restoring: id, in: scope)
                where !conflict.isStandardMenuShortcut {
                    unbind(conflict.chord, in: conflict.conflictingScope)
                }
            }
            setBindings(defaults, for: id, in: scope)
        }
    }

    /// Restores every scope to the last snapshotted defaults.
    public func resetAllBindings() {
        guard let defaultBindingsMap, let defaultBindingOrder else { return }
        bindings = defaultBindingsMap
        bindingOrder = defaultBindingOrder
        notifyObservers()
    }

    public func isCustomized(commandID: CommandID, in scope: BindingScope) -> Bool {
        bindings(for: commandID, in: scope) != defaultBindings(for: commandID, in: scope)
    }

    public var hasCustomBindings: Bool {
        allEntries(includeNonConfigurable: true).contains(where: \.isCustomized)
    }

    // MARK: Resolution

    /// Commands `chord` could mean, most specific scope first. `chain` is ordered from
    /// the focused view outwards; `.app` is always consulted last.
    public func candidates(for chord: KeyChord, chain: [BindingScope]) -> [Command] {
        var seen = Set<CommandID>()
        return Self.withApp(chain).compactMap { scope in
            guard let id = bindings[scope]?[chord], seen.insert(id).inserted else { return nil }
            return commands[id]
        }
    }

    /// The chord that triggers `id` from this focus chain: the first-registered binding
    /// in the most specific scope that binds `id`, unless a more specific scope has taken
    /// that chord for a different command.
    public func binding(for id: CommandID, chain: [BindingScope]) -> KeyChord? {
        let scopes = Self.withApp(chain)
        for (index, scope) in scopes.enumerated() {
            let chords = (bindingOrder[scope] ?? []).filter { bindings[scope]?[$0] == id }
            for chord in chords {
                let shadowed = scopes[..<index].contains { bindings[$0]?[chord] != nil }
                if !shadowed { return chord }
            }
        }
        return nil
    }

    private static func withApp(_ chain: [BindingScope]) -> [BindingScope] {
        chain.last == .app ? chain : chain + [.app]
    }
}
