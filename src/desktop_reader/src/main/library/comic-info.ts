// What a comic says about itself in its ComicInfo.xml (v2.18 Item 6), read on this PC so that a file the server doesn't have
// still has an issue page. The tablet's rules (comic_info.dart): the file comes from inside an archive anyone could have
// made, so only a small one is read, one that declares a DTD or entities is refused whole, and only the plain fields are
// kept, each cut to a sensible length. Nothing in it is ever fetched, run or shown as anything but text.
import type { ComicInfo } from '../../shared/types.ts';

/** A ComicInfo.xml bigger than this isn't read. Real ones are a few kilobytes. */
export const MAX_COMIC_INFO_BYTES = 1024 * 1024;

/** The longest the Summary is kept, and any other field. */
const MAX_SUMMARY = 20000;
const MAX_FIELD = 1000;
const MAX_GENRES = 50;

const FIELDS = new Set(['Series', 'Number', 'Title', 'Volume', 'Publisher', 'Year', 'Format', 'Genre', 'Writer', 'Penciller', 'Summary', 'AgeRating', 'LanguageISO', 'PageCount']);

// The file is read in one pass. These patterns only ever look at the place they are put (the "y"), never ahead for an ending
// that may not be there: a pattern that did, tried from every "<" of a crafted file, held the app for minutes.
const DECLARATION = /<!(DOCTYPE|ENTITY)/i;
const OPEN = /<([A-Za-z][\w.-]*)(?=[\s>])/y;
const CLOSE = /<\/([A-Za-z][\w.-]*)\s*>/y;
const REFERENCE = /&(#x[0-9A-Fa-f]{1,6}|#[0-9]{1,7}|lt|gt|amp|quot|apos);/g;
const NAMED: Record<string, string> = { lt: '<', gt: '>', amp: '&', quot: '"', apos: "'" };

const at = (pattern: RegExp, text: string, index: number): RegExpExecArray | null => {
  pattern.lastIndex = index;
  return pattern.exec(text);
};

/** [text] with each stretch from [open] to the next [close] given to [inside], and the text between them to [outside]. */
function between(text: string, open: string, close: string, inside: (s: string) => string, outside: (s: string) => string = (s) => s): string {
  let out = '';
  let done = 0;
  for (;;) {
    const start = text.indexOf(open, done);
    const end = start < 0 ? -1 : text.indexOf(close, start + open.length);
    if (end < 0) return out + outside(text.slice(done));
    out += outside(text.slice(done, start)) + inside(text.slice(start + open.length, end));
    done = end + close.length;
  }
}

/** What is between the ComicInfo tags, or null if there are none. */
function insideRoot(xml: string): string | null {
  const name = 'ComicInfo';
  let start = xml.indexOf(`<${name}`);
  while (start >= 0 && /\w/.test(xml.charAt(start + 1 + name.length))) start = xml.indexOf(`<${name}`, start + 1);
  const from = start < 0 ? -1 : xml.indexOf('>', start);
  if (from < 0) return null;
  for (let end = xml.lastIndexOf(`</${name}`); end > from; end = xml.lastIndexOf(`</${name}`, end - 1)) {
    if (at(CLOSE, xml, end)?.[1] === name) return xml.slice(from + 1, end);
  }
  return null;
}

/** The text of each known field in [body]. The first of a field that says anything counts, as the server reads it. */
function fieldsOf(body: string): Map<string, string> {
  // Where each name is last closed, so that an ending is only looked for when there is one.
  const lastClose = new Map<string, number>();
  for (let i = body.indexOf('</'); i >= 0; i = body.indexOf('</', i + 2)) {
    const name = at(CLOSE, body, i)?.[1];
    if (name) lastClose.set(name, i);
  }
  const fields = new Map<string, string>();
  let tagEnd = -1;
  let i = body.indexOf('<');
  while (i >= 0) {
    let next = i + 1;
    const name = at(OPEN, body, i)?.[1];
    if (name) {
      if (tagEnd < i) tagEnd = body.indexOf('>', i);
      if (tagEnd < 0) break;
      if (body[tagEnd - 1] !== '/' && (lastClose.get(name) ?? -1) > tagEnd) {
        let end = body.indexOf(`</${name}`, tagEnd);
        while (at(CLOSE, body, end)?.[1] !== name) end = body.indexOf(`</${name}`, end + 1);
        if (FIELDS.has(name) && !fields.has(name)) {
          const value = textOf(body.slice(tagEnd + 1, end), name === 'Summary' ? MAX_SUMMARY : MAX_FIELD);
          if (value) fields.set(name, value);
        }
        next = end + 2;
      }
    }
    i = body.indexOf('<', next);
  }
  return fields;
}

function plain(raw: string): string {
  return between(raw, '<', '>', () => '').replace(REFERENCE, (whole, ref: string) => {
    if (ref in NAMED) return NAMED[ref];
    const code = ref.startsWith('#x') ? parseInt(ref.slice(2), 16) : parseInt(ref.slice(1), 10);
    if (!Number.isFinite(code) || code === 0 || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) return whole;
    return String.fromCodePoint(code);
  });
}

// An element's text: its CDATA as written, any tags inside dropped, the five named references and numbered ones read.
function textOf(raw: string, most: number): string {
  const out = between(raw, '<![CDATA[', ']]>', (s) => s, plain).trim();
  if (out.length <= most) return out;
  // Not through the middle of a character that takes two units.
  const last = out.charCodeAt(most - 1);
  return out.slice(0, last >= 0xd800 && last <= 0xdbff ? most - 1 : most);
}

/** What [bytes], a ComicInfo.xml, says; null if it isn't one, is too big, or declares a DTD or entities. Never throws. */
export function parseComicInfo(bytes: Uint8Array): ComicInfo | null {
  if (bytes.length > MAX_COMIC_INFO_BYTES) return null;
  try {
    const xml = new TextDecoder('utf-8', { fatal: false }).decode(bytes);
    if (DECLARATION.test(xml)) return null;
    const body = insideRoot(between(xml, '<!--', '-->', () => ''));
    if (body === null) return null;
    const fields = fieldsOf(body);
    const word = (key: string): string | null => fields.get(key) ?? null;
    const number = (key: string): number | null => {
      const raw = fields.get(key);
      if (!raw || !/^\d+$/.test(raw)) return null;
      const v = Number(raw);
      return v > 0 && v < 100000 ? v : null;
    };
    const rating = word('AgeRating');
    const info: ComicInfo = {
      series: word('Series'),
      number: word('Number'),
      title: word('Title'),
      volume: number('Volume'),
      publisher: word('Publisher'),
      year: number('Year'),
      format: word('Format'),
      genres: (fields.get('Genre') ?? '').split(',').map((g) => g.trim()).filter((g) => g !== '').slice(0, MAX_GENRES),
      writer: word('Writer'),
      artist: word('Penciller'),
      summary: word('Summary'),
      ageRating: rating === 'Unknown' ? null : rating,
      language: word('LanguageISO'),
      pageCount: number('PageCount'),
    };
    return isEmpty(info) ? null : info;
  } catch {
    return null;
  }
}

function isEmpty(info: ComicInfo): boolean {
  return (
    info.series === null &&
    info.number === null &&
    info.title === null &&
    info.publisher === null &&
    info.year === null &&
    info.format === null &&
    info.genres.length === 0 &&
    info.writer === null &&
    info.artist === null &&
    info.summary === null
  );
}

/** Whether an archive entry is a comic's ComicInfo.xml, wherever in it. */
export function isComicInfoName(name: string): boolean {
  return (name.split(/[\\/]/).pop() ?? '').toLowerCase() === 'comicinfo.xml';
}

/** The one to read of several: the one nearest the top. */
export function pickComicInfo<T extends { name: string }>(entries: Iterable<T>): T | null {
  let best: T | null = null;
  let depth = Infinity;
  for (const entry of entries) {
    if (!isComicInfoName(entry.name)) continue;
    const d = (entry.name.match(/[\\/]/g) ?? []).length;
    if (d < depth) {
      best = entry;
      depth = d;
    }
  }
  return best;
}

/** What the store keeps of [info]: a JSON text, or '' for "looked, and there was none". */
export function savedComicInfo(info: ComicInfo | null): string {
  return info ? JSON.stringify(info) : '';
}

/** [saved] read back; anything of the wrong kind is left out. */
export function readSavedComicInfo(saved: string | null): ComicInfo | null {
  if (!saved) return null;
  try {
    const data = JSON.parse(saved) as Record<string, unknown>;
    const s = (key: string): string | null => (typeof data[key] === 'string' && data[key] !== '' ? (data[key] as string) : null);
    const n = (key: string): number | null => (typeof data[key] === 'number' && Number.isSafeInteger(data[key]) ? (data[key] as number) : null);
    return {
      series: s('series'),
      number: s('number'),
      title: s('title'),
      volume: n('volume'),
      publisher: s('publisher'),
      year: n('year'),
      format: s('format'),
      genres: Array.isArray(data.genres) ? data.genres.filter((g): g is string => typeof g === 'string' && g !== '') : [],
      writer: s('writer'),
      artist: s('artist'),
      summary: s('summary'),
      ageRating: s('ageRating'),
      language: s('language'),
      pageCount: n('pageCount'),
    };
  } catch {
    return null;
  }
}
