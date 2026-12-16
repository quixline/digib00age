// The A-Z rail and the page number box (v2.14 Item 5): the web's rules (frontend/js/azRail.js, SPEC.md §20.13).
import { titleSortKey } from './organise.ts';

const LETTERS = ['#', ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'];

/** The rail letter for a title: the first of its sort key without accents, or '#'. */
export function azLetter(name: string): string {
  const first = titleSortKey(name).normalize('NFD').charAt(0).toUpperCase();
  return first >= 'A' && first <= 'Z' ? first : '#';
}

export interface RailLetter {
  letter: string;
  /** Some title in the list is under it. */
  present: boolean;
}

/**
 * The rail from top to bottom, running the same way as a list whose items have [letters]; null when there is only one
 * letter to jump to.
 */
export function azRail(letters: readonly string[], desc: boolean): RailLetter[] | null {
  const present = new Set(letters);
  if (present.size < 2) return null;
  const rail = LETTERS.map((letter) => ({ letter, present: present.has(letter) }));
  return desc ? rail.reverse() : rail;
}

/** The page (from 1) holding the first title under [letter]. */
export function pageOfLetter(letters: readonly string[], letter: string, perPage: number): number {
  return Math.floor(Math.max(0, letters.indexOf(letter)) / perPage) + 1;
}

/** The page asked for in the page box, held within 1..pages; null if it isn't a page number. */
export function pageBoxTarget(text: string, pages: number): number | null {
  if (!/^\s*\d+\s*$/.test(text)) return null;
  return Math.min(pages, Math.max(1, Number.parseInt(text, 10)));
}
