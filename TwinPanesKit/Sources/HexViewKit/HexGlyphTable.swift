import AppKit
import CoreText

/// Pre-shaped glyphs for a monospaced font (docs/spec/editors.md#hex-mode), built once per font change
/// so `HexView.draw(_:)` renders rows directly with `CTFontDrawGlyphs` and never shapes
/// strings or allocates attribute dictionaries per frame.
struct HexGlyphTable {
    enum ScalarGlyph {
        case glyph(CGGlyph)
        case line(CTLine)
    }

    private static let maxCachedFallbackScalars = 2048

    let ctFont: CTFont
    let advance: Double
    let baselineOffset: Double
    let hexDigits: [CGGlyph]
    let decimalDigits: [CGGlyph]
    let ascii: [CGGlyph]
    let latin1: [CGGlyph]
    let ebcdicCP037: [CGGlyph]
    let dot: CGGlyph
    let replacement: ScalarGlyph
    let placeholder: CGGlyph
    let space: CGGlyph
    private var scalarCache: [Unicode.Scalar: ScalarGlyph] = [:]

    init(font: NSFont) {
        let ctFont = font as CTFont
        self.ctFont = ctFont
        let dot = Self.glyph(for: 0x002E, in: ctFont)
        self.dot = dot
        let replacementGlyph = Self.glyph(for: 0xFFFD, in: ctFont)
        self.replacement =
            replacementGlyph != 0
            ? .glyph(replacementGlyph)
            : .line(Self.makeFallbackLine(for: "\u{FFFD}", font: ctFont))
        let middleDot = Self.glyph(for: 0x00B7, in: ctFont)
        self.placeholder = middleDot != 0 ? middleDot : dot
        self.space = Self.glyph(for: 0x0020, in: ctFont)

        var zero = Self.glyph(for: 0x0030, in: ctFont)
        var size = CGSize.zero
        CTFontGetAdvancesForGlyphs(ctFont, .horizontal, &zero, &size, 1)
        self.advance =
            size.width > 0
            ? Double(size.width)
            : Double(("0" as NSString).size(withAttributes: [.font: font]).width)
        self.baselineOffset = 1.5 + Double(font.ascender)

        self.hexDigits = "0123456789ABCDEF".utf16.map { Self.glyph(for: $0, in: ctFont) }
        self.decimalDigits = Array(self.hexDigits.prefix(10))

        var ascii = [CGGlyph](repeating: dot, count: 256)
        var latin1 = [CGGlyph](repeating: dot, count: 256)
        for byte in 0x20...0x7E {
            let g = Self.glyph(for: UniChar(byte), in: ctFont)
            if g != 0 {
                ascii[byte] = g
                latin1[byte] = g
            }
        }
        for byte in 0xA0...0xFF {
            let g = Self.glyph(for: UniChar(byte), in: ctFont)
            if g != 0 { latin1[byte] = g }
        }
        var ebcdic = [CGGlyph](repeating: dot, count: 256)
        for byte in 0..<256 {
            let scalar = HexEBCDICCP037.scalar(for: UInt8(byte))
            ebcdic[byte] = latin1[Int(scalar.value)]
        }
        self.ascii = ascii
        self.latin1 = latin1
        self.ebcdicCP037 = ebcdic
    }

    func textGlyph(for byte: UInt8, encoding: HexViewOptions.TextEncoding) -> CGGlyph {
        switch encoding {
        case .ascii: return ascii[Int(byte)]
        case .latin1: return latin1[Int(byte)]
        case .ebcdicCP037: return ebcdicCP037[Int(byte)]
        case .utf8, .utf16LittleEndian, .utf16BigEndian: return dot
        }
    }

    /// Resolves a printable Unicode scalar to a fast-path glyph in `ctFont` or a cached
    /// fallback `CTLine` (using Core Text font cascade and the active context fill color).
    mutating func glyph(for scalar: Unicode.Scalar) -> ScalarGlyph {
        if scalar.value <= 0xFF {
            let fast = latin1[Int(scalar.value)]
            if fast != dot || scalar.value == 0x2E { return .glyph(fast) }
        }
        if let cached = scalarCache[scalar] { return cached }
        if scalarCache.count >= Self.maxCachedFallbackScalars { scalarCache.removeAll() }
        let resolved: ScalarGlyph
        if scalar.value <= 0xFFFF {
            let g = Self.glyph(for: UniChar(scalar.value), in: ctFont)
            if g != 0 {
                resolved = .glyph(g)
            } else {
                resolved = .line(Self.makeFallbackLine(for: scalar, font: ctFont))
            }
        } else {
            resolved = .line(Self.makeFallbackLine(for: scalar, font: ctFont))
        }
        scalarCache[scalar] = resolved
        return resolved
    }

    func glyph(for asciiScalar: UInt8) -> CGGlyph {
        asciiScalar == 0x20 ? space : ascii[Int(asciiScalar)]
    }

    private static func glyph(for codeUnit: UniChar, in font: CTFont) -> CGGlyph {
        var unit = codeUnit
        var glyph: CGGlyph = 0
        CTFontGetGlyphsForCharacters(font, &unit, &glyph, 1)
        return glyph
    }

    private static func makeFallbackLine(for scalar: Unicode.Scalar, font: CTFont) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let attrString = NSAttributedString(string: String(scalar), attributes: attributes)
        return CTLineCreateWithAttributedString(attrString)
    }
}
