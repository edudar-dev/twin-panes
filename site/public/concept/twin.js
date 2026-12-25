// A copy of parts of the page, kept in step with them, which the wipe shows in X-ray's colors
// over the page. It isn't to be used: whoever takes it in makes it inert.

/**
 * Copies into `layer`. `draw` copies an element, in place of its last copy, `scrolled` moves the
 * copy of what has scrolled, and `clear` removes them all.
 */
export function createTwin(layer) {
  /** Each source's copy, and the copy of each element in them. */
  const whole = new Map(), copies = new WeakMap();

  function scrolled(element) {
    const copy = copies.get(element);
    if (!copy) return;
    copy.scrollTop = element.scrollTop;
    copy.scrollLeft = element.scrollLeft;
  }

  function draw(source) {
    const copy = source.cloneNode(true);
    const last = whole.get(source);
    if (last) last.replaceWith(copy);
    else layer.append(copy);
    whole.set(source, copy);
    const within = [copy, ...copy.querySelectorAll('*')];
    [source, ...source.querySelectorAll('*')].forEach((element, i) => {
      copies.set(element, within[i]);
      // A copy starts at its top, and without what was typed. A list item's value is a number.
      if (typeof element.value === 'string') within[i].value = element.value;
      if (element.scrollTop || element.scrollLeft) scrolled(element);
    });
  }

  function clear() {
    whole.clear();
    layer.replaceChildren();
  }

  return { draw, scrolled, clear };
}
