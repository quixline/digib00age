// The side menu's Libraries tabs: asked of the server (GET /api/nav/config), and kept so their names still show
// when the server can't be reached.
import { readFileSync, mkdirSync, renameSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { ShownError } from '../../../../electron_shared/server-request.ts';
import type { LibraryTab, Navigation } from '../../shared/types.ts';
import { getJson } from './api.ts';

const TIMEOUT_MS = 5000;

// A tab if [fields] make sense as one, else null: a bad entry is left out rather than breaking the menu.
function toTab(id: unknown, name: unknown, viewMode: unknown, basisType: unknown): LibraryTab | null {
  if (typeof id !== 'number' || !Number.isSafeInteger(id) || id <= 0) return null;
  if (typeof name !== 'string' || name.trim() === '') return null;
  return {
    id,
    name: name.trim(),
    viewMode: viewMode === 'folder' ? 'folder' : 'flat',
    basisType: typeof basisType === 'string' ? basisType : 'folder',
  };
}

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null;

/** The tabs in a `/api/nav/config` answer, or null if it isn't one. A tab that doesn't make sense is left out. */
export function parseTabs(data: unknown): LibraryTab[] | null {
  if (!isObject(data) || !Array.isArray(data.custom_tabs)) return null;
  return data.custom_tabs.flatMap((entry) => {
    const tab = isObject(entry) ? toTab(entry.id, entry.name, entry.view_mode, entry.basis_type) : null;
    return tab ? [tab] : [];
  });
}

/** Asks the server for its Libraries tabs. Throws a [ShownError] if it can't be reached or isn't a digib00age library. */
export async function fetchTabs(server: string, timeoutMs = TIMEOUT_MS): Promise<LibraryTab[]> {
  const notLibrary = `The server at ${server} answered, but it doesn't look like a digib00age library.`;
  const data = await getJson(server, '/api/nav/config', { timeoutMs, notFound: notLibrary });
  const tabs = parseTabs(data);
  if (!tabs) throw new ShownError(notLibrary);
  return tabs;
}

/** The tabs last heard from one server. A different server never sees another's. */
export interface TabCache {
  read(server: string): LibraryTab[] | null;
  write(server: string, tabs: LibraryTab[]): void;
}

export function createTabCache(file: string): TabCache {
  return {
    read(server) {
      try {
        const saved = JSON.parse(readFileSync(file, 'utf8'));
        if (saved?.server !== server) return null;
        if (!Array.isArray(saved.tabs)) return null;
        return saved.tabs.flatMap((entry: unknown) => {
          const tab = isObject(entry) ? toTab(entry.id, entry.name, entry.viewMode, entry.basisType) : null;
          return tab ? [tab] : [];
        });
      } catch {
        return null;
      }
    },
    write(server, tabs) {
      // A convenience only: if it can't be saved the menu just has nothing to show offline.
      try {
        mkdirSync(dirname(file), { recursive: true });
        writeFileSync(`${file}.tmp`, JSON.stringify({ server, tabs }));
        renameSync(`${file}.tmp`, file);
      } catch {
        // ignored
      }
    },
  };
}

export interface NavigationDeps {
  getServer(): string | null;
  cache: TabCache;
  timeoutMs?: number;
}

/** What the side menu shows: the server's tabs if it answers, else the saved ones, dimmed. */
export class NavigationService {
  private readonly deps: NavigationDeps;

  constructor(deps: NavigationDeps) {
    this.deps = deps;
  }

  async get(): Promise<Navigation> {
    const server = this.deps.getServer();
    if (!server) return { tabs: [], online: false, cached: false, problem: null };
    try {
      const tabs = await fetchTabs(server, this.deps.timeoutMs);
      this.deps.cache.write(server, tabs);
      return { tabs, online: true, cached: false, problem: null };
    } catch (error) {
      const saved = this.deps.cache.read(server);
      return {
        tabs: saved ?? [],
        online: false,
        cached: saved !== null,
        problem: error instanceof ShownError ? error.message : `The server at ${server} couldn't be reached.`,
      };
    }
  }
}
