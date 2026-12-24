import Foundation
import Testing

@testable import TwinPanesCore

@Suite("ViewerZoom")
struct ViewerZoomTests {
    @Test("Default actualSize is 100% with scale 1.0")
    func actualSize() {
        let zoom = ViewerZoom.actualSize
        #expect(zoom.percent == 100)
        #expect(zoom.scale == 1.0)
        #expect(zoom.isActualSize)
    }

    @Test("Initializer clamps percent to 30...500")
    func clampsOnInit() {
        #expect(ViewerZoom(percent: 0).percent == ViewerZoom.minPercent)
        #expect(ViewerZoom(percent: -50).percent == ViewerZoom.minPercent)
        #expect(ViewerZoom(percent: 30).percent == 30)
        #expect(ViewerZoom(percent: 250).percent == 250)
        #expect(ViewerZoom(percent: 500).percent == 500)
        #expect(ViewerZoom(percent: 999).percent == ViewerZoom.maxPercent)
    }

    @Test("zoomedIn and zoomedOut step by 10% and clamp at limits")
    func steppingAndLimits() {
        var zoom = ViewerZoom.actualSize
        zoom = zoom.zoomedIn()
        #expect(zoom.percent == 110)
        #expect(!zoom.isActualSize)
        #expect(abs(zoom.scale - 1.1) < 1e-9)

        zoom = zoom.zoomedOut().zoomedOut()
        #expect(zoom.percent == 90)
        #expect(abs(zoom.scale - 0.9) < 1e-9)

        let atMax = ViewerZoom(percent: ViewerZoom.maxPercent)
        #expect(atMax.zoomedIn() == atMax)

        let atMin = ViewerZoom(percent: ViewerZoom.minPercent)
        #expect(atMin.zoomedOut() == atMin)
    }

    @Test("scaledFontSize scales proportionally and respects minimum floor")
    func scaledFontSize() {
        #expect(abs(ViewerZoom.actualSize.scaledFontSize(base: 13) - 13.0) < 1e-9)
        #expect(abs(ViewerZoom(percent: 110).scaledFontSize(base: 13) - 14.3) < 1e-9)
        #expect(abs(ViewerZoom(percent: 200).scaledFontSize(base: 13) - 26.0) < 1e-9)
        #expect(
            ViewerZoom(percent: ViewerZoom.minPercent).scaledFontSize(base: 9)
                == ViewerZoom.minScaledFontSize)
    }

    @Test("Codable round-trip preserves clamped percent")
    func codableRoundTrip() throws {
        let original = ViewerZoom(percent: 140)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ViewerZoom.self, from: data)
        #expect(decoded == original)
    }
}
