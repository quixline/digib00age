// The small picture a card shows for a comic, kept on disk by the comic's fingerprint so that copies of one comic share
// it and a renamed file keeps it. Made from the comic's first page, shrunk to a PNG outside the main process (cover-window.ts).
// A page that can't be shrunk is kept as it is, unshrunk, for the card to scale, but only if it is a small picture: a file
// can hold anything, and a page that isn't a picture, or is a huge one, is no cover.
import { mkdir, readdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

/** The width a cover is shrunk to, in pixels (twice what a card shows, for sharp screens). */
export const COVER_WIDTH = 360;

/** What a cover is called: the fingerprint of its comic. Nothing else is ever read from the covers folder. */
export const COVER_NAME = /^[0-9a-f]{64}$/;

/** The largest page kept as a cover when it can't be shrunk. A real cover page is well under this. */
export const MAX_UNSHRUNK_COVER_BYTES = 4 * 1024 * 1024;

/** Shrinks a page to a PNG, or gives null if it isn't a picture it can read. */
export type Shrink = (page: Uint8Array) => Uint8Array | null | Promise<Uint8Array | null>;

export interface CoverData {
  bytes: Uint8Array;
  type: string;
}

export class CoverStore {
  readonly #dir: string;
  readonly #shrink: Shrink;

  constructor(dir: string, shrink: Shrink) {
    this.#dir = dir;
    this.#shrink = shrink;
  }

  /** Keeps the cover for [fingerprint] made from [page], and returns where. Null if it couldn't be kept. */
  async make(fingerprint: string, page: Uint8Array): Promise<string | null> {
    if (!COVER_NAME.test(fingerprint)) return null;
    let shrunk: Uint8Array | null = null;
    try {
      shrunk = await this.#shrink(page);
    } catch {
      shrunk = null;
    }
    if (!shrunk && (page.length > MAX_UNSHRUNK_COVER_BYTES || sniffImage(page) === UNKNOWN)) return null;
    const file = join(this.#dir, shrunk ? `${fingerprint}.png` : `${fingerprint}.orig`);
    // Written whole and then moved, so a cover being read is never half a picture.
    const part = `${file}.${process.pid}.part`;
    try {
      await mkdir(this.#dir, { recursive: true });
      await writeFile(part, shrunk ?? page);
      await rename(part, file);
      return file;
    } catch {
      await rm(part, { force: true }).catch(() => {});
      return null;
    }
  }

  /**
   * Deletes the covers of comics the library no longer lists ([keep] holds the fingerprints it does), and anything a write
   * left half done. Run before the library starts reading files, so no cover is being written meanwhile. Gives how many went.
   */
  async sweep(keep: ReadonlySet<string>): Promise<number> {
    let names: string[];
    try {
      names = await readdir(this.#dir);
    } catch {
      return 0;
    }
    let removed = 0;
    for (const name of names) {
      const cover = /^([0-9a-f]{64})\.(?:png|orig)$/.exec(name);
      if (cover && keep.has(cover[1])) continue;
      if (!cover && !name.endsWith('.part')) continue; // not ours
      await rm(join(this.#dir, name), { force: true }).then(
        () => removed++,
        () => {},
      );
    }
    return removed;
  }

  /** The cover for [fingerprint], or null if there is none. */
  async read(fingerprint: string): Promise<CoverData | null> {
    if (!COVER_NAME.test(fingerprint)) return null;
    for (const ending of ['png', 'orig']) {
      try {
        const bytes = await readFile(join(this.#dir, `${fingerprint}.${ending}`));
        return { bytes, type: ending === 'png' ? 'image/png' : sniffImage(bytes) };
      } catch {
        // Not that one.
      }
    }
    return null;
  }
}

const UNKNOWN = 'application/octet-stream';

/** The kind of picture [bytes] hold, told from its first bytes. */
export function sniffImage(bytes: Uint8Array): string {
  const at = (i: number) => bytes[i];
  if (at(0) === 0xff && at(1) === 0xd8) return 'image/jpeg';
  if (at(0) === 0x89 && at(1) === 0x50 && at(2) === 0x4e && at(3) === 0x47) return 'image/png';
  if (at(0) === 0x47 && at(1) === 0x49 && at(2) === 0x46) return 'image/gif';
  if (at(0) === 0x52 && at(1) === 0x49 && at(2) === 0x46 && at(3) === 0x46 && at(8) === 0x57 && at(9) === 0x45 && at(10) === 0x42 && at(11) === 0x50) return 'image/webp';
  if (at(0) === 0x42 && at(1) === 0x4d) return 'image/bmp';
  return UNKNOWN;
}
