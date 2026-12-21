// Builds small zips for the tests, in layouts a comic can have.
import { crc32, deflateRawSync } from 'node:zlib';

export interface TestEntry {
  /** A name, or its raw bytes when a test needs bytes that aren't valid text. */
  name: string | Uint8Array;
  data: Uint8Array | string;
  /** 0 stored (the default), 8 deflated; any other number only labels stored bytes (to test refusing it). */
  method?: number;
  /** General-purpose flag bits. */
  flags?: number;
  /** What the zip's list claims the entry unpacks to, and its checksum, if not the truth (to test a list that lies). */
  size?: number;
  crc32?: number;
}

const bytes = (v: Uint8Array | string): Uint8Array => (typeof v === 'string' ? new TextEncoder().encode(v) : v);

function concat(parts: Uint8Array[]): Uint8Array {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.length;
  }
  return out;
}

function record(size: number, fill: (v: DataView) => void): Uint8Array {
  const out = new Uint8Array(size);
  fill(new DataView(out.buffer));
  return out;
}

/** A zip of [entries], with [comment] after the end record. */
export function buildZip(entries: TestEntry[], comment = ''): Uint8Array {
  const parts: Uint8Array[] = [];
  const central: Uint8Array[] = [];
  let offset = 0;
  for (const entry of entries) {
    const name = bytes(entry.name);
    const data = bytes(entry.data);
    const method = entry.method ?? 0;
    const packed = method === 8 ? deflateRawSync(data) : data;
    const flags = entry.flags ?? 0;
    const sum = entry.crc32 ?? crc32(data);
    const size = entry.size ?? data.length;
    const local = record(30, (v) => {
      v.setUint32(0, 0x04034b50, true);
      v.setUint16(4, 20, true);
      v.setUint16(6, flags, true);
      v.setUint16(8, method, true);
      v.setUint32(14, sum, true);
      v.setUint32(18, packed.length, true);
      v.setUint32(22, size, true);
      v.setUint16(26, name.length, true);
    });
    central.push(
      concat([
        record(46, (v) => {
          v.setUint32(0, 0x02014b50, true);
          v.setUint16(4, 20, true);
          v.setUint16(6, 20, true);
          v.setUint16(8, flags, true);
          v.setUint16(10, method, true);
          v.setUint32(16, sum, true);
          v.setUint32(20, packed.length, true);
          v.setUint32(24, size, true);
          v.setUint16(28, name.length, true);
          v.setUint32(42, offset, true);
        }),
        name,
      ]),
    );
    parts.push(local, name, packed);
    offset += 30 + name.length + packed.length;
  }
  const listing = concat(central);
  const note = new TextEncoder().encode(comment);
  const end = record(22, (v) => {
    v.setUint32(0, 0x06054b50, true);
    v.setUint16(8, entries.length, true);
    v.setUint16(10, entries.length, true);
    v.setUint32(12, listing.length, true);
    v.setUint32(16, offset, true);
    v.setUint16(20, note.length, true);
  });
  return concat([...parts, listing, end, note]);
}
