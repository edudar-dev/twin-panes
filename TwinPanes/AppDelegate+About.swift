import AppKit
import TwinPanesCore

/// The About window: build provenance stamped at build time by
/// `scripts/stamp-build-info.sh`, shown without the app reading git or anything else at
/// run time (docs/spec/README.md#build-information).
extension AppDelegate {
    /// What this running copy knows about itself, read from its bundle and process.
    var buildInfo: BuildInfo {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
            let architecture = "arm64"
        #else
            let architecture = "x86_64"
        #endif
        return BuildInfo(
            infoDictionary: Bundle.main.infoDictionary ?? [:],
            runtime: RuntimeEnvironment(
                architecture: architecture,
                macOSVersion:
                    "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
                isSandboxed: ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
            ))
    }

    @objc func showAbout(_ sender: Any?) {
        let controller = aboutWindow ?? AboutWindowController(info: buildInfo)
        aboutWindow = controller
        controller.showWindow(sender)
        controller.window?.makeKeyAndOrderFront(sender)
        NSApp.activate()
    }
}
