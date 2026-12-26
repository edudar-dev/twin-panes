// The colors of a picture drawn from its bytes, as arrays of RGBA pixels, four numbers each.

/** The mean of a channel above which a picture is a light one, as the app is in Light Mode. */
const PALE = 140;
/** The page's night, which stands for a screenshot's own background. */
export const NIGHT = [24, 27, 44];
/** How much further from the background a screenshot's parts are put, to stand clear of the bytes. */
const CLEAR = 1.45;
const PIXEL = 4;
const CHANNELS = [0, 1, 2];
const LEVELS = 256;

function isPale(pixels) {
  let sum = 0;
  for (let i = 0; i < pixels.length; i += PIXEL) for (const c of CHANNELS) sum += pixels[i + c];
  return sum / (pixels.length / PIXEL * CHANNELS.length) > PALE;
}

/** Swaps light for dark and keeps the hues, as a radiograph shows a pale page. */
function negative(pixels) {
  const turned = pixels.slice();
  for (let i = 0; i < pixels.length; i += PIXEL) {
    const color = pixels.slice(i, i + CHANNELS.length);
    const turn = LEVELS - 1 - Math.max(...color) - Math.min(...color);
    for (const c of CHANNELS) turned[i + c] = color[c] + turn;
  }
  return turned;
}

/** The commonest level of a channel, which in a screenshot is its background's. */
function commonest(pixels, channel) {
  const counts = new Uint32Array(LEVELS);
  for (let i = channel; i < pixels.length; i += PIXEL) counts[pixels[i]]++;
  return counts.indexOf(counts.reduce((most, count) => Math.max(most, count)));
}

/** A screenshot's pixels for X-ray: a dark picture in every theme, its background the page's night. */
export function exposed(pixels) {
  const dark = isPale(pixels) ? negative(pixels) : pixels.slice();
  const background = CHANNELS.map((channel) => commonest(dark, channel));
  for (let i = 0; i < dark.length; i += PIXEL) {
    for (const c of CHANNELS) dark[i + c] = NIGHT[c] + (dark[i + c] - background[c]) * CLEAR;
  }
  return dark;
}
