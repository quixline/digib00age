// What kind of archive a file is, and why one can't be read (v2.9 Item 2). The
// kind is told from the file's first bytes, never from its name.
import 'dart:math' as math;

import 'zip_reader.dart';

enum ArchiveKind {
  zip,
  rar4,
  rar5,

  /// Not one of these, or a kind this app doesn't read (RAR before version 3).
  unknown,
}

// The signature of a RAR4 file is 7 bytes; RAR5's is 8.
const _rar = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07];

/// Which kind of archive the file in [source] is.
ArchiveKind sniffArchive(ZipSource source) => source.withBytes(archiveKindOf);

/// Which kind of archive [file] is, for a reader that has it open already.
ArchiveKind archiveKindOf(ZipBytes file) {
  final head = file.read(0, math.min(8, file.length));
  if (head.length >= 4 && head[0] == 0x50 && head[1] == 0x4B) {
    // A local entry, an empty archive or a spanned one.
    final tail = (head[2], head[3]);
    return tail == (3, 4) || tail == (5, 6) || tail == (7, 8)
        ? ArchiveKind.zip
        : ArchiveKind.unknown;
  }
  if (head.length < 7) return ArchiveKind.unknown;
  for (var i = 0; i < _rar.length; i++) {
    if (head[i] != _rar[i]) return ArchiveKind.unknown;
  }
  if (head[6] == 0) return ArchiveKind.rar4;
  if (head.length == 8 && head[6] == 1 && head[7] == 0) {
    return ArchiveKind.rar5;
  }
  return ArchiveKind.unknown;
}

/// Why a file can't be read, in the order the reader decides. What the user is
/// told for each is Item 5's.
enum UnreadableReason {
  /// Not an archive this app reads, or too old a RAR.
  notSupported,

  /// Cut short, or its headers don't add up.
  damaged,

  /// Its pages, or its list of them, are protected by a password.
  passwordProtected,

  /// One part of a set that goes on in other files.
  multiPart,

  /// A solid RAR4, which can't be unpacked a page at a time.
  solidRar4,

  /// A page has no CRC-32, which a fingerprint needs (RAR5 with BLAKE2).
  noChecksums,

  /// A page is bigger than the reader unpacks, or all of them together would
  /// take more room than it gives a comic (v2.17 Items 1 and 3).
  tooLarge,
}

const _messages = {
  UnreadableReason.notSupported: 'Not an archive this app can read',
  UnreadableReason.damaged: 'The archive is damaged or incomplete',
  UnreadableReason.passwordProtected: 'The archive is password-protected',
  UnreadableReason.multiPart: 'The archive is one part of a multi-part set',
  UnreadableReason.solidRar4: 'The archive is a solid RAR4',
  UnreadableReason.noChecksums: 'The archive has no CRC-32 checksums',
  UnreadableReason.tooLarge: 'The archive has pages too large to open',
};

/// An archive that can't be read, and the reason.
class ArchiveUnreadable extends FormatException {
  ArchiveUnreadable(this.reason) : super(_messages[reason]!);

  final UnreadableReason reason;
}
