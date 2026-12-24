// The card with more about a part and a link to its source. It opens when the pointer stays on
// the part or its tag, when the tag takes the keyboard and when the tag is pressed or tapped.

import { cardSpot } from './placement.js';

const SOURCE_AT = 'https://github.com/edudar-dev/twin-panes/blob/main/';
/** How long the pointer stays before the card opens or goes, so that passing over does neither. */
const STAY_MS = 250;

function element(tag, className, parent) {
  const made = document.createElement(tag);
  made.className = className;
  parent.append(made);
  return made;
}

/** The card and the frame that marks its part, both hidden. */
function drawCard(layer) {
  const frame = element('div', 'xray-lit', layer);
  const card = element('div', 'xray-card', layer);
  card.id = 'xray-card';
  card.setAttribute('role', 'group');
  const name = element('b', '', card);
  const details = element('p', '', card);
  const link = element('a', '', card);
  link.textContent = 'Source on GitHub';
  link.target = '_blank';
  link.rel = 'noopener';
  frame.hidden = card.hidden = true;
  return { frame, card, name, details, link };
}

/** Fills the card with a part's details and puts it after its tag, where Tab finds its link. */
function fill({ card, name, details, link }, part, tag) {
  name.textContent = part.name;
  details.textContent = part.details;
  link.href = SOURCE_AT + part.source;
  card.setAttribute('aria-label', part.name);
  tag.setAttribute('aria-expanded', 'true');
  tag.setAttribute('aria-controls', card.id);
  tag.after(card);
}

/** Puts the frame around the part and the card by its tag. */
function place({ frame, card }, { tag, rect }) {
  Object.assign(frame.style, { left: `${rect.x}px`, top: `${rect.y}px`, width: `${rect.width}px`, height: `${rect.height}px` });
  const bounds = document.querySelector('.app-shell').getBoundingClientRect();
  const spot = cardSpot(tag.getBoundingClientRect(), { width: card.offsetWidth, height: card.offsetHeight }, bounds);
  Object.assign(card.style, { left: `${spot.x}px`, top: `${spot.y}px` });
}

/**
 * Opens the details of the parts that `tags` draws in `layer`, while `isOn` says X-ray is.
 * `close` shuts the card and `update` keeps it by its tag after the tags are drawn again.
 */
export function createDetails(layer, tags, isOn) {
  const drawn = drawCard(layer);
  let open = null;
  /** What the pointer has come to, a part or none, and the wait for it to stay there. */
  let next = null, staying = 0;

  function settle() {
    clearTimeout(staying);
    staying = 0;
  }

  function close() {
    settle();
    tags.sight(open)?.tag.setAttribute('aria-expanded', 'false');
    open = null;
    drawn.card.hidden = drawn.frame.hidden = true;
  }

  function show(part) {
    const sight = part && tags.sight(part);
    if (!sight) return close();
    if (part !== open) close();
    open = part;
    settle();
    fill(drawn, part, sight.tag);
    drawn.card.hidden = drawn.frame.hidden = false;
    place(drawn, sight);
  }

  /** The pointer is over `target`: opens its part's card, or shuts the open one, once it stays. */
  function point(target) {
    // Moving the card while its link has the keyboard would drop the focus.
    if (drawn.card.contains(target) || drawn.card.contains(document.activeElement)) return settle();
    const part = tags.partOf(target);
    if (part === open) return settle();
    // The keyboard's card stays while the pointer is on nothing.
    if (!part && layer.contains(document.activeElement)) return settle();
    if (staying && part === next) return;
    settle();
    next = part;
    staying = setTimeout(() => (part ? show(part) : close()), STAY_MS);
  }

  // Followed by its moves: the pointer may be on the part already when X-ray comes on.
  window.addEventListener('pointermove', (event) => {
    if (isOn() && event.pointerType !== 'touch') point(event.target);
  }, { passive: true });
  window.addEventListener('pointerdown', (event) => {
    if (open && !layer.contains(event.target)) close();
  }, { capture: true, passive: true });
  layer.addEventListener('click', (event) => {
    if (event.target.closest('.xray-tag')) show(tags.partOf(event.target));
  });
  layer.addEventListener('focusin', (event) => {
    if (event.target.closest('.xray-tag')) show(tags.partOf(event.target));
    // The keyboard has reached the card: a pointer on its way elsewhere no longer counts.
    else settle();
  });
  layer.addEventListener('focusout', (event) => {
    // A press on the card's own text takes the focus nowhere.
    if (event.relatedTarget && !layer.contains(event.relatedTarget)) close();
  });

  return {
    close,
    update() {
      if (!open) return;
      const sight = tags.sight(open);
      if (!sight) return close();
      place(drawn, sight);
    }
  };
}
