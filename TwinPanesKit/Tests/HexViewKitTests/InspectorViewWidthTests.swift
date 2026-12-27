import AppKit
import Testing

@testable import HexViewKit

@MainActor
@Suite struct InspectorViewWidthTests {
    /// The values are what the inspector is for, so a narrow panel keeps them on show.
    @Test(arguments: [144, 200, 280] as [CGFloat])
    func theValuesShowAtTheWidthTheInspectorIsGiven(width: CGFloat) {
        let inspector = InspectorView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
        inspector.show(Data([1, 2, 3, 4, 5, 6, 7, 8]))
        inspector.layoutSubtreeIfNeeded()
        let values = inspector.table.rect(ofColumn: 1)
        /// Enough for a 32-bit integer in the small monospaced font.
        let readable: CGFloat = 60
        #expect(width - values.minX >= readable)
    }
}
