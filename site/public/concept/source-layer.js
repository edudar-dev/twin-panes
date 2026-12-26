// X-ray's layer over a Markdown page: each block as the source it was written as, in the block's
// own place, so that nothing moves. Pointed at, or tapped, a block shows its bytes. It's drawn
// inside what scrolls, and only once X-ray needs it. What it holds is in source.js.
import { enc } from '../formats.js';
import { blocksOf, bytesHtml, sourceHtml } from './source.js';

/** The source's largest and smallest type, in pixels: a block's text shrinks until it fits. */
const TYPE = { most: 12.5, least: 6.5, step: 0.5 };
const LINE_HEIGHT = 1.5;
/** For text too long at its smallest, such as the bytes of a link with a long address. */
const TIGHT_LINE_HEIGHT = 1.15;
/** The least and most a line of a list or table takes, where it can stand by its row. */
const ROW_PX = { least: 12, most: 30 };
/** How far a text may reach past its box before it counts as too large. */
const SLACK_PX = 2;

const px = (value) => `${value}px`;

function shrink(text, height) {
  let size = TYPE.most;
  text.style.fontSize = px(size);
  while (size > TYPE.least && text.scrollHeight > height + SLACK_PX) {
    size -= TYPE.step;
    text.style.fontSize = px(size);
  }
  if (text.scrollHeight > height + SLACK_PX) text.style.lineHeight = TIGHT_LINE_HEIGHT;
  // Rather than lose its end, what still doesn't fit runs past the block.
  if (text.scrollHeight > height + SLACK_PX) text.classList.add('spills');
}

/** Puts each line of a list or table by its row, unless the lines wrap. */
function spread(text, lines, height) {
  text.style.fontSize = px(TYPE.most);
  text.style.lineHeight = px(Math.min(Math.max(height / lines, ROW_PX.least), ROW_PX.most));
  if (text.scrollHeight > height + SLACK_PX) text.style.lineHeight = LINE_HEIGHT;
}

/** Code is the same in both layers, so it stays where it was, with its fences in the margin. */
function overCode(text, element) {
  const own = getComputedStyle(element);
  const line = parseFloat(own.lineHeight) || parseFloat(own.fontSize) * LINE_HEIGHT, border = parseFloat(own.borderTopWidth);
  Object.assign(text.style, {
    fontFamily: own.fontFamily, fontSize: own.fontSize, fontWeight: own.fontWeight, lineHeight: px(line),
    whiteSpace: own.whiteSpace, overflowWrap: own.overflowWrap,
    // A drawing's lines don't wrap, so its source scrolls as the page's does.
    overflow: own.whiteSpace === 'pre' ? 'auto hidden' : 'visible',
    inset: `${parseFloat(own.paddingTop) + border - line}px ${parseFloat(own.paddingRight) + border}px auto ${parseFloat(own.paddingLeft) + border}px`
  });
}

/** A block's source and bytes, drawn over `element`, whose links the source's lead on. */
function drawBlock(layer, block, element, box) {
  const bytes = enc.encode(block.text);
  const drawn = document.createElement('div');
  drawn.className = `source-block source-${block.kind}`;
  drawn.innerHTML = `<span class="source-at" aria-hidden="true">0x${block.offset.toString(16).toUpperCase().padStart(4, '0')} · ${bytes.length.toLocaleString('en-US')} bytes</span>` +
    `<pre class="source-text">${sourceHtml(block)}</pre><pre class="source-bytes" aria-hidden="true">${bytesHtml(bytes)}</pre>`;
  Object.assign(drawn.style, { left: px(box.left), top: px(box.top), width: px(box.width), height: px(box.height) });
  layer.append(drawn);

  const [text, raw] = drawn.querySelectorAll('pre'), lines = block.text.split('\n').length;
  shrink(raw, box.height);
  if (block.kind === 'code') overCode(text, element);
  else {
    if (lines > 1) spread(text, lines, box.height);
    shrink(text, box.height);
  }

  const links = element.querySelectorAll('a'), labels = text.querySelectorAll('a');
  labels.forEach((link, i) => {
    // Without a link of the page for each, there is no telling where one leads.
    if (links.length !== labels.length) return link.removeAttribute('href');
    link.href = links[i].getAttribute('href');
    link.addEventListener('click', (event) => {
      // A new tab or window opens the address, as for any link.
      if (event.metaKey || event.ctrlKey || event.shiftKey) return;
      event.preventDefault();
      links[i].click();
    });
  });
}

/** A finger can't point, so its tap shows a block's bytes, and hides the last one's. */
function toggleOnTap(layer) {
  layer.addEventListener('click', ({ target }) => {
    if (!matchMedia('(hover: none)').matches || target.closest('a')) return;
    const tapped = target.closest('.source-block');
    for (const block of layer.children) block.classList.toggle('on', block === tapped && !block.classList.contains('on'));
  });
}

/**
 * The layer for the page's preview, while `isNeeded` says that X-ray is on or partly shown.
 * `show` takes the Markdown text the preview was just drawn from, and `refresh` draws the layer
 * on the next frame if the page is a new one or has a new width.
 */
export function createSourceLayer(isNeeded) {
  let source = '', drawnWidth = 0, waiting = false;

  function draw() {
    const page = document.querySelector('#preview-scroll .preview-container');
    const view = page?.querySelector('.md-view');
    const from = page?.getBoundingClientRect();
    if (!view || !from.width) return;
    const last = page.querySelector('.source-layer');
    if (last && drawnWidth === from.width) return;
    last?.remove();
    drawnWidth = from.width;

    const blocks = blocksOf(source), elements = [...view.children];
    // Without a block for each element, the page stays as it is.
    if (blocks.length !== elements.length) return;
    const layer = document.createElement('div');
    layer.className = 'source-layer';
    page.append(layer);
    toggleOnTap(layer);
    blocks.forEach((block, i) => {
      // A picture stays: it has no more to show in its place.
      if (elements[i].querySelector('img')) return;
      const { left, top, width, height } = elements[i].getBoundingClientRect();
      drawBlock(layer, block, elements[i], { left: left - from.left, top: top - from.top, width, height });
    });
  }

  function refresh() {
    if (waiting || !isNeeded()) return;
    waiting = true;
    requestAnimationFrame(() => {
      waiting = false;
      draw();
    });
  }

  return {
    show(text) {
      source = text;
      refresh();
    },
    refresh
  };
}
