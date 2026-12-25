import Foundation
import Testing

@testable import TwinPanesCore

/// Keeps values in this process, so a test can set and reread them without `cfprefsd`. A reread
/// on a loaded CI runner once missed the stored values (issue 261). Numbers read as strings, as
/// they do from real defaults.
private final class InProcessDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]

    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? {
        (values[key] as? String) ?? (values[key] as? NSNumber)?.stringValue
    }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

@MainActor
@Suite struct EditorPreferencesTests {
    private func makeIsolatedDefaults() throws -> (UserDefaults, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "EditorPreferencesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let defaults = try #require(
            UserDefaults(suiteName: dir.appendingPathComponent("prefs.plist").path))
        return (defaults, dir)
    }

    @Test func rgbColorParsingFormattingAndLuminance() {
        #expect(EditorRGBColor(hexString: "#1a2B3c")?.hex == 0x1A2B3C)
        #expect(EditorRGBColor(hexString: "  ff00aa ")?.hexString == "#FF00AA")
        #expect(EditorRGBColor(hexString: "not-a-color") == nil)
        #expect(EditorRGBColor(hexString: "#12345") == nil)
        #expect(EditorRGBColor(hexString: "#1234567") == nil)

        let clamped = EditorRGBColor(red: 2.0, green: -0.5, blue: .nan)
        #expect(clamped == EditorRGBColor(hex: 0xFF0000))

        #expect(EditorRGBColor(hex: 0x000000).relativeLuminance < 0.01)
        #expect(EditorRGBColor(hex: 0xFFFFFF).relativeLuminance > 0.99)
    }

    @Test func settingsValidateAndClampValues() {
        var settings = EditorSettings(
            fontName: "   ",
            fontSize: 4,
            editableTextLimitMiB: 200)
        #expect(settings.fontName == nil)
        #expect(settings.fontSize == EditorSettings.minFontSize)
        #expect(settings.editableTextLimitMiB == EditorSettings.maxEditableTextLimitMiB)
        #expect(
            settings.editableTextByteLimit
                == UInt64(EditorSettings.maxEditableTextLimitMiB) * EditorSettings.bytesPerMiB)

        settings.fontSize = .nan
        #expect(settings.fontSize == EditorSettings.defaultFontSize)
        settings.fontSize = 99
        #expect(settings.fontSize == EditorSettings.maxFontSize)
        settings.fontName = "  Menlo  "
        #expect(settings.fontName == "Menlo")
        settings.editableTextLimitMiB = 0
        #expect(settings.editableTextLimitMiB == EditorSettings.minEditableTextLimitMiB)
    }

    @Test func persistsAndRestoresSettingsInTemporaryDefaults() throws {
        let (defaults, dir) = try makeIsolatedDefaults()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = EditorPreferences(defaults: defaults)
        #expect(store.settings == .default)

        let updated = EditorSettings(
            fontName: "Menlo",
            fontSize: 15,
            editableTextLimitMiB: 32,
            colors: EditorColorOverrides(
                text: EditorRGBColor(hex: 0x112233),
                background: EditorRGBColor(hex: 0xFAF8F0),
                gutterText: EditorRGBColor(hex: 0x667788),
                modifiedBytes: EditorRGBColor(hex: 0xCC5500),
                findHighlight: EditorRGBColor(hex: 0x223344)))
        store.settings = updated

        let reloaded = EditorPreferences(defaults: defaults)
        #expect(reloaded.settings == updated)

        reloaded.resetToDefaults()
        #expect(EditorPreferences(defaults: defaults).settings == .default)
        #expect(defaults.object(forKey: EditorPreferences.fontNameKey) == nil)
        #expect(defaults.object(forKey: EditorPreferences.textColorKey) == nil)
    }

    @Test func invalidStoredValuesFallBackOrClampSafely() {
        let defaults = InProcessDefaults()

        defaults.set("   ", forKey: EditorPreferences.fontNameKey)
        defaults.set(-10.0, forKey: EditorPreferences.fontSizeKey)
        defaults.set(-5, forKey: EditorPreferences.editableTextLimitMiBKey)
        defaults.set("zzzzzz", forKey: EditorPreferences.textColorKey)
        defaults.set(12345, forKey: EditorPreferences.backgroundColorKey)

        let store = EditorPreferences(defaults: defaults)
        #expect(store.settings == .default)

        defaults.set(500.0, forKey: EditorPreferences.fontSizeKey)
        defaults.set(512, forKey: EditorPreferences.editableTextLimitMiBKey)
        let clamped = EditorPreferences(defaults: defaults)
        #expect(clamped.settings.fontSize == EditorSettings.maxFontSize)
        #expect(clamped.settings.editableTextLimitMiB == EditorSettings.maxEditableTextLimitMiB)
    }

    @Test func notifiesLiveObserversAndDropsDeadOwners() {
        let store = EditorPreferences()
        var received: [EditorSettings] = []
        final class Token {}
        var token: Token? = Token()
        store.observe(token!) { received.append($0) }

        store.settings = .default
        #expect(received.isEmpty)

        let changed = EditorSettings(fontName: "Menlo", fontSize: 16, editableTextLimitMiB: 8)
        store.settings = changed
        #expect(received == [changed])

        token = nil
        store.settings = EditorSettings(fontSize: 14)
        #expect(received.count == 1)
    }
}
