import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import type { Settings } from '../shared/types.ts';

export interface SettingsStore {
  get(): Settings;
  setExternalReader(path: string | null): Settings;
  trust(origin: string): Settings;
  remove(origin: string): Settings;
}

export function createSettingsStore(file: string): SettingsStore {
  // A missing or damaged file gives the defaults, so the app always starts.
  function get(): Settings {
    let data: Partial<Record<keyof Settings, unknown>> | null = null;
    try {
      data = JSON.parse(readFileSync(file, 'utf8'));
    } catch {
      // defaults below
    }
    const reader = data?.externalReader;
    const servers = data?.trustedServers;
    return {
      externalReader: typeof reader === 'string' && reader ? reader : null,
      trustedServers: Array.isArray(servers) ? servers.filter((s): s is string => typeof s === 'string') : [],
    };
  }

  // Written beside the file and renamed over it, so it is never half-written.
  function save(settings: Settings): Settings {
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(`${file}.tmp`, JSON.stringify(settings, null, 2));
    renameSync(`${file}.tmp`, file);
    return settings;
  }

  return {
    get,
    setExternalReader: (path) => save({ ...get(), externalReader: path }),
    trust(origin) {
      const settings = get();
      if (settings.trustedServers.includes(origin)) return settings;
      return save({ ...settings, trustedServers: [...settings.trustedServers, origin] });
    },
    remove(origin) {
      const settings = get();
      return save({ ...settings, trustedServers: settings.trustedServers.filter((s) => s !== origin) });
    },
  };
}
