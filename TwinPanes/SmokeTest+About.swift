import AppKit
import TwinPanesCore

extension SmokeTest {
    /// The About window and Copy Build Info in the real app: the build stamped its facts into
    /// the bundle, the window shows them, and the copied text matches.
    func aboutPanelShowsBuildInfo(_ check: (Bool, String) -> Void) {
        let info = Bundle.main.infoDictionary ?? [:]
        let stampedKeys = [
            BuildInfoKey.gitCommit, BuildInfoKey.gitRef, BuildInfoKey.gitDirty,
            BuildInfoKey.buildDate, BuildInfoKey.buildConfiguration, BuildInfoKey.toolchain,
        ]
        let missing = stampedKeys.filter { (info[$0] as? String)?.isEmpty ?? true }
        check(missing.isEmpty, "the build stamped its provenance into Info.plist: \(missing)")

        app.showAbout(nil)
        let shownWindow = app.aboutWindow?.window
        defer { shownWindow?.close() }
        let shown = textFields(in: shownWindow?.contentView).map(\.stringValue)
        let expected = app.buildInfo.rows.flatMap { [$0.label, $0.value] }
        check(
            shownWindow?.isVisible == true && expected.allSatisfy(shown.contains),
            "the About window lists every build fact: \(shown)")

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("smoke-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let copier = AboutWindowController(info: app.buildInfo, pasteboard: pasteboard)
        // The button holds its target weakly, so the controller must outlive the click.
        withExtendedLifetime(copier) { copier.copyButton.performClick(nil) }
        check(
            pasteboard.string(forType: .string) == app.buildInfo.plainText,
            "Copy Build Info puts the build facts on the pasteboard")
    }

    private func textFields(in view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        let own = (view as? NSTextField).map { [$0] } ?? []
        return own + view.subviews.flatMap { textFields(in: $0) }
    }
}
