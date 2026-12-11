import { useCallback, useEffect, useState } from 'preact/hooks';
import type { FieldScope, LibraryCard } from '../../../shared/types.ts';
import { plainProblem } from './problem.ts';

// The cards last fetched for each server and Libraries tab. Going back to a screen shows these at once while the
// server is asked again, so the screens feel instant and still catch up with what changed.
const cache = new Map<string, LibraryCard[]>();

export interface LibraryState {
  cards: LibraryCard[] | null;
  /** True while the server is being asked, whether or not there are cards to show meanwhile. */
  loading: boolean;
  /** Why the server could not be asked, when it could not. Cards from an earlier answer may still be in `cards`. */
  problem: string | null;
  reload(): void;
}

const MAX_CACHED = 40;
function remember(key: string, cards: LibraryCard[]) {
  cache.delete(key);
  cache.set(key, cards);
  // Searches add an entry each; keep only the latest few.
  while (cache.size > MAX_CACHED) cache.delete(cache.keys().next().value as string);
}

/**
 * The library's cards for a server: all of them, those in one Libraries tab, those with one field's value (a "view all"
 * page), or only the titles matching a search. While the answer for a new search is awaited the cards already shown stay, so a search narrows them in place.
 */
export function useLibrary(server: string, tabId: number | null, query = '', refresh = 0, field?: FieldScope): LibraryState {
  const key = `${server}|${tabId ?? 'all'}|${query}|${field ? `${field.field}=${field.value ?? ''}` : ''}`;
  const [cards, setCards] = useState<LibraryCard[] | null>(() => cache.get(key) ?? null);
  const [loading, setLoading] = useState(true);
  const [problem, setProblem] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let live = true;
    setLoading(true);
    setProblem(null);
    setCards((shown) => cache.get(key) ?? shown);
    window.reader.getLibrary(field ? { tabId, field } : query ? { tabId, query } : { tabId }).then(
      (result) => {
        if (!live) return;
        remember(key, result);
        setCards(result);
        setLoading(false);
      },
      (error: unknown) => {
        if (!live) return;
        setProblem(plainProblem(error));
        setLoading(false);
      },
    );
    return () => {
      live = false;
    };
  }, [key, tabId, query, attempt, refresh, field?.field, field?.value]);

  const reload = useCallback(() => setAttempt((n) => n + 1), []);
  return { cards, loading, problem, reload };
}
