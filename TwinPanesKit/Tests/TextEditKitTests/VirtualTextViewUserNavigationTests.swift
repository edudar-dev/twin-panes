import AppKit
import Testing

@testable import TextEditKit

private let size = NSSize(width: 200, height: 100)
private let shapingQueue = DispatchQueue(label: "virtual text view test user navigation")
private let rowCount: UInt64 = 100
private let wheelPixels: Int32 = -20
private let escapeKeyCode: UInt16 = 53

private final class EscapeRecorder: NSView {
    var escapes = 0
    override func cancelOperation(_ sender: Any?) { escapes += 1 }
}

@Suite @MainActor final class VirtualTextViewUserNavigationTests {
    private let view = VirtualTextView(shapingQueue: shapingQueue)
    private var navigations = 0

    private func show() async {
        let content = InMemoryVirtualText(rowCount: rowCount)
        // Wider than the view, so that it scrolls sideways too.
        content.text = { _ in String(repeating: "wide ", count: 20) }
        view.content = content
        view.setFrameSize(size)
        await settle(content, shaping: shapingQueue)
        view.onUserNavigation = { [weak self] in self?.navigations += 1 }
    }

    @Test func aClickIsNavigation() async {
        await show()
        view.pointerDown(at: .zero, clickCount: 1, extendsSelection: false)
        view.pointerUp()
        #expect(navigations == 1)
    }

    @Test func aKeyMoveAndSelectAllAreNavigation() async {
        await show()
        view.moveDown(nil)
        view.selectAll(nil)
        #expect(navigations == 2)
    }

    @Test func eitherScrollerIsNavigation() async throws {
        await show()
        for bar in [view.scroller, view.horizontalScroller] {
            _ = bar.sendAction(try #require(bar.action), to: bar.target)
        }
        #expect(navigations == 2)
    }

    @Test func theScrollWheelIsNavigation() async throws {
        await show()
        let wheel = try #require(
            CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: wheelPixels, wheel2: 0, wheel3: 0))
        view.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
        #expect(navigations == 1)
    }

    @Test func escapeIsNavigationAndGoesOnToTheNextResponder() async throws {
        await show()
        let container = EscapeRecorder()
        container.addSubview(view)
        let escape = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: escapeKeyCode))
        view.keyDown(with: escape)
        #expect(navigations == 1)
        #expect(container.escapes == 1)
    }

    @Test func movingTheViewInCodeIsNotNavigation() async {
        await show()
        view.select(0..<4)
        view.reveal(rowCount * InMemoryVirtualText.bytesPerRow / 2)
        view.scrollHorizontally(to: 1)
        #expect(navigations == 0)
    }
}
