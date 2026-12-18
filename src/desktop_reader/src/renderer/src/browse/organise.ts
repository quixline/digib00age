// What Browse does with the library's cards: which belong on the screen, how the organising bar filters, sorts and
// groups them, and the words round them. These are the web library's rules (frontend/js/app.js getFilteredLibrary and
// MENU_BAR_SPEC.md), kept in one place with no window in it so they can be tested.
import type { FieldScope, FolderEntry, FolderFile, LibraryCard, SeriesIssue } from '../../../shared/types.ts';
import { lastFolderName } from '../shell/screens.ts';
import type { Screen } from '../shell/screens.ts';

export type SortKey = 'alpha' | 'newest' | 'recent' | 'issues' | 'pages' | 'number';
export type GroupBy = '' | 'year' | 'genre' | 'publisher' | 'writer' | 'format';
export type BlackAndWhite = '' | 'yes' | 'no';

/** Everything the organising bar can be set to. A filter that is not in use is empty, null or false. */
export interface Organise {
  sort: SortKey;
  /** Ascending or descending. */
  desc: boolean;
  /** Only cards the reader has rated this many stars (1 to 5), or null. */
  stars: number | null;
  favourites: boolean;
  flagged: boolean;
  groupBy: GroupBy;
  genre: string;
  format: string;
  /** A decade as its first year, "1990". */
  decade: string;
  year: string;
  /** An age rating such as "Teen". */
  rating: string;
  bw: BlackAndWhite;
}

export const NO_FILTERS: Omit<Organise, 'sort' | 'desc'> = {
  stars: null,
  favourites: false,
  flagged: false,
  groupBy: '',
  genre: '',
  format: '',
  decade: '',
  year: '',
  rating: '',
  bw: '',
};

export const SERIES_DEFAULT: Organise = { sort: 'number', desc: false, ...NO_FILTERS };

export const DEFAULT_ORGANISE: Organise = { sort: 'alpha', desc: false, ...NO_FILTERS };

export const SORTS: { value: SortKey; label: string }[] = [
  { value: 'alpha', label: 'A–Z' },
  { value: 'newest', label: 'Newest' },
  { value: 'recent', label: 'Recent' },
  { value: 'issues', label: 'Issues' },
  { value: 'pages', label: 'Pages' },
];

/** On a series' own page the issues sort by their number first, and there is no count of issues to sort by. */
export const SERIES_SORTS: { value: SortKey; label: string }[] = [
  { value: 'number', label: 'Issue #' },
  { value: 'alpha', label: 'A–Z' },
  { value: 'newest', label: 'Newest' },
  { value: 'recent', label: 'Recent' },
  { value: 'pages', label: 'Pages' },
];

export const GROUPS: { value: GroupBy; label: string }[] = [
  { value: '', label: 'No grouping' },
  { value: 'year', label: 'Year' },
  { value: 'genre', label: 'Genre' },
  { value: 'publisher', label: 'Publisher' },
  { value: 'writer', label: 'Writer' },
  { value: 'format', label: 'Format' },
];

// --- which cards belong on the screen ---

/** The cards the screen is about, before the organising bar: the whole library, one kind of card, or one status. */
export function screenPool(screen: Screen, cards: readonly LibraryCard[]): LibraryCard[] {
  if (screen.kind === 'browse') {
    switch (screen.list) {
      case 'singles':
        return cards.filter((c) => c.formatGroup === 'Singles');
      case 'series':
        return cards.filter((c) => c.formatGroup === 'Series');
      case 'unread':
        return cards.filter((c) => c.matchUnread);
      case 'reading':
        return cards.filter((c) => c.matchReading);
      case 'read':
        return cards.filter((c) => c.matchRead);
      case 'all':
        break;
    }
  }
  return [...cards];
}

/** All, a Libraries tab and the status lists count every comic in the cards; Series and Singles count the cards. */
export function isFlat(screen: Screen): boolean {
  return screen.kind === 'library' || screen.kind === 'strip' || (screen.kind === 'browse' && screen.list !== 'series' && screen.list !== 'singles');
}

// --- the organising bar ---

/** A title as it sorts: no leading quote, no leading The, A or An. */
export function titleSortKey(title: string): string {
  return title.replace(/^['"]/, '').replace(/^(the|a|an)\s+/i, '').toLowerCase();
}

/** An issue number as it sorts: the numbers in order, then odd ones ("Annual"), then none at all. */
export function numberSortKey(number: string | null): number {
  if (number === null) return 2e9;
  const n = Number.parseFloat(number);
  return Number.isNaN(n) ? 1e9 : n;
}

const SORT_KEYS: Record<SortKey, (c: LibraryCard) => string | number> = {
  number: (c) => numberSortKey(c.number),
  alpha: (c) => titleSortKey(c.name),
  newest: (c) => (c.latestYear ?? 0) * 100 + (c.latestMonth ?? 0),
  recent: (c) => c.addedAt,
  issues: (c) => c.issueCount,
  pages: (c) => c.pageCount ?? 0,
};

/**
 * A series' issues with no month take the month of the nearest lower-numbered issue of the same year that has one, so an
 * undated #2500 doesn't sort below an older issue that is dated (numbers rise with dates). The web's seriesSort.js does
 * the same (inferSeriesMonths); keep them in step. Months that can't be told are 0.
 */
export function inferMonths(issues: readonly { id: number; number: string | null; year: number | null; month: number | null }[]): Map<number, number> {
  const months = new Map<number, number>();
  const byYear = new Map<number, typeof issues[number][]>();
  for (const issue of issues) {
    months.set(issue.id, issue.month ?? 0);
    if (!issue.year || issue.number === null || Number.isNaN(Number.parseFloat(issue.number))) continue;
    byYear.set(issue.year, [...(byYear.get(issue.year) ?? []), issue]);
  }
  for (const list of byYear.values()) {
    list.sort((a, b) => Number.parseFloat(a.number as string) - Number.parseFloat(b.number as string));
    let carried = 0;
    for (const issue of list) {
      if (issue.month) carried = issue.month;
      else months.set(issue.id, carried);
    }
  }
  return months;
}

export interface OrganiseOptions {
  /** Comics dated the same month are told apart by number, in the sort's direction (a series' issues). */
  tieByNumber?: boolean;
}

function compare(sort: SortKey, desc: boolean, tieByNumber = false) {
  const key = SORT_KEYS[sort];
  return (a: LibraryCard, b: LibraryCard): number => {
    const ka = key(a);
    const kb = key(b);
    const order = typeof ka === 'string' ? ka.localeCompare(kb as string) : ka - (kb as number);
    if (order !== 0) return desc ? -order : order;
    if (tieByNumber && sort === 'newest') {
      const byNumber = numberSortKey(a.number) - numberSortKey(b.number);
      if (byNumber !== 0) return desc ? -byNumber : byNumber;
    }
    // A tie (a bulk scan stamps many series in one instant) falls back to A–Z, whichever way it runs.
    return titleSortKey(a.name).localeCompare(titleSortKey(b.name));
  };
}

/** The cards that pass every filter in [o], in its order. Search results list name matches first (`searchRank`). */
export function organise(pool: readonly LibraryCard[], o: Organise, options: OrganiseOptions = {}): LibraryCard[] {
  let cards = [...pool];
  if (o.genre) cards = cards.filter((c) => c.genres.includes(o.genre));
  if (o.format) cards = cards.filter((c) => c.formats.includes(o.format));
  if (o.rating) cards = cards.filter((c) => c.ageRatings.includes(o.rating));
  if (o.decade) cards = cards.filter((c) => c.year !== null && Math.floor(c.year / 10) * 10 === Number(o.decade));
  if (o.year) cards = cards.filter((c) => String(c.year) === o.year);
  if (o.bw === 'yes') cards = cards.filter((c) => c.hasBw);
  if (o.bw === 'no') cards = cards.filter((c) => !c.hasBw);
  if (o.stars !== null) cards = cards.filter((c) => c.rating === o.stars);
  if (o.favourites) cards = cards.filter((c) => c.favourite);
  if (o.flagged) cards = cards.filter((c) => c.flagged);
  const chosen = compare(o.sort, o.desc, options.tieByNumber);
  return cards.sort((a, b) => (a.searchRank ?? 0) - (b.searchRank ?? 0) || chosen(a, b));
}

export interface FilterOptions {
  genres: string[];
  formats: string[];
  decades: string[];
  years: string[];
  ratings: string[];
}

/** What the filter dropdowns offer: the values found in [pool]. */
export function filterOptions(pool: readonly LibraryCard[]): FilterOptions {
  const years = [...new Set(pool.map((c) => c.year).filter((y): y is number => !!y))].sort((a, b) => b - a);
  return {
    genres: [...new Set(pool.flatMap((c) => c.genres))].sort(),
    formats: [...new Set(pool.flatMap((c) => c.formats))].sort(),
    decades: [...new Set(years.map((y) => Math.floor(y / 10) * 10))].map(String),
    years: years.map(String),
    ratings: [...new Set(pool.flatMap((c) => c.ageRatings))].sort(),
  };
}

export interface Group {
  name: string;
  cards: LibraryCard[];
}

/** The cards under headings, in the order each heading first turns up. A card goes under its first genre, writer or format. */
export function groupCards(cards: readonly LibraryCard[], by: GroupBy): Group[] {
  if (!by) return [{ name: '', cards: [...cards] }];
  const groups = new Map<string, LibraryCard[]>();
  for (const card of cards) {
    let key: string | undefined;
    if (by === 'year') key = card.year ? String(card.year) : undefined;
    if (by === 'publisher') key = card.publisher ?? undefined;
    if (by === 'genre') key = card.genres[0];
    if (by === 'writer') key = card.writers[0];
    if (by === 'format') key = card.formats[0];
    const name = key || 'Unknown';
    groups.set(name, [...(groups.get(name) ?? []), card]);
  }
  return [...groups].map(([name, list]) => ({ name, cards: list }));
}

// --- chips ---

export type ChipId = 'stars' | 'favourites' | 'flagged' | 'groupBy' | 'genre' | 'format' | 'decade' | 'year' | 'rating' | 'bw';
export interface Chip {
  id: ChipId;
  label: string;
}

/** One chip for each thing the bar is set to, in the bar's order. */
export function activeChips(o: Organise): Chip[] {
  const chips: Chip[] = [];
  if (o.stars !== null) chips.push({ id: 'stars', label: `Rated: ★ ${o.stars}` });
  if (o.favourites) chips.push({ id: 'favourites', label: 'Favourites' });
  if (o.flagged) chips.push({ id: 'flagged', label: 'Flagged' });
  if (o.groupBy) chips.push({ id: 'groupBy', label: `Group: ${GROUPS.find((g) => g.value === o.groupBy)?.label ?? o.groupBy}` });
  if (o.genre) chips.push({ id: 'genre', label: `Genre: ${o.genre}` });
  if (o.format) chips.push({ id: 'format', label: `Format: ${o.format}` });
  if (o.decade) chips.push({ id: 'decade', label: `Decade: ${o.decade}s` });
  if (o.year) chips.push({ id: 'year', label: `Year: ${o.year}` });
  if (o.rating) chips.push({ id: 'rating', label: `Rating: ${o.rating}` });
  if (o.bw) chips.push({ id: 'bw', label: `B&W: ${o.bw === 'yes' ? 'Yes' : 'No'}` });
  return chips;
}

/** [o] with one chip's setting cleared and nothing else touched. */
export function clearChip(o: Organise, id: ChipId): Organise {
  return { ...o, [id]: NO_FILTERS[id] };
}

/** Clear All Filters: every filter and the grouping go; how it is sorted stays. */
export function clearAll(o: Organise): Organise {
  return { sort: o.sort, desc: o.desc, ...NO_FILTERS };
}

// --- paging ---

export function pageCount(total: number, perPage: number): number {
  return Math.max(1, Math.ceil(total / perPage));
}

/** The page numbers to show: all of them up to seven, else the first, the last and two either side of this one. */
export function pageWindow(current: number, total: number): number[] {
  if (total <= 7) return Array.from({ length: total }, (_, i) => i + 1);
  const pages = new Set([1, total]);
  for (let i = Math.max(1, current - 2); i <= Math.min(total, current + 2); i++) pages.add(i);
  return [...pages].sort((a, b) => a - b);
}

// --- the words on a card ---

export type ReadState = 'unread' | 'progress' | 'read';

export function readState(c: LibraryCard): ReadState {
  if (c.issueCount > 0 && c.readCount === c.issueCount) return 'read';
  if (c.readCount > 0 || c.readingCount > 0) return 'progress';
  return 'unread';
}

/** How far through, 0 to 100: a Single or a queued issue by its pages, a series by the server's figure (or its finished issues). */
export function progressPercent(c: LibraryCard): number {
  if ((c.formatGroup === 'Singles' || c.linkAsIssue) && c.pageCount && c.pageCount > 0) {
    return Math.min(100, Math.round((c.currentPage / c.pageCount) * 100));
  }
  return c.seriesPercent ?? (c.issueCount === 0 ? 0 : Math.round((c.readCount / c.issueCount) * 100));
}

/** The bar at the foot of a cover: a percentage, or null for no bar. */
export function barPercent(state: ReadState, percent: number): number | null {
  if (state === 'read') return 100;
  return state === 'progress' ? percent : null;
}

/** The fill of the bar down a list row's left edge: the cover bar's figure (`barPercent`), or an empty track for none. */
export function sideStyle(percent: number | null): Record<string, string> {
  return { '--dg-pct': `${percent ?? 0}%` };
}

/**
 * What a list row says at its end: a series, how many of its issues are read; a single issue, how far through it is
 * while part-read. Null for nothing to say.
 */
export function rowFigure(c: LibraryCard): { text: string; label: string } | null {
  if (c.formatGroup === 'Singles' || c.linkAsIssue) {
    const percent = progressPercent(c);
    return readState(c) === 'progress' && percent > 0 ? { text: `${percent}%`, label: `${percent}% read` } : null;
  }
  if (c.issueCount === 0) return null;
  const text = `${c.readCount} of ${c.issueCount}`;
  return { text, label: `${text} issue${c.issueCount === 1 ? '' : 's'} read` };
}

/** The count under a card, as the web and mobile libraries word it: "12 issues", "24 pages" or "#4". */
export function countWords(c: LibraryCard): string | null {
  if (c.formatGroup === 'Singles') return c.pageCount === null ? null : `${c.pageCount} pages`;
  if (c.linkAsIssue) return c.number ? `#${c.number}` : null;
  return `${c.issueCount} issue${c.issueCount === 1 ? '' : 's'}`;
}

/** "5,296 Titles" (and "1 Title"): comics for the flat screens, cards for Series and Singles. */
export function titleCount(cards: readonly LibraryCard[], flat: boolean): string {
  const n = flat ? cards.reduce((sum, c) => sum + (c.issueCount > 0 ? c.issueCount : 1), 0) : cards.length;
  return `${n.toLocaleString('en-GB')} Title${n === 1 ? '' : 's'}`;
}

/** Home's strip cards, which are single issues: "24 pages" for a single, "#4" for an issue in a series. */
export function stripCount(card: { formatGroup: string; pageCount: number | null; number: string | null }): string | null {
  if (card.formatGroup === 'Singles') return card.pageCount === null ? null : `${card.pageCount} pages`;
  return card.number ? `#${card.number}` : null;
}

/** How far through a strip card is, 0 to 100, by its pages. */
export function stripProgress(card: { pageCount: number | null; currentPage: number }): number {
  if (!card.pageCount || card.pageCount <= 0) return 0;
  return Math.min(100, Math.round((card.currentPage / card.pageCount) * 100));
}

// --- a series' own page ---

/**
 * An issue dressed as a card, so the series page can use the same bar, filters, grouping and cards as Browse: its name
 * is its title (or the series if it has none), and it counts as one issue.
 */
/** [months] are the series' worked-out months (`inferMonths`); without them the issue's own is used. */
export function issueAsCard(issue: SeriesIssue, series: string, months?: ReadonlyMap<number, number>): LibraryCard {
  return {
    id: issue.id,
    name: issue.title ?? series,
    publisher: issue.publisher,
    year: issue.year,
    genres: issue.genres,
    formats: issue.format ? [issue.format] : [],
    ageRatings: issue.ageRating ? [issue.ageRating] : [],
    writers: issue.writer ? [issue.writer] : [],
    hasBw: issue.blackAndWhite,
    issueCount: 1,
    unreadCount: issue.readStatus === 'read' ? 0 : 1,
    readCount: issue.readStatus === 'read' ? 1 : 0,
    readingCount: issue.readStatus === 'reading' ? 1 : 0,
    matchUnread: issue.readStatus === 'unread',
    matchReading: issue.readStatus === 'reading',
    matchRead: issue.readStatus === 'read',
    favourite: issue.favourite,
    flagged: issue.flagged,
    rating: issue.rating,
    cover: issue.cover,
    formatGroup: 'Series',
    summary: issue.summary,
    pageCount: issue.pageCount,
    currentPage: issue.currentPage,
    seriesPercent: null,
    linkAsIssue: true,
    number: issue.number,
    latestYear: issue.year,
    latestMonth: months?.get(issue.id) ?? issue.month,
    addedAt: issue.addedAt,
    searchRank: null,
  };
}

// --- "view all" pages ---

const FIELD_NAMES: Record<string, string> = {
  genre: 'Genre',
  publisher: 'Publisher',
  writer: 'Writer',
  artist: 'Artist',
  format: 'Format',
  decade: 'Decade',
  year: 'Year',
  rating: 'Rating',
  folder: 'Folder',
  bw: 'Black & White',
  reading_queue: 'Reading Queue',
};

/** The chip for a "view all" page's own filter: "Genre: Sci-Fi", "Writer: Alan Moore", "Decade: 1990s", "Reading Queue". */
export function scopeLabel(scope: FieldScope): string {
  const name = FIELD_NAMES[scope.field] ?? scope.field;
  if (scope.field === 'folder') return `Folder: ${lastFolderName(scope.value ?? '')}`;
  if (scope.field === 'reading_queue' || scope.value === null) return name;
  const value =
    scope.label ??
    (scope.field === 'decade'
      ? `${scope.value}s`
      : scope.field === 'bw'
        ? scope.value === 'yes'
          ? 'Yes'
          : 'No'
        : scope.field === 'writer' || scope.field === 'artist'
          ? `#${scope.value}`
          : scope.value);
  return `${name}: ${value}`;
}

// --- Folder View ---

/** Folder View's sort choices: the library's, without Pages (MENU_BAR_SPEC §3). */
export const FOLDER_SORTS = SORTS.filter((s) => s.value !== 'pages');

/**
 * A comic in Folder View as a card: named for its series, as the web does, and counted by its number. In search results
 * [library] is the library's name and the card says where the comic is: "2000 AD › Judge Dredd › 1980s".
 */
export function folderFileAsCard(file: FolderFile, library?: string): LibraryCard {
  const card = { ...issueAsCard(file, file.series), searchRank: file.searchRank, name: file.series || file.title || (file.number ? `#${file.number}` : 'Untitled') };
  return library === undefined ? card : { ...card, where: [library, ...(file.folder === '' ? [] : file.folder.split('/'))].join(' › ') };
}

/**
 * What the organising bar leaves of one Folder View level (MENU_BAR_SPEC §3): the sort, Rated and the secondary filters
 * work on the comics only, folders stay put in their own A–Z order; Favourites and Flagged keep a folder that has one
 * somewhere under it. There is no Group by here.
 */
export function organiseFolder(folders: readonly FolderEntry[], files: readonly LibraryCard[], bar: Organise): { folders: FolderEntry[]; files: LibraryCard[] } {
  let kept = [...folders];
  if (bar.favourites) kept = kept.filter((f) => f.hasFavourite);
  if (bar.flagged) kept = kept.filter((f) => f.hasFlagged);
  return { folders: kept, files: organise(files, { ...bar, groupBy: '' }) };
}

/** Under a folder card: "1980–1993 · 12 issues", "2004 · 1 issue", or just "3 issues" when no comic has a year. */
export function folderCountWords(folder: FolderEntry): string {
  const issues = `${folder.issueCount} issue${folder.issueCount === 1 ? '' : 's'}`;
  if (folder.yearMin === null) return issues;
  const years = folder.yearMax === null || folder.yearMax === folder.yearMin ? `${folder.yearMin}` : `${folder.yearMin}–${folder.yearMax}`;
  return `${years} · ${issues}`;
}

/** "6 Items": the folders and comics shown at this level. */
export function itemCount(folders: number, files: number): string {
  const n = folders + files;
  return `${n.toLocaleString('en-GB')} Item${n === 1 ? '' : 's'}`;
}

