// Adding, removing and listing the folders the user watches. Nothing here writes into a folder or deletes from it.
import type { AddedFolder, DeviceStore, FoundFile } from './device-store.ts';
import { listFolder } from './folder-scan.ts';
import type { FoundSoFar } from './folder-scan.ts';
import { canonicalPath, folderLabel, isInside, samePath } from './location.ts';
import { log } from '../../../../electron_shared/error-log.ts';

/** What came of adding a folder. */
export type AddResult = 'added' | 'alreadyIncluded';

/** A watched folder as Manage folders shows it. */
export interface FolderState {
  folder: AddedFolder;
  /** Comics in its last listing. */
  fileCount: number;
  /** False once it couldn't be listed (the drive isn't there, the folder is gone). */
  reachable: boolean;
  /** Whether it is being listed now, and how many comics have turned up so far. */
  scanning: boolean;
  found: number;
  /** When it was last listed in this run (ms since 1970), if it has been. */
  checkedAt: number | null;
}

export interface FolderServiceOptions {
  /** Lists a folder; the app uses [listFolder], tests pass their own. */
  list?: (tree: string, onFound?: FoundSoFar) => Promise<FoundFile[]>;
  /** Told whenever something Manage folders or the page shows has changed. */
  onChange?: () => void;
  now?: () => number;
}

export class FolderService {
  readonly #store: DeviceStore;
  readonly #list: NonNullable<FolderServiceOptions['list']>;
  readonly #onChange: () => void;
  readonly #now: () => number;
  // Those that couldn't be listed last time.
  readonly #unreachable = new Set<string>();
  readonly #checked = new Map<string, number>();
  #scanning: Promise<void> | null = null;
  #listing: { tree: string; found: number } | null = null;
  #lastScanEnded = 0;

  constructor(store: DeviceStore, options: FolderServiceOptions = {}) {
    this.#store = store;
    this.#list = options.list ?? listFolder;
    this.#onChange = options.onChange ?? (() => {});
    this.#now = options.now ?? Date.now;
  }

  /** Whether a folder is being listed, by a scan or by being added. */
  get busy(): boolean {
    return this.#scanning !== null || this.#listing !== null;
  }

  isReachable(tree: string): boolean {
    return !this.#unreachable.has(tree);
  }

  /** Completes when the scan under way ends; at once if there is none. */
  get settled(): Promise<void> {
    return this.#scanning ?? Promise.resolve();
  }

  /** Lists every folder again. A call made while one is running shares it. Never throws. */
  scan(): Promise<void> {
    this.#scanning ??= this.#scanAll().finally(() => {
      this.#scanning = null;
      this.#lastScanEnded = this.#now();
      this.#onChange();
    });
    return this.#scanning;
  }

  /** As [scan], unless the folders were listed less than [withinMs] ago (a window gaining focus again and again). */
  scanIfStale(withinMs: number): Promise<void> {
    if (this.#scanning || this.#now() - this.#lastScanEnded >= withinMs) return this.scan();
    return Promise.resolve();
  }

  async #scanAll(): Promise<void> {
    let folders: AddedFolder[];
    try {
      folders = this.#store.folders();
    } catch (error) {
      log.warn('library', "Couldn't read the watched folders from the device library", error);
      return;
    }
    for (const folder of folders) await this.#listOne(folder.tree);
  }

  // A folder that can't be listed keeps its last listing.
  async #listOne(tree: string): Promise<void> {
    this.#listing = { tree, found: 0 };
    this.#onChange();
    let found: FoundFile[];
    try {
      found = await this.#list(tree, (count) => {
        if (this.#listing?.tree === tree) this.#listing.found = count;
        this.#onChange();
      });
    } catch (error) {
      log.warn('folders', `Couldn't list the watched folder ${tree}`, error);
      this.#unreachable.add(tree);
      this.#listing = null;
      this.#onChange();
      return;
    }
    this.#unreachable.delete(tree);
    this.#checked.set(tree, this.#now());
    try {
      this.#store.replaceFolderFiles(tree, found);
    } catch (error) {
      // Listed again at the next scan.
      log.warn('library', "Couldn't keep a folder's listing in the device library", error);
    }
    this.#listing = null;
    this.#onChange();
  }

  /**
   * Adds [path] and lists it, unless a watched folder already covers it. A folder that covers watched folders takes their
   * place. [path] is the folder as the picker gave it.
   */
  async add(path: string): Promise<AddResult> {
    const tree = await canonicalPath(path);
    const added = this.#store.folders();
    if (added.some((f) => isInside(f.tree, tree))) return 'alreadyIncluded';
    await this.settled;
    this.#store.addFolder({ tree, name: folderLabel(tree), addedAt: this.#now() });
    // Only once the new one is saved.
    for (const inner of added) if (isInside(tree, inner.tree) && !samePath(tree, inner.tree)) this.remove(inner.tree);
    await this.#listOne(tree);
    return 'added';
  }

  /** Takes a folder off the list. Its files and their saved places are kept elsewhere. */
  remove(tree: string): void {
    this.#store.removeFolder(tree);
    this.#unreachable.delete(tree);
    this.#checked.delete(tree);
    this.#onChange();
  }

  /** Every watched folder, oldest first. */
  states(): FolderState[] {
    return this.#store.folders().map((folder) => {
      const listing = this.#listing?.tree === folder.tree ? this.#listing : null;
      return {
        folder,
        fileCount: this.#store.folderFiles(folder.tree).length,
        reachable: this.isReachable(folder.tree),
        scanning: listing !== null,
        found: listing?.found ?? 0,
        checkedAt: this.#checked.get(folder.tree) ?? null,
      };
    });
  }
}
