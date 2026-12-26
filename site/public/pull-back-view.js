// Where the view is while it pulls back from the banner's picture to the window around it.
// A view is a camera, `s`, `x` and `y`, over the new site drawn at the window's size, and how
// much of it shows: from `top` to `bottom`. `shade` darkens it behind the headline, and `cover`
// is how much of it the banner's own artwork still stands in for. Lengths are in pixels.

const COVER_GONE = 0.3, COVER_WHOLE = 0.8;
/** Below this the two zooms are one, and have no point that keeps still between them. */
const SAME_ZOOM = 0.001;

/** Where an image's whole artwork is, with what its box crops when it is an `object-fit: cover`. */
export function artworkOf({ box, natural, fit, position }) {
  if (fit !== 'cover') return { left: box.left, top: box.top, width: box.width };
  const scale = Math.max(box.width / natural.width, box.height / natural.height);
  const [across, down] = position.split(' ').map((share) => parseFloat(share) / 100);
  const width = natural.width * scale, height = natural.height * scale;
  return { left: box.left + (box.width - width) * across, top: box.top + (box.height - height) * down, width };
}

/** The camera that lays the artwork at `picture` over the one at `banner`. */
export function cameraOver(banner, picture) {
  const s = banner.width / picture.width;
  return { s, x: banner.left - picture.left * s, y: banner.top - picture.top * s };
}

/** The view a share `t` of the way from one to another. */
export function between(from, to, t) {
  // To the last digit, as what stands still from then on is compared with it.
  if (t === 1) return { ...to };
  const view = {};
  for (const key of Object.keys(to)) view[key] = from[key] + (to[key] - from[key]) * t;
  if (Math.abs(to.s - from.s) < SAME_ZOOM) return view;
  // A zoom that grew by even steps, or drifted, would seem to lurch.
  view.s = from.s * (to.s / from.s) ** t;
  for (const key of ['x', 'y']) view[key] = from[key] + (to[key] - from[key]) / (from.s - to.s) * (from.s - view.s);
  return view;
}

/** How solid the banner's artwork is in a view: it is gone before the window is at its own size. */
export function coverOpacity({ cover }) {
  return Math.min(1, Math.max(0, (cover - COVER_GONE) / (COVER_WHOLE - COVER_GONE)));
}

/** Whether the banner's artwork hides all of the window, so that the headline can stand on it. */
export function isCovered({ cover }) {
  return cover >= COVER_WHOLE;
}
