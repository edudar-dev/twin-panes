// Draws a picture with the bytes of its own file: as many as it has room for, a cell each.
import { exposed, NIGHT } from './exposure.js';

/** A cell for one byte, in pixels of the page. */
const CELL = { width: 7.8, height: 6.4 };
/** Pixels of the picture across a cell: enough for a cat's tail, and for a screenshot's words. */
const DETAIL = { artwork: 4, screenshot: 7 };
/** A file's first bytes, which say what it is, and their color. */
const SIGNATURE = { count: 12, color: '#ff9c6e' };
const FAINT = 'rgb(62 76 140)';
/** What the artwork keeps of its light under the digits, and how a digit's own color is lifted from it. */
const ARTWORK_LIGHT = 0.8;
const LIFT = { least: 1.3, most: 3, to: 92, add: 18 };
const SHARPNESS = { least: 2, most: 3 };

const rgb = (color) => `rgb(${color.map((value) => Math.min(255, Math.round(value))).join(' ')})`;

/** A canvas in the page's pixels, as sharp as the screen, ready to write bytes on. */
function canvasOf({ width, height }) {
  const canvas = document.createElement('canvas');
  const sharpness = Math.min(Math.max(devicePixelRatio, SHARPNESS.least), SHARPNESS.most);
  canvas.width = width * sharpness;
  canvas.height = height * sharpness;
  const ink = canvas.getContext('2d');
  ink.scale(sharpness, sharpness);
  ink.font = `600 ${CELL.height - 0.4}px ui-monospace, "SF Mono", Menlo, monospace`;
  ink.textAlign = 'center';
  ink.textBaseline = 'middle';
  return { canvas, ink };
}

function gridOf({ width, height }, bytes) {
  const columns = Math.floor(width / CELL.width), rows = Math.floor(height / CELL.height);
  return { columns, rows, width: width / columns, height: height / rows, shown: Math.min(columns * rows, bytes.length) };
}

/** Writes byte `at` in its cell. */
function write(ink, grid, bytes, at, color) {
  ink.fillStyle = at < SIGNATURE.count ? SIGNATURE.color : color;
  ink.fillText(bytes[at].toString(16).padStart(2, '0'), (at % grid.columns + 0.5) * grid.width, (Math.floor(at / grid.columns) + 0.54) * grid.height);
}

/** The picture `detail` pixels to a cell, from the part of `image` that `from` gives. */
function sampled(image, grid, detail, from) {
  const canvas = document.createElement('canvas');
  canvas.width = grid.columns * detail;
  canvas.height = grid.rows * detail;
  const ink = canvas.getContext('2d', { willReadFrequently: true });
  ink.imageSmoothingQuality = 'high';
  ink.drawImage(image, from.left, from.top, from.width, from.height, 0, 0, canvas.width, canvas.height);
  return { canvas, ink, pixels: ink.getImageData(0, 0, canvas.width, canvas.height) };
}

/**
 * A screenshot over its bytes. They fill its blanks, faintly, and what the app shows there is
 * brighter, so it cuts through them in every theme.
 */
export function drawScreenshot(image, bytes, size) {
  const grid = gridOf(size, bytes), { canvas, ink } = canvasOf(size);
  const small = sampled(image, grid, DETAIL.screenshot, { left: 0, top: 0, width: image.naturalWidth, height: image.naturalHeight });
  small.pixels.data.set(exposed(small.pixels.data));
  small.ink.putImageData(small.pixels, 0, 0);
  ink.fillStyle = rgb(NIGHT.map((value) => value * 0.6));
  ink.fillRect(0, 0, size.width, size.height);
  for (let at = SIGNATURE.count; at < grid.shown; at++) write(ink, grid, bytes, at, FAINT);
  ink.globalCompositeOperation = 'lighten';
  ink.drawImage(small.canvas, 0, 0, size.width, size.height);
  ink.globalCompositeOperation = 'source-over';
  for (let at = 0; at < Math.min(SIGNATURE.count, grid.shown); at++) write(ink, grid, bytes, at);
  return { url: canvas.toDataURL(), shown: grid.shown };
}

/**
 * The artwork, cropped to `size` around `focus` (0 its left, 1 its right) as the page crops it,
 * with each byte in the color the picture has there.
 */
export function drawArtwork(image, bytes, size, focus) {
  const grid = gridOf(size, bytes), { canvas, ink } = canvasOf(size), detail = DETAIL.artwork;
  const scale = Math.max(size.width / image.naturalWidth, size.height / image.naturalHeight);
  const width = size.width / scale, height = size.height / scale;
  const { canvas: small, pixels } = sampled(image, grid, detail, {
    left: (image.naturalWidth - width) * focus, top: (image.naturalHeight - height) / 2, width, height
  });
  ink.fillStyle = 'black';
  ink.fillRect(0, 0, size.width, size.height);
  ink.globalAlpha = ARTWORK_LIGHT;
  ink.imageSmoothingEnabled = false;
  ink.drawImage(small, 0, 0, size.width, size.height);
  ink.globalAlpha = 1;
  for (let at = 0; at < grid.shown; at++) {
    const mean = meanColor(pixels, at % grid.columns * detail, Math.floor(at / grid.columns) * detail, detail);
    // Enough lighter than its place to read, too little to hide the picture.
    const lift = Math.min(LIFT.most, Math.max(LIFT.least, LIFT.to / Math.max(...mean, 1)));
    write(ink, grid, bytes, at, rgb(mean.map((value) => value * lift + LIFT.add)));
  }
  return { url: canvas.toDataURL(), shown: grid.shown };
}

/** The mean color of the square of pixels `side` wide at `left` and `top`. */
function meanColor({ data, width }, left, top, side) {
  const sum = [0, 0, 0];
  for (let y = top; y < top + side; y++) for (let x = left; x < left + side; x++) {
    for (let c = 0; c < sum.length; c++) sum[c] += data[(y * width + x) * 4 + c];
  }
  return sum.map((value) => value / side ** 2);
}
