// Unseen marks on X-ray's source for its tags: where the text is, which they keep off, and the
// headings that have a tag of their own.
import { TOPIC_PARTS } from './page-parts.js';

/** Text on one line can start this many pixels apart, in its different styles. */
const SAME_LINE_PX = 5;
/** Room between a heading and its tag's dot. */
const DOT_ROOM_PX = 6;

function mark(layer, { left, top, right, bottom }, className) {
  const origin = layer.getBoundingClientRect(), made = document.createElement('i');
  made.className = className;
  Object.assign(made.style, {
    left: `${left - origin.left}px`, top: `${top - origin.top}px`, width: `${right - left}px`, height: `${bottom - top}px`
  });
  layer.append(made);
  return made;
}

/** The rectangle around some others. */
const around = (rects) => ({
  left: Math.min(...rects.map((r) => r.left)), top: Math.min(...rects.map((r) => r.top)),
  right: Math.max(...rects.map((r) => r.right)), bottom: Math.max(...rects.map((r) => r.bottom))
});

function linesOf(text) {
  const range = document.createRange(), lines = [];
  range.selectNodeContents(text);
  for (const rect of range.getClientRects()) {
    if (!rect.width) continue;
    const last = lines.at(-1);
    if (last && Math.abs(last.top - rect.top) < SAME_LINE_PX) lines[lines.length - 1] = around([last, rect]);
    else lines.push(rect);
  }
  return lines;
}

/** Marks a block's text, and its tag's place if it's the heading of a topic. */
export function markText(layer, text, { kind, text: source }) {
  const lines = linesOf(text);
  if (!lines.length) return;
  // The last line is often short, and leaves room beside it.
  for (const rows of [lines.slice(0, -1), lines.slice(-1)]) if (rows.length) mark(layer, around(rows), 'source-ink');
  const heading = source.replace(/^#+ /, '').trim();
  const topic = kind === 'heading' && TOPIC_PARTS.find(({ headings }) => headings.includes(heading));
  if (!topic) return;
  const { left, top, right, bottom } = lines[0];
  mark(layer, { left, top, right: right + DOT_ROOM_PX, bottom }, 'source-topic').dataset.part = topic.id;
}
