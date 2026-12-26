// How the mock reads its files: their bytes, their format and their Markdown.
import { enc, markdownPreview } from '../formats.js';
import { SHOT, shotPicture } from '../shots.js';

const FORMATS = new Map([['json', 'json'], ['csv', 'csv'], ['tsv', 'tsv'], ['yaml', 'yaml'], ['yml', 'yaml'], ['toml', 'toml'], ['xml', 'xml'], ['plist', 'xml'], ['entitlements', 'xml']]);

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

// An edit reaches the preview, so only these shapes load or lead anywhere: a web address,
// a relative path on the mock's disk, and an image among the site's own files.
const DISK_PATH = /^[^:/#\\][^:]*$/;
/** Whether the preview makes a link of this address; any other stays plain text. */
export const isLink = url => url.startsWith('https://') || DISK_PATH.test(url);
const SITE_IMAGE = /^\/[\w-]+\.(?:jpg|png|webp)$/;

// What these are given arrives escaped.
function link(label, url) {
  if (!isLink(url)) return `<u>${label}</u>`;
  // A disk path is followed by the page's script, so it is never an address.
  return url.startsWith('https://') ? `<a href="${url}">${label}</a>` : `<a href="#" data-disk-path="${url}">${label}</a>`;
}

const TAGS = {
  heading: (level, html) => `<h${level}>${html}</h${level}>`,
  link,
  image: (alt, url) => {
    const [, view, theme] = url.match(SHOT) ?? [];
    if (view) return shotPicture(view, theme, alt);
    return SITE_IMAGE.test(url) ? `<img src="${url}" alt="${alt}">` : `<u>${alt}</u>`;
  }
};

/** A Markdown file as HTML, with any of `TAGS` marked up as `tags` has it. */
export const renderMarkdown = (text, tags) => markdownPreview(String(text ?? '').replace(/\r\n/g, '\n'), { ...TAGS, ...tags });
