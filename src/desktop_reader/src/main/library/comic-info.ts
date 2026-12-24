// What a comic says about itself in its ComicInfo.xml (v2.18 Item 6), read on this PC so that a file the server doesn't have
// still has an issue page. The tablet's rules (comic_info.dart): the file comes from inside an archive anyone could have
// made, so only a small one is read, one that declares a DTD or entities is refused whole, and only the plain fields are
// kept, each cut to a sensible length. Nothing in it is ever fetched, run or shown as anything but text.
import type { ComicInfo } from '../../shared/types.ts';

/** A ComicInfo.xml bigger than this isn't read. Real ones are a few kilobytes. */
export const MAX_COMIC_INFO_BYTES = 1024 * 1024;

const MAX_FIELD = 20000;

const DECLARATION = /<!(DOCTYPE|ENTITY)/i;
const COMMENT = /<!--[\s\S]*?-->/g;
const ROOT = /<ComicInfo\b[^>]*>([\s\S]*)<\/ComicInfo\s*>/;
const ELEMENT = /<([A-Za-z][\w.-]*)(?:\s[^>]*)?>([\s\S]*?)<\/\1\s*>/g;
const CDATA = /<!\[CDATA\[([\s\S]*?)\]\]>/g;
const TAG = /<[^>]*>/g;
const REFERENCE = /&(#x[0-9A-Fa-f]{1,6}|#[0-9]{1,7}|lt|gt|amp|quot|apos);/g;
const NAMED: Record<string, string> = { lt: '<', gt: '>', amp: '&', quot: '"', apos: "'" };

function plain(raw: string): string {
  return raw.replace(TAG, '').replace(REFERENCE, (whole, ref: string) => {
    if (ref in NAMED) return NAMED[ref];
    const code = ref.startsWith('#x') ? parseInt(ref.slice(2), 16) : parseInt(ref.slice(1), 10);
    if (!Number.isFinite(code) || code === 0 || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) return whole;
    return String.fromCodePoint(code);
  });
}

// An element's text: its CDATA as written, any tags inside dropped, the five named references and numbered ones read.
function textOf(raw: string): string {
  let out = '';
  let at = 0;
  for (const m of raw.matchAll(CDATA)) {
    out += plain(raw.slice(at, m.index)) + m[1];
    at = m.index! + m[0].length;
  }
  out = (out + plain(raw.slice(at))).trim();
  return out.length > MAX_FIELD ? out.slice(0, MAX_FIELD) : out;
}

/** What [bytes], a ComicInfo.xml, says; null if it isn't one, is too big, or declares a DTD or entities. Never throws. */
export function parseComicInfo(bytes: Uint8Array): ComicInfo | null {
  if (bytes.length > MAX_COMIC_INFO_BYTES) return null;
  try {
    const xml = new TextDecoder('utf-8', { fatal: false }).decode(bytes);
    if (DECLARATION.test(xml)) return null;
    const root = ROOT.exec(xml.replace(COMMENT, ''));
    if (!root) return null;
    const fields = new Map<string, string>();
    for (const m of root[1].matchAll(ELEMENT)) {
      const value = textOf(m[2]);
      // The first of a field counts, as the server reads it.
      if (value && !fields.has(m[1])) fields.set(m[1], value);
    }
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
      genres: (fields.get('Genre') ?? '').split(',').map((g) => g.trim()).filter((g) => g !== ''),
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

/** "Judge Dredd: The Cursed Earth #1", or what there is of it; null with no series or title. */
export function comicInfoTitle(info: ComicInfo): string | null {
  const parts = [info.series, info.title !== info.series ? info.title : null].filter((p): p is string => !!p);
  if (parts.length === 0) return null;
  const name = parts.join(': ');
  return info.number ? `${name} #${info.number}` : name;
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
