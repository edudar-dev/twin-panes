import AppKit
import Testing
import TwinPanesCore

@testable import WorkspaceKit

/// Footers under a theme that restyles the panes (#233).
@MainActor
@Suite struct BarStyleTests {
    nonisolated static let light = NSAppearance.Name.aqua
    nonisolated static let dark = NSAppearance.Name.darkAqua
    /// How far a drawn channel may be from the palette's, which a bitmap rounds.
    static let channelTolerance = 0.02

    let layout = MainFrameLayout(filler: .testBrowsers)
    let left = TestItem("left")

    func frameInWindow() -> (MainFrameViewController, MainWindow) {
        let frame = MainFrameViewController(
            layout: layout,
            closeCoordinator: CloseCoordinator(openItems: { [] }) { _ in .discard })
        layout.insert(left)
        layout.activate(.leftPanel)
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.titled],
            backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentViewController = frame
        return (frame, window)
    }

    func find(_ id: String, in view: NSView) -> NSView? {
        if view.accessibilityIdentifier() == id { return view }
        return view.subviews.lazy.compactMap { find(id, in: $0) }.first
    }

    func labels(in footer: NSView) throws -> [NSTextField] {
        try ["statusLine", "statusTrailing"].map {
            try #require(find($0, in: footer) as? NSTextField)
        }
    }

    /// The footer of the left panel, or the one Single Pane Mode shows.
    func footer(of frame: MainFrameViewController, zoomed: Bool = false) throws -> PanelStatusView {
        let host = try #require(
            find(zoomed ? "zoomStatus" : SlotID.leftPanel.rawValue, in: frame.view))
        return try #require(
            (host as? PanelStatusView)
                ?? host.subviews.lazy.compactMap { $0 as? PanelStatusView }
                .first)
    }

    func drawn(
        _ view: NSView, in appearance: NSAppearance.Name, at point: NSPoint
    ) throws
        -> EditorRGBColor
    {
        view.appearance = NSAppearance(named: appearance)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let color = try #require(
            bitmap.colorAt(x: Int(point.x * scale), y: Int(point.y * scale)))
        return try #require(EditorAppearance.rgbColor(from: color))
    }

    func isClose(_ drawn: EditorRGBColor, to expected: EditorRGBColor) -> Bool {
        abs(drawn.red - expected.red) <= Self.channelTolerance
            && abs(drawn.green - expected.green) <= Self.channelTolerance
            && abs(drawn.blue - expected.blue) <= Self.channelTolerance
    }

    @Test func onlyARestylingThemeHasABarStyle() {
        for theme in AppTheme.allCases {
            #expect((BarStyle(theme: theme) != nil) == theme.restylesPanes, "\(theme)")
        }
        #expect(BarStyle(theme: .indigo) == BarStyle(theme: .indigo))
    }

    @Test(arguments: [false, true])
    func indigoSetsTheFooterInItsOwnTypeAndColor(zoomed: Bool) throws {
        let (frame, window) = frameInWindow()
        defer { window.close() }
        if zoomed { layout.toggleZoom(left.id) }
        left.host?.showStatus("2 selected", trailing: "15 items")
        let status = try footer(of: frame, zoomed: zoomed)
        let text = try labels(in: status)
        let systemFont = try #require(text[0].font)

        window.theme = .indigo
        let style = try #require(BarStyle(theme: .indigo))
        for label in text {
            #expect(label.font?.isFixedPitch == true)
            #expect(label.font?.pointSize == systemFont.pointSize)
            #expect(label.textColor == style.text)
        }
        #expect(text.map(\.stringValue) == ["2 selected", "15 items"])

        window.theme = .harbor
        for label in text {
            #expect(label.font == systemFont)
            #expect(label.textColor == .secondaryLabelColor)
        }
    }

    @Test(arguments: [light, dark])
    func indigoPartsTheFooterWithAHairline(appearance: NSAppearance.Name) throws {
        let surface = try #require(AppTheme.indigo.palette)
        let hairline = try #require(
            appearance == Self.light ? surface.light.hairline : surface.dark.hairline)
        let status = PanelStatusView()
        status.frame = NSRect(x: 0, y: 0, width: 300, height: status.fittingSize.height)
        let top = NSPoint(x: 150, y: 0)

        status.style = BarStyle(theme: .indigo)
        #expect(isClose(try drawn(status, in: appearance, at: top), to: hairline))
        status.style = nil
        #expect(!isClose(try drawn(status, in: appearance, at: top), to: hairline))
    }

    @Test(arguments: [AppTheme.system, .indigo])
    func aLongMessageTruncatesBeforeTheTrailingStatus(theme: AppTheme) throws {
        let status = PanelStatusView()
        status.translatesAutoresizingMaskIntoConstraints = false
        status.style = BarStyle(theme: theme)
        status.update(
            message: String(repeating: "Couldn’t read the file. ", count: 10),
            trailing: "UTF-8 · LF · 12 KB")
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        container.addSubview(status)
        NSLayoutConstraint.activate([
            status.widthAnchor.constraint(equalTo: container.widthAnchor),
            status.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            status.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        container.layoutSubtreeIfNeeded()
        let text = try labels(in: status)

        #expect(status.frame.width == container.frame.width)
        #expect(text[0].lineBreakMode == .byTruncatingTail)
        #expect(text[0].frame.width < text[0].intrinsicContentSize.width)
        #expect(text[1].frame.width >= text[1].intrinsicContentSize.width)
        #expect(text[0].frame.maxX <= text[1].frame.minX)
    }

    @Test func theFooterKeepsItsHeightAcrossThemes() {
        let status = PanelStatusView()
        status.update(message: "2 selected", trailing: "15 items")
        let height = status.fittingSize.height
        status.style = BarStyle(theme: .indigo)
        #expect(status.fittingSize.height == height)
    }
}
