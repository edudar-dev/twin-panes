// How Option, the X-Ray button and the window work X-ray, as Option works a Mac menu: hold it
// to peek, double-tap it to lock, tap it once or press Escape to unlock.

/** A press this short is a tap, and a second tap this soon after the first locks X-ray. */
export const TAP_MS = 300;

/** The Option key's name on the visitor's keyboard: `navigator.platform` tells which. */
export function optionKeyName(platform) {
  return /^(Mac|iPhone|iPad|iPod)/.test(platform) ? '⌥' : 'Alt';
}

/**
 * A part and its counterpart trade places, and hiding the focused one would drop the focus to
 * the page: hands it to the one coming into sight, as X-ray turns `on` or off.
 */
export function passFocus(focused, on) {
  if (focused?.classList.contains(on ? 'swap-app' : 'swap-xray')) {
    focused.parentElement.querySelector(on ? '.swap-xray' : '.swap-app').focus({ preventScroll: true });
  } else if (on && focused?.closest('.readme-part > .swap-app')) {
    // The README's links go with their section, and its technical version has none to take over.
    focused.closest('.pane').focus({ preventScroll: true });
  }
}

/** Where Tab goes into a locked X-ray: the first of its `tags`, or the module list's `heading`. */
export function blueprintStop(tags, heading) {
  return tags[0] ?? (heading?.getClientRects().length ? heading : undefined);
}

const TEXT_FIELD = 'textarea, input:not([type="checkbox"]):not([type="radio"])';

/**
 * X-ray's state is 'off', 'peek' while Option is held, or 'locked', and `onChange` hears of each
 * change. The handlers take the browser's own events. `onLinkClick` hears of an Option-click on a
 * link that a peek held back.
 */
export function createXRay({ onChange, onLinkClick }) {
  let locked = false;
  /** The Option press under way: when it began, and whether it still peeks and can be a tap. */
  let press = null;
  let lastTapAt = -Infinity;
  let shown = 'off';

  function update() {
    const state = locked ? 'locked' : press?.peeks ? 'peek' : 'off';
    if (state === shown) return;
    shown = state;
    onChange(state);
  }

  function setLocked(next) {
    locked = next;
    lastTapAt = -Infinity;
  }

  function optionDown(event) {
    // Windows repeats a held Alt, which mustn't bring back a cancelled peek.
    if (event.repeat) return;
    const inShortcut = event.ctrlKey || event.metaKey || event.shiftKey;
    if (inShortcut || event.target.matches?.(TEXT_FIELD)) {
      press = null;
      lastTapAt = -Infinity;
    } else {
      press = { at: event.timeStamp, peeks: true, tap: true };
      event.preventDefault();
    }
  }

  return {
    keydown(event) {
      if (event.key === 'Alt') {
        optionDown(event);
      } else {
        // Any other key makes Option part of a shortcut, the browser's or the system's.
        if (press) press.peeks = press.tap = false;
        lastTapAt = -Infinity;
        if (event.key === 'Escape') setLocked(false);
      }
      update();
    },

    keyup(event) {
      if (event.key !== 'Alt' || !press) return;
      // On Windows and Linux, releasing Alt would open the browser's menu bar.
      if (press.peeks) event.preventDefault();
      const tapped = press.tap && event.timeStamp - press.at <= TAP_MS;
      press = null;
      if (tapped && locked) setLocked(false);
      else if (tapped && event.timeStamp - lastTapAt <= TAP_MS) setLocked(true);
      else lastTapAt = tapped ? event.timeStamp : -Infinity;
      update();
    },

    /** A click while Option is down makes the press an Option-click, not a tap. */
    pointerdown() {
      if (press) press.tap = false;
      lastTapAt = -Infinity;
    },

    /** Option-clicking a link downloads it in some browsers, so a peek holds the click back. */
    click(event) {
      if (!event.altKey || shown !== 'peek' || !event.target.closest?.('a[href]')) return;
      event.preventDefault();
      event.stopPropagation();
      onLinkClick();
    },

    /** Another app, tab or menu takes the keyboard, and Option's release with it. */
    leave() {
      press = null;
      lastTapAt = -Infinity;
      update();
    },

    /** The X-Ray button locks and unlocks. */
    toggle() {
      setLocked(!locked);
      update();
    }
  };
}
