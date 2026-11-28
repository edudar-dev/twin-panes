import AppKit

extension SmokeTest {
    func structuredPaletteCheck(
        _ check: (Bool, String) -> Void, textView: NSTextView?, in window: NSWindow
    ) {
        let savedAppearance = window.appearance
        defer { window.appearance = savedAppearance }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            window.appearance = NSAppearance(named: name)
            window.layoutIfNeeded()
            guard let textView, let storage = textView.textStorage else {
                check(false, "Pretty palette has a loaded text view")
                return
            }
            textView.effectiveAppearance.performAsCurrentDrawingAppearance {
                for token in ["\"name\"", "\"twin\"", "true", "12345678901234567890"] {
                    let range = (storage.string as NSString).range(of: token)
                    guard range.location != NSNotFound,
                        let color = storage.attribute(
                            .foregroundColor, at: range.location, effectiveRange: nil) as? NSColor,
                        let rgb = color.usingColorSpace(.sRGB)
                    else {
                        check(false, "Pretty palette has a color for \(token)")
                        continue
                    }
                    check(
                        rgb.saturationComponent <= 0.5 && rgb.alphaComponent == 1,
                        "Pretty uses muted opaque \(token) color in \(name.rawValue)")
                }
            }
        }
    }
}
