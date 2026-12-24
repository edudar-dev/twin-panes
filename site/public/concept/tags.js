// X-ray's tags on the screen: a dot on each part in sight, and a label joined to it by a line.
// What they say is in parts.js and where they go in placement.js; this measures and draws.

import { dotOn, placeTags } from './placement.js';

const SVG = 'http://www.w3.org/2000/svg';
/** A part smaller than this is out of sight, scrolled or squeezed away. */
const LEAST_SEEN = 6;
/**
 * What no tag may cover: the title bar, the window's controls, X-Ray's among them, which panel
 * is the active one, and what X-ray says in place.
 */
const KEPT = '.toolbar, .app-shell button, .focus-pill, .pane-footer .swap-xray, #xray-window-facts, .banner-frame > .xray-facts';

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

/** A part's drawing: its label, and the line and dot that join it to the part. */
function drawingOf({ name, says }, layer, leaders) {
  const tag = document.createElement('div');
  tag.className = 'xray-tag';
  tag.append(document.createElement('b'), document.createElement('span'));
  const [full, what] = tag.children;
  full.textContent = name;
  what.textContent = says;
  const line = document.createElementNS(SVG, 'line');
  line.setAttribute('pathLength', '1');
  const dot = document.createElementNS(SVG, 'circle');
  dot.setAttribute('r', '2.5');
  layer.append(tag);
  leaders.append(line, dot);
  // A command keeps its own name, and a class drops its module, where room is short.
  const short = name.replace(/^([A-Z]\w*\.|[a-z]+\.|scripts\/)/, '');
  return { tag, line, dot, names: [name, short] };
}

/** Sets the label to its full text or its short one, and says how large that is. */
function sized({ tag, names }, size) {
  tag.classList.toggle('short', size > 0);
  tag.firstChild.textContent = names[size];
  return { width: tag.offsetWidth, height: tag.offsetHeight };
}

function show({ tag, line, dot }, on) {
  for (const element of [tag, line, dot]) element.toggleAttribute('hidden', !on);
}

/** Puts a label at its spot, its dot on its part and the line between them. */
function position(drawing, dot, { box, size, end }) {
  sized(drawing, size);
  drawing.tag.style.transform = `translate(${box.x}px, ${box.y}px)`;
  for (const [name, value] of Object.entries({ x1: dot.x, y1: dot.y, x2: end.x, y2: end.y })) {
    drawing.line.setAttribute(name, value);
  }
  drawing.dot.setAttribute('cx', dot.x);
  drawing.dot.setAttribute('cy', dot.y);
}

/**
 * Draws the tags of `parts` in `layer`, which holds an `svg` for their lines. Returns a function
 * that draws them again on the next frame, for when anything under them may have moved.
 */
export function createTags(layer, parts) {
  const leaders = layer.querySelector('svg');
  const drawings = new Map(parts.map(part => [part, drawingOf(part, layer, leaders)]));
  let waiting = false;

  /**
   * The parts in sight, each with its dot and label sizes as `placeTags` takes them, and the
   * dialogs among them. The labels of the others are hidden.
   */
  function partsInSight(modal) {
    const dots = [], inSight = [], sheets = [];
    for (const part of parts) {
      const elements = Array.from(document.querySelectorAll(part.on)).filter(el => !modal || modal.contains(el));
      const rect = seenTogether(elements);
      const dot = rect && dotOn(rect, part.at, dots);
      const drawing = drawings.get(part);
      show(drawing, Boolean(dot));
      if (!dot) continue;
      dots.push(dot);
      inSight.push({ drawing, dot, above: part.above, fromDot: part.fromDot, sizes: [sized(drawing, 0), sized(drawing, 1)] });
      if (elements[0].matches('.modal-sheet')) sheets.push(rect);
    }
    return { inSight, sheets };
  }

  function draw() {
    // Over an open dialog, only the dialog's parts are in reach.
    const modal = document.querySelector('.modal-backdrop.open');
    layer.classList.toggle('over-modal', Boolean(modal));
    const { inSight, sheets } = partsInSight(modal);
    // The mock's window, which a wide screen has desk around.
    const bounds = document.querySelector('.app-shell').getBoundingClientRect();
    const kept = Array.from(document.querySelectorAll(KEPT), el => seenTogether([el])).filter(Boolean);
    // A dialog's tag stands outside it, so the dialog is kept clear too.
    placeTags(inSight, bounds, [...kept, ...sheets]).forEach((spot, i) => {
      const { drawing, dot } = inSight[i];
      if (spot) position(drawing, dot, spot);
      else show(drawing, false);
    });
  }

  return function redraw() {
    if (waiting) return;
    waiting = true;
    requestAnimationFrame(() => {
      waiting = false;
      draw();
    });
  };
}
