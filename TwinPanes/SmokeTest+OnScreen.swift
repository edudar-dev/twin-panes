#if DEBUG
    import AppKit

    /// What the window server holds for a window. Every `NSView` capture redraws the view first,
    /// so it shows colors that never reached the screen (#201).
    extension SmokeTest {
        /// Whether `rect` of `view` shows colored text on screen, without asking it to draw
        /// again. Nil when the window can't be captured.
        func showsColorOnScreen(_ view: NSView, in rect: NSRect) -> Bool? {
            // Obsoleted in the SDK, but still the one way to read an app's own window
            // without Screen Recording access. Debug only, so it never ships.
            typealias Capture =
                @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            let includingWindow: UInt32 = 1 << 3
            let ignoringFramingAtNominalResolution: UInt32 = 1 << 0 | 1 << 4
            guard let window = view.window,
                let symbol = dlsym(
                    UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
                let image = unsafeBitCast(symbol, to: Capture.self)(
                    .null, includingWindow, UInt32(window.windowNumber),
                    ignoringFramingAtNominalResolution)?.takeRetainedValue()
            else { return nil }
            let shown = view.convert(rect, to: nil)
            let topLeftOrigin = CGRect(
                x: shown.minX, y: window.frame.height - shown.maxY,
                width: shown.width, height: shown.height)
            return image.cropping(to: topLeftOrigin).map { Self.isColored($0) }
        }

        /// Plain text and its background are grays; syntax colors are not.
        private static func isColored(_ image: CGImage) -> Bool {
            let syntaxSaturation: CGFloat = 0.15
            let coloredPixelsOfText = 50
            let bitmap = NSBitmapImageRep(cgImage: image)
            var colored = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide
                where (bitmap.colorAt(x: x, y: y)?.saturationComponent ?? 0) > syntaxSaturation {
                    colored += 1
                    if colored >= coloredPixelsOfText { return true }
                }
            }
            return false
        }
    }
#endif
