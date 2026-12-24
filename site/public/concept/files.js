// How the mock reads its files: their bytes, their format and their Markdown.
import { enc, markdownPreview } from '../formats.js';

const FORMATS = new Map([['json', 'json'], ['csv', 'csv'], ['tsv', 'tsv'], ['yaml', 'yaml'], ['yml', 'yaml'], ['xml', 'xml'], ['entitlements', 'xml']]);

/** The format Quick View lays a file out as, or undefined to show it as it is. */
export const formatOf = name => (name.includes('.') ? FORMATS.get(name.split('.').pop().toLowerCase()) : undefined);

/** The encoding of a text file that isn't UTF-8. */
export const UTF16 = 'UTF-16 LE';
const BYTE_ORDER_MARK = 0xfeff;

function utf16Bytes(text) {
  const marked = String.fromCharCode(BYTE_ORDER_MARK) + text;
  const bytes = new Uint8Array(marked.length * 2);
  const view = new DataView(bytes.buffer);
  for (let i = 0; i < marked.length; i++) view.setUint16(i * 2, marked.charCodeAt(i), true);
  return bytes;
}

/** A file's bytes: its own if it is binary, else its text in its encoding. */
export const bytesOf = file => file.bytes ?? (file.encoding === UTF16 ? utf16Bytes(file.content ?? '') : enc.encode(file.content ?? ''));

const TAGS = {
  heading: (level, html) => `<h${level}>${html}</h${level}>`,
  // Both arrive escaped. Only a web address becomes a link, so that an edit can't add a script.
  link: (label, url) => (url.startsWith('https://') ? `<a href="${url}">${label}</a>` : `<u>${label}</u>`)
};

/** A Markdown file as HTML. */
export const renderMarkdown = text => markdownPreview(String(text ?? '').replace(/\r\n/g, '\n'), TAGS);
