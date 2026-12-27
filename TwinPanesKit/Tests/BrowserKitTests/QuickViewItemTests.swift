import AppKit
import Testing
import TwinPanesCore
import UniformTypeIdentifiers
import WorkspaceKit

@testable import BrowserKit

@MainActor
@Suite struct QuickViewItemTests {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("QuickViewItemTests-\(UUID().uuidString)", isDirectory: true)
        .standardizedFileURL

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func cleanUp() { try? FileManager.default.removeItem(at: root) }

    /// The overrides every item of a test shares. In memory, since a loaded CI runner has
    /// read a removed value back from a real suite.
    private let overrideStore = MemoryDefaults()

    /// Only what `PreviewFormatOverrides` calls.
    private final class MemoryDefaults: UserDefaults, @unchecked Sendable {
        private var values: [String: Any] = [:]
        override func dictionary(forKey key: String) -> [String: Any]? {
            values[key] as? [String: Any]
        }
        override func set(_ value: Any?, forKey key: String) { values[key] = value }
        override func removeObject(forKey key: String) { values[key] = nil }
    }

    final class FakeQuickLookViewer: QuickLookViewing {
        let view = NSView()
        var shown: [URL?] = []
        var closeCount = 0
        var onShow: ((URL?) -> Void)?
        func show(_ url: URL?) {
            shown.append(url)
            onShow?(url)
        }
        func close() { closeCount += 1 }
    }

    @MainActor
    final class ResponderViewController: NSViewController {
        final class ResponderView: NSView { override var acceptsFirstResponder: Bool { true } }
        override func loadView() { view = ResponderView() }
    }

    @MainActor
    final class FakeHexViewer: HexPreviewing {
        let viewController: NSViewController = ResponderViewController()
        var zoom: ViewerZoom = .actualSize
        var showsUnsavedEdits = false
        var onStateChange: (() -> Void)?
        var shown: [URL?] = []
        var currentScope: SecurityScope?
        func show(_ url: URL?, scope: SecurityScope?) {
            shown.append(url)
            currentScope = url == nil ? nil : scope
        }
    }

    struct FakeCloudDownloads: CloudDownloads {
        let datalessURLs: Set<URL>
        func isDataless(_ url: URL) -> Bool { datalessURLs.contains(url.standardizedFileURL) }
        func startDownload(_ url: URL) throws {}
    }

    @MainActor
    final class FakeHexViewerFactory: HexViewerFactory {
        var requestedStyles: [HexViewerStyle] = []
        var created: [FakeHexViewer] = []
        func makeHexViewer(style: HexViewerStyle) -> any HexPreviewing {
            requestedStyles.append(style)
            let viewer = FakeHexViewer()
            created.append(viewer)
            return viewer
        }
    }

    @MainActor
    final class RecordingHost: WorkspaceHost {
        var messages: [String] = []
        func showStatus(_ message: String) { messages.append(message) }
    }

    private final class ControllerProbe { weak var controller: StructuredTextViewController? }
    private final class ScopeProbe { weak var scope: SecurityScope? }

    private func makeFileEntry(name: String, content: Data) throws -> DirectoryEntry {
        let url = root.appendingPathComponent(name)
        try content.write(to: url)
        return DirectoryEntry(
            url: url, name: name, isDirectory: false, isPackage: false, isSymbolicLink: false,
            isHidden: false, size: UInt64(content.count), modified: nil,
            type: name.hasSuffix(".txt") ? .text : name.hasSuffix(".png") ? .png : .data)
    }

    @Test func followIsOfferedInTextModeOnlyAndShownInTheStatus() throws {
        defer { cleanUp() }
        let entry = try makeFileEntry(name: "app.txt", content: Data("a\n".utf8))
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        let host = RecordingHost()
        item.host = host
        item.retarget(to: entry, scope: nil)
        item.selectMode(.text)
        #expect(item.canFollowFile && !item.followsFile)
        item.setFollowsFile(true)
        #expect(item.followsFile)
        #expect(host.messages.last?.contains("Following") == true)

        item.selectMode(.hex)
        #expect(!item.canFollowFile)
        #expect(host.messages.last?.contains("Following") == false)
    }

    private func makeDirEntry(name: String, isPackage: Bool = false) throws -> DirectoryEntry {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return DirectoryEntry(
            url: url, name: name, isDirectory: !isPackage, isPackage: isPackage,
            isSymbolicLink: false, isHidden: false, size: nil, modified: nil,
            type: isPackage ? .package : .folder)
    }

    private func view<T: NSView>(withID id: String, in root: NSView) -> T? {
        if root.accessibilityIdentifier() == id { return root as? T }
        for subview in root.subviews {
            if let match: T = view(withID: id, in: subview) { return match }
        }
        return nil
    }

    private func makeItem(
        factory: FakeHexViewerFactory = FakeHexViewerFactory(),
        sessions: SessionRegistry? = nil,
        isFollowing: Bool = true,
        debounce: Duration = .zero,
        cloudDownloads: any CloudDownloads = RealCloudDownloads(),
        formatOverrides: PreviewFormatOverrides? = nil,
        onEdit: @escaping (URL, SecurityScope?) -> Void = { _, _ in }
    ) -> (item: QuickViewItem, quickLook: FakeQuickLookViewer, quickLookCount: () -> Int) {
        let quickLook = FakeQuickLookViewer()
        var creations = 0
        let item = QuickViewItem(
            viewerFactory: factory, virtualTextFactory: FakeVirtualTextViewerFactory(),
            sessions: sessions, isFollowing: isFollowing,
            debounce: debounce, cloudDownloads: cloudDownloads,
            formatOverrides: formatOverrides ?? makeOverrides(), onEdit: onEdit,
            makeQuickLook: {
                creations += 1
                return QuickLookHostView(viewer: quickLook)
            }
        )
        return (item, quickLook, { creations })
    }

    @Test func workspaceContractAndHeaderControls() throws {
        defer { cleanUp() }
        let (following, _, _) = makeItem(isFollowing: true)
        defer { following.willClose() }
        let rootView = following.viewController.view

        #expect(following.kind == .quickView)
        #expect(following.preferredSlot == .rightPanel)
        #expect(!following.isDirty)
        #expect(following.restorableState == nil)
        #expect(following.title == "Quick View")
        #expect(following.icon != nil)
        #expect(following.isFollowing && !following.isPinned)
        #expect(rootView.accessibilityIdentifier() == "quickView")

        let scopeProvider = try #require(following.viewController as? CommandScopeProviding)
        #expect(scopeProvider.commandScopes == [.item(.quickView)])
        let pinButton: NSButton = try #require(view(withID: "quickViewPinButton", in: rootView))
        #expect(!pinButton.isHidden)

        let (standalone, _, _) = makeItem(isFollowing: false)
        defer { standalone.willClose() }
        let standalonePin: NSButton = try #require(
            view(withID: "quickViewPinButton", in: standalone.viewController.view))
        #expect(!standalone.isFollowing && standalone.isPinned && standalonePin.isHidden)
    }

    @Test func theTitleLeavesTheControlRowUnderAPaneHeader() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem(isFollowing: false)
        defer { item.willClose() }
        let title: NSTextField = try #require(
            view(withID: "quickViewTitle", in: item.viewController.view))
        #expect(!title.isHidden)

        item.isUnderPaneHeader = true
        #expect(title.isHidden)
        item.show(try makeFileEntry(name: "a.txt", content: Data("a".utf8)), scope: nil)
        #expect(title.isHidden)

        item.isUnderPaneHeader = false
        #expect(!title.isHidden)
        #expect(title.stringValue == "a.txt")
    }

    @Test func theShownFileNamesThePaneAndEveryNewOneIsReported() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        var changes = 0
        item.onChange = { changes += 1 }
        #expect(item.paneFile == nil)
        let first = try makeFileEntry(name: "notes.txt", content: Data("a".utf8))
        let folder = root.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("b".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        let url = folder.appendingPathComponent("notes.txt")
        let namesake = DirectoryEntry(
            url: url, name: "notes.txt", isDirectory: false, isPackage: false,
            isSymbolicLink: false, isHidden: false, size: 1, modified: nil, type: .text)

        item.retarget(to: first, scope: nil)
        #expect(item.paneFile == first.url.standardizedFileURL && changes == 1)
        item.retarget(to: namesake, scope: nil)
        #expect(item.paneFile == url.standardizedFileURL && changes == 2)
    }

    @Test func lazyViewCreationAndZeroSessionCreation() throws {
        defer { cleanUp() }
        let sessions = SessionRegistry()
        let factory = FakeHexViewerFactory()
        let (item, quickLook, qlCount) = makeItem(factory: factory, sessions: sessions)
        let host = RecordingHost()
        item.host = host
        defer { item.willClose() }
        _ = item.viewController.view

        let txt = try makeFileEntry(name: "notes.png", content: Data("hello".utf8))
        let bin = try makeFileEntry(name: "data.bin", content: Data([0x00, 0xFF, 0x01]))

        item.show(txt, scope: nil)
        #expect(item.activeMode == .preview && item.title == "notes.png")
        #expect(qlCount() == 1 && factory.created.isEmpty && quickLook.shown == [txt.url])
        #expect(host.messages.last?.contains("notes.png") == true)
        #expect(host.messages.last?.contains("Preview") == true)
        #expect(host.messages.last?.contains("Read-only") == true)

        item.retarget(to: bin, scope: nil)
        #expect(item.activeMode == .hex && item.title == "data.bin")
        #expect(factory.requestedStyles == [.regular])
        #expect(factory.created.first?.shown == [bin.url])
        #expect(quickLook.shown == [txt.url, nil])
        #expect(host.messages.last?.contains("data.bin") == true)
        #expect(host.messages.last?.contains("Hex") == true)
        #expect(host.messages.last?.contains("Read-only") == true)
        #expect(sessions.sessions.isEmpty)
    }

    @Test func debouncedRetargetCoalescesRapidCursorMoves() async throws {
        defer { cleanUp() }
        let (item, quickLook, _) = makeItem(debounce: .milliseconds(25))
        defer { item.willClose() }
        _ = item.viewController.view

        let first = try makeFileEntry(name: "first.png", content: Data("1".utf8))
        let second = try makeFileEntry(name: "second.png", content: Data("2".utf8))
        let third = try makeFileEntry(name: "third.png", content: Data("3".utf8))

        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            quickLook.onShow = { url in if url == third.url { done.resume() } }
            item.retarget(to: first, scope: nil)
            item.retarget(to: second, scope: nil)
            item.retarget(to: third, scope: nil)
        }
        #expect(quickLook.shown == [third.url] && item.currentURL == third.url)
    }

    @Test func pinningFreezesRetargetingButAllowsExplicitShow() throws {
        defer { cleanUp() }
        let (item, quickLook, _) = makeItem()
        defer { item.willClose() }
        let pinButton: NSButton = try #require(
            view(withID: "quickViewPinButton", in: item.viewController.view))

        let fileA = try makeFileEntry(name: "a.png", content: Data("a".utf8))
        let fileB = try makeFileEntry(name: "b.png", content: Data("b".utf8))
        let fileC = try makeFileEntry(name: "c.png", content: Data("c".utf8))

        item.show(fileA, scope: nil)
        item.pin()
        #expect(item.isPinned && pinButton.state == .on)

        item.retarget(to: fileB, scope: nil)
        #expect(item.currentURL == fileA.url && quickLook.shown == [fileA.url])

        item.show(fileC, scope: nil)
        #expect(item.currentURL == fileC.url && quickLook.shown == [fileA.url, fileC.url])

        pinButton.performClick(nil)
        #expect(!item.isPinned && pinButton.state == .off)
        item.retarget(to: fileB, scope: nil)
        #expect(item.currentURL == fileB.url)
    }

    @Test func followAndKeepAreMatchingIconToggles() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        let root = item.viewController.view
        let follow: NSButton = try #require(view(withID: "quickViewFollow", in: root))
        let keep: NSButton = try #require(view(withID: "quickViewPinButton", in: root))

        for button in [follow, keep] {
            #expect(button.image != nil && button.imagePosition == .imageOnly)
            #expect(button.controlSize == .small && button.bezelStyle == .push)
            #expect(button.toolTip?.isEmpty == false)
        }
        #expect(follow.accessibilityLabel() == "Follow" && keep.accessibilityLabel() == "Keep")
        #expect(keep.toolTip?.localizedCaseInsensitiveContains("follow") == false)
        item.pin()
        #expect(keep.toolTip?.localizedCaseInsensitiveContains("follow") == false)
    }

    @Test func followSitsJustLeftOfKeep() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        let root = item.viewController.view
        let follow: NSButton = try #require(view(withID: "quickViewFollow", in: root))
        let header = try #require(follow.superview as? WrappingRowView)
        let identifiers = header.subviews.map { $0.accessibilityIdentifier() }
        #expect(
            identifiers.suffix(4)
                == [
                    "quickViewModeControl", "quickViewEditButton", "quickViewFollow",
                    "quickViewPinButton",
                ])
    }

    @Test func headerControlsUseConsistentSizeAndShape() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem(factory: FakeHexViewerFactory())
        defer { item.willClose() }
        let root = item.viewController.view
        let modeControl: NSSegmentedControl = try #require(
            view(withID: "quickViewModeControl", in: root))
        #expect(modeControl.controlSize == .small)
        for identifier in ["quickViewFormatButton", "quickViewEditButton", "quickViewPinButton"] {
            let button: NSButton = try #require(view(withID: identifier, in: root))
            #expect(button.controlSize == .small)
            #if compiler(>=6.2)
                if #available(macOS 26.0, *) {
                    #expect(button.borderShape == .automatic)
                }
            #endif
        }
    }

    @Test func modeSwitchingOverridesCurrentFileAndResetsOnNextFile() throws {
        defer { cleanUp() }
        let factory = FakeHexViewerFactory()
        let (item, quickLook, _) = makeItem(factory: factory)
        defer { item.willClose() }
        let modeControl: NSSegmentedControl = try #require(
            view(withID: "quickViewModeControl", in: item.viewController.view))

        let txt1 = try makeFileEntry(name: "one.png", content: Data("one".utf8))
        let txt2 = try makeFileEntry(name: "two.png", content: Data("two".utf8))

        item.show(txt1, scope: nil)
        #expect(modeControl.isEnabled && modeControl.selectedSegment == 0)
        #expect(modeControl.segmentStyle == .automatic)
        #if compiler(>=6.4)
            if #available(macOS 27.0, *) {
                #expect(modeControl.role == .automatic)
            }
        #endif
        #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                #expect(modeControl.borderShape == .automatic)
            }
        #endif

        modeControl.selectedSegment = 1
        modeControl.sendAction(modeControl.action, to: modeControl.target)
        #expect(item.activeMode == .hex)
        #expect(factory.created.first?.shown == [txt1.url])
        #expect(quickLook.shown == [txt1.url, nil])

        item.retarget(to: txt2, scope: nil)
        #expect(item.activeMode == .preview && modeControl.selectedSegment == 0)
        #expect(factory.created.first?.shown == [txt1.url, nil])
        #expect(quickLook.shown == [txt1.url, nil, txt2.url])
    }

    @Test func dirtySessionDefaultsToHexUpdatesLiveAndClearsOnRevertAndClose() throws {
        defer { cleanUp() }
        let sessions = SessionRegistry()
        let factory = FakeHexViewerFactory()
        let (item, quickLook, _) = makeItem(factory: factory, sessions: sessions)
        let host = RecordingHost()
        item.host = host
        defer { item.willClose() }
        let badge: NSView = try #require(
            view(withID: "quickViewUnsavedBadge", in: item.viewController.view))

        let dirtyTxt = try makeFileEntry(name: "dirty.png", content: Data("abc".utf8))
        let (dirtySession, _) = try sessions.open(dirtyTxt.url)
        let editFirst: (EditorSession) throws -> Void = {
            try $0.overwrite(Data([0x41]), at: 0, selectionBefore: 0..<1, selectionAfter: 1..<1)
        }
        try editFirst(dirtySession)
        item.show(dirtyTxt, scope: nil)
        #expect(item.activeMode == .hex && !badge.isHidden)
        #expect(host.messages.last?.contains("Includes unsaved edits") == true)

        let liveTxt = try makeFileEntry(name: "live.png", content: Data("hello".utf8))
        item.show(liveTxt, scope: nil)
        #expect(item.activeMode == .preview && badge.isHidden)
        let (liveSession, _) = try sessions.open(liveTxt.url)
        #expect(badge.isHidden && item.activeMode == .preview)
        try editFirst(liveSession)
        #expect(!badge.isHidden && item.activeMode == .hex)
        #expect(host.messages.last?.contains("Includes unsaved edits") == true)

        liveSession.revert()
        #expect(badge.isHidden && item.activeMode == .preview)
        #expect(quickLook.shown.last == liveTxt.url)

        try editFirst(liveSession)
        #expect(!badge.isHidden)
        liveSession.close()
        #expect(badge.isHidden && item.activeMode == .preview)
    }

    @Test func browserEditValidationAndOnEditInvocation() throws {
        defer { cleanUp() }
        var edited: [(URL, SecurityScope?)] = []
        let (item, _, _) = makeItem { url, scope in edited.append((url, scope)) }
        defer { item.willClose() }
        let rootView = item.viewController.view
        let editButton: NSButton = try #require(view(withID: "quickViewEditButton", in: rootView))
        let modeControl: NSSegmentedControl = try #require(
            view(withID: "quickViewModeControl", in: rootView))
        let validator = try #require(item.viewController as? NSMenuItemValidation)
        let menuItem = NSMenuItem(
            title: "Edit", action: #selector(BrowserActions.browserEdit(_:)), keyEquivalent: "")

        let file = try makeFileEntry(name: "edit.bin", content: Data([1, 2, 3]))
        let folder = try makeDirEntry(name: "folder", isPackage: false)
        let package = try makeDirEntry(name: "App.app", isPackage: true)
        let scope = SecurityScope(url: file.url)

        item.show(file, scope: scope)
        #expect(validator.validateMenuItem(menuItem) && editButton.isEnabled)
        editButton.performClick(nil)
        #expect(edited.count == 1 && edited.first?.0 == file.url && edited.first?.1 === scope)

        for nonFile in [folder, package] {
            item.show(nonFile, scope: nil)
            #expect(!validator.validateMenuItem(menuItem) && !editButton.isEnabled)
            #expect(!modeControl.isEnabled)
            _ = (item.viewController as AnyObject).perform(
                #selector(BrowserActions.browserEdit(_:)), with: nil)
        }
        item.show(nil, scope: nil)
        #expect(!validator.validateMenuItem(menuItem) && !editButton.isEnabled)
        #expect(!modeControl.isEnabled && edited.count == 1)
    }

    @Test func willCloseCancelsPendingDebounceClosesQuickLookClearsHexAndReleasesScope() throws {
        defer { cleanUp() }
        let factory = FakeHexViewerFactory()
        let (item, quickLook, _) = makeItem(factory: factory, debounce: .seconds(5))
        _ = item.viewController.view

        let txt = try makeFileEntry(name: "a.png", content: Data("a".utf8))
        let bin = try makeFileEntry(name: "b.bin", content: Data([1, 2]))
        let qlProbe = ScopeProbe()
        do {
            let scope = SecurityScope(url: txt.url)
            qlProbe.scope = scope
            item.show(txt, scope: scope)
        }
        #expect(qlProbe.scope != nil)
        item.retarget(to: bin, scope: nil)
        item.willClose()
        #expect(qlProbe.scope == nil && quickLook.closeCount == 1)
        #expect(item.currentURL == nil && factory.created.isEmpty)
        let (hexItem, _, _) = makeItem(factory: factory)
        _ = hexItem.viewController.view
        let hexProbe = ScopeProbe()
        do {
            let scope = SecurityScope(url: bin.url)
            hexProbe.scope = scope
            hexItem.show(bin, scope: scope)
        }
        #expect(hexProbe.scope != nil && factory.created.first?.shown == [bin.url])
        hexItem.willClose()
        #expect(hexProbe.scope == nil && factory.created.first?.shown == [bin.url, nil])
        #expect(factory.created.first?.currentScope == nil)
        #expect(factory.created.first?.onStateChange == nil)
    }

    @Test func datalessFileShowsPlaceholderWithoutCallingQuickLook() throws {
        defer { cleanUp() }
        let file = try makeFileEntry(name: "cloud.png", content: Data("x".utf8))
        let factory = FakeHexViewerFactory()
        let (item, quickLook, _) = makeItem(
            factory: factory,
            cloudDownloads: FakeCloudDownloads(datalessURLs: [file.url.standardizedFileURL]))
        defer { item.willClose() }
        let rootView = item.viewController.view
        let modeControl: NSSegmentedControl = try #require(
            view(withID: "quickViewModeControl", in: rootView))

        item.show(file, scope: nil)
        #expect(item.activeMode == .preview && item.isDataless)
        #expect(quickLook.shown.isEmpty)
        let labels = rootView.subviews.flatMap { allTextFields(in: $0) }.map(\.stringValue)
        #expect(labels.contains("In iCloud — not downloaded"))

        #expect(modeControl.isHidden && factory.created.isEmpty)
    }

    @Test func detachFromSourceHidesKeepButtonAndIgnoresRetarget() throws {
        defer { cleanUp() }
        let (item, quickLook, _) = makeItem(isFollowing: true)
        defer { item.willClose() }
        let pinButton: NSButton = try #require(
            view(withID: "quickViewPinButton", in: item.viewController.view))
        let fileA = try makeFileEntry(name: "a.png", content: Data("a".utf8))
        let fileB = try makeFileEntry(name: "b.png", content: Data("b".utf8))

        item.show(fileA, scope: nil)
        item.detachFromSource()
        #expect(!item.isFollowing && item.isPinned && pinButton.isHidden)

        item.retarget(to: fileB, scope: nil)
        #expect(item.currentURL == fileA.url && quickLook.shown == [fileA.url])
    }

    @Test func brokenSymlinkShowsPlaceholderDisablesEditAndSkipsHiddenHexResponder() throws {
        defer { cleanUp() }
        let factory = FakeHexViewerFactory()
        let (item, quickLook, _) = makeItem(factory: factory)
        defer { item.willClose() }
        let rootView = item.viewController.view
        let editButton: NSButton = try #require(view(withID: "quickViewEditButton", in: rootView))
        let modeControl: NSSegmentedControl = try #require(
            view(withID: "quickViewModeControl", in: rootView))

        let bin = try makeFileEntry(name: "data.bin", content: Data([1, 2]))
        item.show(bin, scope: nil)
        #expect(item.preferredFirstResponder === factory.created.first?.viewController.view)

        let linkURL = root.appendingPathComponent("broken")
        try FileManager.default.createSymbolicLink(
            atPath: linkURL.path, withDestinationPath: "/nonexistent/target")
        let broken = DirectoryEntry(
            url: linkURL, name: "broken", isDirectory: false, isPackage: false,
            isSymbolicLink: true, isHidden: false, size: nil, modified: nil, type: .symbolicLink)
        item.show(broken, scope: nil)

        #expect(!editButton.isEnabled && !modeControl.isEnabled)
        #expect(quickLook.shown.isEmpty)
        #expect(item.preferredFirstResponder === rootView)
        let labels = rootView.subviews.flatMap { allTextFields(in: $0) }.map(\.stringValue)
        #expect(labels.contains("Broken symbolic link — target not found"))
    }

    @Test func layoutKeepsHeaderDividerHorizontalAndGivesBodyRealHeight() throws {
        defer { cleanUp() }
        let (item, quickLook, _) = makeItem()
        defer { item.willClose() }
        let txt = try makeFileEntry(name: "LICENSE.png", content: Data("Apache License".utf8))
        item.show(txt, scope: nil)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 500),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentViewController = item.viewController
        window.setContentSize(NSSize(width: 320, height: 500))
        window.layoutIfNeeded()

        let rootView = item.viewController.view
        let divider = try #require(
            rootView.subviews.compactMap { $0 as? NSBox }.first { $0.boxType == .separator })
        #expect(divider.alignmentRect(forFrame: divider.frame).height == 1)
        #expect(divider.frame.width == 320)
        #expect(quickLook.view.frame.width == 320)
        #expect(quickLook.view.frame.height > 400)
    }

    private func makeOverrides() -> PreviewFormatOverrides {
        PreviewFormatOverrides(defaults: overrideStore)
    }

    @Test(arguments: [PreviewMode.pretty, .text], [SlotID.leftPanel, .rightPanel])
    func panelDividerRetainsPositionWithStructuredQuickView(
        mode: PreviewMode, slot: SlotID
    ) async throws {
        defer { cleanUp() }
        let defaults = try #require(
            UserDefaults(suiteName: root.appendingPathComponent("panel-defaults.plist").path))
        let grants = FolderGrants(defaults: defaults)
        let layout = MainFrameLayout(
            filler: PanelFiller(kind: .browser) { _, _ in
                BrowserItem(folder: root, grants: grants, openFile: { _, _ in })
            })
        layout.fillEmptyPanels()
        let (item, _, _) = makeItem()
        layout.insert(item, in: slot)
        defer { for item in layout.allItems { item.willClose() } }
        let controller = MainWindowController(
            layout: layout, workspace: WorkspaceRegistry(),
            dispatcher: CommandDispatcher(registry: CommandRegistry()),
            closeCoordinator: CloseCoordinator(openItems: { [] }) { _ in .discard })
        let window = try #require(controller.window)
        let frame = controller.frameController
        window.layoutIfNeeded()
        frame.viewDidAppear()
        let panel: NSView = try #require(view(withID: slot.rawValue, in: frame.view))
        let split = try #require(panel.superview as? NSSplitView)
        let entry = try makeFileEntry(
            name: "sample.xml", content: Data("<root><name>Example</name></root>".utf8))
        try await awaitStructuredLoad(item) { item.show(entry, scope: nil) }
        if mode == .text {
            try await awaitStructuredLoad(item) { item.selectMode(.text) }
        }

        for fraction in [0.35, 0.65] {
            let position = round((split.bounds.width - split.dividerThickness) * fraction)
            split.setPosition(position, ofDividerAt: 0)
            window.layoutIfNeeded()
            #expect(abs(split.arrangedSubviews[0].frame.width - position) <= 1)
        }
    }

    /// Runs `action` and suspends until the structured viewer finishes its next load.
    private func awaitStructuredLoad(_ item: QuickViewItem, _ action: () -> Void) async throws {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            action()
            item.controller.structuredController?.onLoadFinished = { done.resume() }
        }
    }

    private func segmentLabels(_ control: NSSegmentedControl) -> [String] {
        (0..<control.segmentCount).map { control.label(forSegment: $0) ?? "" }
    }

    @Test func contextualSegmentsFollowClassification() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        let modeControl: NSSegmentedControl = try #require(
            view(withID: "quickViewModeControl", in: item.viewController.view))
        let expected: [(String, [String], Bool)] = [
            ("a.json", ["Pretty", "Text", "Hex"], false), ("a.txt", ["Text", "Hex"], false),
            ("a.png", ["Preview", "Hex"], false), ("a.bin", ["Hex"], true),
        ]
        for (name, labels, isHidden) in expected {
            item.show(try makeFileEntry(name: name, content: Data("{}".utf8)), scope: nil)
            #expect(segmentLabels(modeControl) == labels && modeControl.isHidden == isHidden)
        }
    }

    @Test func theModeCommandsSwitchTheTextAndHexSegments() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        item.show(try makeFileEntry(name: "a.txt", content: Data("hi".utf8)), scope: nil)
        let controller = item.controller
        controller.showHexMode(nil)
        #expect(item.activeMode == .hex)
        controller.showTextMode(nil)
        #expect(item.activeMode == .text)
    }

    @Test func aModeTheFileLacksIsDisabledAndIgnored() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        item.show(try makeFileEntry(name: "a.bin", content: Data([0, 1])), scope: nil)
        let text = NSMenuItem(
            title: "Text", action: #selector(QuickViewViewController.showTextMode(_:)),
            keyEquivalent: "")
        #expect(!item.controller.validateMenuItem(text))
        item.controller.showTextMode(nil)
        #expect(item.activeMode == .hex)
    }

    @Test func wrapCommandWorksOnlyForTextViews() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        _ = item.viewController.view
        item.show(try makeFileEntry(name: "a.txt", content: Data("some text".utf8)), scope: nil)
        let command = NSMenuItem(
            title: "Wrap Long Lines",
            action: #selector(QuickViewViewController.toggleWrapLines(_:)),
            keyEquivalent: "")
        #expect(item.controller.validateMenuItem(command))
        #expect(command.state == .on)
        item.controller.toggleWrapLines(nil)
        #expect(item.controller.validateMenuItem(command))
        #expect(command.state == .off)
        let viewer = item.controller.structuredController?.viewer as? FakeVirtualTextViewer
        #expect(viewer?.wrapping == false)
        item.controller.showHexMode(nil)
        #expect(!item.controller.validateMenuItem(command))
    }

    @Test func modeItemsCheckTheShownSegment() throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        item.show(try makeFileEntry(name: "a.txt", content: Data("hi".utf8)), scope: nil)
        let text = NSMenuItem(
            title: "Text", action: #selector(QuickViewViewController.showTextMode(_:)),
            keyEquivalent: "")
        let hex = NSMenuItem(
            title: "Hex", action: #selector(QuickViewViewController.showHexMode(_:)),
            keyEquivalent: "")
        #expect(item.controller.validateMenuItem(text) && item.controller.validateMenuItem(hex))
        #expect(text.state == .on && hex.state == .off)
        item.controller.showHexMode(nil)
        #expect(item.controller.validateMenuItem(text) && item.controller.validateMenuItem(hex))
        #expect(text.state == .off && hex.state == .on)
    }

    @Test func prettyShowsIndentedColoredJSONAndTextShowsRawUncolored() async throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        defer { item.willClose() }
        let modeControl: NSSegmentedControl = try #require(
            view(withID: "quickViewModeControl", in: item.viewController.view))
        let raw = #"{"a":1,"b":[1,2]}"#
        let entry = try makeFileEntry(name: "d.json", content: Data(raw.utf8))

        try await awaitStructuredLoad(item) { item.show(entry, scope: nil) }
        let structured = try #require(item.controller.structuredController)
        let surface = try #require(structured.viewer as? FakeVirtualTextViewer)
        #expect(item.activeMode == .pretty && structured.displayedText.contains("\n  \"a\""))
        #expect(surface.document?.tokens.isEmpty == false)
        #expect(!surface.wrapping)
        #expect(item.preferredFirstResponder === surface.view)

        try await awaitStructuredLoad(item) {
            modeControl.selectedSegment = 1
            modeControl.sendAction(modeControl.action, to: modeControl.target)
        }
        #expect(structured.displayedText == raw && surface.document?.tokens.isEmpty == true)
        #expect(surface.wrapping)

    }

    @Test func transientOverrideClearsOnNextFileAndRememberPersistsPerExtension() throws {
        defer { cleanUp() }
        let overrides = makeOverrides()
        let (item, _, _) = makeItem(formatOverrides: overrides)
        defer { item.willClose() }
        let button: NSPopUpButton = try #require(
            view(withID: "quickViewFormatButton", in: item.viewController.view))
        let cfg = try makeFileEntry(name: "a.cfg", content: Data("k: v".utf8))

        item.show(cfg, scope: nil)
        #expect(item.activeMode == .hex && item.effectiveOverride == nil)
        item.setTransientOverride(.structured(.yaml))
        #expect(item.activeMode == .pretty && item.classification.structuredFormat == .yaml)
        #expect(button.title == "YAML")
        item.show(try makeFileEntry(name: "b.cfg", content: Data("k".utf8)), scope: nil)
        #expect(item.effectiveOverride == nil && item.activeMode == .hex)

        item.setTransientOverride(.plainText)
        item.rememberOverrideForCurrentExtension(.plainText)
        #expect(overrides.override(forExtension: "cfg") == .plainText)
        item.show(cfg, scope: nil)
        #expect(item.effectiveOverride == .plainText && item.activeMode == .text)
        item.rememberOverrideForCurrentExtension(nil)
        #expect(overrides.override(forExtension: "cfg") == nil && item.activeMode == .hex)
    }

    @Test func existingTabsUseRememberedOverridesAndResetsOnTheirNextClassification() throws {
        defer { cleanUp() }
        let (first, _, _) = makeItem()
        let (second, _, _) = makeItem()
        defer {
            first.willClose()
            second.willClose()
        }
        let entry = try makeFileEntry(name: "shared.cfg", content: Data("key=value".utf8))
        first.show(entry, scope: nil)
        second.show(entry, scope: nil)
        #expect(second.activeMode == .hex)

        first.rememberOverrideForCurrentExtension(.plainText)
        second.show(entry, scope: nil)
        #expect(second.activeMode == .text)

        second.rememberOverrideForCurrentExtension(nil)
        first.show(entry, scope: nil)
        #expect(first.activeMode == .hex)
    }

    @Test func willCloseReleasesStructuredController() async throws {
        defer { cleanUp() }
        let (item, _, _) = makeItem()
        _ = item.viewController.view
        let entry = try makeFileEntry(name: "r.json", content: Data("{}".utf8))
        try await awaitStructuredLoad(item) { item.show(entry, scope: nil) }
        let probe = ControllerProbe()
        probe.controller = item.controller.structuredController
        #expect(probe.controller != nil)
        item.willClose()
        await Task.yield()
        #expect(probe.controller == nil)
    }

    private func allTextFields(in view: NSView) -> [NSTextField] {
        var result = (view as? NSTextField).map { [$0] } ?? []
        for subview in view.subviews { result += allTextFields(in: subview) }
        return result
    }
}
