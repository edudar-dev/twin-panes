import AppKit
import Testing

@testable import TextEditKit

@Test(arguments: [
    (LargeTextReadOnlyReason.fileTooLarge, "file exceeds 16 MiB"),
    (.lineTooLong, "line exceeds 64 KiB"),
])
@MainActor func theBannerSaysWhyTheTextIsReadOnly(reason: LargeTextReadOnlyReason, why: String) {
    let banner = LargeTextBanner()
    banner.reason = reason
    #expect(banner.label.stringValue == "Read-only viewer (\(why) text-editing limit)")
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
