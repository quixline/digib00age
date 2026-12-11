import { useCallback, useEffect, useState } from 'preact/hooks';
import type { LibraryCard } from '../../../shared/types.ts';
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

/** The library's cards for a server, all of them or those in one Libraries tab. */
export function useLibrary(server: string, tabId: number | null): LibraryState {
  const key = `${server}|${tabId ?? 'all'}`;
  const [cards, setCards] = useState<LibraryCard[] | null>(() => cache.get(key) ?? null);
  const [loading, setLoading] = useState(true);
  const [problem, setProblem] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let live = true;
    setLoading(true);
    setProblem(null);
    setCards(cache.get(key) ?? null);
    window.reader.getLibrary({ tabId }).then(
      (result) => {
        if (!live) return;
        cache.set(key, result);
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
  }, [key, tabId, attempt]);

  const reload = useCallback(() => setAttempt((n) => n + 1), []);
  return { cards, loading, problem, reload };
}
