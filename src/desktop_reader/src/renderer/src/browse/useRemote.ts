import { useCallback, useEffect, useState } from 'preact/hooks';
import { plainProblem } from './problem.ts';

// What each page last showed, by its own key (the server and what was asked for). Going back to a page shows
// this at once while the server is asked again.
const cache = new Map<string, unknown>();
const MAX_CACHED = 60;

export interface Remote<T> {
  data: T | null;
  problem: string | null;
  loading: boolean;
  reload(): void;
  /** Shows [next] now, ahead of the server's answer (a change just made). */
  show(next: T): void;
}

/** Asks for one thing from the server, keeps the last answer, and asks again when [key] or [refresh] changes. */
export function useRemote<T>(key: string, load: () => Promise<T>, refresh: number): Remote<T> {
  const [data, setData] = useState<T | null>(() => (cache.get(key) as T | undefined) ?? null);
  const [problem, setProblem] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let live = true;
    setLoading(true);
    setProblem(null);
    setData((shown) => (cache.get(key) as T | undefined) ?? (shown !== null && cache.has(key) ? shown : null));
    load().then(
      (result) => {
        if (!live) return;
        cache.delete(key);
        cache.set(key, result);
        while (cache.size > MAX_CACHED) cache.delete(cache.keys().next().value as string);
        setData(result);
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
    // `load` is a new function each render; the key says what it asks for.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, refresh, attempt]);

  const reload = useCallback(() => setAttempt((n) => n + 1), []);
  const show = useCallback(
    (next: T) => {
      cache.set(key, next);
      setData(next);
    },
    [key],
  );
  return { data, problem, loading, reload, show };
}
