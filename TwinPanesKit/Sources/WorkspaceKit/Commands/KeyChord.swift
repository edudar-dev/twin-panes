import AppKit

/// A key plus modifiers, normalized so an `NSEvent` and a menu key equivalent compare
/// equal.
public struct KeyChord: Hashable, Sendable, Codable, CustomStringConvertible {
    public struct Modifiers: OptionSet, Hashable, Sendable, Codable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1 << 0)
        public static let shift = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let control = Modifiers(rawValue: 1 << 3)

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let names = try container.decode([String].self)
            var result: Modifiers = []
            for name in names {
                switch name {
                case "command": result.insert(.command)
                case "shift": result.insert(.shift)
                case "option": result.insert(.option)
                case "control": result.insert(.control)
                default:
                    throw DecodingError.dataCorruptedError(
                        in: container, debugDescription: "Unknown modifier: \(name)")
                }
            }
            self = result
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            var names: [String] = []
            if contains(.control) { names.append("control") }
            if contains(.option) { names.append("option") }
            if contains(.shift) { names.append("shift") }
            if contains(.command) { names.append("command") }
            try container.encode(names)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case key, modifiers
    }

    /// One character: a lowercase letter/digit/symbol, or an AppKit function-key
    /// character (`NSF3FunctionKey`, `\t`, `\r`, Escape…).
    public let key: String
    public let modifiers: Modifiers

    public init(_ key: String, _ modifiers: Modifiers = []) {
        self.key = key.lowercased()
        self.modifiers = modifiers
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKey = try container.decode(String.self, forKey: .key)
        guard !rawKey.isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .key, in: container, debugDescription: "KeyChord key cannot be empty")
        }
        let modifiers = try container.decode(Modifiers.self, forKey: .modifiers)
        self.init(rawKey, modifiers)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(modifiers, forKey: .modifiers)
    }

    /// F1…F35.
    public static func function(_ number: Int, _ modifiers: Modifiers = []) -> KeyChord {
        precondition((1...35).contains(number))
        let scalar = UnicodeScalar(UInt32(NSF1FunctionKey) + UInt32(number - 1))!
        return KeyChord(String(Character(scalar)), modifiers)
    }

    public static let tab = KeyChord("\t")
    public static let escape = KeyChord("\u{1b}")
    public static let returnKey = KeyChord("\r")
    /// The PC keyboard's Insert key (Help on Apple extended keyboards). macOS sends its key
    /// code 0x72 as `NSHelpFunctionKey`; `NSInsertFunctionKey` never arrives from hardware.
    public static let insert = KeyChord(
        String(decoding: [UInt16(NSHelpFunctionKey)], as: UTF16.self))

    public init?(event: NSEvent) {
        guard event.type == .keyDown, var chars = event.charactersIgnoringModifiers,
            !chars.isEmpty
        else { return nil }
        var modifiers = Modifiers(event.modifierFlags)
        // ⇧Tab arrives as backtab; keep it as Tab + shift.
        if chars == "\u{19}" { chars = "\t" }
        // Shifted letters/symbols arrive already shifted ("A", "{"); the shift is in the
        // character for symbols, so only keep it for letters and special keys.
        if modifiers.contains(.shift), chars.lowercased() == chars,
            !Self.isSpecialKey(chars)
        {
            modifiers.remove(.shift)
        }
        self.init(chars, modifiers)
    }

    /// Builds a `KeyChord` from a menu item's key equivalent and modifier mask,
    /// or `nil` if the menu item has no key equivalent.
    public init?(menuItem: NSMenuItem) {
        let key = menuItem.keyEquivalent
        guard !key.isEmpty else { return nil }
        var modifiers = Modifiers(menuItem.keyEquivalentModifierMask)
        if key.lowercased() != key {
            modifiers.insert(.shift)
        }
        self.init(key, modifiers)
    }

    /// Menu item representation (`keyEquivalent`, `keyEquivalentModifierMask`).
    public var menuKeyEquivalent: (key: String, mask: NSEvent.ModifierFlags) {
        // AppKit has no menu glyph for Insert; dispatch still uses the original key.
        if key == Self.insert.key { return ("", []) }
        return (key, modifiers.eventFlags)
    }

    public var description: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + Self.displayName(of: key)
    }

    /// Function key number (`1...35`) if this chord uses an F-key, else `nil`.
    public var functionKeyNumber: Int? {
        guard key.unicodeScalars.count == 1, let scalar = key.unicodeScalars.first,
            (UInt32(NSF1FunctionKey)...UInt32(NSF35FunctionKey)).contains(scalar.value)
        else { return nil }
        return Int(scalar.value - UInt32(NSF1FunctionKey)) + 1
    }

    /// Whether this chord is safe to assign in `scope` without hijacking normal text input
    /// or keyboard navigation. Returns a user-facing reason when invalid, or `nil` when valid.
    public func validationError(in scope: BindingScope) -> String? {
        guard !key.isEmpty else { return "Shortcut key cannot be empty." }
        let hasCommandOrControl = modifiers.contains(.command) || modifiers.contains(.control)
        if !Self.isSpecialKey(key) {
            if !hasCommandOrControl {
                return "Printable keys require ⌘ or ⌃ so they do not interfere with text input."
            }
            return nil
        }
        if functionKeyNumber != nil || key == Self.escape.key || key == Self.insert.key {
            return nil
        }
        if !hasCommandOrControl && !scope.allowsUnmodifiedNavigationKeys {
            return
                "This key is reserved for text editing and navigation in \(scope.displayName). Add ⌘ or ⌃, or use a function key."
        }
        return nil
    }

    private static func isSpecialKey(_ key: String) -> Bool {
        guard let scalar = key.unicodeScalars.first else { return false }
        return key.unicodeScalars.count == 1
            && (scalar.value < 0x20 || scalar.value == 0x7f
                || (0xF700...0xF8FF).contains(scalar.value))
    }

    private static func displayName(of key: String) -> String {
        guard let scalar = key.unicodeScalars.first else { return key }
        switch scalar.value {
        case UInt32(NSHelpFunctionKey): return "Insert"
        case 0x09: return "Tab"
        case 0x0D: return "↩"
        case 0x1B: return "Esc"
        case 0x20: return "Space"
        case 0x7F: return "⌫"
        case UInt32(NSDeleteFunctionKey): return "⌦"
        case UInt32(NSUpArrowFunctionKey): return "↑"
        case UInt32(NSDownArrowFunctionKey): return "↓"
        case UInt32(NSLeftArrowFunctionKey): return "←"
        case UInt32(NSRightArrowFunctionKey): return "→"
        case UInt32(NSHomeFunctionKey): return "↖"
        case UInt32(NSEndFunctionKey): return "↘"
        case UInt32(NSPageUpFunctionKey): return "⇞"
        case UInt32(NSPageDownFunctionKey): return "⇟"
        case UInt32(NSF1FunctionKey)...UInt32(NSF35FunctionKey):
            return "F\(scalar.value - UInt32(NSF1FunctionKey) + 1)"
        default: return key.uppercased()
        }
    }
}

extension KeyChord.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.control) { insert(.control) }
    }

    var eventFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.command) { flags.insert(.command) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.option) { flags.insert(.option) }
        if contains(.control) { flags.insert(.control) }
        return flags
    }
}
