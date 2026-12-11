// The watched folders and what each is doing, kept current while Manage folders is open.
import { useEffect, useState } from 'preact/hooks';
import type { LocalFolder } from '../../../shared/types.ts';

const TICK_MS = 30_000;

export function useFolders(): { folders: LocalFolder[] | null; now: number } {
  const [folders, setFolders] = useState<LocalFolder[] | null>(null);
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    let live = true;
    // A change that arrives first is newer than the answer to this, so the answer is only used if nothing came before it.
    let heard = false;
    const stop = window.reader.onLocalChanged((change) => {
      heard = true;
      setFolders(change.folders);
      setNow(Date.now());
    });
    void window.reader.getLocalFolders().then((list) => live && !heard && setFolders(list));
    // "checked 2 minutes ago" moves on by itself.
    const tick = setInterval(() => setNow(Date.now()), TICK_MS);
    return () => {
      live = false;
      stop();
      clearInterval(tick);
    };
  }, []);
  return { folders, now };
}
