/// The preview page's side of Split scroll sync (docs/spec/editors.md). A source position is
/// a 1-based line plus the fraction of that line scrolled past, as in
/// `TextModeViewController.topVisibleLine`. Both directions read one set of anchors, so a
/// position survives the round trip.
enum MarkdownScrollScript {
    /// Anchors are `[line, y]` pairs from one block's start to the next. A block's source
    /// lines cover its rendered height and the blank lines after it cover the gap below, so
    /// the preview keeps moving through both.
    private static let anchors = """
        const blocks = document.getElementById('tp-md-content')?.children ?? [];
        const startLine = i => i === 0 ? 1 : Number(blocks[i].dataset.line);
        const startY = i => i === 0 ? 0 : blocks[i].offsetTop;
        const anchors = i => {
            const block = blocks[i];
            const endLine = Number(block.dataset.endLine ?? block.dataset.line) + 1;
            const bottom = block.offsetTop + block.offsetHeight;
            const first = [startLine(i), startY(i)];
            if (i + 1 === blocks.length) return [first, [endLine, bottom]];
            const next = [startLine(i + 1), startY(i + 1)];
            return endLine < next[0] && bottom < next[1]
                ? [first, [endLine, bottom], next] : [first, next];
        };
        const lastBlockAtOrBefore = (position, value) => {
            let low = 0, high = blocks.length - 1;
            while (low < high) {
                const middle = (low + high + 1) >> 1;
                if (position(middle) <= value) low = middle; else high = middle - 1;
            }
            return low;
        };
        const interpolate = (points, from, to, value) => {
            let i = 1;
            while (i + 1 < points.length && points[i][from] < value) i++;
            const a = points[i - 1], b = points[i];
            const span = b[from] - a[from];
            const fraction = span > 0 ? Math.min(1, Math.max(0, (value - a[from]) / span)) : 0;
            return a[to] + (b[to] - a[to]) * fraction;
        };
        """

    /// Puts `line` at the top. Records where it landed, so the listener can tell its own
    /// scroll event from the user's, however many scrolls one event covers.
    private static let showLine = """
        if (blocks.length === 0) return;
        const points = anchors(lastBlockAtOrBefore(startLine, line));
        window.scrollTo(0, interpolate(points, 0, 1, line));
        window.__tpMdEchoY = window.scrollY;
        """

    /// Scrolls to the `line` argument, which a resize then keeps.
    static let scrollToLine = "window.__tpMdLine = line;\n" + anchors + showLine

    /// Posts the source position for every scroll the user makes in the page, and keeps
    /// the last position through a resize: the reflow is not the user's scroll. A page runs
    /// its resize listeners before the scroll events of the same frame.
    static let installListener = """
        if (window.__tpMdScrollInstalled) return;
        window.__tpMdScrollInstalled = true;
        window.addEventListener('scroll', () => {
            const y = window.scrollY;
            if (Math.abs(y - window.__tpMdEchoY) < 1) return;
            window.__tpMdEchoY = undefined;
        """ + anchors + """
                    if (blocks.length === 0) return;
                    const points = anchors(lastBlockAtOrBefore(startY, y));
                    window.__tpMdLine = interpolate(points, 1, 0, y);
                    window.webkit.messageHandlers.tpMdScroll.postMessage(window.__tpMdLine);
                }, { passive: true });
            window.addEventListener('resize', () => {
                const line = window.__tpMdLine;
                if (line === undefined) return;
            """ + anchors + showLine + """
            });
            """
}
