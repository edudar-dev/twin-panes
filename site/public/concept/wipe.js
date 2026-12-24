// The handle a touch screen wipes X-ray across the window with: the app to its left, the
// blueprint to its right. Dragged to the left side it locks X-ray, and to the right it goes.

/** A finger that moves this far or less has tapped the handle, which does nothing. */
export const SLOP_PX = 6;
/** Let go this near a side, the handle goes to it. */
export const SNAP_PX = 44;
/** How long the copy stays once it isn't needed, while X-ray's own colors fade in over 140 ms. */
export const LINGER_MS = 160;

/**
 * The wipe over a window `width()` pixels wide. It marks `root` with `data-wipe` and `--wipe`,
 * the app's share of the window, and draws `sources` in `twin` while the blueprint shows beside
 * the app. `isLocked` and `toggleLock` are X-ray's, and `onShow` hears of the copy's start.
 *
 * `press`, `move` and `release` take the handle's pointer events, `follow` hears of X-ray
 * locking and unlocking, `close` leaves the app alone and `showing` says if the copy is in use.
 */
export function createWipe({ root, twin, sources, width, isLocked, toggleLock, onShow }) {
  let share = 1, copying = false, leaving = 0;
  /** The finger on the handle: where it came down, and whether it has moved off. */
  let drag = null;

  function set(next) {
    share = next;
    root.style.setProperty('--wipe', `${share * 100}%`);
    // Locked, X-ray is the page's own look, and there is nothing to copy.
    const needed = share < 1 && !isLocked();
    root.toggleAttribute('data-wipe', needed);
    if (needed === copying) return;
    copying = needed;
    if (!needed) {
      leaving = setTimeout(twin.clear, LINGER_MS);
      return;
    }
    clearTimeout(leaving);
    sources.forEach((source) => twin.draw(source));
    onShow();
  }

  return {
    press(event) {
      drag = { from: event.clientX, moved: false };
    },

    move(event) {
      if (!drag || (!drag.moved && Math.abs(event.clientX - drag.from) <= SLOP_PX)) return;
      drag.moved = true;
      // X-ray is locked again only if the handle is let go at the left side.
      if (isLocked()) toggleLock();
      set(Math.min(Math.max(event.clientX / width(), 0), 1));
    },

    release() {
      const moved = drag?.moved;
      drag = null;
      if (!moved) return;
      const x = share * width();
      if (x >= width() - SNAP_PX) set(1);
      else if (x <= SNAP_PX) {
        set(0);
        if (!isLocked()) toggleLock();
      }
    },

    follow: (locked) => set(locked ? 0 : 1),
    close: () => set(1),
    showing: () => copying
  };
}
