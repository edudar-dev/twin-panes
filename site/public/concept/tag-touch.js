// X-ray's tags under a finger. A tag lies over the window, not inside what it labels, so a finger
// that lands on one has nothing to scroll. For a finger the tags take no touches, and it scrolls
// what is under them; a tap on one is heard here, from the page's touch events.

import { SLOP_PX } from './wipe.js';

/**
 * The tags drawn in `layer`, whose button at a point `tagAt` gives. `pointer` hears which kind of
 * pointer is in use, as a mouse or a pen presses the tags itself, and `press`, `move` and
 * `release` take the page's touch events.
 */
export function createTagTouch({ layer, tagAt }) {
  let seeThrough = false;
  /** The tag a finger came down on, and where, until the finger shows that it isn't tapping. */
  let tap = null;

  function stray([finger]) {
    if (tap && Math.hypot(finger.clientX - tap.x, finger.clientY - tap.y) > SLOP_PX) tap = null;
  }

  return {
    pointer({ pointerType }) {
      seeThrough = pointerType === 'touch';
      layer.classList.toggle('see-through', seeThrough);
    },

    press(event) {
      const [finger] = event.touches;
      // The open card lies over the tags and takes its own touches. The first finger after a mouse
      // still lands on a tag itself, and its click would go to what's under, see-through by then.
      const tag = seeThrough && event.touches.length === 1 && !event.target.closest('.xray-card')
        && tagAt(finger.clientX, finger.clientY);
      tap = tag ? { tag, x: finger.clientX, y: finger.clientY } : null;
    },

    move(event) {
      stray(event.touches);
    },

    release(event) {
      stray(event.changedTouches);
      if (!tap) return;
      const { tag } = tap;
      tap = null;
      // The tap was the tag's: no click is to be made of it for what's under.
      if (event.cancelable) event.preventDefault();
      tag.focus({ preventScroll: true });
      tag.click();
    }
  };
}
