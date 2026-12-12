// What identifies a comic by its pages: which entries are pages, and the
// fingerprint made from them. The mobile app's rules, byte for byte
// (local_cbz_service.dart), which the server's backend/page_fingerprint.py also
// gives; the fingerprint is stored with saved places, so it must not change.
//
// SHA-256 over, per page in name order, 4 bytes of CRC-32 and 8 of unpacked size,
// little-endian. Taken from the zip's file list, so nothing is unpacked.
import { createHash } from 'node:crypto';
import { archiveKindOf, ArchiveUnreadable } from './archive-kind.ts';
import type { ArchiveKind } from './archive-kind.ts';
import { FormatError } from './format-error.ts';
import { readRarListing } from './rar-reader.ts';
import type { RarEntry, RarListing } from './rar-reader.ts';
import { FileZipSource, readZipEntries } from './zip-reader.ts';
import type { PageEntry, ZipEntry, ZipSource } from './zip-reader.ts';

const IMAGE_EXTENSIONS = new Set(['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp']);

function baseName(name: string): string {
  const trimmed = name.replace(/\/+$/, '');
  return trimmed.slice(trimmed.lastIndexOf('/') + 1);
}

/** The ending of the file name, dot included ("" if none). A name that starts with a dot has none. */
function extensionOf(name: string): string {
  const base = baseName(name);
  const dot = base.lastIndexOf('.');
  return dot <= 0 ? '' : base.slice(dot).toLowerCase();
}

/** Whether an archive entry is junk left by a Mac or a hidden file, not a page. The same rule as the server's (backend/archive_formats.py). */
export function isJunkEntry(name: string): boolean {
  return baseName(name).startsWith('.') || name.startsWith('__MACOSX/') || name.includes('/__MACOSX/');
}

/** Whether a name is a page: not a folder, not junk, and a picture. */
export function isPageName(name: string): boolean {
  return !name.endsWith('/') && !isJunkEntry(name) && IMAGE_EXTENSIONS.has(extensionOf(name));
}

/**
 * The pages of the comic in [source], by name. A repeated name keeps the last entry.
 * Throws [ArchiveUnreadable]: `notSupported` for anything that isn't a zip (a RAR
 * included: use [readComicPages] for a comic of either kind), `damaged` for a zip that can't be read.
 */
export async function readPages(source: ZipSource): Promise<Map<string, ZipEntry>> {
  if ((await source.withBytes(archiveKindOf)) !== 'zip') throw new ArchiveUnreadable('notSupported');
  let entries: ZipEntry[];
  try {
    entries = await readZipEntries(source);
  } catch (error) {
    if (error instanceof ArchiveUnreadable) throw error;
    if (error instanceof FormatError) throw new ArchiveUnreadable('damaged');
    throw error;
  }
  const pages = new Map<string, ZipEntry>();
  for (const entry of entries) {
    if (isPageName(entry.name)) pages.set(entry.name, entry);
  }
  return pages;
}

/** The pages of a RAR, with the list they came from. */
export interface RarSelection {
  readonly listing: RarListing;
  readonly pages: Map<string, RarEntry>;
}

/**
 * The pages of the RAR in [source], by name. A RAR whose list can't be trusted, or that can't be unpacked a
 * page at a time, says why instead (throws [ArchiveUnreadable]). The reasons come in this order, as on the
 * mobile app (`SPEC.md` §19): password, split set, solid RAR4, then a page with no checksum. Solid RAR5 is readable.
 */
export async function readRarPages(source: ZipSource): Promise<RarSelection> {
  const listing = await readRarListing(source);
  const files = listing.entries.filter((e) => !e.isDirectory);
  if (listing.headersEncrypted || files.some((e) => e.encrypted)) throw new ArchiveUnreadable('passwordProtected');
  if (listing.volume || files.some((e) => e.continued)) throw new ArchiveUnreadable('multiPart');
  if (listing.kind === 'rar4' && listing.solid) throw new ArchiveUnreadable('solidRar4');
  // A repeated name keeps the last, as for a zip.
  const pages = new Map<string, RarEntry>();
  for (const entry of files) {
    if (!entry.isLink && isPageName(entry.name)) pages.set(entry.name, entry);
  }
  for (const entry of pages.values()) {
    if (!entry.hasChecksum) throw new ArchiveUnreadable('noChecksums');
  }
  return { listing, pages };
}

/** The pages of a comic of either kind, by name, and which kind it is (told from its first bytes, not its name). */
export interface ComicPages {
  readonly kind: ArchiveKind;
  readonly pages: Map<string, PageEntry>;
  /** For a RAR: the list the pages came from, which the unpacker needs. */
  readonly rar?: RarSelection;
}

/** The pages of the comic in [source], whether it is a zip or a RAR. Throws [ArchiveUnreadable]. */
export async function readComicPages(source: ZipSource): Promise<ComicPages> {
  const kind = await source.withBytes(archiveKindOf);
  if (kind === 'rar4' || kind === 'rar5') {
    const rar = await readRarPages(source);
    return { kind, pages: rar.pages, rar };
  }
  return { kind, pages: await readPages(source) };
}

/** The pages' names in reading order: sorted by UTF-16 code unit, which is how a JavaScript string compares. */
export function pageOrder(pages: ReadonlyMap<string, unknown>): string[] {
  return [...pages.keys()].sort();
}

/**
 * The fingerprint of [pages]: 64 hex digits. A comic with no pages gets the hash of
 * nothing, as the mobile app does; whoever matches comics skips those (check the count).
 */
export function fingerprintOf(pages: ReadonlyMap<string, PageEntry>): string {
  const names = pageOrder(pages);
  const data = new DataView(new ArrayBuffer(names.length * 12));
  names.forEach((name, i) => {
    const entry = pages.get(name)!;
    data.setUint32(i * 12, entry.crc32, true);
    data.setBigUint64(i * 12 + 4, BigInt(entry.size), true);
  });
  return createHash('sha256').update(new Uint8Array(data.buffer)).digest('hex');
}

/** The fingerprint of the comic in [source]. */
export async function fingerprint(source: ZipSource): Promise<string> {
  return fingerprintOf((await readComicPages(source)).pages);
}

/** The fingerprint of the comic at [path]. */
export function fingerprintOfFile(path: string): Promise<string> {
  return fingerprint(new FileZipSource(path));
}
