import AppKit
import Testing

@testable import EditorKit

/// A search, and whatever the status says, leaves the find bar's height alone, so the
/// content below it does not move (docs/spec/editors.md#narrow-panels).
@MainActor
struct FindBarHeightTests {
    /// From the panel's minimum to past where the bar fits on one line.
    private static let widths = stride(from: CGFloat(240), through: 1100, by: 20)
    private static let longStatus =
        "More than 100,000 matches; the first 100,000 are highlighted"

    enum Search: CaseIterable {
        case hex, text, largeText

        var surface: FindBarView.Surface {
            FindBarView.Surface(isText: self != .hex, isLargeText: self == .largeText)
        }
    }

    private func host(_ search: Search, width: CGFloat) -> (NSView, FindBarView) {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
        let bar = FindBarView(frame: .zero)
        bar.apply(search.surface)
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.widthAnchor.constraint(equalToConstant: width),
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        layOut(container)
        return (container, bar)
    }

    private func layOut(_ container: NSView) {
        // A wrapping row learns its height from the width the first pass gives it.
        for _ in 0..<3 { container.layoutSubtreeIfNeeded() }
    }

    private func progressBar(in view: NSView) -> NSProgressIndicator? {
        view as? NSProgressIndicator ?? view.subviews.lazy.compactMap(progressBar).first
    }

    private func frame(of view: NSView, in root: NSView) -> NSRect {
        view.convert(view.alignmentRect(forFrame: view.bounds), to: root)
    }

    @Test(arguments: Search.allCases)
    func heightIsSteadyThroughASearch(_ search: Search) {
        for width in Self.widths {
            let (container, bar) = host(search, width: width)
            let idle = bar.frame.height

            bar.show("Searching…")
            bar.setProgress(0)
            layOut(container)
            #expect(bar.frame.height == idle, "searching at \(width) pt")

            bar.setProgress(nil)
            for status in ["1 of 3", Self.longStatus, ""] {
                bar.show(status)
                layOut(container)
                #expect(bar.frame.height == idle, "\"\(status)\" at \(width) pt")
            }
        }
    }

    @Test(arguments: Search.allCases)
    func progressShowsBesideTheStatus(_ search: Search) throws {
        for width in Self.widths {
            let (container, bar) = host(search, width: width)
            bar.show("Searching…")
            bar.setProgress(0.5)
            layOut(container)

            let progress = try #require(progressBar(in: bar))
            let progressFrame = frame(of: progress, in: bar)
            let status = frame(of: bar.statusLabel, in: bar)
            #expect(!progress.isHiddenOrHasHiddenAncestor)
            #expect(bar.bounds.contains(progressFrame), "at \(width) pt: \(progressFrame)")
            #expect(!progressFrame.intersects(status), "at \(width) pt")
            #expect(status.width >= bar.statusLabel.intrinsicContentSize.width - 0.5)
        }
    }

    @Test(arguments: Search.allCases)
    func aLongStatusStaysInTheBar(_ search: Search) {
        for width in Self.widths {
            let (container, bar) = host(search, width: width)
            bar.show(Self.longStatus)
            layOut(container)

            let status = frame(of: bar.statusLabel, in: bar)
            #expect(bar.bounds.contains(status), "at \(width) pt: \(status)")
            #expect(bar.statusLabel.toolTip == Self.longStatus)
        }
    }
}
