import AppKit
import Foundation
import Testing
import TwinPanesCore
import UniformTypeIdentifiers
import WorkspaceKit

@testable import BrowserKit

@Suite("QuickView zoom")
@MainActor
struct QuickViewZoomTests {
    private final class StubQuickLook: QuickLookViewing {
        let view = NSView()
        func show(_ url: URL?) {}
        func close() {}
    }

    private final class StubHexViewer: HexPreviewing {
        let viewController = NSViewController()
        var zoom: ViewerZoom = .actualSize
        var showsUnsavedEdits = false
        var onStateChange: (() -> Void)?
        init() { viewController.view = NSView() }
        func show(_ url: URL?, scope: SecurityScope?) {}
    }

    private final class StubHexFactory: HexViewerFactory {
        var created: [StubHexViewer] = []
        func makeHexViewer(style: HexViewerStyle) -> any HexPreviewing {
            let viewer = StubHexViewer()
            created.append(viewer)
            return viewer
        }
    }

    private final class StubTextFactory: VirtualTextViewerFactory {
        var created: [FakeVirtualTextViewer] = []
        func makeVirtualTextViewer() -> any VirtualTextPreviewing {
            let viewer = FakeVirtualTextViewer()
            created.append(viewer)
            return viewer
        }
    }

    private func makeEntry(at url: URL, type: UTType, size: UInt64) -> DirectoryEntry {
        DirectoryEntry(
            url: url, name: url.lastPathComponent, isDirectory: false, isPackage: false,
            isSymbolicLink: false, isHidden: false, size: size, modified: nil, type: type)
    }

    @Test("Quick View enables and applies zoom on Text and Hex modes, and disables on Quick Look")
    func quickViewZoomLifecycle() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "QuickViewZoomTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let txt = dir.appendingPathComponent("note.txt")
        try Data("hello world\n".utf8).write(to: txt)
        let png = dir.appendingPathComponent("image.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: png)

        let hexFactory = StubHexFactory()
        let textFactory = StubTextFactory()
        let item = QuickViewItem(
            viewerFactory: hexFactory,
            virtualTextFactory: textFactory,
            isFollowing: true,
            debounce: .zero,
            onEdit: { _, _ in },
            makeQuickLook: { QuickLookHostView(viewer: StubQuickLook(), resizeDebounce: .zero) })
        let controller = item.controller
        _ = controller.view

        let zoomInItem = NSMenuItem(
            title: "Zoom In", action: #selector(ViewerZoomActions.zoomIn(_:)), keyEquivalent: "")
        let zoomOutItem = NSMenuItem(
            title: "Zoom Out", action: #selector(ViewerZoomActions.zoomOut(_:)), keyEquivalent: "")
        let resetItem = NSMenuItem(
            title: "Actual Size", action: #selector(ViewerZoomActions.resetZoom(_:)),
            keyEquivalent: "")

        // Empty Quick View: zoom disabled.
        #expect(!controller.validateMenuItem(zoomInItem))
        #expect(!controller.validateMenuItem(zoomOutItem))
        #expect(!controller.validateMenuItem(resetItem))

        // Plain text file: zoom enabled and forwarded to virtual text viewer.
        item.retarget(to: makeEntry(at: txt, type: .plainText, size: 12), scope: nil)
        #expect(item.activeMode == .text)
        #expect(controller.validateMenuItem(zoomInItem))
        controller.zoomIn(nil)
        controller.zoomIn(nil)
        #expect(item.zoom == ViewerZoom(percent: 120))
        #expect(textFactory.created.first?.zoom == ViewerZoom(percent: 120))

        // Switching to Hex keeps the Quick View tab's zoom and forwards it.
        item.selectMode(.hex)
        #expect(controller.validateMenuItem(zoomOutItem))
        #expect(hexFactory.created.first?.zoom == ViewerZoom(percent: 120))
        controller.zoomOut(nil)
        #expect(item.zoom == ViewerZoom(percent: 110))
        #expect(hexFactory.created.first?.zoom == ViewerZoom(percent: 110))
        controller.resetZoom(nil)
        #expect(item.zoom == .actualSize)

        // Quick Look image preview: zoom disabled.
        item.retarget(to: makeEntry(at: png, type: .png, size: 4), scope: nil)
        #expect(item.activeMode == .preview)
        #expect(!controller.validateMenuItem(zoomInItem))
        controller.zoomIn(nil)
        #expect(item.zoom == .actualSize)
    }
}
