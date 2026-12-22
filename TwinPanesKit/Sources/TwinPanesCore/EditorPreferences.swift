import Foundation

/// Global editor preferences store (`EditorSettings`), optionally persisted in `UserDefaults`
/// and observed live by open editor and preview views on `@MainActor`.
@MainActor
public final class EditorPreferences {
    public static let appearanceKey = "app.appearance"
    public static let themeKey = "app.theme"
    public static let fontNameKey = "editor.fontName"
    public static let fontSizeKey = "editor.fontSize"
    public static let editableTextLimitMiBKey = "editor.editableTextLimitMiB"
    public static let textColorKey = "editor.color.text"
    public static let backgroundColorKey = "editor.color.background"
    public static let gutterTextColorKey = "editor.color.gutterText"
    public static let modifiedBytesColorKey = "editor.color.modifiedBytes"
    public static let findHighlightColorKey = "editor.color.findHighlight"

    private struct Observer {
        weak var owner: AnyObject?
        let handler: @MainActor (EditorSettings) -> Void
    }

    private let defaults: UserDefaults?
    private var observers: [Observer] = []

    /// Current validated editor settings; setting a different value persists it and
    /// notifies all live observers.
    public var settings: EditorSettings {
        didSet {
            guard settings != oldValue else { return }
            save(settings)
            observers.removeAll { $0.owner == nil }
            for observer in observers where observer.owner != nil { observer.handler(settings) }
        }
    }

    /// Creates a store backed by `defaults` (or in-memory when `nil`), validating any
    /// stored values and falling back to `initial` when missing or invalid.
    public init(defaults: UserDefaults? = nil, initial: EditorSettings = .default) {
        self.defaults = defaults
        self.settings = defaults.map { Self.load(from: $0, fallback: initial) } ?? initial
    }

    /// Calls `handler` on the main actor whenever `settings` changes, while `owner` is alive.
    public func observe(
        _ owner: AnyObject, _ handler: @escaping @MainActor (EditorSettings) -> Void
    ) {
        observers.removeAll { $0.owner == nil }
        observers.append(Observer(owner: owner, handler: handler))
    }

    /// Restores every setting managed by `EditorPreferences` to its default value.
    public func resetToDefaults() {
        settings = .default
    }

    private static func load(
        from defaults: UserDefaults, fallback: EditorSettings
    ) -> EditorSettings {
        var loaded = fallback
        if let rawAppearance = defaults.string(forKey: appearanceKey),
            let parsed = AppAppearance(rawValue: rawAppearance)
        {
            loaded.appearance = parsed
        }
        if let rawTheme = defaults.string(forKey: themeKey),
            let parsed = AppTheme(rawValue: rawTheme)
        {
            loaded.theme = parsed
        }
        if defaults.object(forKey: fontNameKey) != nil {
            loaded.fontName = EditorSettings.valid(fontName: defaults.string(forKey: fontNameKey))
        }
        if let rawSize = defaults.object(forKey: fontSizeKey) as? NSNumber {
            let value = rawSize.doubleValue
            if value.isFinite, value > 0 {
                loaded.fontSize = EditorSettings.valid(fontSize: value)
            }
        }
        if let rawLimit = defaults.object(forKey: editableTextLimitMiBKey) as? NSNumber {
            let value = rawLimit.intValue
            if value > 0 {
                loaded.editableTextLimitMiB = EditorSettings.valid(editableTextLimitMiB: value)
            }
        }
        loaded.colors.text = color(
            forKey: textColorKey, in: defaults, fallback: fallback.colors.text)
        loaded.colors.background = color(
            forKey: backgroundColorKey, in: defaults, fallback: fallback.colors.background)
        loaded.colors.gutterText = color(
            forKey: gutterTextColorKey, in: defaults, fallback: fallback.colors.gutterText)
        loaded.colors.modifiedBytes = color(
            forKey: modifiedBytesColorKey, in: defaults, fallback: fallback.colors.modifiedBytes)
        loaded.colors.findHighlight = color(
            forKey: findHighlightColorKey, in: defaults, fallback: fallback.colors.findHighlight)
        return loaded
    }

    private static func color(
        forKey key: String, in defaults: UserDefaults, fallback: EditorRGBColor?
    ) -> EditorRGBColor? {
        guard defaults.object(forKey: key) != nil else { return fallback }
        guard let raw = defaults.string(forKey: key) else { return fallback }
        return EditorRGBColor(hexString: raw) ?? fallback
    }

    private func save(_ settings: EditorSettings) {
        guard let defaults else { return }
        defaults.set(settings.appearance.rawValue, forKey: Self.appearanceKey)
        defaults.set(settings.theme.rawValue, forKey: Self.themeKey)
        if let fontName = settings.fontName {
            defaults.set(fontName, forKey: Self.fontNameKey)
        } else {
            defaults.removeObject(forKey: Self.fontNameKey)
        }
        defaults.set(settings.fontSize, forKey: Self.fontSizeKey)
        defaults.set(settings.editableTextLimitMiB, forKey: Self.editableTextLimitMiBKey)
        saveColor(settings.colors.text, forKey: Self.textColorKey, in: defaults)
        saveColor(settings.colors.background, forKey: Self.backgroundColorKey, in: defaults)
        saveColor(settings.colors.gutterText, forKey: Self.gutterTextColorKey, in: defaults)
        saveColor(settings.colors.modifiedBytes, forKey: Self.modifiedBytesColorKey, in: defaults)
        saveColor(settings.colors.findHighlight, forKey: Self.findHighlightColorKey, in: defaults)
    }

    private func saveColor(_ color: EditorRGBColor?, forKey key: String, in defaults: UserDefaults)
    {
        if let color {
            defaults.set(color.hexString, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
