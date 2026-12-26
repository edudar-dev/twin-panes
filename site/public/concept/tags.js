// X-ray's tags on the screen: a dot on each part in sight, and a label joined to it by a line.
// Each is a button, down to a small ring where no label fits. What they say is in parts.js and
// where they go in placement.js; this measures and draws.

import { dotOn, placeTags } from './placement.js';

const SVG = 'http://www.w3.org/2000/svg';
/** The ring that stands for a label with no room, as the stylesheet draws it. */
const RING = { width: 18, height: 18 };
/** Its index among a tag's sizes, after the full label and the short one. */
const RING_SIZE = 2;
/** A part smaller than this is out of sight, scrolled or squeezed away. */
const LEAST_SEEN = 6;
/**
 * What no tag may cover: the title bar, the window's controls, X-Ray's among them, which panel
 * is the active one, and what X-ray says in place.
 */
const KEPT = '.toolbar, .app-shell button, .xray-fab, .wipe-grip, .focus-pill, .pane-footer .swap-xray, #xray-window-facts, .banner-frame > .xray-facts, .file-row.selected';

/** Below this width the page is laid out for a phone, as in the style sheet. */
const PHONE_WIDTH = 780;

/** The parts as this window has them, in the order they choose their places. */
function partsFor(parts, width) {
  if (width >= PHONE_WIDTH) return parts.map((part) => ({ part, shape: part }));
  const shaped = parts.map((part) => ({ part, shape: { ...part, ...part.phone } }));
  // The lanes are the same on every screen, so the others go around them.
  return [...shaped.filter(({ shape }) => shape.lane), ...shaped.filter(({ shape }) => !shape.lane)];
}

/** What of an element shows: its rectangle within the window and whatever clips it. */
function seen(element) {
  let { left, top, right, bottom } = element.getBoundingClientRect();
  for (let box = element.parentElement; box && box !== document.body; box = box.parentElement) {
    if (getComputedStyle(box).overflow === 'visible') continue;
    const clip = box.getBoundingClientRect();
    left = Math.max(left, clip.left);
    top = Math.max(top, clip.top);
    right = Math.min(right, clip.right);
    bottom = Math.min(bottom, clip.bottom);
  }
  left = Math.max(left, 0);
  top = Math.max(top, 0);
  right = Math.min(right, window.innerWidth);
  bottom = Math.min(bottom, window.innerHeight);
  return right - left < LEAST_SEEN || bottom - top < LEAST_SEEN ? null : { left, top, right, bottom };
}

/** The rectangle around what shows of the elements, as one part, or null. */
function seenTogether(elements) {
  const rects = Array.from(elements, seen).filter(Boolean);
  if (!rects.length) return null;
  const x = Math.min(...rects.map(r => r.left)), y = Math.min(...rects.map(r => r.top));
  return { x, y, width: Math.max(...rects.map(r => r.right)) - x, height: Math.max(...rects.map(r => r.bottom)) - y };
}

/**
 * All of a part that scrolls with a page, once its dot is in sight. Measured by what shows, its
 * tag would slide along it as it scrolls into view.
 */
function wholeInPage(element, at) {
  const view = element?.closest('#preview-scroll')?.getBoundingClientRect(), rect = element?.getBoundingClientRect();
  if (!view || !rect.width) return null;
  const y = rect.top + rect.height * at[1];
  return y < view.top + LEAST_SEEN || y > view.bottom - LEAST_SEEN ? null : { x: rect.left, y: rect.top, width: rect.width, height: rect.height };
}

/** A part's drawing: its label, and the line and dot that join it to the part. */
function drawingOf({ name, says }, leaders) {
  const tag = document.createElement('button');
  tag.type = 'button';
  tag.className = 'xray-tag';
  tag.setAttribute('aria-expanded', 'false');
  tag.append(document.createElement('b'), document.createElement('span'));
  const [full, what] = tag.children;
  full.textContent = name;
  what.textContent = says;
  const line = document.createElementNS(SVG, 'line');
  line.setAttribute('pathLength', '1');
  const dot = document.createElementNS(SVG, 'circle');
  dot.setAttribute('r', '2.5');
  leaders.append(line, dot);
  // A command keeps its own name, and a class drops its module, where room is short.
  const short = name.replace(/^([A-Z]\w*\.|[a-z]+\.|scripts\/)/, '');
  return { tag, line, dot, names: [name, short] };
}

/** Sets the label to its full text or its short one, and says how large that is. */
function sized({ tag, names }, size) {
  tag.classList.remove('bare');
  tag.classList.toggle('short', size > 0);
  tag.firstChild.textContent = names[size];
  return { width: tag.offsetWidth, height: tag.offsetHeight };
}

/** A label's sizes to try, fullest first: null for one that its part isn't to take. */
function sizesOf(drawing, { isShort, isBare }) {
  const [full, short] = [sized(drawing, 0), sized(drawing, 1)];
  return [isShort || isBare ? null : full, isBare ? null : short];
}

function show({ tag, line, dot }, on) {
  for (const element of [tag, line, dot]) element.toggleAttribute('hidden', !on);
}

/** Puts a label at its spot, its dot on its part and the line between them. */
function position(drawing, dot, { box, size, end }) {
  if (size === RING_SIZE) drawing.tag.classList.add('bare');
  else sized(drawing, size);
  drawing.tag.style.transform = `translate(${box.x}px, ${box.y}px)`;
  for (const [name, value] of Object.entries({ x1: dot.x, y1: dot.y, x2: end.x, y2: end.y })) {
    drawing.line.setAttribute(name, value);
  }
  drawing.dot.setAttribute('cx', dot.x);
  drawing.dot.setAttribute('cy', dot.y);
}

/**
 * Draws the tags of `parts` in `layer`, which holds an `svg` for their lines. Their buttons
 * stand in the order of the ids in `order`, and `onDrawn` hears of each drawing.
 *
 * `redraw` draws them again on the next frame, for when anything under them may have moved.
 * `partOf` tells which part an element is, or is in, and `sight` gives a part's button and
 * rectangle, or null out of sight.
 */
export function createTags(layer, parts, { order, onDrawn }) {
  const leaders = layer.querySelector('svg');
  const drawings = new Map(parts.map(part => [part, drawingOf(part, leaders)]));
  layer.append(...order.map(id => drawings.get(parts.find(part => part.id === id)).tag));
  const sights = new Map();
  let waiting = false;

  /**
   * The parts in sight, each with its dot and label sizes as `placeTags` takes them, and the
   * dialogs among them. The labels of the others are hidden.
   */
  function partsInSight(modal) {
    const dots = [], inSight = [], sheets = [];
    for (const { part, shape } of partsFor(parts, window.innerWidth)) {
      const elements = Array.from(document.querySelectorAll(part.on)).filter(el => !modal || modal.contains(el));
      const rect = part.isInPage ? wholeInPage(elements[0], part.at) : seenTogether(elements);
      const dot = rect && dotOn(rect, part.at, dots);
      const drawing = drawings.get(part);
      show(drawing, Boolean(dot));
      if (!dot) continue;
      dots.push(dot);
      inSight.push({ ...shape, part, rect, drawing, dot, sizes: sizesOf(drawing, shape), ring: RING });
      if (elements[0].matches('.modal-sheet')) sheets.push(rect);
    }
    return { inSight, sheets };
  }

  function draw() {
    // Over an open dialog, only the dialog's parts are in reach.
    const modal = document.querySelector('.modal-backdrop.open');
    layer.classList.toggle('over-modal', Boolean(modal));
    sights.clear();
    const { inSight, sheets } = partsInSight(modal);
    // The mock's window, which a wide screen has desk around.
    const bounds = document.querySelector('.app-shell').getBoundingClientRect();
    const kept = Array.from(document.querySelectorAll(KEPT), el => seenTogether([el])).filter(Boolean);
    const text = Array.from(document.querySelectorAll('.source-ink'), el => seenTogether([el])).filter(Boolean);
    // A phone has little else than text, so there a tag may cover some where it finds no blank.
    const [clear, spared] = window.innerWidth < PHONE_WIDTH ? [kept, text] : [[...kept, ...text], []];
    // A dialog's tag stands outside it, so the dialog is kept clear too.
    placeTags(inSight, bounds, [...clear, ...sheets], spared).forEach((spot, i) => {
      const { part, rect, drawing, dot } = inSight[i];
      if (!spot) return show(drawing, false);
      position(drawing, dot, spot);
      // Only a part with a tag to press or point at opens a card.
      sights.set(part, { tag: drawing.tag, rect });
    });
    onDrawn();
  }

  return {
    redraw() {
      if (waiting) return;
      waiting = true;
      requestAnimationFrame(() => {
        waiting = false;
        draw();
      });
    },
    partOf(element) {
      const tag = element.closest('.xray-tag');
      if (tag) return parts.find(part => drawings.get(part).tag === tag);
      // Of parts one inside the other, the innermost.
      let inner = null, found = null;
      for (const part of parts) {
        if (part.isTagOnly) continue;
        const match = element.closest(part.on);
        if (match && (!found || found.contains(match))) [inner, found] = [part, match];
      }
      return inner;
    },
    sight: part => sights.get(part) ?? null,
    /** The shown tag whose button holds the point, or null. */
    at(x, y) {
      return Array.from(layer.querySelectorAll('.xray-tag')).find((tag) => {
        if (tag.hasAttribute('hidden')) return false;
        const { left, top, right, bottom } = tag.getBoundingClientRect();
        return x >= left && x < right && y >= top && y < bottom;
      }) ?? null;
    }
  };
}
