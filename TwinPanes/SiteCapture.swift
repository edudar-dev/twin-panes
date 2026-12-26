#if DEBUG
    import AppKit
    import BrowserKit
    import EditorKit
    import TwinPanesCore
    import WorkspaceKit

    /// The website's screenshots: the app on the demo disk, each view captured in every theme
    /// in Light and Dark. `scripts/capture-site-screenshots.sh` makes the disk and opens it
    /// with `--capture-screenshots`, which is what gives the sandboxed app access to it
    /// (docs/DEVELOPMENT.md#website-screenshots).
    @MainActor
    struct SiteCapture {
        static let flag = "--capture-screenshots"
        /// The window's size in points, the captures' aspect ratio on the site.
        private static let windowSize = NSSize(width: 1280, height: 765)
        /// Where the captures go on the demo disk, made by the script before the app opens
        /// it, so that the disk's count of hidden items stays the same from shot to shot.
        private static let outputFolder = ".captures"
        private static let hotel = "Lakeside Hotel"
        private static let recording = "Tape 1130.wav"

        private struct Failure: Error {
            let message: String
        }

        let app: AppDelegate
        let disk: URL

        /// Captures every view, then ends the app: with status 1 and the reason on failure.
        func run() async {
            var status: Int32 = 0
            do {
                try await captureViews()
                print("CAPTURED")
            } catch {
                print("CAPTURE FAILED: \(error)")
                status = 1
            }
            app.cleanUpIsolatedRun()
            exit(status)
        }

        private func captureViews() async throws {
            try app.folderGrants.add(disk)
            let controller = app.openMainWindow()
            guard let window = controller.window,
                let left = controller.layout.selectedItem(in: .leftPanel) as? BrowserItem,
                let right = controller.layout.selectedItem(in: .rightPanel) as? BrowserItem
            else { throw Failure(message: "a new window has a browser in each panel") }
            window.setFrame(
                NSRect(origin: window.frame.origin, size: Self.windowSize), display: true)
            window.center()
            if controller.frameController.isSidebarShown {
                controller.frameController.toggleSidebarShown(nil)
            }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)

            let folder = disk.appendingPathComponent(Self.hotel, isDirectory: true)
            right.go(to: disk)
            await right.listed()
            try await select("Guest Ledger.csv", of: folder, in: left, window)
            try await captureEveryTheme("panels", window)

            try await select("Room Service.json", of: folder, in: left, window)
            app.openQuickView(from: left, placement: .oppositePanel)
            try await captureEveryTheme("quick", window)

            try await showRecording(in: controller, window)
            try await captureEveryTheme("hex", window)
        }

        private func select(
            _ name: String, of folder: URL, in browser: BrowserItem, _ window: NSWindow
        ) async throws {
            browser.go(to: folder, selecting: name)
            await browser.listed()
            guard browser.selectedEntry?.name == name else {
                throw Failure(message: "\(name) is not in \(folder.path)")
            }
            window.makeFirstResponder(browser.preferredFirstResponder)
        }

        /// The recording in Hex, filling the window, with the inspector and a match found.
        private func showRecording(
            in controller: MainWindowController, _ window: NSWindow
        ) async throws {
            let url = disk.appendingPathComponent(Self.hotel, isDirectory: true)
                .appendingPathComponent(Self.recording)
            guard let item = app.openFile(url, in: controller, slot: .rightPanel, startingIn: .hex)
            else { throw Failure(message: "could not open \(Self.recording)") }
            window.makeFirstResponder(item.preferredFirstResponder)
            try perform(.toggleZoom, window)
            try perform(.toggleInspector, window)
            try perform(.editorFind, window)
            await settle()
            guard
                let field = SmokeTest.view(in: item.viewController.view, id: "findField")
                    as? NSSearchField
            else { throw Failure(message: "the find bar did not open") }
            field.stringValue = "data"
            field.sendAction(field.action, to: field.target)
            await settle()
            window.makeFirstResponder(item.preferredFirstResponder)
        }

        private func perform(_ id: CommandID, _ window: NSWindow) throws {
            guard let command = app.registry.command(id),
                app.dispatcher.perform(command, in: window)
            else { throw Failure(message: "\(id) did not run") }
        }

        private func captureEveryTheme(_ view: String, _ window: NSWindow) async throws {
            for theme in AppTheme.allCases {
                for appearance in [AppAppearance.light, .dark] {
                    app.editorPreferences.settings.theme = theme
                    app.editorPreferences.settings.appearance = appearance
                    // The website calls High Contrast "contrast".
                    let id = theme == .highContrast ? "contrast" : theme.rawValue
                    let name = "\(view)-\(id)-\(appearance.rawValue).png"
                    let png = try await settledImage(of: window)
                    try png.write(
                        to: disk.appendingPathComponent(Self.outputFolder)
                            .appendingPathComponent(name))
                    print("captured \(name)")
                }
            }
        }

        /// The window as the window server holds it, once two looks in a row agree. Only the
        /// window being worked in is looked at, so every capture shows it in that state.
        private func settledImage(of window: NSWindow) async throws -> Data {
            let looks = 20
            var last: Data?
            for _ in 0..<looks {
                if !isWorkedIn(window) {
                    NSApp.activate()
                    window.makeKeyAndOrderFront(nil)
                    last = nil
                }
                await settle()
                guard isWorkedIn(window) else { continue }
                let next = try image(of: window)
                if next == last { return next }
                last = next
            }
            throw Failure(
                message: isWorkedIn(window)
                    ? "the window never stopped changing"
                    : "the window lost focus: leave the Mac alone while the captures are taken")
        }

        private func isWorkedIn(_ window: NSWindow) -> Bool {
            NSApp.isActive && window.isKeyWindow
        }

        private func image(of window: NSWindow) throws -> Data {
            // Obsoleted in the SDK, but still the one way to read an app's own window
            // without Screen Recording access. Debug only, so it never ships.
            typealias Capture =
                @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            let includingWindow: UInt32 = 1 << 3
            let ignoringFramingAtBestResolution: UInt32 = 1 << 0 | 1 << 3
            guard
                let symbol = dlsym(
                    UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
                let image = unsafeBitCast(symbol, to: Capture.self)(
                    .null, includingWindow, UInt32(window.windowNumber),
                    ignoringFramingAtBestResolution)?.takeRetainedValue(),
                let png = NSBitmapImageRep(cgImage: image)
                    .representation(using: .png, properties: [:])
            else { throw Failure(message: "could not capture the window") }
            return png
        }

        private func settle() async {
            try? await Task.sleep(for: .milliseconds(400))
        }
    }
#endif
