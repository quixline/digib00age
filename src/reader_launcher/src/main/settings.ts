import { createJsonFile } from '../../../electron_shared/json-file.ts';
import type { Settings, Theme } from '../shared/types.ts';

export interface SettingsStore {
  get(): Settings;
  /** True if the settings file couldn't be read and was set aside. */
  damaged(): boolean;
  setExternalReader(path: string | null): Settings;
  setTheme(theme: Theme): Settings;
  trust(origin: string): Settings;
  remove(origin: string): Settings;
}

/** `defaultReader` is the program to use while none has been chosen. It is looked for each time and never saved. */
export function createSettingsStore(file: string, defaultReader: () => string | null = () => null): SettingsStore {
  const stored = createJsonFile<Settings>(file, (data) => {
    const reader = data?.externalReader;
    const servers = data?.trustedServers;
    return {
      externalReader: typeof reader === 'string' && reader ? reader : null,
      trustedServers: Array.isArray(servers) ? servers.filter((s): s is string => typeof s === 'string') : [],
      theme: data?.theme === 'light' || data?.theme === 'dark' ? data.theme : 'auto',
    };
  });
  const withDefault = (settings: Settings): Settings => {
    const fallback = settings.externalReader ? null : defaultReader();
    return fallback ? { ...settings, externalReader: fallback, defaultReader: true } : settings;
  };
  const save = (settings: Settings) => withDefault(stored.write(settings));

  return {
    get: () => withDefault(stored.read()),
    damaged: stored.damaged,
    setExternalReader: (path) => save({ ...stored.read(), externalReader: path }),
    setTheme: (theme) => save({ ...stored.read(), theme }),
    trust(origin) {
      const settings = stored.read();
      if (settings.trustedServers.includes(origin)) return withDefault(settings);
      return save({ ...settings, trustedServers: [...settings.trustedServers, origin] });
    },
    remove(origin) {
      const settings = stored.read();
      return save({ ...settings, trustedServers: settings.trustedServers.filter((s) => s !== origin) });
    },
  };
}
