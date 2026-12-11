// The screens of the library side of the app, and what the side menu and the search field say about them.
// Plain data and functions, so they can be tested without a window.
import type { LibraryTab } from '../../../shared/types.ts';

/** The lists the side menu opens as a Browse screen. */
export type BrowseList = 'all' | 'singles' | 'series' | 'unread' | 'reading' | 'read';

export type Screen =
  | { kind: 'home' }
  | { kind: 'browse'; list: BrowseList }
  /** A Libraries tab: Folder View if its `viewMode` is `folder`, otherwise Browse scoped to the tab. */
  | { kind: 'library'; tab: LibraryTab };

export const HOME: Screen = { kind: 'home' };

/** A page opened from a list, shown over it until Back: a series with its issues, or one issue. */
export type Detail = { kind: 'series'; anchor: number } | { kind: 'issue'; id: number };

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
  return screen.tab.name;
}

/** The search field's prompt: it searches the screen you are on, as the web's does ("Search All", "Search Series"…). */
export function searchPlaceholder(screen: Screen): string {
  return screen.kind === 'home' ? 'Search All' : `Search ${screenTitle(screen)}`;
}

/** A short name that is the same for the same screen and different for any other, for keeping state per screen. */
export function screenKey(screen: Screen): string {
  if (screen.kind === 'home') return 'home';
  return screen.kind === 'browse' ? `browse:${screen.list}` : `library:${screen.tab.id}`;
}

export function sameScreen(a: Screen, b: Screen): boolean {
  if (a.kind !== b.kind) return false;
  if (a.kind === 'browse' && b.kind === 'browse') return a.list === b.list;
  if (a.kind === 'library' && b.kind === 'library') return a.tab.id === b.tab.id;
  return true;
}

/**
 * The screen to show once the tabs are known: a Libraries tab that is no longer there (hidden or deleted on the
 * server) goes back to Home. A tab that is still there is swapped for its current copy, so a rename shows.
 */
export function resolveScreen(screen: Screen, tabs: readonly LibraryTab[]): Screen {
  if (screen.kind !== 'library') return screen;
  const now = tabs.find((tab) => tab.id === screen.tab.id);
  return now ? { kind: 'library', tab: now } : HOME;
}

/** The glyph in a Libraries tab's circle: the first letter, or # for a name that starts with a digit ("2000 AD"). */
export function tabGlyph(name: string): string {
  const first = Array.from(name.trim())[0];
  if (!first) return '#';
  return /\d/.test(first) ? '#' : first.toUpperCase();
}
