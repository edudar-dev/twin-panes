// The layer under a Markdown page: the source it was written as and the bytes that is on disk.
import { enc, esc, MARKER } from '../formats.js';

const FENCE = /^```/;
const LINE_BREAK = 1;

/**
 * The file cut into blocks, one for each element that `markdownPreview` in formats.js makes of
 * it and in that order: the block's kind, its text and the offset of its first byte.
 */
export function blocksOf(text) {
  const lines = text.split('\n'), blocks = [];
  let at = 0, offset = 0;
  while (at < lines.length) {
    const first = at, line = lines[at];
    const takeWhile = (test) => { while (at < lines.length && test(lines[at])) at++; };
    let kind = 'text';
    if (!line.trim()) { kind = null; at++; }
    else if (/^#{1,6} /.test(line)) { kind = 'heading'; at++; }
    else if (FENCE.test(line)) { kind = 'code'; at++; takeWhile((each) => !FENCE.test(each)); at++; }
    else if (/^-{3,}$/.test(line)) { kind = 'rule'; at++; }
    else if (/^>/.test(line)) { kind = 'quote'; takeWhile((each) => /^>/.test(each)); }
    else if (line.includes('|') && /^[\s|:-]+$/.test(lines[at + 1] ?? '') && lines[at + 1].includes('-')) { kind = 'table'; takeWhile((each) => each.includes('|')); }
    else if (MARKER.test(line)) { kind = 'list'; takeWhile((each) => MARKER.test(each)); }
    else { at++; takeWhile((each) => each.trim() && !/^(#{1,6} |```|>)/.test(each) && !MARKER.test(each)); }
    const taken = lines.slice(first, at).join('\n');
    if (kind) blocks.push({ kind, offset, text: taken });
    offset += enc.encode(taken).length + LINE_BREAK;
  }
  return blocks;
}

/**
 * What Markdown says by signs: a line's start, a link or picture, code and strong text with what's
 * between their signs, where a link is only text, and a table's cells.
 */
const SIGNS = /^(?:#{1,6} |> ?|\s*(?:[-*+]|\d+\.) +|\|[\s|:-]+\|$)|(!?)\[([^\]]+)\]\(([^)\s]+)\)|`([^`]+)`|\*\*([^*]+)\*\*|(?<=^|\s)\|(?=\s|$)/gm;
const mark = (signs) => `<u>${esc(signs)}</u>`;

/** A block's source as HTML, its signs marked, with each link's label a link to be led on. */
export function sourceHtml({ kind, text }) {
  if (kind === 'code') return text.split('\n').map((line) => (FENCE.test(line) ? mark(line) : esc(line))).join('\n');
  let html = '', from = 0;
  for (const { 0: signs, 1: bang, 2: label, 3: url, 4: code, 5: strong, index } of text.matchAll(SIGNS)) {
    html += esc(text.slice(from, index));
    const within = code ?? strong;
    if (within !== undefined) {
      const sign = mark(signs.slice(0, signs.indexOf(within)));
      html += sign + esc(within) + sign;
    } else html += !label || bang ? mark(signs) : `${mark('[')}<a href="#">${esc(label)}</a>${mark(`](${url})`)}`;
    from = index + signs.length;
  }
  return html + esc(text.slice(from));
}

const isBlank = (byte) => byte === 0x20 || byte === 0x0a;
const isWord = (byte) => /[0-9A-Za-z]/.test(String.fromCharCode(byte)) && byte < 0x80;

/** Bytes in hex as HTML, with blanks, letters and digits, and everything else each in a color. */
export const bytesHtml = (bytes) => Array.from(bytes, (byte) => {
  const hex = byte.toString(16).padStart(2, '0');
  if (isBlank(byte)) return `<s>${hex}</s>`;
  return isWord(byte) ? hex : `<u>${hex}</u>`;
}).join(' ');
