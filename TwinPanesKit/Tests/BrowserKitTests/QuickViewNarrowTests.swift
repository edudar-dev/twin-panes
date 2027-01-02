import AppKit
import Testing
import TwinPanesCore
import UniformTypeIdentifiers
import WorkspaceKit

@testable import BrowserKit

/// A panel holding Quick View narrows as far as one holding an editor does.
@MainActor
@Suite struct QuickViewNarrowTests {
    private static let panelMinimum: CGFloat = 240
    /// Above the priority a split view holds a panel's width with, so only a stronger
    /// preference inside Quick View can keep it wider than the panel minimum.
    private static let panelPriority = NSLayoutConstraint.Priority(251)
    private static let windowSize = NSSize(width: 800, height: 400)
    private nonisolated static let longName = String(repeating: "a long file name ", count: 6)

    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("QuickViewNarrowTests-\(UUID().uuidString)", isDirectory: true)
        .standardizedFileURL

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    @Test(arguments: ["data.json", "\(longName).json", "\(longName).txt"])
    func theHeaderWrapsInsideThePanelMinimum(_ name: String) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try makeItem()
        defer { item.willClose() }
        item.retarget(to: try entry(name), scope: nil)
        if name.hasSuffix(".txt") { item.selectMode(.text) }
        let content = narrowed(item)

        #expect(content.frame.width == Self.panelMinimum)
        let controls = shownControls(in: content)
        #expect(!controls.isEmpty)
        for control in controls {
            let shown = control.convert(
                control.alignmentRect(forFrame: control.bounds), to: content)
            let natural = control.intrinsicContentSize.width
            #expect(shown.minX >= 0 && shown.maxX <= content.bounds.maxX)
            if natural != NSView.noIntrinsicMetric { #expect(shown.width >= natural) }
        }
    }

    @Test func longFolderNameTruncatesInsideThePanelMinimum() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try makeItem()
        defer { item.willClose() }
        let folder = root.appendingPathComponent(Self.longName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let entry = DirectoryEntry(
            url: folder, name: Self.longName, isDirectory: true, isPackage: false,
            isSymbolicLink: false, isHidden: false, size: nil, modified: nil, type: .folder)
        item.retarget(to: entry, scope: nil)
        let content = narrowed(item)
        let title = try #require(
            view(withID: "quickViewPlaceholderTitle", in: content) as? NSTextField)
        let shown = title.convert(title.bounds, to: content)
        #expect(content.frame.width == Self.panelMinimum)
        #expect(!title.isHiddenOrHasHiddenAncestor)
        #expect(title.stringValue == Self.longName)
        #expect(shown.width > 0 && shown.minX >= 0 && shown.maxX <= content.bounds.maxX)
        #expect(title.lineBreakMode == .byTruncatingMiddle)
    }

    @Test func theStructuredNoticeDoesNotHoldThePanelWide() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let item = try makeItem()
        defer { item.willClose() }
        item.retarget(to: try entry("data.json"), scope: nil)
        let notice = try #require(
            view(withID: "structuredPreviewNotice", in: item.viewController.view) as? NSTextField)
        notice.stringValue = Self.longName
        notice.superview?.isHidden = false
        #expect(narrowed(item).frame.width == Self.panelMinimum)
    }

    /// Lays `item` out as the only content of a panel asking for its minimum width.
    private func narrowed(_ item: QuickViewItem) -> NSView {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.windowSize), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = item.viewController.view
        let panel = NSView(frame: NSRect(origin: .zero, size: Self.windowSize))
        window.contentView = panel
        content.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(content)
        let width = content.widthAnchor.constraint(equalToConstant: Self.panelMinimum)
        width.priority = Self.panelPriority
        NSLayoutConstraint.activate([
            width,
            content.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            content.topAnchor.constraint(equalTo: panel.topAnchor),
            content.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
        ])
        // A second pass lays out under the header height the first one found.
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        return content
    }

    private func shownControls(in view: NSView) -> [NSControl] {
        guard !view.isHidden, !(view is NSScrollView) else { return [] }
        if let control = view as? NSControl {
            return (control as? NSTextField)?.isEditable == false ? [] : [control]
        }
        return view.subviews.flatMap { shownControls(in: $0) }
    }

    private func view(withID id: String, in root: NSView) -> NSView? {
        if root.accessibilityIdentifier() == id { return root }
        return root.subviews.lazy.compactMap { view(withID: id, in: $0) }.first
    }

    private func entry(_ name: String) throws -> DirectoryEntry {
        let url = root.appendingPathComponent(name)
        try Data("{}".utf8).write(to: url)
        return DirectoryEntry(
            url: url, name: name, isDirectory: false, isPackage: false, isSymbolicLink: false,
            isHidden: false, size: 2, modified: nil,
            type: name.hasSuffix(".json") ? .json : .text)
    }

    private func makeItem() throws -> QuickViewItem {
        let suite = root.appendingPathComponent("prefs").path
        let defaults = try #require(UserDefaults(suiteName: suite))
        return QuickViewItem(
            viewerFactory: QuickViewItemTests.FakeHexViewerFactory(),
            virtualTextFactory: FakeVirtualTextViewerFactory(), sessions: nil, isFollowing: true,
            debounce: .zero, cloudDownloads: RealCloudDownloads(),
            formatOverrides: PreviewFormatOverrides(defaults: defaults),
            onEdit: { _, _ in },
            makeQuickLook: { QuickLookHostView(viewer: QuickViewItemTests.FakeQuickLookViewer()) })
    }
}
