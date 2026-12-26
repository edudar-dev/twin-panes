// Screenshots of the real app, taken in every theme (docs/DEVELOPMENT.md#website-screenshots).
// A picture holds the Light and Dark captures of one view in one theme, so a browser loads only
// the one it shows, and follows the system between Light and Dark by itself.

import { SHOT_HASHES } from './shot-names.js';

const DARK = '(prefers-color-scheme: dark)';
// What the Dark capture's source matches when the page overrides the system's appearance.
const OVERRIDE = { dark: 'all', light: 'not all' };

/** How a text names a capture: the view, the theme, then Light or Dark. */
export const SHOT = /^\/shots\/(panels|quick|hex)-([a-z]+)-(?:light|dark)\.webp$/;
/** Where the capture is served, under the hash of the one the site was published with. */
function address(view, theme, polarity) {
  const name = `${view}-${theme}-${polarity}`;
  return `/shots/${name}.${SHOT_HASHES[name]}.webp`;
}

/** What a page writes for a view: the captures of `theme`, Light or Dark as the system is. */
export function shotPicture(view, theme, alt) {
  return `<picture data-shot="${view}"><source media="${DARK}" srcset="${address(view, theme, 'dark')}">` +
    `<img loading="lazy" src="${address(view, theme, 'light')}" width="1280" height="765" alt="${alt}"></picture>`;
}

/** Puts a picture's captures in the theme around it and in the page's appearance. */
export function showShot(picture, appearance) {
  const { theme } = picture.closest('[data-theme]').dataset;
  const view = picture.dataset.shot;
  const source = picture.querySelector('source'), image = picture.querySelector('img');
  // Written only when different, so that nothing is loaded a second time and watchers of the
  // page see no change. Compared as written: `src` reads back as a whole address.
  const set = (element, name, value) => { if (element.getAttribute(name) !== value) element.setAttribute(name, value); };
  set(source, 'media', OVERRIDE[appearance] ?? DARK);
  set(source, 'srcset', address(view, theme, 'dark'));
  set(image, 'src', address(view, theme, 'light'));
}

/** Keeps every picture on the page in step with its theme and appearance. */
export function watchShots(page, Observer) {
  const root = page.documentElement;
  const show = () => page.querySelectorAll('picture[data-shot]')
    .forEach((picture) => showShot(picture, root.dataset.appearance));
  // Markup added later, such as a file opened after the choice, is caught here too.
  new Observer(show).observe(root, { subtree: true, childList: true, attributes: true, attributeFilter: ['data-theme', 'data-appearance'] });
  show();
}

// Imported for its markup too, by the Worker and the tests, which have no page to watch.
if (globalThis.MutationObserver && globalThis.document?.documentElement) watchShots(document, MutationObserver);
