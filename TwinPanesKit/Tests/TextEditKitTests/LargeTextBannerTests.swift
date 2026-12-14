import AppKit
import Testing
import TwinPanesCore

@testable import TextEditKit

private let bytesPerKiB: UInt64 = 1024

/// The banner wording (D75, docs/spec/editors.md#read-only-large-text-viewer): a limit that moves has to change it there too.
@Test(arguments: [
    (
        LargeTextReadOnlyReason.fileTooLarge,
        "Read-only viewer (file exceeds 16 MiB text-editing limit)",
        TextModeLimits.fileByteCount, bytesPerKiB * bytesPerKiB
    ),
    (
        .lineTooLong, "Read-only viewer (line exceeds 64 KiB text-editing limit)",
        UInt64(TextModeLimits.lineByteCount), bytesPerKiB
    ),
])
@MainActor func theBannerSaysWhyTheTextIsReadOnly(
    reason: LargeTextReadOnlyReason, message: String, limit: UInt64, unit: UInt64
) {
    let banner = LargeTextBanner()
    banner.reason = reason
    #expect(banner.label.stringValue == message)
    // Else the whole units shown would round a moved limit away.
    #expect(limit.isMultiple(of: unit))
}

@Test(arguments: [(true, "Edit in Hex"), (false, "Switch to Hex")])
@MainActor func theBannerButtonIsNamedByWhetherTheFileCanBeSaved(canSave: Bool, title: String) {
    let banner = LargeTextBanner()
    banner.canSave = canSave
    #expect(banner.button.title == title)
}

@Test @MainActor func theBannerButtonAsksForHex() {
    let banner = LargeTextBanner()
    var asked = 0
    banner.onSwitchToHex = { asked += 1 }
    banner.button.performClick(nil)
    #expect(asked == 1)
}

@Test @MainActor func bannerDoesNotPaintOutsideItsBounds() throws {
    let bannerSize = 20
    let canvasSize = 40
    let banner = LargeTextBanner()
    banner.frame = NSRect(x: 0, y: 0, width: bannerSize, height: bannerSize)
    let image = try #require(
        NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: canvasSize, pixelsHigh: canvasSize,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let context = try #require(NSGraphicsContext(bitmapImageRep: image))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    NSColor.red.setFill()
    NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize).fill()
    banner.draw(NSRect(x: 0, y: 0, width: canvasSize, height: canvasSize))
    NSGraphicsContext.restoreGraphicsState()
    #expect(
        image.colorAt(x: canvasSize - 1, y: canvasSize - 1)
            == NSColor.red.usingColorSpace(.deviceRGB))
}
