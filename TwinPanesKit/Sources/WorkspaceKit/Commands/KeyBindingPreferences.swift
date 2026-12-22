import Foundation

/// A single persisted user override for one `(commandID, scope)` pair.
/// An empty `chords` array explicitly records that a default binding was removed.
public struct KeyBindingOverride: Codable, Hashable, Sendable {
    public let commandID: String
    public let scope: String
    public let chords: [KeyChord]

    public init(commandID: String, scope: String, chords: [KeyChord]) {
        self.commandID = commandID
        self.scope = scope
        self.chords = chords
    }
}

/// Persists user key-binding overrides against stable `CommandID`s in `UserDefaults`,
/// applies them live to `CommandRegistry`, and notifies observers (menus, F-key bars,
/// Settings UI) on `@MainActor`.
@MainActor
public final class KeyBindingPreferences {
    public static let storageKey = "commands.keyBindings.v1"

    private struct Observer {
        weak var owner: AnyObject?
        let handler: @MainActor () -> Void
    }

    public let registry: CommandRegistry
    private let defaults: UserDefaults?
    private var observers: [Observer] = []

    /// Snapshots `registry`'s registered defaults, then loads and applies any persisted
    /// overrides from `defaults`. Unknown command IDs and malformed entries are ignored.
    public init(registry: CommandRegistry, defaults: UserDefaults? = nil) {
        self.registry = registry
        self.defaults = defaults
        registry.snapshotDefaults()
        if let defaults {
            applyLoadedOverrides(Self.loadOverrides(from: defaults))
        }
    }

    public var hasCustomBindings: Bool { registry.hasCustomBindings }

    public func allEntries(includeNonConfigurable: Bool = false) -> [CommandBindingEntry] {
        registry.allEntries(includeNonConfigurable: includeNonConfigurable)
    }

    public func conflicts(
        assigning chord: KeyChord, to id: CommandID, in scope: BindingScope
    ) -> [BindingConflict] {
        registry.conflicts(assigning: chord, to: id, in: scope)
    }

    public func conflicts(restoring id: CommandID, in scope: BindingScope) -> [BindingConflict] {
        var result: [BindingConflict] = []
        for chord in registry.defaultBindings(for: id, in: scope) {
            result.append(contentsOf: registry.conflicts(assigning: chord, to: id, in: scope))
        }
        return result
    }

    /// Assigns `chord` to `id` in `scope`, persists the override diff, and notifies
    /// observers. Returns a validation error message without mutating state if `chord` is
    /// not allowed in `scope`.
    @discardableResult
    public func assign(
        _ chord: KeyChord, to id: CommandID, in scope: BindingScope, resolvingConflicts: Bool = true
    ) -> String? {
        if let error = chord.validationError(in: scope) {
            return error
        }
        registry.assign(chord, to: id, in: scope, resolvingConflicts: resolvingConflicts)
        saveOverrides()
        notifyObservers()
        return nil
    }

    /// Removes all bindings for `id` in `scope`, persists the removal, and notifies
    /// observers.
    public func removeBindings(for id: CommandID, in scope: BindingScope) {
        registry.removeBindings(for: id, in: scope)
        saveOverrides()
        notifyObservers()
    }

    /// Restores default bindings for `id` in `scope`, persists the updated overrides, and
    /// notifies observers.
    public func resetBindings(
        for id: CommandID, in scope: BindingScope, resolvingConflicts: Bool = true
    ) {
        registry.resetBindings(for: id, in: scope, resolvingConflicts: resolvingConflicts)
        saveOverrides()
        notifyObservers()
    }

    /// Restores every command to its default bindings and clears stored overrides.
    public func resetAllToDefaults() {
        registry.resetAllBindings()
        saveOverrides()
        notifyObservers()
    }

    /// Calls `handler` on the main actor whenever preferences change, while `owner` is alive.
    public func observe(_ owner: AnyObject, _ handler: @escaping @MainActor () -> Void) {
        observers.removeAll { $0.owner == nil }
        observers.append(Observer(owner: owner, handler: handler))
    }

    private func notifyObservers() {
        observers.removeAll { $0.owner == nil }
        for observer in observers where observer.owner != nil { observer.handler() }
    }

    private func applyLoadedOverrides(_ overrides: [KeyBindingOverride]) {
        for override in overrides {
            let id = CommandID(rawValue: override.commandID)
            guard registry.command(id) != nil else { continue }
            let scope = BindingScope(rawValue: override.scope)
            let validChords = override.chords.filter { $0.validationError(in: scope) == nil }
            guard override.chords.isEmpty || !validChords.isEmpty else { continue }
            registry.setBindings(validChords, for: id, in: scope)
        }
    }

    private func saveOverrides() {
        guard let defaults else { return }
        let overrides = registry.allEntries(includeNonConfigurable: true)
            .filter(\.isCustomized)
            .map {
                KeyBindingOverride(
                    commandID: $0.commandID.rawValue,
                    scope: $0.scope.rawValue,
                    chords: $0.chords)
            }
        if overrides.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(overrides) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private static func loadOverrides(from defaults: UserDefaults) -> [KeyBindingOverride] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        return (try? JSONDecoder().decode([KeyBindingOverride].self, from: data)) ?? []
    }
}
