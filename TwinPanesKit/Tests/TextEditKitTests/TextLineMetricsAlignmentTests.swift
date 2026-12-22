import AppKit
import Foundation
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import TextEditKit

/// Verifies vertical line metrics and rendering consistency between editable Text mode
/// (`TextModeViewController`) and the virtualized text surface (`VirtualTextView`)
/// (docs/spec/editors.md#editable-text-mode).
@MainActor
struct TextLineMetricsAlignmentTests {
    private static let sampleText =
        "line 1\nline 2\nline 3 with extra words to wrap cleanly\nline 4\n"

    private func firstLineHeight(in controller: TextModeViewController) throws -> Double {
        let layout = try #require(controller.textView.textLayoutManager)
        layout.ensureLayout(for: layout.documentRange)
        let fragment = try #require(layout.textLayoutFragment(for: layout.documentRange.location))
        return Double(
            fragment.textLineFragments.first?.typographicBounds.height
                ?? fragment.layoutFragmentFrame.height)
    }

    @Test func textModeAndVirtualTextViewShareIdenticalLineHeightAcrossFonts() async throws {
        let fonts: [NSFont] = [
            .monospacedSystemFont(ofSize: 13, weight: .regular),
            .monospacedSystemFont(ofSize: 18, weight: .regular),
            try #require(NSFont(name: "Menlo-Regular", size: 13)),
            try #require(NSFont(name: "Monaco", size: 13)),
            try #require(NSFont(name: "Monaco", size: 32)),
        ]

        let fixture = try await WindowFixture(utf8(Self.sampleText))
        let virtualView = VirtualTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))

        for font in fonts {
            fixture.controller.applyAppearance(font: font, colors: .system)
            virtualView.font = font
            fixture.window.layoutIfNeeded()

            let textModeHeight = try firstLineHeight(in: fixture.controller)
            #expect(abs(textModeHeight - virtualView.rowHeight) < 0.01)
            #expect(virtualView.rowHeight == TextLineMetrics.lineHeight(for: font))
        }
    }

    @Test func wrappedParagraphLinesMatchVirtualRowHeight() async throws {
        let fixture = try await WindowFixture(
            utf8("short\n" + String(repeating: "segment ", count: 40) + "\nend\n"))
        fixture.controller.setWrapsLines(true)
        fixture.window.layoutIfNeeded()

        let layout = try #require(fixture.textView.textLayoutManager)
        layout.ensureLayout(for: layout.documentRange)
        let expected = VirtualTextView().rowHeight

        var lineCount = 0
        layout.enumerateTextLayoutFragments(
            from: layout.documentRange.location, options: [.ensuresLayout]
        ) { fragment in
            for line in fragment.textLineFragments {
                #expect(Double(line.typographicBounds.height) == expected)
                lineCount += 1
            }
            return true
        }
        #expect(lineCount >= 4)
    }

    @Test func virtualTextViewDeclaresOpacityMatchingTextMode() async throws {
        let fixture = try await WindowFixture(utf8("hello\n"))
        let virtualView = VirtualTextView()
        #expect(virtualView.isOpaque == true)
        #expect(fixture.textView.isOpaque == true)
    }
}
