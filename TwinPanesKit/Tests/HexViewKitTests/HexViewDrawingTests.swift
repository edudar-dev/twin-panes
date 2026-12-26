import AppKit
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import HexViewKit

/// What the view actually puts on screen: rendered into a bitmap and checked for ink, so
/// a draw path that silently draws nothing fails here.
@MainActor
@Suite struct HexViewDrawingTests {
    let source = FakeHexSource(count: 1000)
    let view = HexView(frame: NSRect(x: 0, y: 0, width: 700, height: 300))

    init() {
        source.cached = true
        view.options.bytesPerRow = .fixed(16)
        view.dataSource = source
    }

    /// Renders the view and returns how many pixels in `rect` (view coordinates, flipped)
    /// differ clearly from the background.
    func inkedPixels(in rect: NSRect, appearance: NSAppearance.Name) throws -> Int {
        view.appearance = NSAppearance(named: appearance)
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = Double(rep.pixelsWide) / view.bounds.width
        let background = try #require(rep.colorAt(x: rep.pixelsWide - 30, y: rep.pixelsHigh - 10))
        var count = 0
        for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
            for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                guard let color = rep.colorAt(x: x, y: y) else { continue }
                let difference =
                    abs(color.redComponent - background.redComponent)
                    + abs(color.greenComponent - background.greenComponent)
                    + abs(color.blueComponent - background.blueComponent)
                if difference > 0.3 { count += 1 }
            }
        }
        return count
    }

    /// Offsets, hex digits and text glyphs are drawn, in light and dark appearance, on a
    /// row without selection or cursor (whose fills would count as ink). On macOS 27.2 a
    /// flipped text matrix drew every glyph outside the view and this found nothing.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func rowsShowOffsetHexAndText(appearance: NSAppearance.Name) throws {
        // Row 2 holds bytes 0x20…0x2F, printable in the text column. The cursor sits on a
        // row further down so no selection or cursor box covers it.
        view.select(0x80..<0x81)  // visible already, so the view doesn't scroll
        #expect(view.position.topRow == 0)
        let top = view.inset.top + 2 * view.rowHeight + 2, height = view.rowHeight - 4
        func cells(_ first: Int, _ count: Int) -> NSRect {
            NSRect(
                x: view.inset.left + Double(first) * view.charWidth, y: top,
                width: Double(count) * view.charWidth, height: height)
        }
        let offsets = cells(0, view.layout.offsetCells)
        let hex = cells(view.layout.hexCell(0), 8)
        let text = cells(view.layout.textCell(1), 8)  // "!\"#$%&'(": skip the space
        #expect(try inkedPixels(in: offsets, appearance: appearance) > 20, "offset gutter")
        #expect(try inkedPixels(in: hex, appearance: appearance) > 20, "hex column")
        #expect(try inkedPixels(in: text, appearance: appearance) > 10, "text column")
    }

    /// In insert mode an empty file still shows where typing goes: a bar where the first
    /// byte's hex digits would be. Out of it, an empty file draws no cursor.
    @Test func insertModeDrawsABarInAnEmptyFile() throws {
        source.data = Data()
        view.reloadData()
        let bar = NSRect(
            x: view.inset.left + Double(view.layout.hexCell(0)) * view.charWidth - 3,
            y: view.inset.top + 2, width: 4, height: view.rowHeight - 4)
        #expect(try inkedPixels(in: bar, appearance: .aqua) == 0)
        view.isInsertMode = true
        #expect(try inkedPixels(in: bar, appearance: .aqua) > 10)
    }

    /// Kiln's clay, Indigo's orange-tinted and Paper's warm gray selections sit close to a
    /// warm tint, so what is drawn under a modified byte has to differ from both selections
    /// and from the plain background (#275, #281).
    @Test(arguments: [AppTheme.paper, .kiln, .indigo], [NSAppearance.Name.aqua, .darkAqua])
    func modifiedBytesStandApartFromSelections(
        theme: AppTheme, appearance: NSAppearance.Name
    ) throws {
        // About the difference between a theme's two selections, far above a just
        // noticeable one (2.3).
        let minimumColorDifference = 7.0
        let minimumTextContrast = 7.0
        let palette = try #require(theme.palette)
        let surface = appearance == .aqua ? palette.light : palette.dark
        view.colors = EditorColors(theme: theme, overrides: EditorColorOverrides())
        view.appearance = NSAppearance(named: appearance)
        source.modified = [0x20..<0x30]  // row 2; the cursor stays on row 0
        // Drawn into sRGB, so that reading it back converts nothing.
        let rep = try #require(
            view.bitmapImageRepForCachingDisplay(in: view.bounds)?.retagging(with: .sRGB))
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = Double(rep.pixelsWide) / view.bounds.width
        // Just left of a row's first hex digit: inside the fill, clear of the glyph.
        func fill(row: Int) -> EditorRGBColor {
            let x = view.inset.left + Double(view.layout.hexCell(0)) * view.charWidth - 1
            let y = view.inset.top + Double(row) * view.rowHeight + 1
            // Not `colorAt`, which reports the bitmap's values as generic RGB.
            var pixel = [Int](repeating: 0, count: 5)
            rep.getPixel(&pixel, atX: Int(x * scale), y: Int(y * scale))
            return EditorRGBColor(
                red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255,
                blue: Double(pixel[2]) / 255)
        }

        // Guards the sampling: the plain row reads back as the palette's background.
        #expect(fill(row: 3) == surface.background)
        let modified = fill(row: 2)
        let others = [
            ("unmodified bytes", fill(row: 3)),
            ("active selection", surface.selection),
            ("inactive selection", surface.unfocusedSelection),
        ]
        for (name, other) in others {
            let difference = colorDifference(modified, other)
            #expect(difference >= minimumColorDifference, "\(name): \(difference)")
        }
        #expect(surface.text.contrastRatio(with: modified) >= minimumTextContrast)
    }

    /// Matched bytes are drawn on the plain find highlight in its own text color, so they
    /// read in every theme, and stay apart from the selections and modified bytes (#257).
    @Test(arguments: AppTheme.allCases, [NSAppearance.Name.aqua, .darkAqua])
    func matchesReadOnTheFindHighlight(theme: AppTheme, appearance: NSAppearance.Name) throws {
        view.colors = EditorColors(theme: theme, overrides: EditorColorOverrides())
        source.modified = [0x30..<0x40]  // row 3; the cursor stays on row 0
        view.highlights = [0x20..<0x24, 0x24..<0x28]  // back to back on row 2
        let snapshot = try snapshot(appearance)
        let highlight = try srgb(view.colors.findHighlight, appearance)
        let fill = snapshot.fill(row: 2)
        #expect(colorDifference(fill, highlight) < Self.sameColorDifference)
        for (name, cells) in [
            ("hex", view.layout.hexCell(0)..<view.layout.hexCell(7) + 2),
            ("text", view.layout.textCell(1)..<view.layout.textCell(8)),
        ] {
            let ratio = snapshot.strongestContrast(row: 2, cells: cells, against: fill)
            #expect(ratio >= Self.minimumMatchContrast, "\(name): \(ratio)")
        }
        let others = [
            ("unmodified bytes", snapshot.fill(row: 4)),
            ("modified bytes", snapshot.fill(row: 3)),
            ("active selection", try srgb(view.colors.selection, appearance)),
            ("inactive selection", try srgb(view.colors.unfocusedSelection, appearance)),
        ]
        for (name, other) in others {
            let difference = colorDifference(fill, other)
            #expect(difference >= Self.distinctColorDifference, "\(name): \(difference)")
        }
    }

    /// The selection covers the highlight, so its bytes keep the normal text color.
    @Test(arguments: AppTheme.allCases, [NSAppearance.Name.aqua, .darkAqua])
    func selectedMatchesReadOnTheSelection(
        theme: AppTheme, appearance: NSAppearance.Name
    ) throws {
        view.colors = EditorColors(theme: theme, overrides: EditorColorOverrides())
        view.highlights = [0x20..<0x30]
        view.select(0x20..<0x28)
        let snapshot = try snapshot(appearance)
        let fill = snapshot.fill(row: 2)
        #expect(
            colorDifference(fill, try srgb(view.colors.unfocusedSelection, appearance))
                < Self.sameColorDifference)
        let ratio = snapshot.strongestContrast(
            row: 2, cells: view.layout.textCell(1)..<view.layout.textCell(8), against: fill)
        #expect(ratio >= Self.minimumMatchContrast, "\(ratio)")
    }

    /// Grouped digits have no gap between them, and a hex span is filled a little past its
    /// cells, so a match beside the selection must not recolor the selected digits.
    @Test(arguments: [2, 4, 8])
    func matchesLeaveTheSelectionBesideThemAlone(grouping: Int) throws {
        view.options.grouping = grouping
        view.colors = EditorColors(theme: .paper, overrides: EditorColorOverrides())
        view.select(0x21..<0x22)
        let cell = view.layout.hexCell(1)
        let selected = NSRect(
            x: view.inset.left + Double(cell) * view.charWidth - 2,
            y: view.inset.top + 2 * view.rowHeight,
            width: 2 * view.charWidth + 4, height: view.rowHeight)
        let alone = try snapshot(.darkAqua).pixels(in: selected)
        view.highlights = [0x20..<0x21, 0x22..<0x23]
        let beside = try snapshot(.darkAqua).pixels(in: selected)
        #expect(beside == alone)
    }

    private static let minimumMatchContrast = 4.5
    /// Below a just noticeable difference (2.3).
    private static let sameColorDifference = 2.0
    private static let distinctColorDifference = 7.0

    private func srgb(_ color: NSColor, _ appearance: NSAppearance.Name) throws -> EditorRGBColor {
        var resolved: EditorRGBColor?
        try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
            resolved = EditorAppearance.rgbColor(from: color)
        }
        return try #require(resolved)
    }

    private func snapshot(_ appearance: NSAppearance.Name) throws -> Snapshot {
        view.appearance = NSAppearance(named: appearance)
        // Drawn into sRGB, so that reading it back converts nothing.
        let rep = try #require(
            view.bitmapImageRepForCachingDisplay(in: view.bounds)?.retagging(with: .sRGB))
        view.cacheDisplay(in: view.bounds, to: rep)
        return Snapshot(rep: rep, view: view)
    }

    /// An `NSScroller` takes its orientation from the frame it's created with; one made
    /// with a zero frame stays vertical, and the bar under a too-narrow view showed a
    /// small vertical knob instead of a horizontal one.
    @Test func horizontalScrollerIsHorizontal() {
        view.options.bytesPerRow = .fixed(32)
        #expect(!view.horizontalScroller.isHidden)
        let bar = view.horizontalScroller.frame
        #expect(bar.width > bar.height)
        let knob = view.horizontalScroller.rect(for: .knob)
        #expect(knob.width > knob.height, "knob \(knob) in bar \(bar)")
        let track = view.horizontalScroller.rect(for: .knobSlot)
        #expect(track.width > bar.width / 2, "track \(track) in bar \(bar)")
    }

    /// A data source may answer with a `Data` slice whose indices start at the range's
    /// offset (the fake does). Drawing a view scrolled past row 0 cut rows out of it as if
    /// it started at 0 and trapped.
    @Test func drawsScrolledRowsFromDataSlices() throws {
        view.go(to: 0x200)
        #expect(view.position.topRow > 0)
        #expect(source.cachedBytes(0x100..<0x110)?.startIndex == 0x100)
        let top = view.inset.top + 2, height = view.rowHeight - 4
        let hex = NSRect(
            x: view.inset.left + Double(view.layout.hexCell(0)) * view.charWidth, y: top,
            width: 8 * view.charWidth, height: height)
        #expect(try inkedPixels(in: hex, appearance: .aqua) > 20)
    }

    @Test func glyphTableRebuildsOnlyWhenFontChanges() {
        #expect(view.glyphTableBuilds == 1)
        let initialWidth = view.charWidth
        let initialHeight = view.rowHeight

        view.reloadData()
        view.contentLengthDidChange()
        view.options.bytesPerRow = .autoFit
        view.setFrameSize(NSSize(width: 500, height: 300))
        view.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        #expect(view.glyphTableBuilds == 1)

        view.font = NSFont.monospacedSystemFont(ofSize: 18, weight: .regular)
        #expect(view.glyphTableBuilds == 2)
        #expect(view.charWidth > initialWidth)
        #expect(view.rowHeight > initialHeight)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func overlayScrollerRendersOnlyWhenRevealed(appearance: NSAppearance.Name) throws {
        let scrollers = VirtualScrollers(styleProvider: { .overlay }, animateTransitions: false)
        let overlayView = HexView(
            frame: NSRect(x: 0, y: 0, width: 700, height: 300), scrollers: scrollers)
        overlayView.options.bytesPerRow = .fixed(16)
        overlayView.dataSource = source
        overlayView.appearance = NSAppearance(named: appearance)

        func scrollerTrackInk() throws -> Int {
            let rep = try #require(
                overlayView.bitmapImageRepForCachingDisplay(in: overlayView.bounds))
            overlayView.cacheDisplay(in: overlayView.bounds, to: rep)
            let scale = Double(rep.pixelsWide) / overlayView.bounds.width
            let background = try #require(
                rep.colorAt(x: rep.pixelsWide - 2, y: rep.pixelsHigh - 2)?
                    .usingColorSpace(.sRGB))
            let rect = overlayView.scroller.frame
            var count = 0
            for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
                for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                        continue
                    }
                    let diff =
                        abs(color.redComponent - background.redComponent)
                        + abs(color.greenComponent - background.greenComponent)
                        + abs(color.blueComponent - background.blueComponent)
                    if diff > 0.05 { count += 1 }
                }
            }
            return count
        }

        #expect(try scrollerTrackInk() == 0)
        scrollers.reveal(.vertical)
        #expect(try scrollerTrackInk() > 20)
        scrollers.hideIdleOverlay(for: .vertical, animated: false)
        #expect(try scrollerTrackInk() == 0)
    }

    /// Multi-byte UTF-8, UTF-16 LE, and EBCDIC CP037 draw decoded glyphs at leading cells,
    /// leave continuation cells blank, draw invalid bytes, and never mutate source bytes.
    @Test func multiByteAndEBCDICRenderAndPreserveBytes() throws {
        // Row 0: UTF-8 "A€" + invalid 0xFF (0..4), then UTF-16 LE "A" (6..7), then EBCDIC "H" (8)
        var bytes = Data([0x41, 0xE2, 0x82, 0xAC, 0xFF, 0x00, 0x41, 0x00, 0xC8, 0x89])
        bytes.append(Data(repeating: 0x00, count: 48))
        let original = bytes
        source.data = bytes
        let revision = source.contentRevision
        view.reloadData()
        view.select(0x20..<0x21)  // keep cursor off row 0

        let top = view.inset.top + 2
        let height = view.rowHeight - 4
        func textCellRect(_ index: Int) -> NSRect {
            NSRect(
                x: view.inset.left + Double(view.layout.textCell(index)) * view.charWidth,
                y: top, width: view.charWidth, height: height)
        }

        view.options.textEncoding = .utf8
        #expect(try inkedPixels(in: textCellRect(0), appearance: .aqua) > 5, "UTF-8 'A'")
        #expect(try inkedPixels(in: textCellRect(1), appearance: .aqua) > 5, "UTF-8 '€'")
        #expect(try inkedPixels(in: textCellRect(2), appearance: .aqua) == 0, "UTF-8 cont 1")
        #expect(try inkedPixels(in: textCellRect(3), appearance: .aqua) == 0, "UTF-8 cont 2")
        #expect(try inkedPixels(in: textCellRect(4), appearance: .aqua) > 5, "UTF-8 invalid")

        // Switch to UTF-16 LE and EBCDIC CP037 without modifying bytes.
        view.options.textEncoding = .utf16LittleEndian
        #expect(try inkedPixels(in: textCellRect(6), appearance: .darkAqua) > 5, "UTF-16 'A'")
        #expect(try inkedPixels(in: textCellRect(7), appearance: .darkAqua) == 0, "UTF-16 cont")

        view.options.textEncoding = .ebcdicCP037
        #expect(try inkedPixels(in: textCellRect(8), appearance: .aqua) > 5, "EBCDIC 'H'")
        #expect(try inkedPixels(in: textCellRect(9), appearance: .aqua) > 5, "EBCDIC 'i'")
        #expect(source.data == original)
        #expect(source.contentRevision == revision)

        // Fallback CTLine rendering for astral emoji and U+FFFD replacement on default font.
        var emoji = Data([0xF0, 0x9F, 0x98, 0x80, 0xFF])  // UTF-8 "😀" + invalid 0xFF
        emoji.append(Data(repeating: 0x00, count: 48))
        source.data = emoji
        view.options.textEncoding = .utf8
        view.reloadData()
        view.select(0x20..<0x21)
        #expect(try inkedPixels(in: textCellRect(0), appearance: .aqua) > 5, "UTF-8 emoji")
        #expect(try inkedPixels(in: textCellRect(4), appearance: .aqua) > 5, "U+FFFD fallback")
        let questionGlyph = HexGlyphTable(font: view.font).textGlyph(for: 0x3F, encoding: .ascii)
        if case .glyph(let repGlyph) = HexGlyphTable(font: view.font).replacement {
            #expect(repGlyph != questionGlyph)
        }
    }
}

/// The view as drawn, read back by row and cell.
@MainActor
private struct Snapshot {
    let rep: NSBitmapImageRep
    let view: HexView

    private func color(x: Double, y: Double) -> EditorRGBColor {
        let scale = Double(rep.pixelsWide) / view.bounds.width
        // Not `colorAt`, which reports the bitmap's values as generic RGB.
        var pixel = [Int](repeating: 0, count: 5)
        rep.getPixel(&pixel, atX: Int(x * scale), y: Int(y * scale))
        return EditorRGBColor(
            red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255,
            blue: Double(pixel[2]) / 255)
    }

    /// The pixels lying wholly inside `rect`.
    func pixels(in rect: NSRect) -> [EditorRGBColor] {
        let scale = Double(rep.pixelsWide) / view.bounds.width
        let columns = Int((rect.minX * scale).rounded(.up))..<Int(rect.maxX * scale)
        let rows = Int((rect.minY * scale).rounded(.up))..<Int(rect.maxY * scale)
        return rows.flatMap { y in
            columns.map { x in color(x: (Double(x) + 0.5) / scale, y: (Double(y) + 0.5) / scale) }
        }
    }

    /// Just left of the row's first hex digit: inside a fill, clear of the glyph.
    func fill(row: Int) -> EditorRGBColor {
        color(
            x: view.inset.left + Double(view.layout.hexCell(0)) * view.charWidth - 1,
            y: view.inset.top + Double(row) * view.rowHeight + 1)
    }

    /// The highest contrast any pixel of `cells` has against `background`: that of the
    /// glyphs drawn on it.
    func strongestContrast(
        row: Int, cells: Range<Int>, against background: EditorRGBColor
    )
        -> Double
    {
        let scale = Double(rep.pixelsWide) / view.bounds.width
        let left = view.inset.left + Double(cells.lowerBound) * view.charWidth
        let top = view.inset.top + Double(row) * view.rowHeight + 2
        var strongest = 1.0
        for dy in 0..<Int((view.rowHeight - 4) * scale) {
            for dx in 0..<Int(Double(cells.count) * view.charWidth * scale) {
                let pixel = color(x: left + Double(dx) / scale, y: top + Double(dy) / scale)
                strongest = max(strongest, pixel.contrastRatio(with: background))
            }
        }
        return strongest
    }
}

/// CIE76: the distance between two sRGB colors in CIELAB (D65).
private func colorDifference(_ a: EditorRGBColor, _ b: EditorRGBColor) -> Double {
    func lab(_ color: EditorRGBColor) -> [Double] {
        let linear = [color.red, color.green, color.blue].map {
            $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
        }
        func axis(_ weights: [Double], white: Double) -> Double {
            let t = zip(weights, linear).map(*).reduce(0, +) / white
            return t > 0.008856 ? cbrt(t) : 7.787 * t + 16 / 116
        }
        let x = axis([0.4124, 0.3576, 0.1805], white: 0.95047)
        let y = axis([0.2126, 0.7152, 0.0722], white: 1)
        let z = axis([0.0193, 0.1192, 0.9505], white: 1.08883)
        return [116 * y - 16, 500 * (x - y), 200 * (y - z)]
    }
    return zip(lab(a), lab(b)).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
}
