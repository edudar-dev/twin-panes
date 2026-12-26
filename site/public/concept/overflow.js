// What doesn't fit in the window goes on beside it in X-ray, on a screen with room there: a
// row's record, a block's bytes, the rest of a file. Each is level with what it's from, scrolls
// with it, and lights up when that is pointed at.

/** The least room beside the window worth using, and its unused edge, in pixels. */
const LEAST_WIDTH = 140;
const INSET = 16;
/** The type's size, as the style sheet has it, in pixels. */
const LINE = 11;
const LETTER = 5.42;
/** The space left before the next piece. */
const GAP = 6;

/** The strip beside the window at `side`, as high as `view`, whose scroll it follows. */
function stripBeside(side, view, signal) {
  const shell = document.querySelector('.app-shell').getBoundingClientRect();
  const width = side === 'left' ? shell.left : window.innerWidth - shell.right;
  if (width < LEAST_WIDTH) return null;
  const { top, height } = view.getBoundingClientRect();
  const strip = document.createElement('div'), moved = document.createElement('div');
  strip.className = `overflow ${side}`;
  Object.assign(strip.style, { top: `${top}px`, height: `${height}px`, width: `${width}px` });
  strip.append(moved);
  const follow = () => { moved.style.transform = `translateY(${-view.scrollTop}px)`; };
  view.addEventListener('scroll', follow, { passive: true, signal });
  follow();
  return { strip, moved, letters: Math.floor((width - 2 * INSET) / LETTER) };
}

/** Puts the pieces of what's in `view` beside the window. */
function drawSide(layer, side, { view, pieces }, signal) {
  const beside = stripBeside(side, view, signal);
  if (!beside) return;
  const start = view.getBoundingClientRect().top - view.scrollTop;
  const placed = pieces.map((piece) => ({ ...piece, box: piece.from.getBoundingClientRect() })).sort((a, b) => a.box.top - b.box.top);
  placed.forEach(({ from, html, box }, i) => {
    const room = (placed[i + 1]?.box.top ?? 0) - box.top - GAP, height = Math.max(box.height, room);
    const drawn = document.createElement('pre');
    // One element inside, which the style sheet can center as a whole.
    drawn.innerHTML = `<span>${html({ letters: beside.letters, lines: Math.max(1, Math.floor(height / LINE)) })}</span>`;
    Object.assign(drawn.style, { top: `${box.top - start}px`, minHeight: `${box.height}px` });
    from.addEventListener('pointerenter', () => drawn.classList.add('lit'), { signal });
    from.addEventListener('pointerleave', () => drawn.classList.remove('lit'), { signal });
    beside.moved.append(drawn);
  });
  layer.append(beside.strip);
}

/**
 * Keeps `layer` drawn while `isNeeded`. `contents` gives what each side of the window has now,
 * `{ left, right }`: the `view` it scrolls in and its `pieces`, each the element it's `from` and
 * its `html`, a function of the `letters` across and `lines` down there is room for.
 */
export function createOverflow(layer, { isNeeded, contents }) {
  let waiting = false, last = new AbortController();

  function draw() {
    last.abort();
    last = new AbortController();
    layer.replaceChildren();
    for (const [side, content] of Object.entries(contents())) {
      if (content.view?.getClientRects().length) drawSide(layer, side, content, last.signal);
    }
  }

  return {
    refresh() {
      if (waiting || !isNeeded()) return;
      waiting = true;
      requestAnimationFrame(() => {
        waiting = false;
        draw();
      });
    }
  };
}
