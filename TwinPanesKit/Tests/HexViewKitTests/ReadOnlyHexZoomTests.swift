import AppKit
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import HexViewKit

@Suite("ReadOnlyHexViewController zoom")
@MainActor
struct ReadOnlyHexZoomTests {
    @Test("Setting zoom scales hexView font without altering EditorPreferences")
    func zoomScalesHexFont() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ReadOnlyHexZoomTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suitePath = tempDir.appendingPathComponent("prefs.plist").path
        let defaults = try #require(UserDefaults(suiteName: suitePath))
        let prefs = EditorPreferences(defaults: defaults)
        let sessions = SessionRegistry()

        let controller = ReadOnlyHexViewController(
            style: .regular, sessions: sessions, editorPreferences: prefs)
        let initialSize = controller.hexView.font.pointSize
        #expect(initialSize == CGFloat(EditorSettings.defaultFontSize))

        controller.zoom = controller.zoom.zoomedIn().zoomedIn()
        #expect(controller.zoom.percent == 120)
        #expect(abs(controller.hexView.font.pointSize - initialSize * 1.2) < 0.01)
        #expect(prefs.settings.fontSize == EditorSettings.defaultFontSize)

        controller.zoom = .actualSize
        #expect(abs(controller.hexView.font.pointSize - initialSize) < 0.01)
    }
}
