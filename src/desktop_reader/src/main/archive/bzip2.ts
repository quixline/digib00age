// A bzip2 decoder, for the few comic zips whose pages are stored with method 12.
// Node has deflate built in but no bzip2, and the app ships no runtime packages,
// so this is written here. It reads one stream (a zip entry holds exactly one),
// checks each block's CRC and the stream's, and refuses what it doesn't read.
//
// Format: https://en.wikipedia.org/wiki/Bzip2 (stream, block, Huffman tables,
// move-to-front with zero-run coding, Burrows-Wheeler, then the first run-length step undone).
import { FormatError } from './format-error.ts';

const BLOCK_MAGIC_HIGH = 0x314159; // pi, as the first 24 of a block's 48 bits
const BLOCK_MAGIC_LOW = 0x265359;
const END_MAGIC_HIGH = 0x177245; // sqrt(pi), the end of the stream
const END_MAGIC_LOW = 0x385090;

const MAX_GROUPS = 6;
const GROUP_SIZE = 50;
const MAX_CODE_LENGTH = 20;
const RUN_A = 0;
const RUN_B = 1;

const damaged = (): FormatError => new FormatError('The bzip2 data is damaged');

// bzip2's CRC-32: the usual polynomial, taken most significant bit first.
const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i++) {
    let c = i << 24;
    for (let k = 0; k < 8; k++) c = c & 0x80000000 ? (c << 1) ^ 0x04c11db7 : c << 1;
    table[i] = c >>> 0;
  }
  return table;
})();

class BitReader {
  private pos = 0;
  private buffer = 0;
  private count = 0;

  private readonly data: Uint8Array;

  constructor(data: Uint8Array) {
    this.data = data;
  }

  /** The next [n] bits (at most 24), first bit most significant. */
  bits(n: number): number {
    while (this.count < n) {
      if (this.pos >= this.data.length) throw damaged();
      this.buffer = (this.buffer << 8) | this.data[this.pos++];
      this.count += 8;
    }
    this.count -= n;
    const value = (this.buffer >>> this.count) & ((1 << n) - 1);
    this.buffer &= (1 << this.count) - 1;
    return value;
  }

  bit(): number {
    return this.bits(1);
  }

  /** A whole 32-bit value. */
  word(): number {
    return ((this.bits(16) << 16) | this.bits(16)) >>> 0;
  }
}

/** A canonical Huffman table in the shape bzip2's reference decoder uses. */
class HuffmanTable {
  private readonly limit = new Int32Array(MAX_CODE_LENGTH + 2);
  private readonly base = new Int32Array(MAX_CODE_LENGTH + 2);
  private readonly perm: Uint16Array;
  private readonly minLength: number;
  private readonly maxLength: number;

  constructor(lengths: Uint8Array, alphabetSize: number) {
    let min = MAX_CODE_LENGTH;
    let max = 1;
    for (let i = 0; i < alphabetSize; i++) {
      if (lengths[i] > max) max = lengths[i];
      if (lengths[i] < min) min = lengths[i];
    }
    this.minLength = min;
    this.maxLength = max;
    this.perm = new Uint16Array(alphabetSize);
    let at = 0;
    for (let length = min; length <= max; length++) {
      for (let symbol = 0; symbol < alphabetSize; symbol++) {
        if (lengths[symbol] === length) this.perm[at++] = symbol;
      }
    }
    const counts = new Int32Array(MAX_CODE_LENGTH + 2);
    for (let i = 0; i < alphabetSize; i++) counts[lengths[i] + 1]++;
    for (let i = 1; i < counts.length; i++) counts[i] += counts[i - 1];
    let code = 0;
    for (let length = min; length <= max; length++) {
      code += counts[length + 1] - counts[length];
      this.limit[length] = code - 1;
      code <<= 1;
    }
    for (let length = min + 1; length <= max; length++) {
      this.base[length] = ((this.limit[length - 1] + 1) << 1) - counts[length];
    }
    // The shortest codes start at the front of perm.
    this.base[min] = 0;
  }

  decode(reader: BitReader): number {
    let length = this.minLength;
    let code = reader.bits(length);
    while (code > this.limit[length]) {
      if (++length > this.maxLength) throw damaged();
      code = (code << 1) | reader.bit();
    }
    const index = code - this.base[length];
    if (index < 0 || index >= this.perm.length) throw damaged();
    return this.perm[index];
  }
}

/** Grows as it is written to; starts at the size the zip says the entry has, and never grows past [limit]. */
class Output {
  private bytes: Uint8Array;
  private readonly limit: number;
  length = 0;

  constructor(sizeHint: number, limit: number) {
    this.limit = limit;
    this.bytes = new Uint8Array(Math.min(Math.max(sizeHint, 1024), limit));
  }

  push(byte: number, times: number): void {
    const end = this.length + times;
    // A few bytes of bzip2 can stand for gigabytes: more than the entry can hold is refused, not unpacked.
    if (end > this.limit) throw new FormatError('The archive is damaged or incomplete');
    if (end > this.bytes.length) {
      const grown = new Uint8Array(Math.min(Math.max(end, this.bytes.length * 2), this.limit));
      grown.set(this.bytes.subarray(0, this.length));
      this.bytes = grown;
    }
    this.bytes.fill(byte, this.length, end);
    this.length = end;
  }

  result(): Uint8Array {
    return this.bytes.subarray(0, this.length);
  }
}

/**
 * The unpacked bytes of the bzip2 stream in [data]. [sizeHint] is only a first guess at the size; a stream that would unpack to
 * more than [limit] bytes is refused with a [FormatError] as soon as it gets there.
 */
export function bunzip2(data: Uint8Array, sizeHint = 0, limit = Number.MAX_SAFE_INTEGER): Uint8Array {
  const reader = new BitReader(data);
  if (reader.bits(8) !== 0x42 || reader.bits(8) !== 0x5a || reader.bits(8) !== 0x68) {
    throw new FormatError('Not bzip2 data');
  }
  const level = reader.bits(8) - 0x30;
  if (level < 1 || level > 9) throw new FormatError('Not bzip2 data');
  const blockLimit = level * 100000;

  const out = new Output(sizeHint, limit);
  const tt = new Uint32Array(blockLimit);
  let combined = 0;

  for (;;) {
    const high = reader.bits(24);
    const low = reader.bits(24);
    if (high === END_MAGIC_HIGH && low === END_MAGIC_LOW) {
      if (reader.word() !== combined) throw damaged();
      return out.result();
    }
    if (high !== BLOCK_MAGIC_HIGH || low !== BLOCK_MAGIC_LOW) throw damaged();
    const expected = reader.word();
    const crc = decodeBlock(reader, tt, blockLimit, out);
    if (crc !== expected) throw damaged();
    combined = (((combined << 1) | (combined >>> 31)) ^ crc) >>> 0;
  }
}

/** Unpacks one block onto [out] and returns the CRC of what it wrote. */
function decodeBlock(reader: BitReader, tt: Uint32Array, blockLimit: number, out: Output): number {
  if (reader.bit()) throw new FormatError('Randomised bzip2 blocks aren\'t supported');
  const origPtr = reader.bits(24);

  // Which byte values the block uses: 16 flags, then 16 more for each flag set.
  const used = reader.bits(16);
  const symbols: number[] = [];
  for (let i = 0; i < 16; i++) {
    if (used & (0x8000 >> i)) {
      const part = reader.bits(16);
      for (let j = 0; j < 16; j++) if (part & (0x8000 >> j)) symbols.push(i * 16 + j);
    }
  }
  if (symbols.length === 0) throw damaged();
  const alphabetSize = symbols.length + 2;
  const endOfBlock = symbols.length + 1;

  const groups = reader.bits(3);
  if (groups < 2 || groups > MAX_GROUPS) throw damaged();
  const selectorCount = reader.bits(15);
  if (selectorCount < 1) throw damaged();
  // Which table each run of 50 symbols uses, as move-to-front indexes in unary.
  const order = [0, 1, 2, 3, 4, 5].slice(0, groups);
  const selectors = new Uint8Array(selectorCount);
  for (let i = 0; i < selectorCount; i++) {
    let j = 0;
    while (reader.bit()) if (++j >= groups) throw damaged();
    const table = order[j];
    order.splice(j, 1);
    order.unshift(table);
    selectors[i] = table;
  }

  // Each table's code lengths, as differences from the one before.
  const tables: HuffmanTable[] = [];
  for (let t = 0; t < groups; t++) {
    const lengths = new Uint8Array(alphabetSize);
    let length = reader.bits(5);
    for (let i = 0; i < alphabetSize; i++) {
      for (;;) {
        if (length < 1 || length > MAX_CODE_LENGTH) throw damaged();
        if (!reader.bit()) break;
        length += reader.bit() ? -1 : 1;
      }
      lengths[i] = length;
    }
    tables.push(new HuffmanTable(lengths, alphabetSize));
  }

  // The block's bytes, move-to-front coded, with runs of the front byte as RUNA/RUNB digits.
  const mtf = Uint8Array.from(symbols);
  const counts = new Int32Array(256);
  let size = 0;
  let selector = 0;
  let left = 0;
  let table = tables[0];
  let run = 0;
  let runWeight = 1;
  for (;;) {
    if (left === 0) {
      if (selector >= selectorCount) throw damaged();
      table = tables[selectors[selector++]];
      left = GROUP_SIZE;
    }
    left--;
    const symbol = table.decode(reader);
    if (symbol === RUN_A || symbol === RUN_B) {
      run += runWeight << symbol;
      runWeight <<= 1;
      if (run > blockLimit) throw damaged();
      continue;
    }
    if (run > 0) {
      if (size + run > blockLimit) throw damaged();
      const byte = mtf[0];
      counts[byte] += run;
      tt.fill(byte, size, size + run);
      size += run;
      run = 0;
      runWeight = 1;
    }
    if (symbol === endOfBlock) break;
    if (size >= blockLimit) throw damaged();
    const index = symbol - 1;
    const byte = mtf[index];
    mtf.copyWithin(1, 0, index);
    mtf[0] = byte;
    counts[byte]++;
    tt[size++] = byte;
  }
  if (size === 0 || origPtr >= size) throw damaged();

  // Undo the Burrows-Wheeler step: link each position to the next in the original order.
  const starts = new Int32Array(256);
  for (let i = 0, sum = 0; i < 256; i++) {
    starts[i] = sum;
    sum += counts[i];
  }
  for (let i = 0; i < size; i++) {
    const byte = tt[i] & 0xff;
    tt[starts[byte]++] |= i << 8;
  }

  // Undo the first run-length step: four equal bytes are followed by a count of more.
  let crc = 0xffffffff;
  let position = tt[origPtr] >>> 8;
  let previous = -1;
  let same = 0;
  const emit = (byte: number, times: number): void => {
    out.push(byte, times);
    for (let i = 0; i < times; i++) crc = (crc << 8) ^ CRC_TABLE[(crc >>> 24) ^ byte];
  };
  for (let i = 0; i < size; i++) {
    const entry = tt[position];
    const byte = entry & 0xff;
    position = entry >>> 8;
    if (same === 4) {
      emit(previous, byte);
      same = 0;
      previous = -1;
      continue;
    }
    same = byte === previous ? same + 1 : 1;
    previous = byte;
    emit(byte, 1);
  }
  return ~crc >>> 0;
}
