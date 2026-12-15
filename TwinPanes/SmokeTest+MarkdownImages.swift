import AppKit
import EditorKit
import ImageIO
import TextEditKit
import UniformTypeIdentifiers
import WorkspaceKit

/// What the source fixture's images are, by alt text, and what the preview does with each.
private enum MarkdownImageFixture {
    static let loaded = "ok"
    /// Linked as `a%23b.png`: the decoded `#` is part of the file name (#191).
    static let encodedAlt = "hash"
    static let encodedFileName = "a#b.png"
    /// Each blocked image renders one placeholder that starts with its alt text.
    static let placeholders = [
        "remote", "data", "vec", "missing", "escape", "symlink", "overBytes", "overPixels",
    ]
    static let tinyEdge = 16
    /// 8500 x 8000 is 68 MP, over `MarkdownImageLoader.maxAggregatePixels` (64 MP) on its own.
    static let overPixelsWidth = 8500
    static let overPixelsHeight = 8000
}

extension SmokeTest {
    /// Writes the files the source fixture links to. False, after reporting, when one failed.
    func prepareMarkdownAssetFixtures(
        _ check: (Bool, String) -> Void, tab: MarkdownSmokeTab
    )
        -> Bool
    {
        let (workDir, sub) = (tab.workDir, tab.sub)
        let edge = MarkdownImageFixture.tinyEdge
        guard let tiny = makeTinyPNG(width: edge, height: edge) else {
            check(false, "encode the tiny PNG fixture")
            return false
        }
        // The padding follows the PNG's end chunk, so the file still decodes while it is over
        // the size cap: only the cap can turn it into a placeholder.
        let padded = tiny + Data(count: MarkdownImageLoader.maxImageBytes)
        guard
            let hugePNG = makeOneBitPNG(
                width: MarkdownImageFixture.overPixelsWidth,
                height: MarkdownImageFixture.overPixelsHeight)
        else {
            check(false, "encode the over-pixel-cap PNG fixture")
            return false
        }
        check(
            Self.decodes(padded) && padded.count > MarkdownImageLoader.maxImageBytes,
            "the over-size image decodes on its own, so only the size cap blocks it")
        check(
            Int64(MarkdownImageFixture.overPixelsWidth * MarkdownImageFixture.overPixelsHeight)
                > MarkdownImageLoader.maxAggregatePixels,
            "the over-pixel image is over the aggregate pixel cap on its own")
        do {
            try Data("# Sibling\n".utf8).write(to: sub.appendingPathComponent("sibling.md"))
            try tiny.write(to: sub.appendingPathComponent("\(MarkdownImageFixture.loaded).png"))
            try tiny.write(
                to: sub.appendingPathComponent(MarkdownImageFixture.encodedFileName))
            try tiny.write(to: workDir.appendingPathComponent("outside.png"))
            try FileManager.default.createSymbolicLink(
                at: sub.appendingPathComponent("symlink.png"),
                withDestinationURL: workDir.appendingPathComponent("outside.png"))
            try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>".utf8)
                .write(to: sub.appendingPathComponent("vec.svg"))
            try padded.write(to: sub.appendingPathComponent("overBytes.png"))
            try hugePNG.write(to: sub.appendingPathComponent("overPixels.png"))
        } catch {
            check(false, "prepare Markdown asset fixtures: \(error.localizedDescription)")
            return false
        }
        return true
    }

    func verifyImagesAndGrants(
        _ check: (Bool, String) -> Void, tab: MarkdownSmokeTab, preview: MarkdownPreviewView
    ) async {
        let item = tab.item
        let loadedScript = """
            const imgs = Array.from(document.querySelectorAll('img'));
            if (!imgs.every(i => i.complete)) return -1;
            return imgs.filter(i => i.naturalWidth > 0).length;
            """
        let loadedBefore = await preview.evaluatePreviewScript(loadedScript) as? Int ?? -1
        check(loadedBefore <= 0, "no image loads before the folder is granted (\(loadedBefore))")

        check(app.grantMarkdownFolderAccess(tab.sub, for: item), "grant parent folder access")
        await item.finishMarkdownPreviewUpdates()
        await preview.waitForPageLoad()
        let placeholderScript =
            "return Array.from(document.querySelectorAll('.tp-md-img-placeholder'))"
            + ".map(p => p.textContent)"
        var placeholders: [String] = []
        var loaded = -1
        let settled = await waitUntil {
            loaded = await preview.evaluatePreviewScript(loadedScript) as? Int ?? -1
            placeholders = await preview.evaluatePreviewScript(placeholderScript) as? [String] ?? []
            return loaded == 2 && placeholders.count == MarkdownImageFixture.placeholders.count
        }
        check(
            settled && !preview.isGrantBannerVisible,
            "granting the parent folder hides the banner and settles every image "
                + "(loaded=\(loaded), placeholders=\(placeholders.count))")
        let okWidth =
            await preview.evaluatePreviewScript(
                "return document.querySelector('img[alt=\"\(MarkdownImageFixture.loaded)\"]')"
                    + "?.naturalWidth ?? 0") as? Int ?? 0
        check(
            okWidth == MarkdownImageFixture.tinyEdge,
            "the confined local raster loads at its own size (\(okWidth))")
        let encodedWidth =
            await preview.evaluatePreviewScript(
                "return document.querySelector('img[alt=\"\(MarkdownImageFixture.encodedAlt)\"]')"
                    + "?.naturalWidth ?? 0") as? Int ?? 0
        check(
            encodedWidth == MarkdownImageFixture.tinyEdge,
            "an image named with an encoded # loads (\(encodedWidth))")
        for alt in MarkdownImageFixture.placeholders {
            let matches = placeholders.filter { $0.hasPrefix("\(alt) (") }
            check(matches.count == 1, "the \(alt) image renders one placeholder: \(matches)")
        }

        await verifyLinkRouting(check, tab: tab, preview: preview)
    }

    private static func decodes(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) == 1
            && CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
    }

    private func makeTinyPNG(width: Int, height: Int) -> Data? {
        guard
            let ctx = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.setFillColor(CGColor(red: 0.16, green: 0.56, blue: 0.88, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard
            let cg = ctx.makeImage(),
            let data = CFDataCreateMutable(nil, 0),
            let dest = CGImageDestinationCreateWithData(
                data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, cg, nil)
        return CGImageDestinationFinalize(dest) ? (data as Data) : nil
    }

    private func makeOneBitPNG(width: Int, height: Int) -> Data? {
        let bytesPerRow = (width + 7) / 8
        let pixels = Data(count: bytesPerRow * height)
        guard let provider = CGDataProvider(data: pixels as CFData),
            let cg = CGImage(
                width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1,
                bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent),
            let data = CFDataCreateMutable(nil, 0),
            let dest = CGImageDestinationCreateWithData(
                data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, cg, nil)
        return CGImageDestinationFinalize(dest) ? (data as Data) : nil
    }
}
