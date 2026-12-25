import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

/// The function-key bar under a theme that restyles the panes (#233).
@MainActor
@Suite struct KeycapBarTests {
    nonisolated static let appearances: [NSAppearance.Name] = [.aqua, .darkAqua]
    /// How far a drawn channel may be from the palette's, which a bitmap rounds.
    static let channelTolerance = 0.02
    /// The narrowest the main frame gets (`MainFrameViewController`).
    static let minimumFrameWidth: CGFloat = 481
    static let wideFrameWidth: CGFloat = 1000
    /// What the app binds F2–F8 to in a browser; F5 is the accented one.
    static let titles = [
        2: "Rename…", 3: "View", 4: "Edit", 5: "Copy…", 6: "Move…", 7: "New Folder…",
        8: "Move to Trash",
    ]
    static let copyKey = 5

    let scope = BindingScope.item("browser")
    let registry = CommandRegistry()
    let target: KeyTarget

    init() {
        target = KeyTarget(scopes: [scope])
        for (key, title) in Self.titles {
            let id = CommandID(rawValue: "key\(key)")
            registry.register(
                Command(
                    id, title: title, action: #selector(KeyTarget.view(_:)),
                    isAccented: key == Self.copyKey))
            registry.bind(.function(key), to: id, in: scope)
        }
    }

    /// The main frame in a window of `width` with the browser focused and the bar hidden.
    func frameInWindow(
        width: CGFloat = wideFrameWidth
    ) -> (MainFrameViewController, MainWindow) {
        let frame = MainFrameViewController(
            layout: MainFrameLayout(filler: .testBrowsers),
            closeCoordinator: CloseCoordinator(openItems: { [] }) { _ in .discard },
            dispatcher: CommandDispatcher(registry: registry))
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 500),
            styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = frame
        window.setContentSize(NSSize(width: width, height: 500))
        frame.view.addSubview(target)
        _ = window.makeFirstResponder(target)
        return (frame, window)
    }

    /// The same with the bar shown and the browser's keys on it.
    func shownBar(
        width: CGFloat = wideFrameWidth
    ) throws -> (FunctionKeyBar, MainWindow, MainFrameViewController) {
        let (frame, window) = frameInWindow(width: width)
        frame.isFunctionKeyBarShown = true
        let bar = try #require(frame.functionKeyBar)
        bar.update(for: window)
        return (bar, window, frame)
    }

    func find(_ id: String, in view: NSView) -> NSView? {
        if view.accessibilityIdentifier() == id { return view }
        return view.subviews.lazy.compactMap { find(id, in: $0) }.first
    }

    func button(_ key: Int, of bar: FunctionKeyBar) throws -> KeycapButton {
        try #require(find("functionKey\(key)", in: bar) as? KeycapButton)
    }

    func colors(of button: NSButton) -> (number: NSColor?, title: NSColor?) {
        let text = button.attributedTitle
        func color(at index: Int) -> NSColor? {
            text.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
        }
        return (color(at: 0), color(at: text.length - 1))
    }

    /// The color `view` draws at `point` in `appearance`, from its top leading corner.
    func drawn(
        _ view: NSView, in appearance: NSAppearance.Name, at point: NSPoint
    ) throws -> EditorRGBColor {
        view.appearance = NSAppearance(named: appearance)
        // Drawn into sRGB and read raw, so that reading back converts nothing.
        let bitmap = try #require(
            view.bitmapImageRepForCachingDisplay(in: view.bounds)?.retagging(with: .sRGB))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        var pixel = [Int](repeating: 0, count: 5)
        bitmap.getPixel(&pixel, atX: Int(point.x * scale), y: Int(point.y * scale))
        return EditorRGBColor(
            red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255,
            blue: Double(pixel[2]) / 255)
    }

    func isClose(_ drawn: EditorRGBColor, to expected: EditorRGBColor?) -> Bool {
        guard let expected else { return false }
        return abs(drawn.red - expected.red) <= Self.channelTolerance
            && abs(drawn.green - expected.green) <= Self.channelTolerance
            && abs(drawn.blue - expected.blue) <= Self.channelTolerance
    }

    @Test func onlyARestylingThemeHasKeycaps() {
        for theme in AppTheme.allCases {
            #expect((KeycapStyle(theme: theme) != nil) == theme.restylesPanes, "\(theme)")
        }
        #expect(KeycapStyle(theme: .indigo) == KeycapStyle(theme: .indigo))
    }

    @Test func indigoColorsTheKeyNameAndAccentsCopy() throws {
        let (bar, window, _) = try shownBar()
        defer { window.close() }
        window.theme = .indigo
        let style = try #require(KeycapStyle(theme: .indigo))
        let view = colors(of: try button(3, of: bar))
        #expect(view.number == style.number)
        #expect(view.title == style.title)
        let copy = colors(of: try button(Self.copyKey, of: bar))
        #expect(copy.number == style.accent)
        #expect(copy.title == style.accent)
        #expect(try button(3, of: bar).title == "F3 View")
        #expect(try button(Self.copyKey, of: bar).cap?.border == style.accent)
    }

    @Test func aDisabledCapIsDimmedAndLosesItsAccent() throws {
        target.disabled = [#selector(KeyTarget.view(_:))]
        let (bar, window, _) = try shownBar()
        defer { window.close() }
        window.theme = .indigo
        let style = try #require(KeycapStyle(theme: .indigo))
        let copy = try button(Self.copyKey, of: bar)
        #expect(!copy.isEnabled)
        #expect(colors(of: copy).number == .tertiaryLabelColor)
        #expect(colors(of: copy).title == .tertiaryLabelColor)
        #expect(copy.cap?.border == style.hairline)
    }

    @Test(arguments: appearances)
    func indigoDrawsBorderedCaps(appearance: NSAppearance.Name) throws {
        let (bar, window, _) = try shownBar()
        defer { window.close() }
        window.theme = .indigo
        window.layoutIfNeeded()
        let palette = try #require(AppTheme.indigo.palette)
        let surface = appearance == .aqua ? palette.light : palette.dark
        for (key, border) in [(3, surface.hairline), (Self.copyKey, surface.accent)] {
            let cap = try button(key, of: bar)
            let middle = cap.bounds.midY
            #expect(
                isClose(try drawn(cap, in: appearance, at: NSPoint(x: 0, y: middle)), to: border))
            #expect(
                isClose(
                    try drawn(cap, in: appearance, at: NSPoint(x: 2.5, y: middle)),
                    to: surface.elevated))
        }
        // The line over the bar is the same hairline as the caps'.
        #expect(
            isClose(
                try drawn(bar, in: appearance, at: NSPoint(x: bar.bounds.midX, y: 0)),
                to: surface.hairline))
    }

    @Test func anotherThemeLeavesTheBarAsItWas() throws {
        let (bar, window, _) = try shownBar()
        defer { window.close() }
        window.layoutIfNeeded()
        let keys = try Self.titles.keys.sorted().map { try button($0, of: bar) }
        let titles = keys.map(\.attributedTitle)
        let frames = keys.map(\.frame)

        window.theme = .indigo
        window.layoutIfNeeded()
        window.theme = .system
        window.layoutIfNeeded()

        #expect(keys.map(\.attributedTitle) == titles)
        #expect(keys.map(\.frame) == frames)
        #expect(keys.allSatisfy { $0.cap == nil })
    }

    /// The bar is hidden unless asked for, and a theme switch must leave its keys so.
    @Test func aHiddenBarTakesNoWidthAcrossThemes() {
        let (_, window) = frameInWindow()
        defer { window.close() }
        for theme in [AppTheme.indigo, .system] {
            window.theme = theme
            window.setContentSize(NSSize(width: 0, height: 500))
            window.layoutIfNeeded()
            #expect(window.contentLayoutRect.width == Self.minimumFrameWidth, "\(theme)")
        }
    }

    @Test func aWideBarShowsWholeTitles() throws {
        let (bar, window, _) = try shownBar()
        defer { window.close() }
        window.theme = .indigo
        window.layoutIfNeeded()
        for key in Self.titles.keys {
            let cap = try button(key, of: bar)
            #expect(cap.frame.width >= cap.naturalWidth, "F\(key)")
            #expect(cap.frame.height == KeycapButton.capHeight)
            #expect(cap.toolTip == nil)
        }
    }

    /// The caps of `keys`, checked to sit side by side inside the bar.
    func capsSideBySide(_ keys: [Int], in bar: FunctionKeyBar) throws -> [KeycapButton] {
        let caps = try keys.sorted().map { try button($0, of: bar) }
        let frames = caps.map { $0.convert($0.bounds, to: bar) }
        #expect(try #require(frames.first).minX >= bar.bounds.minX)
        #expect(try #require(frames.last).maxX <= bar.bounds.maxX)
        for (leading, trailing) in zip(frames, frames.dropFirst()) {
            #expect(leading.maxX <= trailing.minX)
        }
        return caps
    }

    /// The bar neither widens the window nor cuts the keys the app binds.
    @Test func theCapsFitTheNarrowestWindowWhole() throws {
        let (bar, window, _) = try shownBar(width: Self.minimumFrameWidth)
        defer { window.close() }
        window.theme = .indigo
        window.layoutIfNeeded()
        #expect(window.contentLayoutRect.width == Self.minimumFrameWidth)
        for cap in try capsSideBySide(Array(Self.titles.keys), in: bar) {
            #expect(cap.frame.width >= cap.naturalWidth, "\(cap.title)")
            #expect(cap.toolTip == nil)
        }
    }

    /// Keys bound beyond the app's own can outgrow the window.
    @Test func theLongestTitlesTruncateWhenTheKeysOutgrowTheBar() throws {
        let long = [1: "Delete Immediately…", 9: "Open in Hex Editor"]
        for (key, title) in long {
            let id = CommandID(rawValue: "key\(key)")
            registry.register(Command(id, title: title, action: #selector(KeyTarget.view(_:))))
            registry.bind(.function(key), to: id, in: scope)
        }
        let (bar, window, _) = try shownBar(width: Self.minimumFrameWidth)
        defer { window.close() }
        window.theme = .indigo
        window.layoutIfNeeded()
        #expect(window.contentLayoutRect.width == Self.minimumFrameWidth)
        _ = try capsSideBySide(Array(Self.titles.keys) + Array(long.keys), in: bar)
        let longest = try button(1, of: bar)
        #expect(longest.frame.width < longest.naturalWidth)
        #expect(longest.toolTip == "F1 Delete Immediately…")
        #expect(longest.title == "F1 Delete Immediately…")
        let view = try button(3, of: bar)
        #expect(view.frame.width >= view.naturalWidth)
    }

    @Test func onlyTheWidestKeysGiveUpWidth() {
        #expect(KeycapButton.widthLimit(for: [40, 50, 60], within: 150) == nil)
        #expect(KeycapButton.widthLimit(for: [90, 40, 80], within: 180) == 70)
        #expect(KeycapButton.widthLimit(for: [50, 50], within: 61) == 30)
        #expect(KeycapButton.widthLimit(for: [50], within: -5) == 0)
        #expect(KeycapButton.widthLimit(for: [], within: 100) == nil)
    }
}
