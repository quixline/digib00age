// Reads a zip straight from storage, a piece at a time: the list of entries from
// the end of the file, then one entry when it is asked for. The file is never
// loaded whole. Port of the mobile app's zip_reader.dart (v2.12 Item 2).
//
// A zip library that decodes names itself is not used on purpose: names are read
// here as UTF-8 whatever the zip's flag says, which is what the mobile app and
// the server do, and what the fingerprint depends on.
import { open } from 'node:fs/promises';
import { promisify } from 'node:util';
import { crc32, inflateRaw } from 'node:zlib';
import { bunzip2 } from './bzip2.ts';
import { FormatError } from './format-error.ts';

const END_SIGNATURE = 0x06054b50;
const ZIP64_LOCATOR_SIGNATURE = 0x07064b50;
const ZIP64_END_SIGNATURE = 0x06064b50;
const LISTING_SIGNATURE = 0x02014b50;
const ENTRY_SIGNATURE = 0x04034b50;

const END_SIZE = 22;
const MAX_COMMENT_SIZE = 0xffff;
// "Too big for this field, see the zip64 record."
const IN_16 = 0xffff;
const IN_32 = 0xffffffff;

const inflate = promisify(inflateRaw);
const utf8 = new TextDecoder('utf-8'); // replaces bad bytes, drops a leading byte-order mark

/** A file in an archive's list: its name, and the checksum and size of its unpacked contents. What a fingerprint is made from. */
export interface PageEntry {
  readonly name: string;
  readonly crc32: number;
  readonly size: number;
}

export interface ZipEntry extends PageEntry {
  readonly isFile: boolean;
  /** Where the entry sits in the file, and how it is stored. Only the reader looks at these. */
  readonly flags: number;
  readonly method: number;
  readonly compressedSize: number;
  readonly offset: number;
}

/** A file's bytes, readable at any position. */
export interface ZipBytes {
  readonly length: number;
  /** Up to [count] bytes from [start]; fewer only if the file is shorter. */
  read(start: number, count: number): Promise<Uint8Array>;
}

/** Where a zip's bytes come from. */
export interface ZipSource {
  /** Runs [body] with the file's bytes ready to be read. */
  withBytes<T>(body: (bytes: ZipBytes) => Promise<T>): Promise<T>;
}

/** A file with an ordinary path, held open only while being read. */
export class FileZipSource implements ZipSource {
  readonly path: string;

  constructor(path: string) {
    this.path = path;
  }

  async withBytes<T>(body: (bytes: ZipBytes) => Promise<T>): Promise<T> {
    const handle = await open(this.path, 'r');
    try {
      const { size } = await handle.stat();
      return await body({
        length: size,
        async read(start, count) {
          const buffer = Buffer.allocUnsafe(count);
          let got = 0;
          while (got < count) {
            const { bytesRead } = await handle.read(buffer, got, count - got, start + got);
            if (bytesRead === 0) break;
            got += bytesRead;
          }
          return buffer.subarray(0, got);
        },
      });
    } finally {
      await handle.close();
    }
  }
}

/** A zip already in memory. */
export class BytesZipSource implements ZipSource {
  readonly bytes: Uint8Array;

  constructor(bytes: Uint8Array) {
    this.bytes = bytes;
  }

  withBytes<T>(body: (bytes: ZipBytes) => Promise<T>): Promise<T> {
    const all = this.bytes;
    return body({
      length: all.length,
      read: async (start, count) => all.subarray(start, Math.min(start + count, all.length)),
    });
  }
}

/** The entries of the zip in [source]. Throws a [FormatError] if it isn't one. */
export function readZipEntries(source: ZipSource): Promise<ZipEntry[]> {
  return source.withBytes(async (file) => {
    const length = file.length;
    const tailSize = Math.min(length, END_SIZE + MAX_COMMENT_SIZE);
    const tail = await view(file, length - tailSize, tailSize);
    const end = findEnd(tail);
    let count = tail.getUint16(end + 10, true);
    let size = tail.getUint32(end + 12, true);
    let offset = tail.getUint32(end + 16, true);

    if (count === IN_16 || size === IN_32 || offset === IN_32) {
      const locator = await view(file, length - tailSize + end - 20, 20);
      expect(locator, 0, ZIP64_LOCATOR_SIGNATURE);
      const record = await view(file, uint64(locator, 8), 56);
      expect(record, 0, ZIP64_END_SIGNATURE);
      count = uint64(record, 32);
      size = uint64(record, 40);
      offset = uint64(record, 48);
    }

    return parseListing(await view(file, offset, size), count);
  });
}

/**
 * The most packed bytes an entry of [size] can take. Deflate and bzip2 both add well under 1/64 to data that won't pack,
 * so more than this is a damaged or crafted entry, not worth reading from the file.
 */
function packedLimit(size: number): number {
  return size + Math.ceil(size / 64) + 1024;
}

/**
 * The unpacked contents of [entry] in the zip in [source]. The list's size and checksum are what the fingerprint is made of,
 * so they are held to: unpacking stops at the size the list gives, and bytes that don't come to that size and checksum are
 * refused as damaged. The list can say anything, so a caller refuses an entry it says is too large before asking for it.
 */
export function readZipEntry(source: ZipSource, entry: ZipEntry): Promise<Uint8Array> {
  return source.withBytes(async (file) => {
    if (entry.flags & 0x1) throw new FormatError("Password-protected archives aren't supported");
    if (![0, 8, 12].includes(entry.method)) throw new FormatError(`Unsupported compression method ${entry.method}`);
    if (entry.compressedSize > packedLimit(entry.size)) throw damaged();
    const header = await view(file, entry.offset, 30);
    expect(header, 0, ENTRY_SIGNATURE);
    const dataStart = entry.offset + 30 + header.getUint16(26, true) + header.getUint16(28, true);
    const data = await bytes(file, dataStart, entry.compressedSize);

    let out: Uint8Array;
    if (entry.method === 0) out = data;
    else if (entry.method === 8) {
      try {
        // Past the size the list gives, inflating stops with an error rather than filling memory.
        out = await inflate(data, { maxOutputLength: Math.max(entry.size, 1) });
      } catch {
        throw damaged();
      }
    } else out = bunzip2(data, entry.size, entry.size);
    if (out.length !== entry.size || crc32(out) !== entry.crc32) throw damaged();
    return plain(out);
  });
}

const damaged = (): FormatError => new FormatError('The archive is damaged or incomplete');

/** The same bytes as a plain Uint8Array, whichever kind of buffer they came in. */
function plain(data: Uint8Array): Uint8Array {
  return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
}

async function bytes(file: ZipBytes, start: number, count: number): Promise<Uint8Array> {
  if (start < 0 || count < 0 || start + count > file.length) {
    throw new FormatError('Not a zip file, or the file is incomplete');
  }
  const data = await file.read(start, count);
  if (data.length !== count) throw new FormatError('Not a zip file, or the file is incomplete');
  return data;
}

async function view(file: ZipBytes, start: number, count: number): Promise<DataView> {
  const data = await bytes(file, start, count);
  return new DataView(data.buffer, data.byteOffset, data.byteLength);
}

/** A 64-bit little-endian value. Anything past what a number holds exactly is no real offset or size. */
function uint64(data: DataView, at: number): number {
  const value = data.getBigUint64(at, true);
  if (value > BigInt(Number.MAX_SAFE_INTEGER)) throw new FormatError('The archive is damaged or incomplete');
  return Number(value);
}

function expect(data: DataView, at: number, signature: number): void {
  if (data.getUint32(at, true) !== signature) {
    throw new FormatError('Not a zip file, or the file is damaged');
  }
}

/** Where the end record starts in [tail]. It is followed only by the comment. */
function findEnd(tail: DataView): number {
  for (let i = tail.byteLength - END_SIZE; i >= 0; i--) {
    if (tail.getUint32(i, true) === END_SIGNATURE) return i;
  }
  throw new FormatError('Not a zip file, or the file is incomplete');
}

function parseListing(listing: DataView, count: number): ZipEntry[] {
  const entries: ZipEntry[] = [];
  const listingDamaged = (): FormatError => new FormatError("The archive's file list is damaged");
  let at = 0;
  for (let i = 0; i < count; i++) {
    if (at + 46 > listing.byteLength) throw listingDamaged();
    expect(listing, at, LISTING_SIGNATURE);
    const flags = listing.getUint16(at + 8, true);
    const method = listing.getUint16(at + 10, true);
    const crc32 = listing.getUint32(at + 16, true);
    let compressedSize = listing.getUint32(at + 20, true);
    let size = listing.getUint32(at + 24, true);
    const nameLength = listing.getUint16(at + 28, true);
    const extraLength = listing.getUint16(at + 30, true);
    const commentLength = listing.getUint16(at + 32, true);
    let offset = listing.getUint32(at + 42, true);
    const extraStart = at + 46 + nameLength;
    const next = extraStart + extraLength + commentLength;
    if (next > listing.byteLength) throw listingDamaged();
    const name = utf8
      .decode(new Uint8Array(listing.buffer, listing.byteOffset + at + 46, nameLength))
      .replaceAll('\\', '/');

    // The zip64 extra field holds, in this order, only the values that didn't fit above.
    let field = extraStart;
    while (field + 4 <= extraStart + extraLength) {
      const id = listing.getUint16(field, true);
      const fieldSize = listing.getUint16(field + 2, true);
      if (id === 0x0001) {
        let value = field + 4;
        const next64 = (): number => {
          if (value + 8 > extraStart + extraLength) throw listingDamaged();
          const v = uint64(listing, value);
          value += 8;
          return v;
        };
        if (size === IN_32) size = next64();
        if (compressedSize === IN_32) compressedSize = next64();
        if (offset === IN_32) offset = next64();
      }
      field += 4 + fieldSize;
    }

    entries.push({ name, crc32, size, flags, method, compressedSize, offset, isFile: !name.endsWith('/') });
    at = next;
  }
  return entries;
}
