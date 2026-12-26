// What a list's item is on disk, which X-ray shows for the row.
import { enc } from '../formats.js';
import { bytesOf } from './files.js';
import { bytesHtml } from './source.js';

const hex = (value, digits = 0) => value.toString(16).toUpperCase().padStart(digits, '0');
const number = (value) => value.toLocaleString('en-US');
const sizeOf = (item) => item.size || bytesOf(item).length;
/** The type macOS knows it by. The disk has the module of a file of the app's source instead. */
const typeOf = (item) => (item.name.endsWith('.swift') ? 'public.swift-source' : item.uti);

/** What the item's cells stand for, as HTML in the columns' order: a folder has no size. */
export const cellsOnDisk = (item) => [
  bytesHtml(enc.encode(item.name)), typeOf(item), item.type === 'dir' ? '' : `0x${hex(sizeOf(item))}`
];

/** What more the disk knows of the item than its row has room for. */
export function recordOf(item) {
  const size = item.type === 'dir' ? `${number(item.children?.length ?? 0)} items` : `${number(sizeOf(item))} bytes`;
  return [item.perms, typeOf(item), item.modified, size].filter(Boolean).join(' · ');
}

/** Lines of bytes in hex as HTML, each after its offset in the file: `lines` at most, `letters` wide. */
export function dumpHtml(bytes, offset, { letters, lines }) {
  const OFFSET_DIGITS = 5, LEAST_ACROSS = 4, LETTERS_PER_BYTE = 3;
  const across = Math.max(LEAST_ACROSS, Math.floor((letters - OFFSET_DIGITS - 2) / LETTERS_PER_BYTE));
  const rows = [];
  for (let at = 0; at < bytes.length && rows.length < lines; at += across) {
    rows.push(`<b>${hex(offset + at, OFFSET_DIGITS)}</b>  ${bytesHtml(bytes.subarray(at, at + across))}`);
  }
  return rows.join('\n');
}
