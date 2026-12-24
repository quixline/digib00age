// What the app remembers: the server, whether it has gone offline, the theme, how the reader opens, and how many titles a
// page shows.
// Stored by the shared settings file, so a missing, damaged or unwritable file is handled as in the Reader Launcher.
import { createJsonFile } from '../../../electron_shared/json-file.ts';
import { parseServerAddress } from '../../../electron_shared/server.ts';
import {
  TITLES_PER_PAGE,
  type ReadingMode,
  type Settings,
  type SettingsPatch,
  type SettingsResult,
  type Theme,
} from '../shared/types.ts';

export const DEFAULT_SETTINGS: Settings = { server: null, offline: false, theme: 'auto', readingMode: 'scroll', titlesPerPage: 25 };

const THEMES: readonly Theme[] = ['auto', 'light', 'dark'];
const READING_MODES: readonly ReadingMode[] = ['scroll', 'page'];

/** Takes whatever was read from the file and keeps each value that is valid, giving the default for the rest. */
export function sanitise(data: Record<string, unknown> | null): Settings {
  const server = typeof data?.server === 'string' ? parseServerAddress(data.server) : null;
  const pick = <T>(allowed: readonly T[], value: unknown, fallback: T): T =>
    allowed.includes(value as T) ? (value as T) : fallback;
  return {
    server: server?.ok ? server.origin : null,
    offline: data?.offline === true,
    theme: pick(THEMES, data?.theme, DEFAULT_SETTINGS.theme),
    readingMode: pick(READING_MODES, data?.readingMode, DEFAULT_SETTINGS.readingMode),
    titlesPerPage: pick(TITLES_PER_PAGE, data?.titlesPerPage, DEFAULT_SETTINGS.titlesPerPage),
  };
}

export interface SettingsStore {
  get(): Settings;
  /** True if the settings file couldn't be read and was set aside. */
  damaged(): boolean;
  /** Saves a change and returns the settings as they now are. Throws a readable error if the file can't be written. */
  save(change: Partial<Settings>): Settings;
}

export function createSettingsStore(file: string): SettingsStore {
  const stored = createJsonFile<Settings>(file, sanitise);
  return {
    get: stored.read,
    damaged: stored.damaged,
    // Merged and then checked again, so nothing invalid can be written whatever the caller passes.
    save: (change) => stored.write(sanitise({ ...stored.read(), ...change })),
  };
}

/**
 * A change asked for by the window. The server comes as typed and is kept as its origin; anything else that
 * isn't allowed is refused rather than quietly changed.
 */
export function applySettingsPatch(store: SettingsStore, patch: unknown): SettingsResult {
  if (typeof patch !== 'object' || patch === null || Array.isArray(patch)) {
    return { ok: false, message: "That isn't a settings change." };
  }
  const asked = patch as Record<string, unknown>;
  const change: Partial<Settings> = {};

  if ('server' in asked) {
    if (asked.server === null || (typeof asked.server === 'string' && asked.server.trim() === '')) {
      change.server = null;
    } else if (typeof asked.server === 'string') {
      const address = parseServerAddress(asked.server);
      if (!address.ok) return { ok: false, message: address.reason };
      change.server = address.origin;
    } else {
      return { ok: false, message: "That isn't a server address." };
    }
  }
  if ('offline' in asked) {
    if (typeof asked.offline !== 'boolean') return { ok: false, message: "That isn't offline or online." };
    change.offline = asked.offline;
  }
  if ('theme' in asked) {
    if (!THEMES.includes(asked.theme as Theme)) return { ok: false, message: 'The theme must be Auto, Light or Dark.' };
    change.theme = asked.theme as Theme;
  }
  if ('readingMode' in asked) {
    if (!READING_MODES.includes(asked.readingMode as ReadingMode)) {
      return { ok: false, message: 'The reading mode must be Scroll or Page.' };
    }
    change.readingMode = asked.readingMode as ReadingMode;
  }
  if ('titlesPerPage' in asked) {
    if (!TITLES_PER_PAGE.includes(asked.titlesPerPage as (typeof TITLES_PER_PAGE)[number])) {
      return { ok: false, message: `Titles per page must be ${TITLES_PER_PAGE.join(', ')}.` };
    }
    change.titlesPerPage = asked.titlesPerPage as Settings['titlesPerPage'];
  }

  try {
    return { ok: true, settings: store.save(change) };
  } catch (error) {
    return { ok: false, message: (error as Error).message };
  }
}

/** What Electron calls the theme: its "system" is this app's Auto. */
export function nativeThemeSource(theme: Theme): 'system' | 'light' | 'dark' {
  return theme === 'auto' ? 'system' : theme;
}
