import AppKit
import Testing

@testable import WorkspaceKit

@MainActor
@Suite struct InsertKeyMenuTests {
    /// The virtual key code of the PC Insert key (Help on Apple extended keyboards).
    static let insertKeyCode: CGKeyCode = 0x72

    /// A key-down for the Insert key, translated by the system as hardware input is.
    static func insertKeyDown() -> NSEvent? {
        CGEvent(keyboardEventSource: nil, virtualKey: insertKeyCode, keyDown: true)
            .flatMap(NSEvent.init(cgEvent:))
    }

    @Test func insertKeyCodeProducesTheInsertChord() {
        #expect(Self.insertKeyDown().flatMap(KeyChord.init(event:)) == KeyChord.insert)
    }
    @Test func insertHasNoUnsupportedMenuGlyph() {
        #expect(KeyChord.insert.menuKeyEquivalent.key.isEmpty)
    }
    @Test func insertHasAReadableKeyName() {
        #expect(KeyChord.insert.description == "Insert")
    }
}
