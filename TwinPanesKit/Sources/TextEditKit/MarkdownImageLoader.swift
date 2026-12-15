import Foundation
import ImageIO
import Synchronization
import TwinPanesCore
import UniformTypeIdentifiers
import WebKit

/// Validates and serves local raster images for `tp-md:` requests off `@MainActor` (D78).
/// Enforces parent-folder canonical confinement, `FolderGrants` scope reuse, `ImageIO`
/// raster-only validation, 8 MiB per-image size limit, and 64 MP aggregate pixel budget.
public final class MarkdownImageLoader: Sendable {
    public static let maxImageBytes = 8 * 1024 * 1024
    public static let maxAggregatePixels: Int64 = 64_000_000

    public enum Failure: Error, Equatable, Sendable {
        case invalidPath
        case outsideDocumentFolder
        case missingGrant
        case missingFile
        case exceedsFileSizeLimit
        case unsupportedFormat
        case undecodable
        case exceedsPixelLimit

        public var reason: String {
            switch self {
            case .invalidPath: "invalid image path"
            case .outsideDocumentFolder: "outside document folder"
            case .missingGrant: "folder access needed"
            case .missingFile: "file not found"
            case .exceedsFileSizeLimit: "exceeds 8 MiB limit"
            case .unsupportedFormat: "unsupported image format"
            case .undecodable: "undecodable image"
            case .exceedsPixelLimit: "exceeds 64 MP preview limit"
            }
        }
    }

    public struct LoadedImage: Equatable, Sendable {
        public let data: Data
        public let mimeType: String
        public let pixelCount: Int64
    }

    private struct PixelBudget {
        struct Entry {
            let pixels: Int64
            let reservationID: UInt64
        }

        struct Reservation {
            let allowed: Bool
            let generation: UInt64
            let id: UInt64
            let previous: Entry?
        }

        var generation: UInt64 = 0
        var nextReservationID: UInt64 = 0
        var entriesByPath: [String: Entry] = [:]
    }

    private let parentFolder: URL
    private let grantAccess: @Sendable (URL) -> (allowed: Bool, scope: SecurityScope?)
    private let decodeCheck: @Sendable (CGImageSource) -> Bool
    private let pixelBudget = Mutex(PixelBudget())

    /// Creates a loader confined strictly to `parentFolder`. `grantAccess` checks or starts
    /// a `SecurityScope` covering `parentFolder`; defaults to denying access without a grant.
    public convenience init(
        parentFolder: URL,
        grantAccess: @escaping @Sendable (URL) -> (allowed: Bool, scope: SecurityScope?) = { _ in
            (false, nil)
        }
    ) {
        self.init(
            parentFolder: parentFolder,
            grantAccess: grantAccess,
            decodeCheck: { CGImageSourceCreateImageAtIndex($0, 0, nil) != nil }
        )
    }

    init(
        parentFolder: URL,
        grantAccess: @escaping @Sendable (URL) -> (allowed: Bool, scope: SecurityScope?),
        decodeCheck: @escaping @Sendable (CGImageSource) -> Bool
    ) {
        self.parentFolder = parentFolder
        self.grantAccess = grantAccess
        self.decodeCheck = decodeCheck
    }

    public func resetBudget() {
        pixelBudget.withLock { budget in
            budget.generation &+= 1
            budget.entriesByPath.removeAll()
        }
    }

    /// Resolves, authorizes, and decodes a relative image path off `@MainActor`.
    public nonisolated func loadImage(relativePath: String) -> Result<LoadedImage, Failure> {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean =
            trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first
            .flatMap {
                $0.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first
            }
            .map(String.init) ?? trimmed
        guard !clean.isEmpty, !clean.hasPrefix("/") else { return .failure(.invalidPath) }

        let (allowed, scope) = grantAccess(parentFolder)
        guard allowed else { return .failure(.missingGrant) }
        return withExtendedLifetime(scope) {
            loadConfinedImage(cleanRelativePath: clean)
        }
    }

    private nonisolated func loadConfinedImage(
        cleanRelativePath: String
    ) -> Result<LoadedImage, Failure> {
        let canonicalParent = parentFolder.resolvingSymlinksInPath().standardizedFileURL
        let rawTarget = canonicalParent.appendingPathComponent(cleanRelativePath)
        let canonicalTarget = rawTarget.resolvingSymlinksInPath().standardizedFileURL
        guard isStrictlyInside(canonicalTarget, parent: canonicalParent) else {
            return .failure(.outsideDocumentFolder)
        }
        let path = canonicalTarget.path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue
        else { return .failure(.missingFile) }

        guard
            let values = try? canonicalTarget.resourceValues(forKeys: [
                .isRegularFileKey, .fileSizeKey,
            ]),
            values.isRegularFile == true
        else { return .failure(.missingFile) }
        if let size = values.fileSize, size > Self.maxImageBytes {
            return .failure(.exceedsFileSizeLimit)
        }
        guard let handle = try? FileHandle(forReadingFrom: canonicalTarget) else {
            return .failure(.missingFile)
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Self.maxImageBytes + 1) else {
            return .failure(.missingFile)
        }
        guard data.count <= Self.maxImageBytes else { return .failure(.exceedsFileSizeLimit) }
        return validateRasterImage(data, canonicalPath: path)
    }

    private nonisolated func isStrictlyInside(_ target: URL, parent: URL) -> Bool {
        let parentParts = parent.pathComponents
        let targetParts = target.pathComponents
        guard targetParts.count > parentParts.count else { return false }
        return Array(targetParts.prefix(parentParts.count)) == parentParts
    }

    private nonisolated func validateRasterImage(
        _ data: Data, canonicalPath: String
    ) -> Result<LoadedImage, Failure> {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let utiString = CGImageSourceGetType(source) as String?,
            let utType = UTType(utiString),
            utType.conforms(to: .image),
            !utType.conforms(to: .svg),
            let mimeType = utType.preferredMIMEType,
            CGImageSourceGetCount(source) > 0,
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.int64Value,
            let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.int64Value,
            width > 0, height > 0
        else {
            return .failure(.unsupportedFormat)
        }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow else { return .failure(.exceedsPixelLimit) }

        let reservation = pixelBudget.withLock { budget in
            let otherPixels = budget.entriesByPath.reduce(Int64(0)) {
                $1.key == canonicalPath ? $0 : $0 + $1.value.pixels
            }
            guard otherPixels <= Self.maxAggregatePixels - pixels else {
                return PixelBudget.Reservation(
                    allowed: false, generation: budget.generation, id: 0, previous: nil)
            }
            budget.nextReservationID &+= 1
            let id = budget.nextReservationID
            let previous = budget.entriesByPath[canonicalPath]
            budget.entriesByPath[canonicalPath] = PixelBudget.Entry(
                pixels: pixels, reservationID: id)
            return PixelBudget.Reservation(
                allowed: true, generation: budget.generation, id: id, previous: previous)
        }
        guard reservation.allowed else { return .failure(.exceedsPixelLimit) }
        guard decodeCheck(source) else {
            pixelBudget.withLock { budget in
                guard budget.generation == reservation.generation,
                    budget.entriesByPath[canonicalPath]?.reservationID == reservation.id
                else { return }
                if let previous = reservation.previous {
                    budget.entriesByPath[canonicalPath] = previous
                } else {
                    budget.entriesByPath.removeValue(forKey: canonicalPath)
                }
            }
            return .failure(.undecodable)
        }
        return .success(LoadedImage(data: data, mimeType: mimeType, pixelCount: pixels))
    }
}

/// `WKURLSchemeHandler` for `tp-md:` stylesheet and local image requests.
@MainActor
final class MarkdownSchemeHandler: NSObject, WKURLSchemeHandler {
    private let loaderQueue = DispatchQueue(
        label: "TwinPanes.MarkdownImages", qos: .userInitiated)
    private var activeTasks: [ObjectIdentifier: (token: UInt64, task: any WKURLSchemeTask)] = [:]
    private var nextTaskToken: UInt64 = 0
    private var loader: MarkdownImageLoader
    private let onImageFailure: @MainActor @Sendable (String, String) -> Void

    init(
        loader: MarkdownImageLoader,
        onImageFailure: @escaping @MainActor @Sendable (String, String) -> Void
    ) {
        self.loader = loader
        self.onImageFailure = onImageFailure
    }

    func updateLoader(_ loader: MarkdownImageLoader) {
        self.loader = loader
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        if url.host == "style" {
            serveStylesheet(url: url, task: urlSchemeTask)
            return
        }
        guard url.host == "doc",
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let relativePath = components.queryItems?.first(where: { $0.name == "path" })?.value
        else {
            urlSchemeTask.didFailWithError(URLError(.unsupportedURL))
            return
        }
        let taskID = ObjectIdentifier(urlSchemeTask)
        nextTaskToken &+= 1
        let token = nextTaskToken
        activeTasks[taskID] = (token, urlSchemeTask)
        let currentLoader = loader
        let urlString = url.absoluteString
        let reportFailure = onImageFailure
        loaderQueue.async { [weak self] in
            let result = currentLoader.loadImage(relativePath: relativePath)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let entry = self.activeTasks[taskID], entry.token == token
                    else { return }
                    self.activeTasks.removeValue(forKey: taskID)
                    let task = entry.task
                    switch result {
                    case .success(let image):
                        let response = URLResponse(
                            url: url, mimeType: image.mimeType,
                            expectedContentLength: image.data.count, textEncodingName: nil)
                        task.didReceive(response)
                        task.didReceive(image.data)
                        task.didFinish()
                    case .failure(let failure):
                        task.didFailWithError(URLError(.fileDoesNotExist))
                        reportFailure(urlString, failure.reason)
                    }
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        activeTasks.removeValue(forKey: ObjectIdentifier(urlSchemeTask))
    }

    private func serveStylesheet(url: URL, task: any WKURLSchemeTask) {
        guard let cssURL = Bundle.module.url(forResource: "markdown-preview", withExtension: "css"),
            let data = try? Data(contentsOf: cssURL)
        else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let response = URLResponse(
            url: url, mimeType: "text/css", expectedContentLength: data.count,
            textEncodingName: "utf-8")
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
}
