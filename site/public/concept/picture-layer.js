// X-ray's pictures: each is drawn from the bytes of its own file, over itself. A picture the
// browser hasn't loaded yet, or whose file can't be read again, stays as it is.
import { PICTURE_PARTS, SHOT_SIZE } from './page-parts.js';
import { drawArtwork, drawScreenshot } from './picture-bytes.js';

const PICTURES = '#preview-scroll .banner-frame, #preview-scroll picture[data-shot]';
const number = (value) => value.toLocaleString('en-US');
/** A capture's address has a hash of its bytes before the extension. */
const nameOf = (address) => address.split('/').pop().replace(/\.[0-9a-f]{16}(?=\.)/, '');

const files = new Map();
/** The bytes of a picture on the page, which the browser has from showing it. */
function bytesOf(address) {
  if (!files.has(address)) {
    const reading = fetch(address).then(async (answer) => {
      if (!answer.ok) throw new Error(`${address}: ${answer.status}`);
      return new Uint8Array(await answer.arrayBuffer());
    });
    files.set(address, reading);
    // Asked for again the next time.
    reading.catch(() => files.delete(address));
  }
  return files.get(address);
}

const percent = (part, whole) => `${part / whole * 100}%`;

/** Unseen marks of the app's parts in a screenshot, for their tags. */
function partMarks(shot) {
  return PICTURE_PARTS.filter((part) => part.shot === shot).map(({ id, box: [left, top, width, height] }) => {
    const mark = document.createElement('i');
    mark.className = 'shot-part';
    mark.dataset.part = id;
    Object.assign(mark.style, {
      left: percent(left, SHOT_SIZE.width), top: percent(top, SHOT_SIZE.height),
      width: percent(width, SHOT_SIZE.width), height: percent(height, SHOT_SIZE.height)
    });
    return mark;
  });
}

/** The drawing's elements, made the first time: over a screenshot, or under the banner's blueprint. */
function partsOf(picture) {
  const isArtwork = picture.matches('.banner-frame'), host = isArtwork ? picture : picture.parentElement;
  let drawing = host.querySelector('.byte-picture');
  if (!drawing) {
    drawing = document.createElement('img');
    drawing.className = 'byte-picture swap-xray';
    drawing.alt = '';
    picture.querySelector('img').after(drawing);
    if (!isArtwork) {
      host.classList.add('shot-frame');
      const facts = document.createElement('span');
      facts.className = 'xray-facts swap-xray';
      // They outlast a drawing of an old capture, and are the same for each.
      const marks = host.querySelector('.shot-part') ? [] : partMarks(picture.dataset.shot);
      host.append(drawing, ...marks, facts);
    }
  }
  return { isArtwork, drawing, facts: host.querySelector('.xray-facts') };
}

/** The wipe's copy of the page has drawings of its own, copied. */
const picturesOnPage = () => Array.from(document.querySelectorAll(PICTURES)).filter((picture) => !picture.closest('.wipe'));

/** The capture and size each picture was last drawn from. */
const drawnFrom = new WeakMap();
/** How long a picture keeps its size before it's drawn again; until then the last drawing stretches. */
const SETTLE_MS = 150;
/** The last drawings, for a page that comes back: enough for its pictures in two themes. */
const KEPT_DRAWINGS = 8;
const drawings = new Map();

/** The drawing named `key`, made by `draw` unless it's one of the last few. */
function drawingFor(key, draw) {
  const drawing = drawings.get(key) ?? draw();
  drawings.delete(key);
  drawings.set(key, drawing);
  if (drawings.size > KEPT_DRAWINGS) drawings.delete(drawings.keys().next().value);
  return drawing;
}

/** The bytes each picture had no room for, and the offset they start at. */
const unshown = new WeakMap();

/** Takes a drawing of another capture off a screenshot, so it doesn't stand for this one. */
function dropStale(picture, address) {
  const host = picture.parentElement, drawing = host.querySelector('.byte-picture');
  if (picture.matches('.banner-frame') || !drawing || drawing.dataset.address === address) return;
  drawing.remove();
  host.querySelector('.xray-facts').remove();
  unshown.delete(picture);
  drawnFrom.delete(picture);
}

async function drawPicture(picture) {
  const image = picture.querySelector('img');
  dropStale(picture, image.currentSrc);
  if (!image.complete || !image.naturalWidth) return;
  const { width, height } = image.getBoundingClientRect(), address = image.currentSrc;
  const drawn = `${address} ${width} ${height}`;
  if (!width || drawnFrom.get(picture) === drawn) return;
  drawnFrom.set(picture, drawn);
  let bytes;
  try {
    bytes = await bytesOf(address);
  } catch (error) {
    console.warn('X-ray leaves a picture as it is:', error);
    // A later draw of another capture or size keeps its own key.
    if (drawnFrom.get(picture) === drawn) drawnFrom.delete(picture);
    return;
  }
  // It took another capture or size meanwhile, or left the page.
  if (drawnFrom.get(picture) !== drawn || !picture.isConnected) return;
  // Another capture is loading in its place, and is drawn once it's there.
  if (!image.complete || image.currentSrc !== address) {
    drawnFrom.delete(picture);
    return;
  }
  const { isArtwork, drawing, facts } = partsOf(picture);
  const { url, shown } = drawingFor(drawn, () => (isArtwork
    ? drawArtwork(image, bytes, { width, height }, parseFloat(getComputedStyle(image).objectPosition) / 100)
    : drawScreenshot(image, bytes, { width, height })));
  drawing.src = url;
  unshown.set(picture, { bytes: bytes.subarray(shown), offset: shown });
  drawing.dataset.address = address;
  facts.textContent = `${nameOf(address)} · ${image.naturalWidth} × ${image.naturalHeight} · drawn with its first ${number(shown)} of ${number(bytes.length)} bytes`;
}

/**
 * Keeps the preview's pictures drawn while `isNeeded` says that X-ray is on or partly shown.
 * `refresh` draws each that is new on the next frame, and one with another capture or size once
 * that has settled.
 */
export function createPictureLayer(isNeeded) {
  let waiting = false, settling = 0;
  return {
    refresh() {
      if (waiting || !isNeeded()) return;
      waiting = true;
      requestAnimationFrame(() => {
        waiting = false;
        picturesOnPage().filter((picture) => !drawnFrom.has(picture)).forEach(drawPicture);
        clearTimeout(settling);
        settling = setTimeout(() => picturesOnPage().forEach(drawPicture), SETTLE_MS);
      });
    },
    /** The bytes that the drawn pictures have no room for, each with its element and offset. */
    unshown: () => picturesOnPage().filter((picture) => unshown.has(picture))
      .map((picture) => ({ element: picture.matches('.banner-frame') ? picture : picture.parentElement, ...unshown.get(picture) }))
  };
}
