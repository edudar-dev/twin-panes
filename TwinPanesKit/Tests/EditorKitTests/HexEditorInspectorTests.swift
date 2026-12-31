import AppKit
import Testing

@testable import EditorKit
@testable import HexViewKit
@testable import TwinPanesCore

@MainActor
@Suite struct HexEditorInspectorTests {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("HexEditorInspectorTests-\(UUID().uuidString).bin")

    func makeItem(bytes: Int) throws -> EditorItem {
        let data = Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ 5) })
        try data.write(to: url)
        return try EditorItem(url: url)
    }

    @Test func checksumUsesEditedSelectionAndClearsOnChanges() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: 12)
        let controller = item.controller
        _ = controller.view
        controller.toggleInspector(nil)
        let panel = controller.inspector
        #expect(!panel.checksumButton.isEnabled)
        let span: Range<UInt64> = 1..<10
        item.hexView.select(span)
        #expect(item.replace(span, with: Data("123456789".utf8), selecting: span))
        panel.checksumButton.performClick(nil)
        await controller.checksumTask?.value
        #expect(panel.checksumRange.stringValue == "0x1–0x9")
        #expect(panel.checksumValue.stringValue == "E3069283")
        controller.hexViewDidLoadBytes(item.hexView)
        #expect(panel.checksumValue.stringValue == "E3069283")
        #expect(item.replace(span, with: Data("987654321".utf8), selecting: span))
        #expect(panel.checksumValue.stringValue.isEmpty)
        panel.checksumButton.performClick(nil)
        let pending = controller.checksumTask
        item.hexView.go(to: 0)
        await pending?.value
        #expect(pending?.isCancelled == true)
        #expect(!panel.checksumButton.isEnabled)
        #expect(panel.checksumValue.stringValue.isEmpty)
    }

    @Test func checksumCommandRequiresVisibleSelection() throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: 12)
        let controller = item.controller
        _ = controller.view
        let command = NSMenuItem(
            title: "", action: #selector(HexEditorActions.toggleChecksum(_:)), keyEquivalent: "")
        controller.toggleInspector(nil)
        #expect(!controller.validateMenuItem(command))
        item.hexView.select(1..<10)
        #expect(controller.validateMenuItem(command))
        controller.toggleInspector(nil)
        #expect(!controller.validateMenuItem(command))
    }

    @Test func cancelStopsPublicationEvenForACompletedRead() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: 12)
        let controller = item.controller
        _ = controller.view
        controller.toggleInspector(nil)
        item.hexView.select(1..<10)
        let panel = controller.inspector
        panel.checksumButton.performClick(nil)
        let running = try #require(controller.checksumTask)
        #expect(panel.checksumButton.title == "Cancel")
        panel.checksumButton.performClick(nil)
        await running.value
        #expect(running.isCancelled)
        #expect(panel.checksumValue.stringValue.isEmpty)
    }

    @Test func inspectorLoadsUncachedBytesEvenWhenViewportPrefetchesConcurrently() async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let item = try makeItem(bytes: 200_000)
        let controller = item.controller
        _ = controller.view
        controller.toggleInspector(nil)
        #expect(!controller.inspector.isHidden)

        // Hold IO so both the inspector's prefetch and HexView's viewport prefetch queue
        // together — the viewport prefetch must not cancel the inspector's load.
        item.source.holdIOForTesting()
        item.hexView.go(to: 150_000)
        if let rep = item.hexView.bitmapImageRepForCachingDisplay(in: item.hexView.bounds) {
            item.hexView.cacheDisplay(in: item.hexView.bounds, to: rep)
        }
        item.source.releaseIOForTesting()

        let expected = String(UInt8(truncatingIfNeeded: 150_000 &* 13 &+ 5))
        func uint8Value() -> String? {
            controller.inspector.rows.first { $0.name == "UInt8" }?.value
        }
        for _ in 0..<100 where uint8Value() != expected {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(uint8Value() == expected)
    }
}
