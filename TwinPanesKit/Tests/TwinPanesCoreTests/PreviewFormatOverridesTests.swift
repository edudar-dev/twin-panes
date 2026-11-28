import Foundation
import Testing

@testable import TwinPanesCore

@MainActor
@Suite struct PreviewFormatOverridesTests {
    private func makeIsolatedDefaults() throws -> (UserDefaults, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "PreviewFormatOverrides-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let defaults = try #require(
            UserDefaults(suiteName: dir.appendingPathComponent("prefs.plist").path))
        return (defaults, dir)
    }

    @Test func overrideRawValueAndCodableRoundTrip() throws {
        let all =
            StructuredFormat.allCases.map(PreviewFormatOverride.structured)
            + [.plainText, .preview, .hex]
        let (encoder, decoder) = (JSONEncoder(), JSONDecoder())
        for value in all {
            #expect(PreviewFormatOverride(rawValue: value.rawValue) == value)
            #expect(
                try decoder.decode(PreviewFormatOverride.self, from: encoder.encode(value)) == value
            )
        }
        #expect(PreviewFormatOverride(rawValue: "unknown") == nil)
        #expect(PreviewFormatOverride(rawValue: "") == nil)
    }

    @Test func existingStoreReadsChangesFromAnotherStore() throws {
        let (defaults, dir) = try makeIsolatedDefaults()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = PreviewFormatOverrides(defaults: defaults)
        let reader = PreviewFormatOverrides(defaults: defaults)

        writer.set(.structured(.json), forExtension: "conf")
        #expect(reader.override(forExtension: "conf") == .structured(.json))
        writer.remove(forExtension: "conf")
        #expect(reader.override(forExtension: "conf") == nil)
    }

    @Test func existingStorePreservesOtherExtensionsWhenWriting() throws {
        let (defaults, dir) = try makeIsolatedDefaults()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = PreviewFormatOverrides(defaults: defaults)
        let second = PreviewFormatOverrides(defaults: defaults)

        first.set(.structured(.json), forExtension: "conf")
        second.set(.plainText, forExtension: "env")
        #expect(first.override(forExtension: "env") == .plainText)
        #expect(second.override(forExtension: "conf") == .structured(.json))
        #expect(
            PreviewFormatOverrides(defaults: defaults).override(forExtension: "conf")
                == .structured(.json))
    }

    @Test func existingStoreRemovesAnOverrideAddedAfterItWasCreated() throws {
        let (defaults, dir) = try makeIsolatedDefaults()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = PreviewFormatOverrides(defaults: defaults)
        first.set(.structured(.json), forExtension: "conf")
        let second = PreviewFormatOverrides(defaults: defaults)

        first.remove(forExtension: "conf")
        first.set(.plainText, forExtension: "env")
        second.remove(forExtension: "env")
        let reloaded = PreviewFormatOverrides(defaults: defaults)
        #expect(reloaded.override(forExtension: "conf") == nil)
        #expect(reloaded.override(forExtension: "env") == nil)
    }

    @Test func removingAnOverridePreservesExtensionsAddedByAnotherStore() throws {
        let (defaults, dir) = try makeIsolatedDefaults()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = PreviewFormatOverrides(defaults: defaults)
        first.set(.structured(.json), forExtension: "conf")
        let second = PreviewFormatOverrides(defaults: defaults)
        first.set(.plainText, forExtension: "env")

        second.remove(forExtension: "conf")
        let reloaded = PreviewFormatOverrides(defaults: defaults)
        #expect(reloaded.override(forExtension: "conf") == nil)
        #expect(reloaded.override(forExtension: "env") == .plainText)
    }

    @Test func writingDoesNotRestoreAnOverrideRemovedByAnotherStore() throws {
        let (defaults, dir) = try makeIsolatedDefaults()
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = PreviewFormatOverrides(defaults: defaults)
        first.set(.structured(.json), forExtension: "conf")
        let second = PreviewFormatOverrides(defaults: defaults)
        first.remove(forExtension: "conf")

        second.set(.plainText, forExtension: "env")
        let reloaded = PreviewFormatOverrides(defaults: defaults)
        #expect(reloaded.override(forExtension: "conf") == nil)
        #expect(reloaded.override(forExtension: "env") == .plainText)
    }

    @Test func persistsNormalizesAndIgnoresInvalidValues() throws {
        let (defaults, dir) = try makeIsolatedDefaults()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = PreviewFormatOverrides(defaults: defaults)
        #expect(store.override(forExtension: "geojson") == nil)
        store.set(.structured(.json), forExtension: ".GEOJSON")
        store.set(.plainText, forExtension: "xcconfig")
        store.set(.preview, forExtension: "custom")
        store.set(.hex, forExtension: "dat")
        store.set(.plainText, forExtension: "")
        store.set(.plainText, forExtension: "...")

        let reloaded = PreviewFormatOverrides(defaults: defaults)
        #expect(reloaded.override(forExtension: "geojson") == .structured(.json))
        #expect(reloaded.override(forExtension: "..GeoJSON") == .structured(.json))
        #expect(reloaded.override(forExtension: "xcconfig") == .plainText)
        #expect(reloaded.override(forExtension: "custom") == .preview)
        #expect(reloaded.override(forExtension: "dat") == .hex)
        #expect(reloaded.override(forExtension: "") == nil)

        reloaded.remove(forExtension: ".GEOJSON")
        #expect(PreviewFormatOverrides(defaults: defaults).override(forExtension: "geojson") == nil)

        defaults.set(
            ["bad": "notAFormat", "ok": "toml"], forKey: "PreviewFormatOverrides.byExtension")
        let withCorrupt = PreviewFormatOverrides(defaults: defaults)
        #expect(withCorrupt.override(forExtension: "bad") == nil)
        #expect(withCorrupt.override(forExtension: "ok") == .structured(.toml))
    }
}
