// Builds the bytes of small RAR archives, so that the header reader can be tested on cases a real RAR tool
// won't make. Only headers and empty data areas: nothing here compresses anything. The real tool's output is
// tested too, in rar-parity.test.ts. Port of the mobile app's test/support/rar_builder.dart.
import { crc32 } from 'node:zlib';

const utf8 = (text: string): number[] => [...new TextEncoder().encode(text)];

export const le16 = (v: number): number[] => [v & 0xff, (v >> 8) & 0xff];
export const le32 = (v: number): number[] => [0, 1, 2, 3].map((i) => Math.floor(v / 2 ** (8 * i)) & 0xff);
const crcOf = (bytes: number[]): number => crc32(Uint8Array.from(bytes));

// ---------------------------------------------------------------- RAR5

export const rar5Signature = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x01, 0x00];

/** A RAR5 variable-length integer. */
export function vint(value: number): number[] {
  const out: number[] = [];
  do {
    let b = value % 128;
    value = Math.floor(value / 128);
    if (value !== 0) b |= 0x80;
    out.push(b);
  } while (value !== 0);
  return out;
}

export interface Rar5BlockOptions {
  flags?: number;
  body?: number[];
  extra?: number[];
  data?: number[];
  /** Spoils the header's checksum. */
  badCrc?: boolean;
}

/** One RAR5 block: its header, then its data. */
export function rar5Block(type: number, { flags = 0, body = [], extra = [], data = [], badCrc = false }: Rar5BlockOptions = {}): number[] {
  const content = [
    ...vint(type),
    ...vint(flags | (extra.length ? 1 : 0) | (data.length ? 2 : 0)),
    ...(extra.length ? vint(extra.length) : []),
    ...(data.length ? vint(data.length) : []),
    ...body,
    ...extra,
  ];
  const sized = [...vint(content.length), ...content];
  const crc = (crcOf(sized) ^ (badCrc ? 1 : 0)) >>> 0;
  return [...le32(crc), ...sized, ...data];
}

export const rar5Main = ({ volume = false, solid = false } = {}): number[] => rar5Block(1, { body: vint((volume ? 1 : 0) | (solid ? 4 : 0)) });

export const rar5End = (): number[] => rar5Block(5, { body: vint(0) });

/** An archive-wide encryption header: everything after it is unreadable. */
export const rar5EncryptionHeader = (): number[] => rar5Block(4, { body: [0, 0, 15, ...new Array<number>(16).fill(7)] });

export interface Rar5FileOptions {
  size?: number;
  /** null means the file has none (a BLAKE2 hash is made instead when [blake2]). */
  crc?: number | null;
  directory?: boolean;
  encrypted?: boolean;
  blake2?: boolean;
  link?: boolean;
  continuedFrom?: boolean;
  continuedInto?: boolean;
  rawName?: number[];
  /** What follows its header. */
  data?: number[];
  badCrc?: boolean;
}

/** One file. */
export function rar5File(name: string, o: Rar5FileOptions = {}): number[] {
  const { size = 0, crc = 0, directory = false, encrypted = false, blake2 = false, link = false } = o;
  const nameBytes = o.rawName?.length ? o.rawName : utf8(name);
  const extra = [
    ...(encrypted ? [...vint(42), ...vint(1), ...new Array<number>(41).fill(3)] : []),
    ...(blake2 ? [...vint(34), ...vint(2), 0, ...new Array<number>(32).fill(9)] : []),
    // The type, a kind of link, flags, a name length and one letter.
    ...(link ? [...vint(5), ...vint(5), ...vint(1), ...vint(0), ...vint(1), 0x78] : []),
  ];
  return rar5Block(2, {
    flags: (o.continuedFrom ? 8 : 0) | (o.continuedInto ? 16 : 0),
    body: [
      ...vint((directory ? 1 : 0) | (crc !== null ? 4 : 0)),
      ...vint(size),
      ...vint(0),
      ...(crc !== null ? le32(crc) : []),
      ...vint(0),
      ...vint(1),
      ...vint(nameBytes.length),
      ...nameBytes,
    ],
    extra,
    data: o.data,
    badCrc: o.badCrc,
  });
}

export const rar5Archive = (blocks: number[][]): Uint8Array => Uint8Array.from([...rar5Signature, ...blocks.flat()]);

// ---------------------------------------------------------------- RAR4

export const rar4Signature = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x00];

export interface Rar4BlockOptions {
  /** Everything past the 7 common bytes. */
  after?: number[];
  /** Follows the header. */
  data?: number[];
  badCrc?: boolean;
}

/** One RAR4 block. */
export function rar4Block(type: number, flags: number, { after = [], data = [], badCrc = false }: Rar4BlockOptions = {}): number[] {
  const covered = [type, ...le16(flags), ...le16(7 + after.length), ...after];
  const crc = ((crcOf(covered) & 0xffff) ^ (badCrc ? 1 : 0)) >>> 0;
  return [...le16(crc), ...covered, ...data];
}

export const rar4Main = ({ volume = false, solid = false, headersEncrypted = false } = {}): number[] =>
  rar4Block(0x73, (volume ? 1 : 0) | (solid ? 8 : 0) | (headersEncrypted ? 0x80 : 0), { after: new Array<number>(6).fill(0) });

export const rar4End = (): number[] => rar4Block(0x7b, 0x4000);

export interface Rar4FileOptions {
  /** May be over 4 GB, which sets the "large" flag. */
  size?: number;
  crc?: number;
  directory?: boolean;
  encrypted?: boolean;
  solid?: boolean;
  continuedFrom?: boolean;
  continuedInto?: boolean;
  /** [rawName] holds the encoded form after a zero. */
  unicode?: boolean;
  /** The name field as it is stored. */
  rawName?: number[];
  host?: number;
  attributes?: number;
  data?: number[];
  badCrc?: boolean;
  /** Method "store": the data after the header is the file itself, which a real unpacker can read back. */
  stored?: boolean;
}

/** One file. [name] is encoded as UTF-8 unless [rawName] is given. */
export function rar4File(name: string, o: Rar4FileOptions = {}): number[] {
  const { size = 0, crc = 0, host = 2, attributes = 0, data = [] } = o;
  const nameBytes = o.rawName?.length ? o.rawName : utf8(name);
  const large = size > 0xffffffff;
  const flags =
    0x8000 |
    (o.directory ? 0xe0 : 0) |
    (o.encrypted ? 0x4 : 0) |
    (o.solid ? 0x10 : 0) |
    (o.continuedFrom ? 0x1 : 0) |
    (o.continuedInto ? 0x2 : 0) |
    (o.unicode ? 0x200 : 0) |
    (large ? 0x100 : 0);
  return rar4Block(0x74, flags, {
    after: [
      ...le32(data.length),
      ...le32(size % 2 ** 32),
      host,
      ...le32(crc),
      ...le32(0),
      29,
      o.stored ? 0x30 : 0x33,
      ...le16(nameBytes.length),
      ...le32(attributes),
      ...(large ? [...le32(0), ...le32(Math.floor(size / 2 ** 32))] : []),
      ...nameBytes,
    ],
    data,
    badCrc: o.badCrc,
  });
}

export const rar4Archive = (blocks: number[][]): Uint8Array => Uint8Array.from([...rar4Signature, ...blocks.flat()]);

// ---------------------------------------------------------------- files with real contents

/** A file with its contents stored as they are, which a real unpacker can read back. [crc] is for a test of a wrong one. */
export function rar4Stored(name: string, content: Uint8Array, crc = crc32(content)): number[] {
  return rar4File(name, { size: content.length, crc, data: [...content], stored: true });
}

export function rar5Stored(name: string, content: Uint8Array, crc = crc32(content)): number[] {
  return rar5File(name, { size: content.length, crc, data: [...content] });
}
