// Reads the list of files in a RAR straight from storage, headers only. Nothing is unpacked: each header is
// read and the data after it skipped by position. Port of the mobile app's rar_reader.dart (v2.12 Item 9).
//
// This is the app's own decision about what a RAR is and whether it can be read. The program that unpacks a
// page (bsdtar) can't be asked: it gives an empty page or an empty list with no error for a cut-off or
// multi-part file, and has no way to give a page's stored checksum, which the fingerprint is made from.
import { crc32 } from 'node:zlib';
import { archiveKindOf, ArchiveUnreadable } from './archive-kind.ts';
import type { ArchiveKind } from './archive-kind.ts';
import type { PageEntry, ZipBytes, ZipSource } from './zip-reader.ts';

/** A file in a RAR's list. */
export interface RarEntry extends PageEntry {
  /** With forward slashes. */
  readonly name: string;
  /** 0 when [hasChecksum] is false. */
  readonly crc32: number;
  readonly size: number;
  /** Whether the list gives a CRC-32 for it (RAR5 made with BLAKE2 hashes has none). */
  readonly hasChecksum: boolean;
  readonly isDirectory: boolean;
  /** A link, which holds no page. */
  readonly isLink: boolean;
  /** Its contents are protected by a password. */
  readonly encrypted: boolean;
  /** It starts in, or goes on in, another file of a multi-part set. */
  readonly continued: boolean;
}

/** What the headers of a RAR say. */
export interface RarListing {
  readonly kind: 'rar4' | 'rar5';
  readonly entries: RarEntry[];
  /** Later files are packed with the dictionary of earlier ones. */
  readonly solid: boolean;
  /** One part of a set. */
  readonly volume: boolean;
  /** The list of files is protected by a password, so there is none here. */
  readonly headersEncrypted: boolean;
}

/**
 * Each file's place among the files that are not folders, in the order they are stored. How a page is found
 * again by the program that unpacks it, which counts the same way.
 */
export function ordinalsOf(listing: RarListing): Map<RarEntry, number> {
  const out = new Map<RarEntry, number>();
  let next = 0;
  for (const entry of listing.entries) {
    if (!entry.isDirectory) out.set(entry, next++);
  }
  return out;
}

// Larger than any real header, so that a damaged size can't ask for a lot.
const RAR5_MAX_HEADER = 2 * 1024 * 1024;
const MAX_ENTRIES = 200000;
// Most headers fit in one read.
const READ_AHEAD = 512;
const TWO_32 = 2 ** 32;

const utf8 = new TextDecoder('utf-8'); // replaces bad bytes

/**
 * The list of files in the RAR in [source]. Throws [ArchiveUnreadable] if it isn't a RAR this app reads, or is
 * damaged.
 */
export function readRarListing(source: ZipSource): Promise<RarListing> {
  return source.withBytes(async (file) => {
    const kind: ArchiveKind = await archiveKindOf(file);
    if (kind === 'rar5') return readRar5(file);
    if (kind === 'rar4') return readRar4(file);
    throw new ArchiveUnreadable('notSupported');
  });
}

const damaged = (): ArchiveUnreadable => new ArchiveUnreadable('damaged');

/** Exactly [count] bytes from [start], which must lie inside the file. */
async function readAt(file: ZipBytes, start: number, count: number): Promise<Uint8Array> {
  const bytes = await file.read(start, count);
  if (bytes.length !== count) throw damaged();
  return bytes;
}

const viewOf = (bytes: Uint8Array): DataView => new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);

/** A position in some bytes, which refuses to go past the end. */
class Cursor {
  readonly bytes: Uint8Array;
  pos: number;
  readonly end: number;

  constructor(bytes: Uint8Array, pos: number, end = bytes.length) {
    this.bytes = bytes;
    this.pos = pos;
    this.end = end;
  }

  #need(n: number): void {
    if (n < 0 || this.pos + n > this.end) throw damaged();
  }

  u8(): number {
    this.#need(1);
    return this.bytes[this.pos++];
  }

  u32(): number {
    this.#need(4);
    const value = viewOf(this.bytes).getUint32(this.pos, true);
    this.pos += 4;
    return value;
  }

  /** A variable-length integer: 7 bits at a time, low first. Past 2^53 it is only roughly right, which no real file reaches. */
  vint(): number {
    let value = 0;
    for (let shift = 0; shift < 70; shift += 7) {
      const b = this.u8();
      value += (b & 0x7f) * 2 ** shift;
      if ((b & 0x80) === 0) return value;
    }
    throw damaged();
  }

  take(n: number): Uint8Array {
    this.#need(n);
    const out = this.bytes.subarray(this.pos, this.pos + n);
    this.pos += n;
    return out;
  }
}

function plainName(raw: Uint8Array): string {
  return utf8.decode(raw).replaceAll('\\', '/');
}

// ---------------------------------------------------------------- RAR5

async function readRar5(file: ZipBytes): Promise<RarListing> {
  const length = file.length;
  const entries: RarEntry[] = [];
  let solid = false;
  let volume = false;
  let headersEncrypted = false;
  let first = true;
  let pos = 8;

  while (pos < length) {
    let head = await readAt(file, pos, Math.min(READ_AHEAD, length - pos));
    const start = new Cursor(head, 4);
    const size = start.vint();
    if (size === 0 || size > RAR5_MAX_HEADER) throw damaged();
    const span = start.pos + size;
    if (pos + span > length) throw damaged();
    head = span <= head.length ? head.subarray(0, span) : await readAt(file, pos, span);
    if (viewOf(head).getUint32(0, true) !== crc32(head.subarray(4))) throw damaged();

    const block = new Cursor(head, start.pos);
    const type = block.vint();
    const flags = block.vint();
    const extraSize = flags & 1 ? block.vint() : 0;
    const dataSize = flags & 2 ? block.vint() : 0;
    const bodyEnd = span - extraSize;
    if (extraSize < 0 || bodyEnd < block.pos) throw damaged();
    const next = pos + span + dataSize;
    if (dataSize < 0 || next > length) throw damaged();

    // Only these two may begin the list: a main header, or the note that the rest is encrypted.
    if (first && type !== 1 && type !== 4) throw damaged();
    first = false;

    const body = new Cursor(head, block.pos, bodyEnd);
    if (type === 1) {
      const archiveFlags = body.vint();
      volume = (archiveFlags & 1) !== 0;
      solid = (archiveFlags & 4) !== 0;
    } else if (type === 2) {
      if (entries.length >= MAX_ENTRIES) throw damaged();
      entries.push(rar5File(head, body, bodyEnd, span, flags));
    } else if (type === 4) {
      headersEncrypted = true;
      break;
    } else if (type === 5) {
      break;
    }
    pos = next;
  }
  if (first) throw damaged();
  return { kind: 'rar5', entries, solid, volume, headersEncrypted };
}

function rar5File(head: Uint8Array, body: Cursor, bodyEnd: number, span: number, blockFlags: number): RarEntry {
  const fileFlags = body.vint();
  const size = body.vint();
  body.vint(); // attributes
  if (fileFlags & 2) body.u32(); // modified
  const hasCrc = (fileFlags & 4) !== 0;
  const crc = hasCrc ? body.u32() : 0;
  body.vint(); // compression
  body.vint(); // host
  const name = plainName(body.take(body.vint()));

  let encrypted = false;
  let link = false;
  const extra = new Cursor(head, bodyEnd, span);
  while (extra.pos < extra.end) {
    const recordSize = extra.vint();
    const recordStart = extra.pos;
    const recordType = extra.vint();
    if (recordType === 1) encrypted = true;
    if (recordType === 5) link = true;
    extra.pos = recordStart + recordSize;
    if (recordSize <= 0 || extra.pos > extra.end) throw damaged();
  }

  return {
    name,
    crc32: crc,
    size,
    // A size of "unknown" can't make a fingerprint either.
    hasChecksum: hasCrc && (fileFlags & 8) === 0,
    isDirectory: (fileFlags & 1) !== 0,
    isLink: link,
    encrypted,
    continued: (blockFlags & (8 | 16)) !== 0,
  };
}

// ---------------------------------------------------------------- RAR4

// Other kinds of block are skipped, so their checksums don't matter.
const RAR4_CHECKED = new Set([0x73, 0x74, 0x7a, 0x7b]);

async function readRar4(file: ZipBytes): Promise<RarListing> {
  const length = file.length;
  const entries: RarEntry[] = [];
  let solid = false;
  let volume = false;
  let headersEncrypted = false;
  let first = true;
  let pos = 7;

  while (pos < length) {
    let head = await readAt(file, pos, Math.min(READ_AHEAD, length - pos));
    if (head.length < 7) throw damaged();
    const fields = viewOf(head);
    const crc = fields.getUint16(0, true);
    const type = head[2];
    const flags = fields.getUint16(3, true);
    const size = fields.getUint16(5, true);
    if (size < 7 || pos + size > length) throw damaged();
    head = size <= head.length ? head.subarray(0, size) : await readAt(file, pos, size);
    if (RAR4_CHECKED.has(type) && (crc32(head.subarray(2)) & 0xffff) !== crc) throw damaged();

    // The data after the header: a file's packed size, or what the block says.
    const all = viewOf(head);
    let dataSize = 0;
    if (type === 0x74) {
      if (size < 32) throw damaged();
      dataSize = all.getUint32(7, true);
      if (flags & 0x100) {
        if (size < 40) throw damaged();
        dataSize += all.getUint32(32, true) * TWO_32;
      }
    } else if (flags & 0x8000) {
      if (size < 11) throw damaged();
      dataSize = all.getUint32(7, true);
    }
    const next = pos + size + dataSize;
    if (next > length) throw damaged();

    if (first && type !== 0x73) throw damaged();
    first = false;

    if (type === 0x73) {
      volume = (flags & 0x1) !== 0;
      solid = (flags & 0x8) !== 0;
      if (flags & 0x80) {
        headersEncrypted = true;
        break;
      }
    } else if (type === 0x74) {
      if (entries.length >= MAX_ENTRIES) throw damaged();
      entries.push(rar4File(head, flags, size));
    } else if (type === 0x7b) {
      break;
    }
    pos = next;
  }
  if (first) throw damaged();
  return { kind: 'rar4', entries, solid, volume, headersEncrypted };
}

function rar4File(head: Uint8Array, flags: number, size: number): RarEntry {
  const fields = viewOf(head);
  const large = (flags & 0x100) !== 0;
  let unpacked = fields.getUint32(11, true);
  if (large) unpacked += fields.getUint32(36, true) * TWO_32;
  const host = head[15];
  const attributes = fields.getUint32(28, true);
  const nameStart = large ? 40 : 32;
  const nameEnd = nameStart + fields.getUint16(26, true);
  if (nameEnd > size) throw damaged();
  const field = head.subarray(nameStart, nameEnd);

  return {
    name: flags & 0x200 ? rar4UnicodeName(field) : plainName(field),
    crc32: fields.getUint32(16, true),
    size: unpacked,
    hasChecksum: true,
    isDirectory: (flags & 0xe0) === 0xe0,
    // Only a Unix file's attributes say it is a link.
    isLink: host === 3 && (attributes & 0xf000) === 0xa000,
    encrypted: (flags & 0x4) !== 0,
    continued: (flags & 0x3) !== 0,
  };
}

/**
 * A name stored with the Unicode flag: the plain name (in some code page), a zero, then RAR's own encoding of
 * the full name. It is written in pairs of bits, four to a flag byte, each saying how the next letters are
 * given: one byte (below 256), one byte with a high byte kept from the start, two bytes, or a run copied from
 * the plain name, shifted if asked. The same as unrar's decoder, whose output this must equal.
 */
function rar4UnicodeName(field: Uint8Array): string {
  const zero = field.indexOf(0);
  if (zero < 0) return plainName(field);
  const plain = field.subarray(0, zero);
  const encoded = field.subarray(zero + 1);
  if (encoded.length === 0) return plainName(plain);

  const out: number[] = [];
  // What the plain name has at a place; nothing beyond its end.
  const plainAt = (i: number): number => (i < plain.length ? plain[i] : 0);
  let at = 0;
  const high = encoded[at++] << 8;
  let flags = 0;
  let flagBits = 0;
  while (at < encoded.length) {
    if (flagBits === 0) {
      flags = encoded[at++];
      flagBits = 8;
      if (at >= encoded.length) break;
    }
    switch (flags >> 6) {
      case 0:
        out.push(encoded[at++]);
        break;
      case 1:
        out.push(encoded[at++] + high);
        break;
      case 2:
        if (at + 2 > encoded.length) {
          at = encoded.length;
        } else {
          out.push(encoded[at] | (encoded[at + 1] << 8));
          at += 2;
        }
        break;
      default: {
        const run = encoded[at++];
        if (run & 0x80) {
          if (at >= encoded.length) break;
          const shift = encoded[at++];
          for (let n = (run & 0x7f) + 2; n > 0; n--) out.push(((plainAt(out.length) + shift) & 0xff) + high);
        } else {
          for (let n = run + 2; n > 0; n--) out.push(plainAt(out.length));
        }
      }
    }
    flags = (flags << 2) & 0xff;
    flagBits -= 2;
  }
  // The name ends where the data does, or at a zero.
  const end = out.indexOf(0);
  if (end >= 0) out.length = end;
  return String.fromCharCode(...out).replaceAll('\\', '/');
}
