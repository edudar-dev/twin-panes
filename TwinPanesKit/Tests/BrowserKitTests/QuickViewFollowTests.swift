import Foundation
import Synchronization
import Testing
import TwinPanesCore
import WorkspaceKit

@testable import BrowserKit

@MainActor
@Suite struct QuickViewFollowTests {
    private let url = URL(fileURLWithPath: "/followed.log")

    private func finishLoad(
        of viewer: StructuredTextViewController, after start: () -> Void
    ) async {
        await withCheckedContinuation { finished in
            viewer.onLoadFinished = {
                viewer.onLoadFinished = nil
                finished.resume()
            }
            start()
        }
    }

    private func makeViewer(
        surface: FakeVirtualTextViewer, text: Mutex<String?>.Box
    ) -> StructuredTextViewController {
        let viewer = StructuredTextViewController(
            viewer: surface, loadQueue: DispatchQueue(label: "QuickViewFollowTests")
        ) { _, _, _ in StructuredDocument(text: "shown once") }
        viewer.loadTail = { _ in
            guard let text = text.value.withLock({ $0 }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return StructuredDocument(text: text)
        }
        _ = viewer.view
        return viewer
    }

    @Test func followingJumpsOnceThenKeepsReading() async {
        let text = Mutex<String?>.Box("a\n")
        let surface = FakeVirtualTextViewer()
        let viewer = makeViewer(surface: surface, text: text)
        await finishLoad(of: viewer) { viewer.follow(url, scope: nil, wrapping: nil) }
        #expect(surface.document?.text == "a\n")
        #expect(surface.jumps == 1)

        text.value.withLock { $0 = "a\nb\n" }
        await finishLoad(of: viewer) { viewer.refreshFollowed() }
        #expect(surface.document?.text == "a\nb\n")
        #expect(surface.jumps == 1)
    }

    @Test func aMissingFileKeepsTheTextReadLast() async {
        let text = Mutex<String?>.Box("kept\n")
        let surface = FakeVirtualTextViewer()
        let viewer = makeViewer(surface: surface, text: text)
        await finishLoad(of: viewer) { viewer.follow(url, scope: nil, wrapping: nil) }
        text.value.withLock { $0 = nil }
        await finishLoad(of: viewer) { viewer.refreshFollowed() }
        #expect(surface.document?.text == "kept\n")
    }

    @Test func anotherFileThatCannotBeReadShowsNothing() async {
        let text = Mutex<String?>.Box("first\n")
        let surface = FakeVirtualTextViewer()
        let viewer = makeViewer(surface: surface, text: text)
        await finishLoad(of: viewer) { viewer.follow(url, scope: nil, wrapping: nil) }

        let other = URL(fileURLWithPath: "/other.log")
        text.value.withLock { $0 = nil }
        await finishLoad(of: viewer) { viewer.follow(other, scope: nil, wrapping: nil) }
        #expect(surface.document == nil)

        text.value.withLock { $0 = "second\n" }
        await finishLoad(of: viewer) { viewer.refreshFollowed() }
        #expect(surface.document?.text == "second\n")
        #expect(surface.jumps == 2)
    }

    @Test func followingAfterPrettyWrapsAsTextDoes() async {
        let text = Mutex<String?>.Box("a\n")
        let surface = FakeVirtualTextViewer()
        let viewer = makeViewer(surface: surface, text: text)
        await finishLoad(of: viewer) {
            viewer.show(url, format: .json, pretty: true, scope: nil)
        }
        await finishLoad(of: viewer) { viewer.follow(url, scope: nil, wrapping: nil) }
        #expect(surface.wrapping)
    }

    @Test func showingAgainStopsFollowing() async {
        let text = Mutex<String?>.Box("tail")
        let surface = FakeVirtualTextViewer()
        let viewer = makeViewer(surface: surface, text: text)
        await finishLoad(of: viewer) { viewer.follow(url, scope: nil, wrapping: nil) }
        await finishLoad(of: viewer) {
            viewer.show(url, format: nil, pretty: false, scope: nil)
        }
        #expect(viewer.followedURL == nil)
        #expect(surface.document?.text == "shown once")
    }
}

extension Mutex where Value == String? {
    /// A `Mutex` is not copyable, so a test shares it with a loader through a class.
    final class Box: Sendable {
        let value: Mutex<String?>
        init(_ text: String) { value = Mutex(text) }
    }
}
