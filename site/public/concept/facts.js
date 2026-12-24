// What X-ray says about the page itself: the visitor's window and the banner's file.

/** The banner is /hero.webp; site/blueprint.test.mjs reads the file to hold this to it. */
export const BANNER_FACTS = 'hero.webp · WebP · 3640 × 1024';

/** Each size class with the width it stops at, where the page's layout changes. */
const SIZE_CLASSES = [[780, 'phone'], [1280, 'tablet'], [2080, 'laptop'], [Infinity, 'ultra-wide']];

/** The visitor's window as X-ray writes it: its size, size class and pixel density. */
export function windowFacts(width, height, ratio) {
  const [, sizeClass] = SIZE_CLASSES.find(([limit]) => width < limit);
  return `${width} × ${height} · ${sizeClass} · ${Math.round(ratio * 100) / 100}×`;
}
