// The Local files page's sort bar (v2.18 Item 7): sort, its direction, Favourites, and Format, Genre and Year, with the
// organising bar's words. The values come from each file's ComicInfo.xml (Item 6); Favourites is the server's, so it keeps
// only matched comics. Plain functions, so they can be tested without a window.
import type { LocalFile } from '../../../shared/types.ts';
import { titleSortKey } from '../browse/organise.ts';
import { localIssueTitle } from './localissue.ts';

export type LocalSortKey = 'alpha' | 'read' | 'added' | 'year';

export interface LocalOrganise {
  sort: LocalSortKey;
  /** High to low. */
  desc: boolean;
  favourites: boolean;
  format: string;
  genre: string;
  year: string;
}

export const LOCAL_SORTS: { value: LocalSortKey; label: string }[] = [
  { value: 'alpha', label: 'A–Z' },
  { value: 'read', label: 'Recently read' },
  { value: 'added', label: 'Recently added' },
  { value: 'year', label: 'Year' },
];

/** As the page has always listed them: the last read first. */
export const LOCAL_DEFAULT: LocalOrganise = { sort: 'read', desc: true, favourites: false, format: '', genre: '', year: '' };

/** Where the bar is kept between runs. */
export const LOCAL_ORGANISE_KEY = 'localOrganise';

/** The bar as it was left on this PC, anything not understood put back to the start. */
export function recallLocalOrganise(saved: string | null): LocalOrganise {
  if (!saved) return LOCAL_DEFAULT;
  try {
    const data = JSON.parse(saved) as Partial<Record<keyof LocalOrganise, unknown>>;
    const word = (v: unknown) => (typeof v === 'string' ? v : '');
    return {
      sort: LOCAL_SORTS.some((s) => s.value === data.sort) ? (data.sort as LocalSortKey) : LOCAL_DEFAULT.sort,
      desc: typeof data.desc === 'boolean' ? data.desc : LOCAL_DEFAULT.desc,
      favourites: data.favourites === true,
      format: word(data.format),
      genre: word(data.genre),
      year: word(data.year),
    };
  } catch {
    return LOCAL_DEFAULT;
  }
}

/** What a file is sorted by. Null for "not known": those go last whichever way it runs. */
function keyOf(file: LocalFile, sort: LocalSortKey): string | number | null {
  if (sort === 'alpha') return titleSortKey(localIssueTitle(file));
  if (sort === 'read') return file.lastReadAt ? Date.parse(file.lastReadAt) || null : null;
  if (sort === 'added') return file.added;
  return file.comicInfo?.year ?? null;
}

const byTitle = (a: LocalFile, b: LocalFile) => titleSortKey(localIssueTitle(a)).localeCompare(titleSortKey(localIssueTitle(b))) || a.location.localeCompare(b.location);

/** The files that pass the bar's filters, in its order. */
export function organiseLocal(files: readonly LocalFile[], o: LocalOrganise): LocalFile[] {
  let out = [...files];
  if (o.favourites) out = out.filter((f) => f.fromServer?.favourite === true);
  if (o.format) out = out.filter((f) => f.comicInfo?.format === o.format);
  if (o.genre) out = out.filter((f) => f.comicInfo?.genres.includes(o.genre) ?? false);
  if (o.year) out = out.filter((f) => String(f.comicInfo?.year ?? '') === o.year);
  const keys = new Map(out.map((f) => [f, keyOf(f, o.sort)]));
  return out.sort((a, b) => {
    const ka = keys.get(a) ?? null;
    const kb = keys.get(b) ?? null;
    if (ka === null || kb === null) return ka === kb ? byTitle(a, b) : ka === null ? 1 : -1;
    const order = typeof ka === 'string' ? ka.localeCompare(kb as string) : ka - (kb as number);
    if (order !== 0) return o.desc ? -order : order;
    return byTitle(a, b);
  });
}

export interface LocalFilterOptions {
  formats: string[];
  genres: string[];
  years: string[];
}

/** What the menus offer: every value the files' ComicInfo has, years newest first. */
export function localFilterOptions(files: readonly LocalFile[]): LocalFilterOptions {
  const infos = files.map((f) => f.comicInfo).filter((i) => i !== null);
  const years = [...new Set(infos.map((i) => i.year).filter((y) => y !== null))].sort((a, b) => b - a);
  return {
    formats: [...new Set(infos.map((i) => i.format).filter((f) => f !== null))].sort((a, b) => a.localeCompare(b)),
    genres: [...new Set(infos.flatMap((i) => i.genres))].sort((a, b) => a.localeCompare(b)),
    years: years.map(String),
  };
}

export type LocalChipId = 'favourites' | 'format' | 'genre' | 'year';

/** One chip for each filter in use, in the bar's order. */
export function localChips(o: LocalOrganise): { id: LocalChipId; label: string }[] {
  const chips: { id: LocalChipId; label: string }[] = [];
  if (o.favourites) chips.push({ id: 'favourites', label: 'Favourites' });
  if (o.format) chips.push({ id: 'format', label: `Format: ${o.format}` });
  if (o.genre) chips.push({ id: 'genre', label: `Genre: ${o.genre}` });
  if (o.year) chips.push({ id: 'year', label: `Year: ${o.year}` });
  return chips;
}

export function clearLocalChip(o: LocalOrganise, id: LocalChipId): LocalOrganise {
  return { ...o, [id]: id === 'favourites' ? false : '' };
}

/** A sort chosen from the menu, its own way round: A to Z, and the newest first for the rest. */
export const withLocalSort = (o: LocalOrganise, sort: LocalSortKey): LocalOrganise => ({ ...o, sort, desc: sort !== 'alpha' });

/** Clear all: the filters go, the sort stays. */
export const clearLocalAll = (o: LocalOrganise): LocalOrganise => ({ ...o, favourites: false, format: '', genre: '', year: '' });
