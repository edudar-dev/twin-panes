// A look at the new site from the banner. The banner's artwork is also the picture in that
// site's README, so the view pulls back from it to the window around it, still in the banner.
// Without this script, or with reduced motion, the way in is a plain link.
// Lengths are in pixels from the banner's corner.

import { artworkOf, between, cameraOver, coverOpacity } from './pull-back-view.js';

const SITE = '/concept/';
const PEEK_MS = 380, LEAVE_MS = 320;
/** So that a pointer on its way elsewhere sets nothing off. */
const HOVER_DELAY_MS = 60;

const still = matchMedia('(prefers-reduced-motion: reduce)');
const spread = document.querySelector('.spread'), way = spread.querySelector('.way');
const plate = spread.querySelector('.plate'), plateImage = plate.querySelector('img');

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

let loading = null;
const picture = () => frame.contentDocument.querySelector('.banner-img:not(.banner-blueprint)');

/** Loads the site once, and answers when its first page is drawn. */
function load() {
  loading ??= new Promise((resolve) => {
    frame.addEventListener('load', async () => {
      // A browser's own error page has no workspace; the way in then stays a plain link.
      if (!frame.contentDocument?.querySelector('#workspace')) return;
      try { await picture().decode(); } catch (_) {} // Without its picture the site still opens.
      resolve();
    }, { once: true });
    frame.src = SITE;
  });
  return loading;
}

/* ---- Where the view can be ---- */

/** The banner within its border lines, which stay its own. */
function bannerEdges() {
  const { height } = spread.getBoundingClientRect();
  return { top: plate.clientTop, bottom: height - plate.clientTop };
}

function artwork(image) {
  const { objectFit: fit, objectPosition: position } = getComputedStyle(image);
  const natural = { width: image.naturalWidth, height: image.naturalHeight };
  return artworkOf({ box: image.getBoundingClientRect(), natural, fit, position });
}

/** On the README's picture, laid exactly over the banner's own. */
function onPicture() {
  const covered = { ...bannerEdges(), shade: 0, cover: 1 };
  const banner = artwork(plateImage);
  return { ...cameraOver({ ...banner, top: banner.top - spread.getBoundingClientRect().top }, artwork(picture())), ...covered };
}
/** On the window at its own size, inside the banner. */
const inBanner = () => ({ s: 1, x: 0, y: 0, ...bannerEdges(), shade: 1, cover: 0 });

/* ---- Drawing and moving the view ---- */

/** The view now, null at rest, and the view on the picture, where the cover is the banner's copy. */
let now = null, origin = null;
/** How far across the window the divider between its panels is. */
let middle = 0;
let turn = 0;

function draw(view) {
  frame.style.transform = `translate(${view.x}px, ${view.y}px) scale(${view.s})`;
  glass.style.clipPath = `polygon(0 ${view.top}px, 100% ${view.top}px, 100% ${view.bottom}px, 0 ${view.bottom}px)`;
  glass.style.setProperty('--shade', view.shade);
  glass.style.setProperty('--middle', `${Math.max(0, view.x + middle * view.s)}px`);
  glass.style.setProperty('--foot', `${view.bottom}px`);
  const zoom = view.s / origin.s;
  cover.style.transform = `translate(${view.x - origin.x * zoom}px, ${view.y - origin.y * zoom}px) scale(${zoom})`;
  cover.style.opacity = coverOpacity(view);
}

const easeOut = (t) => 1 - (1 - t) ** 3;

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

function rest() {
  turn++;
  now = null;
  portal.classList.remove('seen');
}

/* ---- What the visitor does ---- */

const wanted = () => way.matches(':hover, :focus-visible');

async function peek() {
  if (still.matches) return;
  await load();
  if (!wanted()) return;
  begin();
  move(inBanner(), PEEK_MS, easeOut);
}

async function leave() {
  if (now && await move(onPicture(), LEAVE_MS, easeOut)) rest();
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
  if (way.matches(':focus-visible')) peekSoon();
});
way.addEventListener('blur', leaveNow);
addEventListener('resize', () => { if (now) rest(); });
if (!still.matches) (globalThis.requestIdleCallback ?? setTimeout)(load);
