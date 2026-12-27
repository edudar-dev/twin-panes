import AppKit
import Foundation
import Testing
import TwinPanesCore
import WebKit
import WorkspaceKit

@testable import EditorKit
@testable import HexViewKit
@testable import TextEditKit

/// An editor tab narrows to the panel's minimum with every control still reachable
/// (docs/spec/editors.md#narrow-panels).
@MainActor
@Suite(.serialized) struct EditorNarrowWidthTests {
    static let panelMinimum: CGFloat = 240
    /// What `MainFrameViewController` holds a panel's width with.
    private static let panelHolding = NSLayoutConstraint.Priority(251)
    private static let containerSize = NSSize(width: 1000, height: 700)

    enum Surface: String, CaseIterable {
        case hex, text, markdownSource, markdownSplit, markdownPreview, largeText
    }

    enum Extra: CaseIterable {
        case nothing, findBar, inspectorOrGrantBanner, progressBar
    }

    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("EditorNarrowWidthTests-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func open(_ surface: Surface) async throws -> EditorItem {
        let isMarkdown = [.markdownSource, .markdownSplit, .markdownPreview].contains(surface)
        let url = folder.appendingPathComponent(isMarkdown ? "note.md" : "note.txt")
        try Data("# Title\r\n\r\n![image](picture.png)\r\n".utf8).write(to: url)
        if surface == .largeText {
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: TextModeLimits.fileByteCount + 1)
            try handle.close()
        }
        let item = try EditorItem(url: url)
        _ = item.controller.view
        item.setMode(surface == .hex ? .hex : .text)
        await item.finishTextLoad()
        if surface == .markdownSplit { item.setMarkdownLayout(.split) }
        if surface == .markdownPreview { item.setMarkdownLayout(.preview) }
        await item.finishMarkdownPreviewUpdates()
        return item
    }

    /// Gives `view` the width a panel has after a drag. The split view then holds it only
    /// at low priority, so anything stronger widens the panel, as it would in the window.
    private func drag(_ view: NSView, to width: CGFloat) -> NSView {
        let container = NSView(frame: NSRect(origin: .zero, size: Self.containerSize))
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        let dragged = view.widthAnchor.constraint(equalToConstant: width)
        dragged.priority = Self.panelHolding
        NSLayoutConstraint.activate([
            dragged,
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.heightAnchor.constraint(equalToConstant: Self.containerSize.height),
        ])
        layOut(container)
        return container
    }

    private func layOut(_ container: NSView) {
        // A wrapping row learns its height from the width the first pass gives it.
        for _ in 0..<3 { container.layoutSubtreeIfNeeded() }
    }

    /// The controls on show outside the file's own content.
    private func controls(in view: NSView) -> [NSControl] {
        guard !view.isHidden, !(view is NSScrollView), !(view is HexView), !(view is WKWebView)
        else { return [] }
        if let control = view as? NSControl {
            let label = control as? NSTextField
            return label?.isEditable == false ? [] : [control]
        }
        return view.subviews.flatMap { controls(in: $0) }
    }

    private func expectReachable(_ root: NSView) {
        let shown = controls(in: root).map { control in
            (control, control.convert(control.alignmentRect(forFrame: control.bounds), to: root))
        }
        #expect(!shown.isEmpty)
        for (index, (control, frame)) in shown.enumerated() {
            let name = control.accessibilityIdentifier()
            #expect(
                frame.minX >= 0 && frame.maxX <= root.bounds.maxX + 0.5,
                "\(type(of: control)) \(name) at \(frame)")
            let natural = control.intrinsicContentSize.width
            #expect(
                natural == NSView.noIntrinsicMetric || frame.width >= natural - 0.5,
                "\(type(of: control)) \(name) is squeezed to \(frame.width) of \(natural)")
            for (other, otherFrame) in shown.dropFirst(index + 1) {
                let overlap = frame.intersection(otherFrame)
                #expect(
                    overlap.isNull || overlap.width < 1 || overlap.height < 1,
                    "\(name) overlaps \(other.accessibilityIdentifier())")
            }
        }
    }

    /// The note has an image and no folder access, so the preview asks for it.
    private func expectGrantButton(in root: NSView) {
        let button = controls(in: root).first {
            $0.accessibilityIdentifier() == "markdownGrantAccess"
        }
        #expect(button != nil)
        #expect((button?.frame.width ?? 0) >= (button?.intrinsicContentSize.width ?? 0))
        // Its row has no width of its own, so it must take the preview's.
        let preview = button?.superview?.superview?.superview
        #expect(preview is MarkdownPreviewView)
        #expect(button?.superview?.frame.width == preview?.bounds.width)
    }

    @Test(arguments: Surface.allCases, Extra.allCases)
    func narrowsToThePanelMinimum(surface: Surface, extra: Extra) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await open(surface)
        let controller = item.controller
        switch extra {
        case .nothing: break
        case .findBar:
            if surface == .hex || surface == .text || surface == .markdownSource {
                controller.editorShowReplace(nil)
            } else {
                controller.editorFind(nil)
            }
        case .inspectorOrGrantBanner:
            if surface == .hex { controller.toggleInspector(nil) }
        case .progressBar:
            controller.streamProgressBar.isHidden = false
            controller.streamProgressBar.update(title: "Inserting a large file…", fraction: 0.5)
            controller.applyVisibility()
        }

        let container = drag(controller.view, to: Self.panelMinimum)

        #expect(controller.view.frame.width == Self.panelMinimum)
        expectReachable(controller.view)
        if surface == .markdownSplit || surface == .markdownPreview {
            expectGrantButton(in: controller.view)
        }
        _ = container
    }

    /// The bar opens in a tab already at the minimum, and widening the panel again puts
    /// the header back on one line.
    @Test func theRowsFollowTheWidth() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let item = try await open(.text)
        let controller = item.controller
        let wide = drag(controller.view, to: 900)
        let oneLine = try #require(controller.headerRow).frame.height

        let constraint = try #require(
            controller.view.constraints.first {
                $0.firstAttribute == .width && $0.priority == Self.panelHolding
            })
        constraint.constant = Self.panelMinimum
        layOut(wide)
        #expect(try #require(controller.headerRow).frame.height > oneLine)
        controller.editorFind(nil)
        layOut(wide)
        #expect(controller.view.frame.width == Self.panelMinimum)

        constraint.constant = 900
        layOut(wide)
        #expect(try #require(controller.headerRow).frame.height == oneLine)
        #expect(try #require(controller.builtFindBar).frame.height == 32)
    }
}
