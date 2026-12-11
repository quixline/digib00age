// The comics on this PC, kept current: asked for once, then changed by what the app reports as it reads covers, lists
// folders and sees files come and go. A report that says "ask again" asks again, one at a time.
import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { LocalFile, LocalSnapshot } from '../../../shared/types.ts';
import { applyChange, replaceFile } from './localfiles.ts';

export interface Local {
  /** Null until the first answer. */
  snapshot: LocalSnapshot | null;
  /** Swaps in a newer copy of one card (after Mark as read). */
  replace(card: LocalFile): void;
  reload(): void;
}

/** [active] false does nothing: the page isn't on screen, so there is nothing to keep current. */
export function useLocal(active: boolean): Local {
  const [snapshot, setSnapshot] = useState<LocalSnapshot | null>(null);
  const asking = useRef(false);
  const again = useRef(false);

  const ask = useCallback(async () => {
    if (asking.current) {
      again.current = true;
      return;
    }
    asking.current = true;
    try {
      do {
        again.current = false;
        setSnapshot(await window.reader.getLocalFiles());
      } while (again.current);
    } catch {
      // Left as it was: the page keeps showing what it has.
    }
    asking.current = false;
  }, []);

  useEffect(() => {
    if (!active) return;
    void ask();
    return window.reader.onLocalChanged((change) => {
      setSnapshot((now) => (now ? applyChange(now, change) : now));
      if (change.reload) void ask();
    });
  }, [active, ask]);

  return { snapshot, replace: (card) => setSnapshot((now) => (now ? replaceFile(now, card) : now)), reload: () => void ask() };
}
