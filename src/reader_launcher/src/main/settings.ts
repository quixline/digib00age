import { createJsonFile } from '../../../electron_shared/json-file.ts';
import type { Settings } from '../shared/types.ts';

export interface SettingsStore {
  get(): Settings;
  /** True if the settings file couldn't be read and was set aside. */
  damaged(): boolean;
  setExternalReader(path: string | null): Settings;
  trust(origin: string): Settings;
  remove(origin: string): Settings;
}

export function createSettingsStore(file: string): SettingsStore {
  const stored = createJsonFile<Settings>(file, (data) => {
    const reader = data?.externalReader;
    const servers = data?.trustedServers;
    return {
      externalReader: typeof reader === 'string' && reader ? reader : null,
      trustedServers: Array.isArray(servers) ? servers.filter((s): s is string => typeof s === 'string') : [],
    };
  });
  const get = stored.read;

  return {
    get,
    damaged: stored.damaged,
    setExternalReader: (path) => stored.write({ ...get(), externalReader: path }),
    trust(origin) {
      const settings = get();
      if (settings.trustedServers.includes(origin)) return settings;
      return stored.write({ ...settings, trustedServers: [...settings.trustedServers, origin] });
    },
    remove(origin) {
      const settings = get();
      return stored.write({ ...settings, trustedServers: settings.trustedServers.filter((s) => s !== origin) });
    },
  };
}
