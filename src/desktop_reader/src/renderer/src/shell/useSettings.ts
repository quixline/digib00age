import { useEffect, useState } from 'preact/hooks';
import type { Settings } from '../../../shared/types.ts';

/** The saved settings, kept up to date as they change (from this window or any other). Null until they have been read. */
export function useSettings(): Settings | null {
  const [settings, setSettings] = useState<Settings | null>(null);
  useEffect(() => {
    let live = true;
    void window.reader.getSettings().then((result) => live && setSettings(result.settings));
    const stop = window.reader.onSettings(setSettings);
    return () => {
      live = false;
      stop();
    };
  }, []);
  return settings;
}
