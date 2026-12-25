// What the page is and what X-ray says about it: the visitor's window and the banner's file.

/** The current website's artwork, shared with it. */
export const BANNER_URL = '/hero.webp';
export const BANNER_ALT = 'Pixel art: an orange cat walks a mountain path at dusk while a dark cat watches the sunset from a rock';

/** The banner is /hero.webp; site/blueprint.test.mjs reads the file to hold this to it. */
export const BANNER_FACTS = 'hero.webp · WebP · 3640 × 1024';

/** Each size class with the width it stops at, where the page's layout changes. */
const SIZE_CLASSES = [[780, 'phone'], [1280, 'tablet'], [2080, 'laptop'], [Infinity, 'ultra-wide']];

/** The visitor's window as X-ray writes it: its size, size class and pixel density. */
export function windowFacts(width, height, ratio) {
  const [, sizeClass] = SIZE_CLASSES.find(([limit]) => width < limit);
  return `${width} × ${height} · ${sizeClass} · ${Math.round(ratio * 100) / 100}×`;
}
