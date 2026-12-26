// The handle a touch screen wipes X-ray across the window with: the app to its left, the
// blueprint to its right. Dragged to the left side it locks X-ray, and to the right it goes. On a
// phone the handle is X-Ray's button.

/** A finger that goes this far sideways or less has tapped the handle, which does nothing. */
export const SLOP_PX = 6;
/** Let go this near a side, the handle goes to it. */
export const SNAP_PX = 44;
/** How long the copy stays once it isn't needed, while X-ray's own colors fade in over 140 ms. */
export const LINGER_MS = 160;

/**
 * The wipe over a window `width()` pixels wide. It marks `root` with `data-wipe` and `--wipe`,
 * the app's share of the window, and draws `sources` in `twin` while the blueprint shows beside
 * the app. `grip()` is where the handle's grip is, `isButton` says if that grip is a button,
 * which keeps its taps, `isLocked` and `toggleLock` are X-ray's, and `onShow` hears of the
 * copy's start.
 *
 * `press`, `move` and `release` take the page's touch events, and keep from the browser only
 * those of a finger that leaves the grip sideways, or that taps a grip which is no button: such
 * a grip takes no touches of its own, or a finger couldn't scroll what's under it. `holds` says
 * if a point is on the grip, `follow` hears of X-ray locking and unlocking, `close` leaves the
 * app alone and `showing` says if the copy is in use.
 */
export function createWipe({ root, twin, sources, width, grip, isButton, isLocked, toggleLock, onShow }) {
  let share = 1, copying = false, leaving = 0;
  /** The finger on the grip: where it came down, whether it has gone sideways and how far off. */
  let drag = null;

  function holds({ clientX, clientY }) {
    const { left, right, top, bottom } = grip();
    return clientX >= left && clientX < right && clientY >= top && clientY < bottom;
  }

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
    holds,

    press(event) {
      const [finger] = event.touches;
      drag = event.touches.length === 1 && holds(finger)
        ? { x: finger.clientX, y: finger.clientY, sideways: false, moved: false }
        : null;
    },

    move(event) {
      if (!drag) return;
      const [finger] = event.touches;
      const across = Math.abs(finger.clientX - drag.x), down = Math.abs(finger.clientY - drag.y);
      if (!drag.sideways) {
        if (!across && !down) return;
        // The browser scrolls, or doesn't, by what is done with a finger's first move.
        if (down >= across) {
          drag = null;
          return;
        }
        drag.sideways = true;
      }
      event.preventDefault();
      if (!drag.moved && across <= SLOP_PX) return;
      drag.moved = true;
      // X-ray is locked again only if the handle is let go at the left side.
      if (isLocked()) toggleLock();
      set(Math.min(Math.max(finger.clientX / width(), 0), 1));
    },

    release(event) {
      if (!drag) return;
      const { moved } = drag;
      drag = null;
      if (!moved && isButton()) return;
      // The finger was the grip's: no click is to be made of it, for the button or for what's under.
      if (event.cancelable) event.preventDefault();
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
