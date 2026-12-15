import AppKit
import TwinPanesCore

extension SmokeTest {
    /// The About window and Copy Build Info in the real app: the bundle carries its build facts, the window shows them, and the copied text matches.
    func aboutPanelShowsBuildInfo(_ check: (Bool, String) -> Void) {
        // Git facts are stamped only by CI or the opt-in hooks; the configuration always is.
        let configuration =
            Bundle.main.object(forInfoDictionaryKey: BuildInfoKey.buildConfiguration) as? String
        check(
            configuration?.isEmpty == false,
            "Info.plist substitutes build settings into the bundle: \(configuration ?? "nil")")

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
