// Where the library screens have been, for the mouse's Back and Forward buttons (v2.14 Item 2). A step is a screen,
// a folder, a series or issue page, the Welcome screen or the User guide; typing a search and turning a page of titles are not.
// Plain data and functions, so they can be tested without a window.
import { screenKey } from './screens.ts';
import type { Detail, Screen } from './screens.ts';

export interface Spot {
  screen: Screen;
  /** The pages opened over the screen, newest last. */
  detail: Detail[];
  /** The Welcome screen, asked for from the Help menu, is over all of it. */
  welcome?: boolean;
  /** The User guide, asked for from the Help menu, is over all of it (v2.15 Item 2). */
  guide?: boolean;
}

export interface History {
  past: Spot[];
  now: Spot;
  /** What Back has left ahead, the furthest first. */
  future: Spot[];
}

export const startAt = (now: Spot): History => ({ past: [], now, future: [] });

const folderKey = (screen: Screen): string => {
  if (screen.kind === 'library') return screen.path ?? '';
  if (screen.kind === 'local' && screen.folder?.tree) return `${screen.folder.tree}|${screen.folder.sub}`;
  return '';
};

/** The same for two spots that show the same thing. */
export function spotKey({ screen, detail, welcome, guide }: Spot): string {
  const pages = detail.map((d) => (d.kind === 'series' ? `s${d.anchor}:${d.scope?.field ?? ''}=${d.scope?.value ?? ''}` : `i${d.id}`));
  return JSON.stringify([screenKey(screen), folderKey(screen), pages, welcome === true, guide === true]);
}

const same = (a: Spot | undefined, b: Spot): boolean => a !== undefined && spotKey(a) === spotKey(b);

/** Something chosen: a new step, unless it is where you already are. What was ahead is dropped. */
export function visit(history: History, next: Spot): History {
  if (same(history.now, next)) return { ...history, now: next };
  return { past: [...history.past, history.now], now: next, future: [] };
}

export function back(history: History): History {
  if (history.past.length === 0) return history;
  return { past: history.past.slice(0, -1), now: history.past[history.past.length - 1], future: [...history.future, history.now] };
}

export function forward(history: History): History {
  if (history.future.length === 0) return history;
  return { past: [...history.past, history.now], now: history.future[history.future.length - 1], future: history.future.slice(0, -1) };
}

/** A Back shown on the page (or Esc): a step back if that is where the last one was, so Forward works after it. */
export function returnTo(history: History, to: Spot): History {
  return same(history.past.at(-1), to) ? back(history) : visit(history, to);
}

/** What is shown changes without being a step: the next issue on an issue page, a renamed tab, a search taking over. */
export function replace(history: History, next: Spot): History {
  // If that is now the same as the screen before, the two are one step.
  const past = same(history.past.at(-1), next) ? history.past.slice(0, -1) : history.past;
  return { ...history, past, now: next };
}

/** A comic takes over: Welcome or the guide closes, as a step back when that is all they were over. */
export function closeHelp(history: History): History {
  if (!history.now.welcome && !history.now.guide) return history;
  const under = { ...history.now, welcome: false, guide: false };
  return same(history.past.at(-1), under) ? back(history) : replace(history, under);
}
