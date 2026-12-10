// What kind of archive a file is, and why one can't be read. The kind is told from
// the file's first bytes, never from its name. Port of archive_listing.dart.
import { FormatError } from './format-error.ts';
import type { ZipBytes, ZipSource } from './zip-reader.ts';

export type ArchiveKind =
  | 'zip'
  | 'rar4'
  | 'rar5'
  /** Not one of these, or a kind this app doesn't read (RAR before version 3). */
  | 'unknown';

// The signature of a RAR4 file is 7 bytes; RAR5's is 8.
const RAR = [0x52, 0x61, 0x72, 0x21, 0x1a, 0x07];

/** Which kind of archive the file in [source] is. */
export function sniffArchive(source: ZipSource): Promise<ArchiveKind> {
  return source.withBytes(archiveKindOf);
}

/** Which kind of archive [file] is, for a reader that has it open already. */
export async function archiveKindOf(file: ZipBytes): Promise<ArchiveKind> {
  const head = await file.read(0, Math.min(8, file.length));
  if (head.length >= 4 && head[0] === 0x50 && head[1] === 0x4b) {
    // A local entry, an empty archive or a spanned one.
    const [third, fourth] = [head[2], head[3]];
    const known = (third === 3 && fourth === 4) || (third === 5 && fourth === 6) || (third === 7 && fourth === 8);
    return known ? 'zip' : 'unknown';
  }
  if (head.length < 7) return 'unknown';
  for (let i = 0; i < RAR.length; i++) {
    if (head[i] !== RAR[i]) return 'unknown';
  }
  if (head[6] === 0) return 'rar4';
  if (head.length === 8 && head[6] === 1 && head[7] === 0) return 'rar5';
  return 'unknown';
}

/** Why a file can't be read, in the order the reader decides. */
export const UNREADABLE_REASONS = [
  /** Not an archive this app reads, or too old a RAR. */
  'notSupported',
  /** Cut short, or its headers don't add up. */
  'damaged',
  /** Its pages, or its list of them, are protected by a password. */
  'passwordProtected',
  /** One part of a set that goes on in other files. */
  'multiPart',
  /** A solid RAR4, which can't be unpacked a page at a time. */
  'solidRar4',
  /** A page has no CRC-32, which a fingerprint needs (RAR5 with BLAKE2). */
  'noChecksums',
] as const;

export type UnreadableReason = (typeof UNREADABLE_REASONS)[number];

export const UNREADABLE_MESSAGES: Record<UnreadableReason, string> = {
  notSupported: 'Not an archive this app can read',
  damaged: 'The archive is damaged or incomplete',
  passwordProtected: 'The archive is password-protected',
  multiPart: 'The archive is one part of a multi-part set',
  solidRar4: 'The archive is a solid RAR4',
  noChecksums: 'The archive has no CRC-32 checksums',
};

/** An archive that can't be read, and the reason. */
export class ArchiveUnreadable extends FormatError {
  readonly reason: UnreadableReason;

  constructor(reason: UnreadableReason) {
    super(UNREADABLE_MESSAGES[reason]);
    this.name = 'ArchiveUnreadable';
    this.reason = reason;
  }
}
