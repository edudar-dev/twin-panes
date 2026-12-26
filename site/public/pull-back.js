// The way from the banner into the new site. The banner's artwork is also the picture in that
// site's README, so the view pulls back from it until the window around it fills the screen,
// and that window is the page from then on: nothing loads or is drawn again on the way.
// Without this script, or with reduced motion, the way in is a plain link.
// Lengths are in pixels from the portal's corner, which is the banner's until it is pinned to
// the window's.

import { artworkOf, between, cameraOver, coverOpacity, isCovered } from './pull-back-view.js';

const SITE = '/concept/';
const PEEK_MS = 380, OPEN_MS = 560, LEAVE_MS = 320;
/** So that a pointer on its way elsewhere sets nothing off. */
const HOVER_DELAY_MS = 60;

const still = matchMedia('(prefers-reduced-motion: reduce)');
const spread = document.querySelector('.spread'), way = spread.querySelector('.way');
const plate = spread.querySelector('.plate'), plateImage = plate.querySelector('img');
const landing = { address: location.pathname + location.search + location.hash, title: document.title };

const portal = document.createElement('div');
portal.className = 'portal';
portal.innerHTML = '<div class="glass"><iframe title="Twin Panes" tabindex="-1" aria-hidden="true" inert></iframe></div>';
const glass = portal.querySelector('.glass'), frame = portal.querySelector('iframe');
// The banner's own artwork goes with the view, so that where a move ends it is the banner.
const cover = plate.cloneNode(true);
cover.setAttribute('aria-hidden', 'true');
glass.append(cover);
plate.after(portal);

/* ---- The site behind the banner ---- */

let ready = false, loading = null;
const picture = () => frame.contentDocument.querySelector('.banner-img:not(.banner-blueprint)');

/** Loads the site once, and answers when its first page is drawn. */
function load() {
  loading ??= new Promise((resolve) => {
    frame.addEventListener('load', async () => {
      // A browser's own error page has no workspace; the way in then stays a plain link.
      if (!frame.contentDocument?.querySelector('#workspace')) return;
      try { await picture().decode(); } catch (_) {} // Without its picture the site still opens.
      frame.contentDocument.addEventListener('click', followOut, true);
      for (const type of ['placechange', 'popstate']) frame.contentWindow.addEventListener(type, showAddress);
      ready = true;
      resolve();
    }, { once: true });
    if (frame.contentWindow && frame.src) frame.contentWindow.location.replace(SITE);
    else frame.src = SITE;
  });
  return loading;
}

/** A link out of the site leaves the whole page, and its link to the current site is the way back. */
function followOut(event) {
  const link = event.target.closest('a[href]'), href = link?.getAttribute('href');
  if (!href || href.startsWith('#') || event.metaKey || event.ctrlKey || event.shiftKey) return;
  if (href !== '/') {
    link.target ||= '_top';
    return;
  }
  event.preventDefault();
  history.pushState(null, '', landing.address);
  comeBack();
}

/** The page's address names the folder open in the window. */
function showAddress() {
  const address = SITE + frame.contentWindow.location.hash;
  if (inside && location.pathname + location.hash !== address) history.replaceState(null, '', address);
}

/* ---- Where the view can be ---- */

let pinned = false;
const portalTop = () => (pinned ? 0 : spread.getBoundingClientRect().top);

/** The banner within its border lines, which stay its own. */
function bannerEdges() {
  const { top, height } = spread.getBoundingClientRect(), y = top - portalTop();
  return { top: y + plate.clientTop, bottom: y + height - plate.clientTop };
}

function artwork(image) {
  const { objectFit: fit, objectPosition: position } = getComputedStyle(image);
  const natural = { width: image.naturalWidth, height: image.naturalHeight };
  return artworkOf({ box: image.getBoundingClientRect(), natural, fit, position });
}

/** On the README's picture, laid exactly over the banner's own. */
function onPicture() {
  const covered = { ...bannerEdges(), shade: 0, cover: 1 };
  const image = picture(), box = image?.getBoundingClientRect();
  // With another file open, or the picture scrolled away, the banner closes over the window.
  if (!box?.width || box.bottom < 0 || box.top > innerHeight) return { s: 1, x: 0, y: spread.getBoundingClientRect().top - portalTop(), ...covered };
  const banner = artwork(plateImage);
  return { ...cameraOver({ ...banner, top: banner.top - portalTop() }, artwork(image)), ...covered };
}
/** On the window at its own size, inside the banner. */
const inBanner = () => ({ s: 1, x: 0, y: 0, ...bannerEdges(), shade: 1, cover: 0 });
/** On the window alone. */
const filling = () => ({ s: 1, x: 0, y: 0, top: 0, bottom: innerHeight, shade: 0, cover: 0 });

/* ---- Drawing and moving the view ---- */

/** The view now, null at rest, and the view on the picture, where the cover is the banner's copy. */
let now = null, origin = null;
/** How far across the window the divider between its panels is. */
let middle = 0;
let turn = 0, homeward = false, inside = false;
/** While the focus goes back to the link, which isn't a visitor asking for another look. */
let refocusing = false;

function draw(view) {
  frame.style.transform = `translate(${view.x}px, ${view.y}px) scale(${view.s})`;
  glass.style.clipPath = `polygon(0 ${view.top}px, 100% ${view.top}px, 100% ${view.bottom}px, 0 ${view.bottom}px)`;
  glass.style.setProperty('--shade', view.shade);
  glass.style.setProperty('--middle', `${Math.max(0, view.x + middle * view.s)}px`);
  glass.style.setProperty('--foot', `${view.bottom}px`);
  const zoom = view.s / origin.s, top = spread.getBoundingClientRect().top - portalTop();
  cover.style.transform = `translate(${view.x - origin.x * zoom}px, ${view.y - (origin.y - top) * zoom}px) scale(${zoom})`;
  cover.style.opacity = coverOpacity(view);
  // On the way back the headline waits for the artwork it stands on.
  if (homeward && isCovered(view)) spread.classList.remove('opening');
}

const easeOut = (t) => 1 - (1 - t) ** 3;
const easeBoth = (t) => (t < 0.5 ? 4 * t ** 3 : 1 - (2 - 2 * t) ** 3 / 2);

/** Moves the view to `goal`, and answers whether it got there without being turned elsewhere. */
function move(goal, duration, ease) {
  const mine = ++turn, from = now;
  let start;
  return new Promise((resolve) => {
    requestAnimationFrame(function step(time) {
      if (mine !== turn) return resolve(false);
      // From the first frame drawn, as drawing the window for the first time can take a while.
      start ??= time;
      const share = Math.min(1, (time - start) / duration);
      now = between(from, goal, ease(share));
      draw(now);
      if (share < 1) requestAnimationFrame(step);
      else resolve(true);
    });
  });
}

function measure() {
  const site = frame.contentDocument, divider = site.querySelector('#divider')?.getBoundingClientRect();
  // A phone shows one panel, so there the shade behind the headline is as wide as the window.
  middle = divider?.width ? divider.left + divider.width / 2 : innerWidth;
  glass.style.setProperty('--window', getComputedStyle(site.body).backgroundColor);
  // To the fraction of a pixel, or the artwork would shift as the cover goes.
  cover.style.height = `${spread.getBoundingClientRect().height}px`;
  origin = onPicture();
}

/** Puts the view on the picture, where showing it changes nothing. */
function begin() {
  if (now) return;
  measure();
  now = { ...origin };
  draw(now);
  portal.classList.add('seen');
}

/** Holds the view to the window rather than the banner, without moving it. */
function pin() {
  if (pinned) return;
  const { top } = spread.getBoundingClientRect();
  for (const view of [now, origin]) view.y += top;
  now.top += top;
  now.bottom += top;
  pinned = true;
  portal.classList.add('pinned');
  spread.classList.add('opening');
  document.documentElement.style.overflow = 'hidden';
  draw(now);
}

function rest() {
  turn++;
  now = null;
  pinned = homeward = false;
  portal.classList.remove('seen', 'pinned');
  spread.classList.remove('opening');
  document.documentElement.style.overflow = '';
}

/* ---- What the visitor does ---- */

const wanted = () => way.matches(':hover, :focus-visible');

async function peek() {
  if (still.matches) return;
  await load();
  if (pinned || !wanted()) return;
  begin();
  move(inBanner(), PEEK_MS, easeOut);
}

async function leave() {
  if (now && !pinned && await move(onPicture(), LEAVE_MS, easeOut)) rest();
}

async function open() {
  begin();
  pin();
  if (!await move(filling(), OPEN_MS, easeBoth)) return;
  history.pushState(null, '', SITE);
  enter();
}

/** What of the landing page is out of reach while the window is open. */
let behind = [];

/** Takes everything around the window from the keyboard and screen readers: it is still there. */
function hideLanding() {
  for (let node = portal; node !== document.body; node = node.parentElement) {
    behind.push(...[...node.parentElement.children].filter((each) => each !== node && !each.inert));
  }
  for (const each of behind) each.inert = true;
}

function returnLanding() {
  for (const each of behind) each.inert = false;
  behind = [];
}

/** Makes the window the page. */
function enter() {
  inside = true;
  homeward = false;
  portal.classList.add('inside');
  spread.classList.add('opening');
  glass.style.clipPath = 'none'; // It follows the window's size from here on.
  hideLanding();
  frame.inert = false;
  frame.removeAttribute('tabindex');
  frame.removeAttribute('aria-hidden');
  document.title = frame.contentDocument.title;
  frame.contentWindow.focus();
}

/** Pulls the page back into the banner. */
async function comeBack() {
  const image = picture()?.getBoundingClientRect();
  const wandered = frame.contentWindow.location.hash !== '' || !(image?.bottom > 0);
  inside = false;
  returnLanding();
  portal.classList.remove('inside');
  frame.inert = true;
  frame.tabIndex = -1;
  frame.setAttribute('aria-hidden', 'true');
  document.title = landing.title;
  measure();
  now = filling();
  homeward = true;
  if (!still.matches && !await move(origin, OPEN_MS, easeBoth)) return;
  rest();
  refocusing = true;
  way.focus({ preventScroll: true });
  refocusing = false;
  if (!wandered) return;
  // The next look starts from the README again.
  ready = false;
  loading = null;
  load();
}

/** Back and Forward between the landing page and the window. */
async function travel() {
  if (location.pathname !== SITE) {
    if (inside) comeBack();
    return;
  }
  if (inside) return;
  // The window is as the visitor left it, so there is nothing to show on the way.
  await load();
  // Unless it was loaded since, and then it opens the folder that the address names.
  if (location.hash && frame.contentWindow.location.hash !== location.hash) frame.contentWindow.location.replace(SITE + location.hash);
  turn++;
  begin();
  pin();
  now = filling();
  draw(now);
  enter();
}

let soon;
const peekSoon = () => {
  clearTimeout(soon);
  soon = setTimeout(peek, HOVER_DELAY_MS);
};
const leaveNow = () => {
  clearTimeout(soon);
  leave();
};
way.addEventListener('pointerenter', (event) => { if (event.pointerType === 'mouse') peekSoon(); });
way.addEventListener('pointerleave', leaveNow);
way.addEventListener('focus', () => {
  if (way.matches(':focus-visible') && !refocusing) peekSoon();
});
way.addEventListener('blur', leaveNow);
way.addEventListener('click', (event) => {
  // One that asks for a new tab or window is the browser's, as is one the site isn't ready for.
  if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button || still.matches || !ready) return;
  event.preventDefault();
  clearTimeout(soon);
  open();
});
addEventListener('popstate', travel);
addEventListener('resize', () => { if (now && !pinned) rest(); });
if (!still.matches) (globalThis.requestIdleCallback ?? setTimeout)(load);
