import AppKit
import Testing
import TwinPanesCore

@testable import TextEditKit

private let bytesPerKiB: UInt64 = 1024

/// The wording is D-g's (`docs/plans/M9b.md`): a limit that moves has to change it there too.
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
