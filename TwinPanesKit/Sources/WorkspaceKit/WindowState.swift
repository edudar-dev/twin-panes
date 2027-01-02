import Foundation

/// What one item saves to be rebuilt after a relaunch (D47,
/// docs/spec/workspace.md#state-restoration-vs-crash-recovery). The
/// payload's format belongs to the item's kind and is versioned by it.
public struct ItemState: Codable, Equatable, Sendable {
    public let kind: ItemKind
    public let version: Int
    public let payload: Data

    public init(kind: ItemKind, version: Int, payload: Data) {
        self.kind = kind
        self.version = version
        self.payload = payload
    }
}

/// One slot's tabs, left to right, and which of them is selected.
public struct PanelState: Codable, Equatable, Sendable {
    public var items: [ItemState]
    public var selectedIndex: Int?
}

/// A tab named by where it sits.
public struct TabPosition: Codable, Equatable, Sendable {
    public var panel: SlotID
    public var index: Int
}

/// A main window's saved tabs (D47, docs/spec/workspace.md#state-restoration-vs-crash-recovery),
/// encoded as JSON. Fields added
/// later are optional, so state saved by an older build still decodes.
public struct WindowState: Codable, Equatable, Sendable {
    /// The format this build writes; state with a newer one is refused, never misread.
    public static let currentVersion = 1

    public var version = Self.currentVersion
    public var left: PanelState
    public var right: PanelState
    /// Bottom drawer tabs and selection. Absent in older archives and empty drawers.
    public var drawer: PanelState?
    public var activePanel: SlotID
    public var zoomed: TabPosition?
    /// The left panel's share of the split, 0...1; nil starts the panels as halves.
    public var dividerFraction: Double?
    /// Whether the sidebar was shown, and how wide it was; nil for the defaults.
    public var sidebarShown: Bool?
    public var sidebarWidth: Double?
    /// Whether the preview pane was shown, and how wide it was; nil for the defaults.
    public var previewShown: Bool?
    public var previewWidth: Double?

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }
}

// Outside the struct, so it keeps its memberwise initializer.
extension WindowState {
    /// Throws `WindowStateError.newerVersion` for state written by a newer build, and
    /// the decoder's error for anything that isn't window state.
    public init(decoding data: Data) throws {
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        let version = try decoder.decode(Header.self, from: data).version
        guard version >= 1 else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: [], debugDescription: "Invalid WindowState version \(version)"))
        }
        guard version <= Self.currentVersion else {
            throw WindowStateError.newerVersion(version)
        }
        self = try decoder.decode(Self.self, from: data)
    }
}

extension WindowState {
    /// The key a window's state is kept under in AppKit's restorable state.
    static let restorationKey = "TwinPanes.windowState"

    /// Writes the state into a window's restorable state, for AppKit restoration (D23).
    public func encode(into coder: NSCoder) throws {
        coder.encode(try encoded() as NSData, forKey: Self.restorationKey)
    }

    /// Reads what `encode(into:)` wrote. Throws `WindowStateError.missing` when the
    /// coder holds none, and whatever `init(decoding:)` throws for what it holds.
    public init(restorableStateFrom coder: NSCoder) throws {
        guard let data = coder.decodeObject(of: NSData.self, forKey: Self.restorationKey)
        else { throw WindowStateError.missing }
        try self.init(decoding: data as Data)
    }
}

public enum WindowStateError: Error, Equatable {
    case newerVersion(Int)
    case missing
}

/// Rebuilds items from their saved state: one factory per kind, each with the newest
/// version it reads (D47). The app registers the factories.
@MainActor
public struct ItemRestorer {
    public typealias Factory = (ItemState) -> (any WorkspaceItem)?

    private var factories: [ItemKind: (newestVersion: Int, make: Factory)] = [:]

    public init() {}

    /// `make` returns nil for state it can't use, such as a file that's gone.
    public mutating func register(
        _ kind: ItemKind, newestVersion: Int, make: @escaping Factory
    ) {
        factories[kind] = (newestVersion, make)
    }

    /// The rebuilt item, or nil when the kind is unknown, the version is newer than its
    /// factory reads, or the factory can't use the state.
    public func item(from state: ItemState) -> (any WorkspaceItem)? {
        guard let factory = factories[state.kind],
            state.version >= 1, state.version <= factory.newestVersion
        else { return nil }
        return factory.make(state)
    }
}

extension MainFrameLayout {
    /// The tabs to save. Items without `restorableState` are left out, and the
    /// selection and zoom are kept only when they name a saved tab.
    public var savedState: WindowState {
        func save(_ slot: SlotID) -> (tabs: PanelState, zoomed: TabPosition?) {
            let entries = items(in: slot).compactMap { item in
                item.restorableState.map { (item.id, $0) }
            }
            let tabs = PanelState(
                items: entries.map(\.1),
                selectedIndex: entries.firstIndex { $0.0 == selection[slot] })
            let zoomed = entries.firstIndex { $0.0 == zoomedItemID }
                .map { TabPosition(panel: slot, index: $0) }
            return (tabs, zoomed)
        }
        let left = save(.leftPanel)
        let right = save(.rightPanel)
        let drawer = save(.drawer)
        return WindowState(
            left: left.tabs, right: right.tabs,
            drawer: drawer.tabs.items.isEmpty ? nil : drawer.tabs,
            activePanel: activePanel, zoomed: left.zoomed ?? right.zoomed ?? drawer.zoomed)
    }

    /// Adds the tabs `state` describes. Tabs the restorer can't rebuild are skipped; a
    /// skipped selection falls back to the slot's first tab and a skipped zoom to
    /// none. Panels left empty get the filler's tab, so a window that restores nothing
    /// opens with the default browsers.
    public func restore(_ state: WindowState, using restorer: ItemRestorer) {
        var zoomed: ItemID?
        let slots: [(SlotID, PanelState?)] = [
            (.leftPanel, state.left), (.rightPanel, state.right), (.drawer, state.drawer),
        ]
        for (slot, saved) in slots {
            guard let saved else { continue }
            var selected: ItemID?
            for (index, itemState) in saved.items.enumerated() {
                guard let item = restorer.item(from: itemState) else { continue }
                insert(item, in: slot, at: items(in: slot).count, select: false)
                if index == saved.selectedIndex { selected = item.id }
                if state.zoomed == TabPosition(panel: slot, index: index) { zoomed = item.id }
            }
            if let first = selected ?? items(in: slot).first?.id { select(first) }
        }
        fillEmptyPanels()
        // Saved state is data from disk: a slot that isn't a panel is ignored.
        if state.activePanel.isPanel { activate(state.activePanel) }
        if let zoomed { toggleZoom(zoomed) }
    }
}
