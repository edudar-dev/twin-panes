import AppKit
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import HexViewKit

@MainActor
@Suite struct InspectorViewTests {
    @Test func inspectorFollowsTheByteOrder() {
        let inspector = InspectorView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        inspector.show(Data([0x01, 0x00]))
        func value(_ name: String) -> String? { inspector.rows.first { $0.name == name }?.value }
        #expect(value("UInt16") == "1")
        inspector.order.selectedSegment = 1
        inspector.orderChanged(inspector.order)
        #expect(inspector.endianness == .big)
        #expect(value("UInt16") == "256")
        #expect(value("UInt32") == nil)
    }

    @Test func namedThemeColorsTheTableAndSystemRestoresStripes() {
        let inspector = InspectorView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let harbor = EditorColors(theme: .harbor, overrides: EditorColorOverrides())
        inspector.colors = harbor
        #expect(inspector.table.backgroundColor == harbor.background)
        #expect(!inspector.table.usesAlternatingRowBackgroundColors)
        #expect(inspector.table.enclosingScrollView?.backgroundColor == harbor.background)
        inspector.colors = .system
        #expect(inspector.table.backgroundColor == .controlBackgroundColor)
        #expect(inspector.table.usesAlternatingRowBackgroundColors)
        #expect(inspector.table.enclosingScrollView?.backgroundColor == .controlBackgroundColor)
    }

    /// The labels keep system colors, so a custom editor background must not reach them.
    @Test func customEditorBackgroundDoesNotReachTheInspector() {
        let inspector = InspectorView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        inspector.colors = EditorColors(
            theme: .harbor,
            overrides: EditorColorOverrides(background: EditorRGBColor(hex: 0xFFFFFF)))
        let themed = EditorColors(theme: .harbor, overrides: EditorColorOverrides())
        #expect(inspector.table.backgroundColor == themed.background)
        #expect(inspector.table.enclosingScrollView?.backgroundColor == themed.background)
    }
}
