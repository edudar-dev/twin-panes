import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import TextEditKit

struct MarkdownImageLoaderTests {
    @Test func relativeLinksAndLocalImagesRewriteInMarkdownHTML() {
        let source = """
            ![Local](images/photo%201.png "Cap")
            ![Vector](diagram.svg)
            ![EncodedSVG](diagram%231.svg)
            ![HashOnly](#ok.png)
            ![QueryOnly](?ok.png)
            ![Abs](/etc/passwd)
            [Sibling](../AGENTS.md)
            [AbsLink](/etc/hosts)
            [EncodedAbsLink](%2Fetc%2Fhosts)
            """
        let result = MarkdownHTML.render(source)
        #expect(result.hasRelativeImages)
        #expect(result.bodyHTML.contains("src=\"tp-md://doc?path=images/photo%201.png\""))
        #expect(result.bodyHTML.contains("data-tp-md-local=\"1\""))
        #expect(result.bodyHTML.contains("Vector (SVG not supported)"))
        #expect(result.bodyHTML.contains("EncodedSVG (SVG not supported)"))
        #expect(result.bodyHTML.contains("HashOnly (missing image path)"))
        #expect(result.bodyHTML.contains("QueryOnly (missing image path)"))
        #expect(result.bodyHTML.contains("Abs (outside document folder)"))
        #expect(result.bodyHTML.contains("href=\"tp-md://link?to=../AGENTS.md\""))
        #expect(result.bodyHTML.contains("<a class=\"tp-md-disabled-link\">AbsLink</a>"))
        #expect(result.bodyHTML.contains("<a class=\"tp-md-disabled-link\">EncodedAbsLink</a>"))
    }

    @Test func localImagesEnforceParentConfinementGrantsFormatAndCaps() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkdownImageLoaderTests-\(UUID().uuidString)")
        let docs = root.appendingPathComponent("docs", isDirectory: true)
        let sub = docs.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let validPNG = sub.appendingPathComponent("ok.png")
        let outsidePNG = root.appendingPathComponent("secret.png")
        let escapingLink = docs.appendingPathComponent("escape.png")
        let svgFile = docs.appendingPathComponent("icon.svg")
        let corruptPNG = docs.appendingPathComponent("corrupt.png")
        let hugeFile = docs.appendingPathComponent("huge.png")

        try writePNG(width: 8, height: 8, to: validPNG)
        try writePNG(width: 8, height: 8, to: outsidePNG)
        try FileManager.default.createSymbolicLink(at: escapingLink, withDestinationURL: outsidePNG)
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>".utf8).write(to: svgFile)
        try Data("not-an-image".utf8).write(to: corruptPNG)
        try Data(count: MarkdownImageLoader.maxImageBytes + 1).write(to: hugeFile)

        let deniedLoader = MarkdownImageLoader(parentFolder: docs) { _ in (false, nil) }
        #expect(deniedLoader.loadImage(relativePath: "images/ok.png") == .failure(.missingGrant))

        let loader = MarkdownImageLoader(parentFolder: docs) { _ in (true, nil) }
        let ok = try loader.loadImage(relativePath: "images/ok.png").get()
        #expect(ok.mimeType == "image/png" && ok.pixelCount == 64)
        #expect(loader.loadImage(relativePath: "../secret.png") == .failure(.outsideDocumentFolder))
        #expect(loader.loadImage(relativePath: "escape.png") == .failure(.outsideDocumentFolder))
        #expect(loader.loadImage(relativePath: "missing.png") == .failure(.missingFile))
        #expect(loader.loadImage(relativePath: "icon.svg") == .failure(.unsupportedFormat))
        #expect(loader.loadImage(relativePath: "corrupt.png") == .failure(.unsupportedFormat))
        #expect(
            loader.loadImage(relativePath: "huge.png") == .failure(.exceedsFileSizeLimit))
    }

    @Test(arguments: ["a%23b.png", "a%3Fb.png", "%20spaced.png%20"])
    func encodedCharactersStayPartOfTheImageFileName(target: String) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkdownImageNameTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fileName = try #require(target.removingPercentEncoding)
        try writePNG(width: 8, height: 8, to: folder.appendingPathComponent(fileName))

        guard case .local(let path) = MarkdownResourcePolicy.classifyImage(target) else {
            Issue.record("expected a local image target")
            return
        }
        let url = try #require(MarkdownResourcePolicy.localImageURL(for: path))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let requested = try #require(components.queryItems?.first { $0.name == "path" }?.value)
        let loader = MarkdownImageLoader(parentFolder: folder) { _ in (true, nil) }

        #expect(try loader.loadImage(relativePath: requested).get().pixelCount == 64)
    }

    @Test func undecodableLargeHeaderImageDoesNotLeakAggregatePixelBudget() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkdownImageUndecodableTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let validURL = root.appendingPathComponent("valid-huge.png")
        let brokenURL = root.appendingPathComponent("broken-huge.png")
        try writePNG(width: 6000, height: 6000, to: validURL)
        try writePNG(width: 6001, height: 6000, to: brokenURL)

        let loader = MarkdownImageLoader(
            parentFolder: root,
            grantAccess: { _ in (true, nil) },
            decodeCheck: { source in
                let props =
                    CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
                let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
                return width != 6001 && CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
            }
        )
        // First fail on a new path so no budget is reserved, then load 36 MP validly.
        #expect(loader.loadImage(relativePath: "broken-huge.png") == .failure(.undecodable))
        #expect(loader.loadImage(relativePath: "broken-huge.png") == .failure(.undecodable))
        let loaded = try loader.loadImage(relativePath: "valid-huge.png").get()
        #expect(loaded.pixelCount == 36_000_000)
        // Overwriting valid-huge.png with an undecodable 36 MP file must preserve its prior budget.
        try Data(contentsOf: brokenURL).write(to: validURL)
        #expect(loader.loadImage(relativePath: "valid-huge.png") == .failure(.undecodable))
        try writePNG(width: 6000, height: 6000, to: brokenURL)
        #expect(loader.loadImage(relativePath: "broken-huge.png") == .failure(.exceedsPixelLimit))
    }

    @Test func aggregatePixelCapRejectsAboveSixtyFourMegapixels() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkdownImageCapTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let img1 = root.appendingPathComponent("one.png")
        let img2 = root.appendingPathComponent("two.png")
        // Two 6000x6000 images (36 MP each -> 72 MP total > 64 MP). Solid-color PNGs compress small.
        try writePNG(width: 6000, height: 6000, to: img1)
        try writePNG(width: 6000, height: 6000, to: img2)

        let loader = MarkdownImageLoader(parentFolder: root) { _ in (true, nil) }
        let first = try loader.loadImage(relativePath: "one.png").get()
        #expect(first.pixelCount == 36_000_000)
        #expect(loader.loadImage(relativePath: "two.png") == .failure(.exceedsPixelLimit))
        loader.resetBudget()
        #expect((try? loader.loadImage(relativePath: "two.png").get()) != nil)
    }

    private func writePNG(width: Int, height: Int, to url: URL) throws {
        let bytesPerRow = width
        var pixels = [UInt8](repeating: 200, count: height * bytesPerRow)
        guard
            let context = CGContext(
                data: &pixels, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue),
            let image = context.makeImage(),
            let dest = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    }
}
