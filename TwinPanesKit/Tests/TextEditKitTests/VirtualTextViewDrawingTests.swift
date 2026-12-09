import AppKit
import Testing

@testable import TextEditKit

private let size = NSSize(width: 300, height: 100)
private let sampleRows = ["XXXX", "", "XXXX"]
/// Enough spaces to leave the text after them far outside the view.
private let farAlong = String(repeating: " ", count: 2000)
private let shapingQueue = DispatchQueue(label: "virtual text view test drawing")
/// How far a channel must be from another for a pixel to count as differing or tinted.
private let visibleDifference: CGFloat = 0.1
/// In luminance, between text and what it is read against.
private let readableDifference: CGFloat = 0.35

@MainActor
private func view(
    _ rows: [String], spans: [VirtualTextSpan] = [], appearance: NSAppearance.Name = .aqua,
    queue: DispatchQueue = shapingQueue
) async -> (VirtualTextView, InMemoryVirtualText) {
    let content = InMemoryVirtualText(rowCount: UInt64(rows.count))
    content.text = { rows[Int($0)] }
    content.spans = spans
    let view = VirtualTextView(shapingQueue: queue)
    view.appearance = NSAppearance(named: appearance)
    view.content = content
    view.setFrameSize(size)
    await settle(content, shaping: queue)
    return (view, content)
}

/// The pixels of a row's band, between the gutter and the scroller.
@MainActor
private func pixels(of view: VirtualTextView, row: Int) throws -> [NSColor] {
    let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: image)
    let scale = Double(image.pixelsWide) / view.bounds.width
    let top = view.inset.top + Double(row) * view.rowHeight
    let band = Int(top * scale)..<Int((top + view.rowHeight) * scale)
    return try band.flatMap { y in
        try (Int(view.textRect.minX * scale)..<Int(view.textRect.maxX * scale)).map { x in
            try #require(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        }
    }
}

/// The pixels that are not the background, which the row's first pixel is taken to be.
@MainActor
private func ink(_ view: VirtualTextView, row: Int) throws -> [NSColor] {
    let pixels = try pixels(of: view, row: row)
    let background = try #require(pixels.first)
    return pixels.filter {
        abs($0.brightnessComponent - background.brightnessComponent) > visibleDifference
    }
}

@Test @MainActor func eachRowIsDrawnInItsOwnPlace() async throws {
    let (view, _) = await view(sampleRows)

    #expect(try !ink(view, row: 0).isEmpty)
    #expect(try ink(view, row: 1).isEmpty)
    #expect(try !ink(view, row: 2).isEmpty)
}

@Test @MainActor func aRowStillToBeLoadedIsBlankUntilItArrives() async throws {
    let content = InMemoryVirtualText(rowCount: 1)
    let view = VirtualTextView(frame: NSRect(origin: .zero, size: size), shapingQueue: shapingQueue)
    view.content = content
    #expect(try ink(view, row: 0).isEmpty)

    await settle(content, shaping: shapingQueue)

    #expect(try !ink(view, row: 0).isEmpty)
}

@Test @MainActor func textFarAlongARowIsDrawnOnceScrolledThere() async throws {
    let (view, _) = await view([farAlong + "XXXX"])
    #expect(try ink(view, row: 0).isEmpty)

    view.horizontalScroller.doubleValue = 1
    _ = view.horizontalScroller.target?.perform(
        view.horizontalScroller.action, with: view.horizontalScroller)

    #expect(try !ink(view, row: 0).isEmpty)
}

@Test @MainActor func anAppearanceChangeRecolorsWithoutReadingAgain() async throws {
    let (view, content) = await view(sampleRows)
    let asked = content.requests
    let lightBackground = try #require(pixels(of: view, row: 0).first)
    let lightInk = try ink(view, row: 0)

    view.appearance = NSAppearance(named: .darkAqua)
    let darkBackground = try #require(pixels(of: view, row: 0).first)
    let darkInk = try ink(view, row: 0)

    #expect(lightInk.contains { $0.brightnessComponent < lightBackground.brightnessComponent })
    #expect(darkBackground.brightnessComponent < lightBackground.brightnessComponent)
    #expect(darkInk.contains { $0.brightnessComponent > darkBackground.brightnessComponent })
    #expect(content.requests == asked)
}

@Test @MainActor func aSyntaxSpanTakesItsKindsColor() async throws {
    let span = VirtualTextSpan(units: 0..<4, role: .syntax(.string))
    let (view, _) = await view(["XXXX"], spans: [span])

    // Strings are green; ordinary text is gray.
    #expect(
        try ink(view, row: 0).contains {
            $0.greenComponent - $0.redComponent > visibleDifference
        })
}

@Test @MainActor func aPlaceholderStandsOnATintedBackground() async throws {
    let span = VirtualTextSpan(units: 1..<2, role: .placeholder)
    let (view, _) = await view(["a\u{FFFD}b"], spans: [span])

    let band = try pixels(of: view, row: 0)
    let tinted = band.filter { $0.redComponent - $0.blueComponent > visibleDifference }

    // As points of the row's width, whatever the screen's scale. The tint fills the cell
    // around the glyph, which is more than a tinted glyph would cover.
    let tintedWidth = Double(tinted.count) / Double(band.count) * view.textRect.width
    #expect(tintedWidth > TextModeViewController.fontSize / 4)
}

/// How light a color looks, by the usual weights of its channels.
private func luminance(_ color: NSColor) -> CGFloat {
    0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
}

/// The row's pixels that are yellow, as the find highlight is.
@MainActor
private func marked(_ view: VirtualTextView, row: Int) throws -> [NSColor] {
    try pixels(of: view, row: row).filter {
        min($0.redComponent, $0.greenComponent) - $0.blueComponent > visibleDifference
    }
}

@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
@MainActor func aHighlightIsDrawnBehindTheTextOnceItArrives(
    _ appearance: NSAppearance.Name
) async throws {
    let (view, content) = await view(["XXXX"], appearance: appearance)
    #expect(try marked(view, row: 0).isEmpty)

    content.highlight([0..<4])
    await settle(content, shaping: shapingQueue)

    let highlighted = try marked(view, row: 0).map(luminance).sorted()
    try #require(!highlighted.isEmpty)
    // Most of those pixels are bare highlight, which the glyphs must stand out from.
    let background = highlighted[highlighted.count / 2]
    #expect(
        try pixels(of: view, row: 0).contains {
            abs(luminance($0) - background) > readableDifference
        })
}

@Test @MainActor func staleHighlightsAreNotDrawnWhileNewOnesAreMeasured() async throws {
    // Its own queue, as holding the shared one would stall other tests.
    let queue = DispatchQueue(label: "held virtual text view shaping")
    let (view, content) = await view(["XXXX"], queue: queue)
    content.highlight([0..<4])
    await settle(content, shaping: queue)
    queue.suspend()
    defer { queue.resume() }

    content.highlight([])
    content.answerAll()

    #expect(try marked(view, row: 0).isEmpty)
}

@Test @MainActor func aHighlightCoversThePlaceholderTint() async throws {
    let span = VirtualTextSpan(units: 0..<1, role: .placeholder)
    let (view, content) = await view(["\u{FFFD}"], spans: [span])
    // The tint is orange: much more red than green. The highlight over it is not.
    func orange() throws -> Int {
        try pixels(of: view, row: 0).count {
            $0.redComponent - $0.greenComponent > visibleDifference
        }
    }
    #expect(try orange() > 0)

    content.highlight([0..<1])
    await settle(content, shaping: shapingQueue)

    #expect(try orange() == 0)
}
