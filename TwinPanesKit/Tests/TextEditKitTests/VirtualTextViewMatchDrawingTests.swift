import AppKit
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import TextEditKit

private let size = NSSize(width: 300, height: 100)
private let shapingQueue = DispatchQueue(label: "virtual text view match drawing")
private let row = "XXXX XXXX"
private let firstWord = 0..<4
private let secondWord = 5..<9
/// WCAG AA for normal text.
private let minimumMatchContrast = 4.5
/// Color difference below a just noticeable one (2.3), and between colors apart at a glance.
private let sameColorDifference = 2.0
private let distinctColorDifference = 7.0

@MainActor
private struct MatchSnapshot {
    let view: VirtualTextView
    private let appearance: NSAppearance
    private let image: NSBitmapImageRep

    init(_ view: VirtualTextView, _ name: NSAppearance.Name) throws {
        self.view = view
        appearance = try #require(NSAppearance(named: name))
        view.appearance = appearance
        // Drawn into sRGB, so that reading it back converts nothing.
        image = try #require(
            view.bitmapImageRepForCachingDisplay(in: view.bounds)?.retagging(with: .sRGB))
        view.cacheDisplay(in: view.bounds, to: image)
    }

    func color(_ color: NSColor) throws -> EditorRGBColor {
        var resolved: EditorRGBColor?
        appearance.performAsCurrentDrawingAppearance {
            resolved = EditorAppearance.rgbColor(from: color)
        }
        return try #require(resolved)
    }

    /// The pixels of the first row over `units`, short of `inset` points on each side,
    /// where a neighbor's antialiasing lands.
    func pixels(units: Range<Int>, inset: Double = 1) throws -> [EditorRGBColor] {
        let scale = Double(image.pixelsWide) / view.bounds.width
        let left = view.textRect.minX + view.inset.left
        let cell = ("X" as NSString).size(withAttributes: [.font: view.font]).width
        let columns =
            Int(
                (left + Double(units.lowerBound) * cell + inset) * scale)..<Int(
                (left + Double(units.upperBound) * cell - inset) * scale)
        let lines =
            Int(view.inset.top * scale)..<Int((view.inset.top + view.rowHeight) * scale)
        return lines.flatMap { y in columns.map { x in pixel(x: x, y: y) } }
    }

    private func pixel(x: Int, y: Int) -> EditorRGBColor {
        // Not `colorAt`, which reports the bitmap's values as generic RGB.
        var channels = [Int](repeating: 0, count: 5)
        image.getPixel(&channels, atX: x, y: y)
        return EditorRGBColor(
            red: Double(channels[0]) / 255, green: Double(channels[1]) / 255,
            blue: Double(channels[2]) / 255)
    }

    /// The commonest color, which is what the glyphs stand on.
    func fill(units: Range<Int>) throws -> EditorRGBColor {
        let counts = try pixels(units: units).reduce(into: [:]) { $0[$1, default: 0] += 1 }
        return try #require(counts.max { $0.value < $1.value }?.key)
    }

    func strongestContrast(units: Range<Int>) throws -> Double {
        let fill = try fill(units: units)
        return try pixels(units: units).map { $0.contrastRatio(with: fill) }.max() ?? 0
    }
}

@MainActor
private func view(
    theme: AppTheme, spans: [VirtualTextSpan] = []
) async -> (
    VirtualTextView, InMemoryVirtualText
) {
    let content = InMemoryVirtualText(rowCount: 1)
    content.text = { _ in row }
    content.spans = spans
    let view = VirtualTextView(shapingQueue: shapingQueue)
    view.colors = EditorColors(theme: theme, overrides: EditorColorOverrides())
    view.content = content
    view.setFrameSize(size)
    await settle(content, shaping: shapingQueue)
    return (view, content)
}

/// Matched text is drawn on the plain find highlight in its own text color, whatever its
/// syntax color, so it reads in every theme and stays apart from the selection (#451).
@Test(arguments: AppTheme.allCases, [NSAppearance.Name.aqua, .darkAqua])
@MainActor func matchedTextReadsOnTheFindHighlight(
    theme: AppTheme, appearance: NSAppearance.Name
) async throws {
    let comment = VirtualTextSpan(units: secondWord, role: .syntax(.comment))
    let (view, content) = await view(theme: theme, spans: [comment])
    content.highlight([firstWord, secondWord])
    await settle(content, shaping: shapingQueue)

    let snapshot = try MatchSnapshot(view, appearance)

    let highlight = try snapshot.color(view.colors.findHighlight)
    for units in [firstWord, secondWord] {
        let fill = try snapshot.fill(units: units)
        #expect(colorDifference(fill, highlight) < sameColorDifference)
        let ratio = try snapshot.strongestContrast(units: units)
        #expect(ratio >= minimumMatchContrast, "\(units): \(ratio)")
    }
    for selection in [view.colors.selection, view.colors.unfocusedSelection] {
        let difference = colorDifference(highlight, try snapshot.color(selection))
        #expect(difference >= distinctColorDifference, "\(difference)")
    }
}

/// The selection covers the highlight, so its text keeps the normal color.
@Test(arguments: AppTheme.allCases, [NSAppearance.Name.aqua, .darkAqua])
@MainActor func aSelectedMatchReadsOnTheSelection(
    theme: AppTheme, appearance: NSAppearance.Name
) async throws {
    let (view, content) = await view(theme: theme)
    content.highlight([firstWord])
    await settle(content, shaping: shapingQueue)
    view.select(UInt64(firstWord.lowerBound)..<UInt64(firstWord.upperBound))
    await settle(content, shaping: shapingQueue)

    let snapshot = try MatchSnapshot(view, appearance)

    let selection = try snapshot.color(view.colors.unfocusedSelection)
    let fill = try snapshot.fill(units: firstWord)
    #expect(colorDifference(fill, selection) < sameColorDifference)
    let ratio = try snapshot.strongestContrast(units: firstWord)
    #expect(ratio >= minimumMatchContrast, "\(ratio)")
}

/// Antialiased edges under the selection's would otherwise tint its rim.
@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
@MainActor func aSelectedMatchShowsNoHighlightAroundTheSelection(
    _ appearance: NSAppearance.Name
) async throws {
    let (view, content) = await view(theme: .system)
    view.select(0..<4)
    await settle(content, shaping: shapingQueue)
    let alone = try MatchSnapshot(view, appearance).pixels(units: 0..<row.count, inset: 0)

    content.highlight([firstWord])
    await settle(content, shaping: shapingQueue)

    #expect(try MatchSnapshot(view, appearance).pixels(units: 0..<row.count, inset: 0) == alone)
}

/// A selection over part of a match splits its colors at the selection's edge.
@Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
@MainActor func aHalfSelectedMatchReadsOnBothSides(_ appearance: NSAppearance.Name) async throws {
    let (view, content) = await view(theme: .paper)
    content.highlight([firstWord])
    await settle(content, shaping: shapingQueue)
    view.select(0..<2)
    await settle(content, shaping: shapingQueue)

    let snapshot = try MatchSnapshot(view, appearance)

    for (units, expected) in [
        (0..<2, view.colors.unfocusedSelection), (2..<4, view.colors.findHighlight),
    ] {
        let difference = colorDifference(
            try snapshot.fill(units: units), try snapshot.color(expected))
        #expect(difference < sameColorDifference, "\(units): \(difference)")
        let ratio = try snapshot.strongestContrast(units: units)
        #expect(ratio >= minimumMatchContrast, "\(units): \(ratio)")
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
