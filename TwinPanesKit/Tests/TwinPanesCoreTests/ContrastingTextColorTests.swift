import Testing
import TwinPanesCore

@Suite("Contrasting text color")
struct ContrastingTextColorTests {
    private static let black = EditorRGBColor(hex: 0x000000)
    private static let white = EditorRGBColor(hex: 0xFFFFFF)

    /// Every gray, and a grid over the color cube.
    private static let backgrounds: [EditorRGBColor] = {
        let grays = (UInt32(0)...0xFF).map { EditorRGBColor(hex: $0 * 0x01_0101) }
        let steps: [UInt32] = [0x00, 0x33, 0x66, 0x99, 0xCC, 0xFF]
        let cube = steps.flatMap { red in
            steps.flatMap { green in
                steps.map { blue in EditorRGBColor(hex: red << 16 | green << 8 | blue) }
            }
        }
        return grays + cube
    }()

    @Test("Picks whichever of black and white contrasts more")
    func picksHigherContrast() {
        for background in Self.backgrounds {
            let chosen = background.contrastingTextColor
            #expect(chosen == Self.black || chosen == Self.white, "\(background.hexString)")
            let best = max(
                background.contrastRatio(with: Self.black),
                background.contrastRatio(with: Self.white))
            #expect(background.contrastRatio(with: chosen) == best, "\(background.hexString)")
        }
    }

    @Test("Switches from white to black between neighboring grays")
    func crossover() {
        #expect(EditorRGBColor(hex: 0x757575).contrastingTextColor == Self.white)
        #expect(EditorRGBColor(hex: 0x767676).contrastingTextColor == Self.black)
    }
}
