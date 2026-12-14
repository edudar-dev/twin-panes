import AppKit
import TwinPanesCore
import WorkspaceKit

extension SmokeTest {
    func structuredPaletteCheck(_ check: (Bool, String) -> Void, in window: NSWindow) {
        let savedAppearance = window.appearance
        defer { window.appearance = savedAppearance }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: name)
            window.layoutIfNeeded()
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                for kind in [SyntaxTokenKind.key, .string, .keyword, .number] {
                    guard let rgb = StructuredSyntaxPalette.color(for: kind).usingColorSpace(.sRGB)
                    else {
                        check(false, "Pretty palette resolves a color for \(kind)")
                        continue
                    }
                    check(
                        rgb.saturationComponent <= 0.5 && rgb.alphaComponent == 1,
                        "Pretty uses a muted opaque \(kind) color in \(name.rawValue)")
                }
            }
        }
    }
}
