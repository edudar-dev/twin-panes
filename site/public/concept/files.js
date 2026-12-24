// How the mock reads its files: their bytes, their format and their Markdown.
import { enc, markdownPreview } from '../formats.js';

const FORMATS = new Map([['json', 'json'], ['csv', 'csv'], ['tsv', 'tsv'], ['yaml', 'yaml'], ['yml', 'yaml'], ['xml', 'xml']]);

/** The format Quick View lays a file out as, or undefined to show it as it is. */
export const formatOf = name => (name.includes('.') ? FORMATS.get(name.split('.').pop().toLowerCase()) : undefined);

/** A file's bytes: its own if it is binary, else its text as UTF-8. */
export const bytesOf = file => file.bytes ?? enc.encode(file.content ?? '');

const TAGS = {
  heading: (level, html) => `<h${level}>${html}</h${level}>`,
  // Both arrive escaped. Only a web address becomes a link, so that an edit can't add a script.
  link: (label, url) => (url.startsWith('https://') ? `<a href="${url}">${label}</a>` : `<u>${label}</u>`)
};

/** A Markdown file as HTML. */
export const renderMarkdown = text => markdownPreview(String(text ?? '').replace(/\r\n/g, '\n'), TAGS);
