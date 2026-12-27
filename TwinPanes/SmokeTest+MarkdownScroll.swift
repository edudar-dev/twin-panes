import AppKit
import EditorKit
import TextEditKit

extension SmokeTest {
    func verifyPatchPreservesScrollAndSync(
        _ check: (Bool, String) -> Void, tab: MarkdownSmokeTab, preview: MarkdownPreviewView
    ) async {
        let text = tab.text
        // The page reports scrolls to the source only once its scroll listener is installed.
        let listening = await waitUntil {
            await preview.evaluatePreviewScript("return window.__tpMdScrollInstalled === true")
                as? Bool == true
        }
        check(listening, "the preview installs its scroll listener")
        let sourceBefore = text.visibleRect.minY
        _ = await preview.evaluatePreviewScript(
            "window.scrollTo(0, \(MarkdownSmoke.scrollOffset)); return true")
        let sourceFollowed = await waitUntil { text.visibleRect.minY > sourceBefore }
        check(
            sourceFollowed,
            "preview scroll syncs the source viewport (y \(sourceBefore) -> \(text.visibleRect.minY))"
        )
        let scrollBefore = await Self.previewScrollY(preview)
        check(
            scrollBefore > MarkdownSmoke.scrollMinimumMove,
            "the preview is scrolled before the edit (\(scrollBefore))")

        // An unchanged block keeps its identity only if the patch touches just the edited one.
        let marked =
            await preview.evaluatePreviewScript(
                "const first = document.querySelector('#tp-md-content > :first-child');"
                    + "if (!first) return false; first.__tpKeep = true; return true") as? Bool
        check(marked == true, "an unchanged preview block can be marked before the edit")

        let loadsBefore = preview.fullLoadCount
        let patchesBefore = preview.domPatchCount
        guard let needleRange = text.string.range(of: "for find.") else {
            return check(false, "the edit anchor is in the source text")
        }
        let nsRange = NSRange(needleRange, in: text.string)
        tab.window.makeFirstResponder(text)
        let insertAt = NSRange(location: nsRange.location + nsRange.length, length: 0)
        text.setSelectedRange(insertAt)
        text.insertText(" Patched block.", replacementRange: insertAt)
        await tab.item.finishMarkdownPreviewUpdates()
        let patched = await waitUntil {
            guard preview.domPatchCount > patchesBefore else { return false }
            return await Self.previewText(preview).contains("Patched block.")
        }
        check(
            patched && preview.fullLoadCount == loadsBefore,
            "editing one paragraph patches DOM without full reload "
                + "(loads \(loadsBefore)->\(preview.fullLoadCount), "
                + "patches \(patchesBefore)->\(preview.domPatchCount))")
        let kept =
            await preview.evaluatePreviewScript(
                "return document.querySelector('#tp-md-content > :first-child')?.__tpKeep === true"
            ) as? Bool
        check(kept == true, "the patch leaves the unchanged blocks in place")
        let scrollAfter = await Self.previewScrollY(preview)
        check(
            abs(scrollAfter - scrollBefore) < MarkdownSmoke.scrollTolerance,
            "single-block DOM patch preserves scroll position (\(scrollBefore) -> \(scrollAfter))")

        guard let scrollView = text.enclosingScrollView else {
            return check(false, "the source text view sits in a scroll view")
        }
        let clip = scrollView.contentView
        let targetY = max(0, text.frame.height - clip.bounds.height - MarkdownSmoke.bottomMargin)
        clip.scroll(to: NSPoint(x: 0, y: targetY))
        scrollView.reflectScrolledClipView(clip)
        let previewFollowed = await waitUntil {
            await Self.previewScrollY(preview) > scrollAfter + MarkdownSmoke.scrollMinimumMove
        }
        let previewAfter = await Self.previewScrollY(preview)
        check(
            previewFollowed,
            "source scroll syncs the preview viewport (\(scrollAfter) -> \(previewAfter))")
        guard let paragraph = await verifyContentAddedAbove(check, tab: tab, preview: preview)
        else { return }
        await verifyScrollThroughWrappedLine(
            check, tab: tab, preview: preview, paragraph: paragraph)
    }

    /// Adds a long wrapped paragraph above the preview's viewport: the page must not scroll
    /// itself, which Split sync would send back to the source. Returns where it starts.
    private func verifyContentAddedAbove(
        _ check: (Bool, String) -> Void, tab: MarkdownSmokeTab, preview: MarkdownPreviewView
    ) async -> Int? {
        let text = tab.text
        let listStart = (text.string as NSString).range(of: "1. **Task**")
        guard listStart.location != NSNotFound, let scrollView = text.enclosingScrollView else {
            check(false, "the source has a place for a wrapped paragraph")
            return nil
        }
        let paragraph = String(
            repeating: "a long wrapped paragraph ", count: MarkdownSmoke.wrappedPhraseRepeats)
        let patchesBefore = preview.domPatchCount
        let insertAt = NSRange(location: listStart.location, length: 0)
        text.setSelectedRange(insertAt)
        text.insertText(paragraph + "\n\n", replacementRange: insertAt)
        // TextKit holds the shown lines in place when it next lays out the text added above
        // them. That is the source's own move, so it is made before the page's is looked at.
        tab.window.layoutIfNeeded()
        tab.window.displayIfNeeded()
        let sourceBeforePatch = scrollView.contentView.bounds.origin.y
        await tab.item.finishMarkdownPreviewUpdates()
        let patched = await waitUntil { preview.domPatchCount > patchesBefore }
        // Long enough for a scroll made by the patched page to reach the source.
        await settle(milliseconds: MarkdownSmoke.echoSettleMilliseconds)
        let sourceAfterPatch = scrollView.contentView.bounds.origin.y
        check(
            patched && sourceAfterPatch == sourceBeforePatch,
            "content added above the preview viewport doesn't move the source "
                + "(\(sourceBeforePatch) -> \(sourceAfterPatch))")
        return patched ? insertAt.location : nil
    }

    /// The preview keeps moving while the source scrolls through one wrapped line.
    private func verifyScrollThroughWrappedLine(
        _ check: (Bool, String) -> Void, tab: MarkdownSmokeTab, preview: MarkdownPreviewView,
        paragraph: Int
    ) async {
        let text = tab.text
        guard let scrollView = text.enclosingScrollView,
            let layout = text.textLayoutManager, let content = layout.textContentManager,
            let location = content.location(layout.documentRange.location, offsetBy: paragraph)
        else { return check(false, "locate the wrapped paragraph") }
        layout.ensureLayout(for: NSTextRange(location: location))
        guard let frame = layout.textLayoutFragment(for: location)?.layoutFragmentFrame
        else { return check(false, "lay out the wrapped paragraph") }

        let clip = scrollView.contentView
        var offsets: [Double] = []
        var sourceStayed = true
        for step in 0..<MarkdownSmoke.wrappedScrollSteps {
            let fraction = Double(step) / Double(MarkdownSmoke.wrappedScrollSteps)
            let targetY = text.textContainerOrigin.y + frame.minY + frame.height * fraction
            let previous = offsets.last
            clip.scroll(to: NSPoint(x: 0, y: targetY))
            scrollView.reflectScrolledClipView(clip)
            let sourceY = clip.bounds.origin.y
            _ = await waitUntil {
                let offset = await Self.previewScrollY(preview)
                return previous.map { offset > $0 } ?? true
            }
            offsets.append(await Self.previewScrollY(preview))
            sourceStayed = sourceStayed && clip.bounds.origin.y == sourceY
        }
        check(
            zip(offsets, offsets.dropFirst()).allSatisfy { $0 < $1 },
            "the preview advances at each step through a wrapped source line (\(offsets))")
        check(sourceStayed, "the preview's scroll doesn't move the source back")
    }

    static func previewScrollY(_ preview: MarkdownPreviewView) async -> Double {
        await preview.evaluatePreviewScript("return window.scrollY") as? Double ?? 0
    }
}
