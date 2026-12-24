import AppKit
import Testing
import TwinPanesCore
import WorkspaceKit

@Suite("EditorAppearance zoom")
@MainActor
struct EditorAppearanceZoomTests {
    @Test("Zoom scales resolved font size relative to base settings and sizeOffset")
    func scalesFontWithZoom() {
        var settings = EditorSettings.default
        settings.fontSize = 14

        let base = EditorAppearance.font(for: settings)
        #expect(base.pointSize == 14)

        let zoomedIn = EditorAppearance.font(for: settings, zoom: ViewerZoom(percent: 150))
        #expect(abs(zoomedIn.pointSize - 21.0) < 0.01)

        let zoomedOut = EditorAppearance.font(for: settings, zoom: ViewerZoom(percent: 50))
        #expect(abs(zoomedOut.pointSize - 7.0) < 0.01)

        let compactZoomed = EditorAppearance.font(
            for: settings, sizeOffset: -2, zoom: ViewerZoom(percent: 200))
        #expect(abs(compactZoomed.pointSize - 24.0) < 0.01)
    }
}
