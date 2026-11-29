import AppKit
import Testing

@testable import WorkspaceKit

@MainActor
@Suite struct InsertKeyMenuTests {
    let chord = KeyChord(String(decoding: [UInt16(NSInsertFunctionKey)], as: UTF16.self))
    @Test func insertHasNoUnsupportedMenuGlyph() {
        #expect(chord.menuKeyEquivalent.key.isEmpty)
    }
    @Test func insertHasAReadableKeyName() {
        #expect(chord.description == "Insert")
    }
}
