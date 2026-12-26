// The touch screen's X-Ray button lies over the window, so it fades while what's under it is
// scrolled down.

/** How long after the last scroll down the button comes back. */
export const STILL_MS = 800;

/** Returns a listener for the scrolls of anything on the page, which fades `button`. */
export function fadeOnScroll(button) {
  /** Where each scroller was last, so that only a move down counts. */
  const tops = new WeakMap();
  let coming = 0;

  function show() {
    clearTimeout(coming);
    button.classList.remove('faded');
  }

  return ({ target }) => {
    const top = target.scrollTop, last = tops.get(target) ?? 0;
    tops.set(target, top);
    // A sideways scroll keeps the top.
    if (top === last) return;
    show();
    if (top < last) return;
    button.classList.add('faded');
    coming = setTimeout(show, STILL_MS);
  };
}
