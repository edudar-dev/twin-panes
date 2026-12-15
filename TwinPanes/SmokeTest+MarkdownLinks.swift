import AppKit
import EditorKit
import TextEditKit
import WorkspaceKit

extension SmokeTest {
    func verifyLinkRouting(
        _ check: (Bool, String) -> Void, tab: MarkdownSmokeTab, preview: MarkdownPreviewView
    ) async {
        let (item, host) = (tab.item, tab.host)
        let slot = host.layout.slot(of: item.id) ?? .leftPanel

        // An anchor link scrolls the preview to its heading.
        _ = await preview.evaluatePreviewScript("window.scrollTo(0, 0); return true")
        let atTop = await waitUntil { await Self.previewScrollY(preview) == 0 }
        check(atTop, "the preview starts at the top before the anchor link is clicked")
        check(
            await Self.clickPreviewLink("target", in: preview), "the anchor link is in the preview")
        let anchored = await waitUntil { await Self.previewScrollY(preview) > 0 }
        check(anchored, "clicking an anchor link scrolls the preview to its heading")

        // An external link exposes its URL and is left unclicked: following it would open a browser.
        let remote =
            await preview.evaluatePreviewScript(
                "return Array.from(document.querySelectorAll('a'))"
                    + ".find(a => a.textContent === 'the guide')?.getAttribute('href') ?? ''")
            as? String
        check(
            remote == "https://example.com", "the external link keeps its URL (\(remote ?? "nil"))")

        // A relative link into the granted folder opens in the same panel, once.
        let tabCountBefore = host.layout.items(in: slot).count
        host.layout.select(item.id)
        check(
            await Self.clickPreviewLink("sibling", in: preview),
            "the relative link is in the preview")
        let opened = await waitUntil { host.layout.items(in: slot).count == tabCountBefore + 1 }
        let sibling = host.layout.selectedItem(in: slot) as? EditorItem
        check(
            opened && sibling?.url.lastPathComponent == "sibling.md",
            "clicking a granted relative link opens its file in the same panel")
        host.layout.select(item.id)
        check(await Self.clickPreviewLink("sibling", in: preview), "the relative link clicks again")
        let refocused = await waitUntil {
            (host.layout.selectedItem(in: slot) as? EditorItem)?.id == sibling?.id
        }
        check(
            refocused && host.layout.items(in: slot).count == tabCountBefore + 1,
            "clicking the link again focuses the open tab instead of opening another")
        if let sibling {
            sibling.willClose()
            host.layout.remove(sibling.id)
        }
        host.layout.select(item.id)

        await verifyUngrantedLink(check, tab: tab)
    }

    /// A link from a document outside every grant reports the missing access in the status line.
    private func verifyUngrantedLink(_ check: (Bool, String) -> Void, tab: MarkdownSmokeTab) async {
        let outsideDoc = tab.workDir.appendingPathComponent("outside.md")
        do {
            try Data("# Outside\n\n[missing](missing-grant.md)\n".utf8).write(to: outsideDoc)
        } catch {
            return check(false, "write the ungranted link fixture")
        }
        guard let outside = app.openFile(outsideDoc, in: tab.host) else {
            return check(false, "open the ungranted link fixture")
        }
        defer {
            outside.willClose()
            tab.host.layout.remove(outside.id)
            tab.host.layout.select(tab.item.id)
        }
        await outside.finishTextLoad()
        outside.setMarkdownLayout(.split)
        await outside.finishMarkdownPreviewUpdates()
        guard
            let preview = Self.firstSubview(
                ofType: MarkdownPreviewView.self, in: outside.viewController.view)
        else { return check(false, "the ungranted link fixture opens a preview") }
        await preview.waitForPageLoad()
        check(
            await Self.clickPreviewLink("missing", in: preview),
            "the ungranted link is in the preview")
        let reported = await waitUntil {
            self.status(of: tab.host).contains("Missing folder access")
        }
        check(
            reported, "an ungranted relative link reports missing access: \(status(of: tab.host))")
    }

    /// Clicks the link whose text is `label`, the way a click in the page does.
    static func clickPreviewLink(
        _ label: String, in preview: MarkdownPreviewView
    ) async
        -> Bool
    {
        await preview.evaluatePreviewScript(
            "const a = Array.from(document.querySelectorAll('a'))"
                + ".find(a => a.textContent === '\(label)');"
                + "if (!a) return false; a.click(); return true") as? Bool ?? false
    }
}
