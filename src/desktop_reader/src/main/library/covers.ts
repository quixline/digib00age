// The small picture a card shows for a comic, kept on disk by the comic's fingerprint so that copies of one comic share
// it and a renamed file keeps it. Made from the comic's first page. Electron's own image code only reads JPEG and PNG,
// so a cover in any other kind of picture (WebP, GIF, BMP) is kept as the page itself, unshrunk, and the card scales it.
import { mkdir, readFile, rename, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

/** The width a cover is shrunk to, in pixels (twice what a card shows, for sharp screens). */
export const COVER_WIDTH = 360;

/** What a cover is called: the fingerprint of its comic. Nothing else is ever read from the covers folder. */
export const COVER_NAME = /^[0-9a-f]{64}$/;

/** Shrinks a JPEG or PNG page to a PNG, or returns null if the picture isn't one it can read. */
export type Shrink = (page: Uint8Array) => Uint8Array | null;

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
      shrunk = this.#shrink(page);
    } catch {
      shrunk = null;
    }
    const file = join(this.#dir, shrunk ? `${fingerprint}.png` : `${fingerprint}.orig`);
    try {
      await mkdir(this.#dir, { recursive: true });
      // Written whole and then moved, so a cover being read is never half a picture.
      const part = `${file}.${process.pid}.part`;
      await writeFile(part, shrunk ?? page);
      await rename(part, file);
      return file;
    } catch {
      return null;
    }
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

/** The kind of picture [bytes] hold, told from its first bytes. */
export function sniffImage(bytes: Uint8Array): string {
  const at = (i: number) => bytes[i];
  if (at(0) === 0xff && at(1) === 0xd8) return 'image/jpeg';
  if (at(0) === 0x89 && at(1) === 0x50 && at(2) === 0x4e && at(3) === 0x47) return 'image/png';
  if (at(0) === 0x47 && at(1) === 0x49 && at(2) === 0x46) return 'image/gif';
  if (at(0) === 0x52 && at(1) === 0x49 && at(2) === 0x46 && at(3) === 0x46 && at(8) === 0x57 && at(9) === 0x45 && at(10) === 0x42 && at(11) === 0x50) return 'image/webp';
  if (at(0) === 0x42 && at(1) === 0x4d) return 'image/bmp';
  return 'application/octet-stream';
}
