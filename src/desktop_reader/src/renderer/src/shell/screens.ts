// The screens of the library side of the app, and what the side menu and the search field say about them.
// Plain data and functions, so they can be tested without a window.
import type { Credit, FieldScope, LibraryTab } from '../../../shared/types.ts';
import type { Place } from '../local/localfiles.ts';

/** The lists the side menu opens as a Browse screen. */
export type BrowseList = 'all' | 'singles' | 'series' | 'unread' | 'reading' | 'read';

export type Screen =
  | { kind: 'home' }
  | { kind: 'browse'; list: BrowseList }
  /** A Libraries tab: Folder View if its `viewMode` is `folder` (at [path], names joined by "/", '' or none for the root), otherwise Browse scoped to the tab. */
  | { kind: 'library'; tab: LibraryTab; path?: string }
  /**
   * All, narrowed to one field's value: "View all" on a Home strip the admin added (named after the strip), or a genre,
   * format, writer or artist pressed on a series or issue page, which [from] says how to go back to.
   */
  | { kind: 'strip'; title: string; scope: FieldScope; from?: { screen: Screen; detail: Detail[] } }
  /**
   * The comics on this PC (File > Local files). It needs no server, and has no entry in the side menu. [folder] is where
   * Folder view stands, none or the root at the top.
   */
  | { kind: 'local'; folder?: Place };

export const HOME: Screen = { kind: 'home' };
export const LOCAL: Screen = { kind: 'local' };

/** A page opened from a list, shown over it until Back: a series with its issues, one issue, or a comic on this PC (v2.18 Item 6). */
export type Detail = { kind: 'series'; anchor: number; scope?: FieldScope } | { kind: 'issue'; id: number } | { kind: 'local'; location: string };

/** What a page's key and history step call it. */
export function detailKey(d: Detail): string {
  if (d.kind === 'series') return `s${d.anchor}:${d.scope?.field ?? ''}=${d.scope?.value ?? ''}`;
  return d.kind === 'issue' ? `i${d.id}` : `l${d.location}`;
}

/**
 * What the Issue page button on a comic on this PC opens: the server's page for a comic the server has, while it can be
 * reached, and otherwise the comic's own page.
 */
export function localIssueDetail(file: { location: string; issueId: number | null }, reachable: boolean): Detail {
  return file.issueId !== null && reachable ? { kind: 'issue', id: file.issueId } : { kind: 'local', location: file.location };
}

/** The screen a link on a series or issue page opens. [detail] is the pages open over [from] when it was pressed. */
export function fieldScreen(scope: FieldScope, from: Screen, detail: Detail[]): Screen {
  return { kind: 'strip', title: scope.label ?? scope.value ?? '', scope, from: { screen: from, detail } };
}

/** Where Back goes from a "view all" page: to the page whose link opened it, or Home. */
export function backFrom(screen: Screen): { screen: Screen; detail: Detail[] } {
  return (screen.kind === 'strip' && screen.from) || { screen: HOME, detail: [] };
}

/** What pressing a writer or artist narrows to, or null for a name the server has no person for. */
export function creditScope(field: 'writer' | 'artist', person: Credit): FieldScope | null {
  return person.id === null ? null : { field, value: String(person.id), label: person.name };
}

/** What an issue page's format pill opens, as the web's does: the series, for a series of several issues. */
export function formatTarget(issue: { id: number; format: string | null; count: number | null }): { kind: 'series'; anchor: number } | { kind: 'field'; scope: FieldScope } | null {
  if (!issue.format) return null;
  if (issue.format === 'Series' && (issue.count ?? 0) > 1) return { kind: 'series', anchor: issue.id };
  return { kind: 'field', scope: { field: 'format', value: issue.format } };
}

/** The scope a screen narrows its titles by, if it does: what a series opened from it lists only the matching issues of. */
export function screenScope(screen: Screen): FieldScope | undefined {
  return screen.kind === 'strip' ? screen.scope : undefined;
}

/** What a card on [screen] opens: as [openingCard], and a series carries the screen's scope, as the web's does. */
export function openingCardOn(screen: Screen, card: { id: number; formatGroup: string; linkAsIssue?: boolean }): Detail {
  const detail = openingCard(card);
  const scope = screenScope(screen);
  return detail.kind === 'series' && scope ? { ...detail, scope } : detail;
}

/** What a card opens: a single (or a lone issue) opens its issue page, a series opens its issues. [id] is the card's id. */
export function openingCard(card: { id: number; formatGroup: string; linkAsIssue?: boolean }): Detail {
  return card.formatGroup === 'Singles' || card.linkAsIssue ? { kind: 'issue', id: card.id } : { kind: 'series', anchor: card.id };
}

const LIST_NAMES: Record<BrowseList, string> = {
  all: 'All',
  singles: 'Singles',
  series: 'Series',
  unread: 'Unread',
  reading: 'Reading',
  read: 'Read',
};

/** The screen's name, as the side menu and the heading say it. */
export function screenTitle(screen: Screen): string {
  if (screen.kind === 'home') return 'Home';
  if (screen.kind === 'browse') return LIST_NAMES[screen.list];
  if (screen.kind === 'strip') return screen.title;
  if (screen.kind === 'local') return 'Local files';
  return screen.tab.name;
}

/** The search field's prompt: it searches the screen you are on, as the web's does ("Search All", "Search Series"…). */
export function searchPlaceholder(screen: Screen): string {
  return screen.kind === 'home' ? 'Search All' : `Search ${screenTitle(screen)}`;
}

/** A short name that is the same for the same screen and different for any other, for keeping state per screen. */
export function screenKey(screen: Screen): string {
  if (screen.kind === 'home') return 'home';
  if (screen.kind === 'local') return 'local';
  if (screen.kind === 'strip') return `strip:${screen.scope.field}:${screen.scope.value ?? ''}`;
  return screen.kind === 'browse' ? `browse:${screen.list}` : `library:${screen.tab.id}`;
}

/** The screen a side-menu entry stands for: a "view all" page is All, narrowed, so All stays lit. */
export function menuScreen(screen: Screen): Screen {
  return screen.kind === 'strip' ? { kind: 'browse', list: 'all' } : screen;
}

export function sameScreen(a: Screen, b: Screen): boolean {
  if (a.kind !== b.kind) return false;
  if (a.kind === 'browse' && b.kind === 'browse') return a.list === b.list;
  if (a.kind === 'library' && b.kind === 'library') return a.tab.id === b.tab.id;
  if (a.kind === 'strip' && b.kind === 'strip') return screenKey(a) === screenKey(b);
  return true;
}

/**
 * The screen to show once the tabs are known: a Libraries tab that is no longer there (hidden or deleted on the
 * server) goes back to Home. A tab that is still there is swapped for its current copy, so a rename shows.
 */
export function resolveScreen(screen: Screen, tabs: readonly LibraryTab[]): Screen {
  if (screen.kind !== 'library') return screen;
  const now = tabs.find((tab) => tab.id === screen.tab.id);
  return now ? { ...screen, tab: now } : HOME;
}

/** The folder one level up from [path] ('' is the root, which has none). */
export function folderParent(path: string): string {
  const cut = path.lastIndexOf('/');
  return cut < 0 ? '' : path.slice(0, cut);
}

/** The folder called [name] inside [path]. */
export function folderChild(path: string, name: string): string {
  return path === '' ? name : `${path}/${name}`;
}

/** The last name in a folder path, split on either kind of slash: where a folder strip's list says it is "Folder: Indie". */
export function lastFolderName(path: string): string {
  const names = path.split(/[\\/]/).filter((name) => name !== '');
  return names.length > 0 ? names[names.length - 1] : path;
}

/** The glyph in a Libraries tab's circle: the first letter, or # for a name that starts with a digit ("2000 AD"). */
export function tabGlyph(name: string): string {
  const first = Array.from(name.trim())[0];
  if (!first) return '#';
  return /\d/.test(first) ? '#' : first.toUpperCase();
}
