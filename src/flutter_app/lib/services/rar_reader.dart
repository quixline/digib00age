// Reads the list of files in a RAR straight from storage, headers only (v2.9
// Item 2). Nothing is unpacked: each header is read and the data after it
// skipped by position. The bytes come from a [ZipSource], as for a zip.
//
// This is the app's own decision about what a RAR is and whether it can be read.
// libarchive, which unpacks pages (Item 4), can't be asked: it gives an empty
// page or an empty list with no error for a cut-off or multi-part file, and has
// no way to give a page's stored checksum (`SPEC.md` §19 "Spike result").
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

import 'archive_listing.dart';
import 'zip_reader.dart';

/// A file in a RAR's list.
class RarEntry implements PageEntry {
  const RarEntry({
    required this.name,
    required this.crc32,
    required this.size,
    required this.hasChecksum,
    required this.isDirectory,
    required this.isLink,
    required this.encrypted,
    required this.continued,
  });

  /// With forward slashes.
  @override
  final String name;

  /// 0 when [hasChecksum] is false.
  @override
  final int crc32;
  @override
  final int size;

  /// Whether the list gives a CRC-32 for it (RAR5 made with BLAKE2 hashes has
  /// none).
  final bool hasChecksum;
  final bool isDirectory;

  /// A link, which holds no page.
  final bool isLink;

  /// Its contents are protected by a password.
  final bool encrypted;

  /// It starts in, or goes on in, another file of a multi-part set.
  final bool continued;
}

/// What the headers of a RAR say.
class RarListing {
  RarListing({
    required this.kind,
    required this.entries,
    required this.solid,
    required this.volume,
    required this.headersEncrypted,
  });

  final ArchiveKind kind;
  final List<RarEntry> entries;

  /// Later files are packed with the dictionary of earlier ones.
  final bool solid;

  /// One part of a set.
  final bool volume;

  /// The list of files is protected by a password, so there is none here.
  final bool headersEncrypted;

  /// Each file's place among the files that are not folders, in the order they
  /// are stored. How a page is found again by the unpacker, which counts the
  /// same way (v2.9 Item 4).
  late final Map<RarEntry, int> ordinals = () {
    final out = Map<RarEntry, int>.identity();
    var next = 0;
    for (final e in entries) {
      if (!e.isDirectory) out[e] = next++;
    }
    return out;
  }();
}

// Larger than any real header, so that a damaged size can't ask for a lot.
const _rar5MaxHeader = 2 * 1024 * 1024;
const _maxEntries = 200000;
// Most headers fit in one read.
const _readAhead = 512;

/// The list of files in the RAR in [source]. Throws [ArchiveUnreadable] if it
/// isn't a RAR this app reads, or is damaged.
RarListing readRarListing(ZipSource source) => source.withBytes((file) {
      switch (archiveKindOf(file)) {
        case ArchiveKind.rar5:
          return _readRar5(file);
        case ArchiveKind.rar4:
          return _readRar4(file);
        case ArchiveKind.zip:
        case ArchiveKind.unknown:
          throw ArchiveUnreadable(UnreadableReason.notSupported);
      }
    });

ArchiveUnreadable _damaged() => ArchiveUnreadable(UnreadableReason.damaged);

// Exactly [count] bytes from [start], which must lie inside the file.
Uint8List _readAt(ZipBytes file, int start, int count) {
  final bytes = file.read(start, count);
  if (bytes.length != count) throw _damaged();
  return bytes;
}

// A position in some bytes, which refuses to go past the end.
class _Cursor {
  _Cursor(this.bytes, this.pos, [int? end]) : end = end ?? bytes.length;

  final Uint8List bytes;
  int pos;
  final int end;

  void _need(int n) {
    if (n < 0 || pos + n > end) throw _damaged();
  }

  int u8() {
    _need(1);
    return bytes[pos++];
  }

  int u32() {
    _need(4);
    final v = ByteData.sublistView(bytes).getUint32(pos, Endian.little);
    pos += 4;
    return v;
  }

  /// A variable-length integer: 7 bits at a time, low first.
  int vint() {
    var value = 0;
    for (var shift = 0; shift < 70; shift += 7) {
      final b = u8();
      value |= (b & 0x7F) << shift;
      if (b & 0x80 == 0) return value;
    }
    throw _damaged();
  }

  Uint8List take(int n) {
    _need(n);
    final out = Uint8List.sublistView(bytes, pos, pos + n);
    pos += n;
    return out;
  }
}

String _name(Uint8List raw) =>
    utf8.decode(raw, allowMalformed: true).replaceAll('\\', '/');

RarListing _readRar5(ZipBytes file) {
  final length = file.length;
  final entries = <RarEntry>[];
  var solid = false;
  var volume = false;
  var headersEncrypted = false;
  var first = true;
  var pos = 8;

  while (pos < length) {
    var head = _readAt(file, pos, math.min(_readAhead, length - pos));
    final start = _Cursor(head, 4);
    final size = start.vint();
    if (size == 0 || size > _rar5MaxHeader) throw _damaged();
    final span = start.pos + size;
    if (pos + span > length) throw _damaged();
    head = span <= head.length
        ? Uint8List.sublistView(head, 0, span)
        : _readAt(file, pos, span);
    if (ByteData.sublistView(head).getUint32(0, Endian.little) !=
        getCrc32(Uint8List.sublistView(head, 4))) {
      throw _damaged();
    }

    final block = _Cursor(head, start.pos);
    final type = block.vint();
    final flags = block.vint();
    final extraSize = flags & 1 != 0 ? block.vint() : 0;
    final dataSize = flags & 2 != 0 ? block.vint() : 0;
    final bodyEnd = span - extraSize;
    if (extraSize < 0 || bodyEnd < block.pos) throw _damaged();
    final next = pos + span + dataSize;
    if (dataSize < 0 || next > length) throw _damaged();

    // Only these two may begin the list: a main header, or the note that the
    // rest is encrypted.
    if (first && type != 1 && type != 4) throw _damaged();
    first = false;

    final body = _Cursor(head, block.pos, bodyEnd);
    if (type == 1) {
      final archiveFlags = body.vint();
      volume = archiveFlags & 1 != 0;
      solid = archiveFlags & 4 != 0;
    } else if (type == 2) {
      if (entries.length >= _maxEntries) throw _damaged();
      entries.add(_rar5File(head, body, bodyEnd, span, flags));
    } else if (type == 4) {
      headersEncrypted = true;
      break;
    } else if (type == 5) {
      break;
    }
    pos = next;
  }
  if (first) throw _damaged();
  return RarListing(
    kind: ArchiveKind.rar5,
    entries: entries,
    solid: solid,
    volume: volume,
    headersEncrypted: headersEncrypted,
  );
}

RarEntry _rar5File(
    Uint8List head, _Cursor body, int bodyEnd, int span, int blockFlags) {
  final fileFlags = body.vint();
  final size = body.vint();
  body.vint(); // attributes
  if (fileFlags & 2 != 0) body.u32(); // modified
  final hasCrc = fileFlags & 4 != 0;
  final crc = hasCrc ? body.u32() : 0;
  body.vint(); // compression
  body.vint(); // host
  final name = _name(body.take(body.vint()));

  var encrypted = false;
  var link = false;
  final extra = _Cursor(head, bodyEnd, span);
  while (extra.pos < extra.end) {
    final recordSize = extra.vint();
    final recordStart = extra.pos;
    final recordType = extra.vint();
    if (recordType == 1) encrypted = true;
    if (recordType == 5) link = true;
    extra.pos = recordStart + recordSize;
    if (recordSize <= 0 || extra.pos > extra.end) throw _damaged();
  }

  return RarEntry(
    name: name,
    crc32: crc,
    size: size,
    // A size of "unknown" can't make a fingerprint either.
    hasChecksum: hasCrc && fileFlags & 8 == 0,
    isDirectory: fileFlags & 1 != 0,
    isLink: link,
    encrypted: encrypted,
    continued: blockFlags & (8 | 16) != 0,
  );
}

// ---------------------------------------------------------------- RAR4

RarListing _readRar4(ZipBytes file) {
  final length = file.length;
  final entries = <RarEntry>[];
  var solid = false;
  var volume = false;
  var headersEncrypted = false;
  var first = true;
  var pos = 7;

  while (pos < length) {
    var head = _readAt(file, pos, math.min(_readAhead, length - pos));
    if (head.length < 7) throw _damaged();
    final fields = ByteData.sublistView(head);
    final crc = fields.getUint16(0, Endian.little);
    final type = head[2];
    final flags = fields.getUint16(3, Endian.little);
    final size = fields.getUint16(5, Endian.little);
    if (size < 7 || pos + size > length) throw _damaged();
    head = size <= head.length
        ? Uint8List.sublistView(head, 0, size)
        : _readAt(file, pos, size);
    // Other kinds of block are skipped, so their checksums don't matter.
    const checked = {0x73, 0x74, 0x7A, 0x7B};
    if (checked.contains(type) &&
        getCrc32(Uint8List.sublistView(head, 2)) & 0xFFFF != crc) {
      throw _damaged();
    }

    // The data after the header: a file's packed size, or what the block says.
    var dataSize = 0;
    if (type == 0x74) {
      if (size < 32) throw _damaged();
      dataSize = ByteData.sublistView(head).getUint32(7, Endian.little);
      if (flags & 0x100 != 0) {
        if (size < 40) throw _damaged();
        dataSize += ByteData.sublistView(head).getUint32(32, Endian.little) << 32;
      }
    } else if (flags & 0x8000 != 0) {
      if (size < 11) throw _damaged();
      dataSize = ByteData.sublistView(head).getUint32(7, Endian.little);
    }
    final next = pos + size + dataSize;
    if (next > length) throw _damaged();

    if (first && type != 0x73) throw _damaged();
    first = false;

    if (type == 0x73) {
      volume = flags & 0x1 != 0;
      solid = flags & 0x8 != 0;
      if (flags & 0x80 != 0) {
        headersEncrypted = true;
        break;
      }
    } else if (type == 0x74) {
      if (entries.length >= _maxEntries) throw _damaged();
      entries.add(_rar4File(head, flags, size));
    } else if (type == 0x7B) {
      break;
    }
    pos = next;
  }
  if (first) throw _damaged();
  return RarListing(
    kind: ArchiveKind.rar4,
    entries: entries,
    solid: solid,
    volume: volume,
    headersEncrypted: headersEncrypted,
  );
}

RarEntry _rar4File(Uint8List head, int flags, int size) {
  final fields = ByteData.sublistView(head);
  final large = flags & 0x100 != 0;
  var unpacked = fields.getUint32(11, Endian.little);
  if (large) unpacked += fields.getUint32(36, Endian.little) << 32;
  final host = head[15];
  final attributes = fields.getUint32(28, Endian.little);
  final nameStart = large ? 40 : 32;
  final nameEnd = nameStart + fields.getUint16(26, Endian.little);
  if (nameEnd > size) throw _damaged();
  final field = Uint8List.sublistView(head, nameStart, nameEnd);

  return RarEntry(
    name: flags & 0x200 != 0 ? _rar4UnicodeName(field) : _name(field),
    crc32: fields.getUint32(16, Endian.little),
    size: unpacked,
    hasChecksum: true,
    isDirectory: flags & 0xE0 == 0xE0,
    // Only a Unix file's attributes say it is a link.
    isLink: host == 3 && attributes & 0xF000 == 0xA000,
    encrypted: flags & 0x4 != 0,
    continued: flags & 0x3 != 0,
  );
}

/// A name stored with the Unicode flag: the plain name (in some code page),
/// a zero, then RAR's own encoding of the full name. It is written in pairs of
/// bits, four to a flag byte, each saying how the next letters are given: one
/// byte (below 256), one byte with a high byte kept from the start, two bytes,
/// or a run copied from the plain name, shifted if asked. The same as unrar's
/// decoder, whose output this must equal.
String _rar4UnicodeName(Uint8List field) {
  final zero = field.indexOf(0);
  if (zero < 0) return _name(field);
  final plain = Uint8List.sublistView(field, 0, zero);
  final encoded = Uint8List.sublistView(field, zero + 1);
  if (encoded.isEmpty) return _name(plain);

  final out = <int>[];
  // What the plain name has at a place; nothing beyond its end.
  int plainAt(int i) => i < plain.length ? plain[i] : 0;
  var at = 0;
  final high = encoded[at++] << 8;
  var flags = 0;
  var flagBits = 0;
  while (at < encoded.length) {
    if (flagBits == 0) {
      flags = encoded[at++];
      flagBits = 8;
      if (at >= encoded.length) break;
    }
    switch (flags >> 6) {
      case 0:
        out.add(encoded[at++]);
      case 1:
        out.add(encoded[at++] + high);
      case 2:
        if (at + 2 > encoded.length) {
          at = encoded.length;
        } else {
          out.add(encoded[at] | (encoded[at + 1] << 8));
          at += 2;
        }
      default:
        final run = encoded[at++];
        if (run & 0x80 != 0) {
          if (at >= encoded.length) break;
          final shift = encoded[at++];
          for (var n = (run & 0x7F) + 2; n > 0; n--) {
            out.add(((plainAt(out.length) + shift) & 0xFF) + high);
          }
        } else {
          for (var n = run + 2; n > 0; n--) {
            out.add(plainAt(out.length));
          }
        }
    }
    flags = (flags << 2) & 0xFF;
    flagBits -= 2;
  }
  // The name ends where the data does, or at a zero.
  final end = out.indexOf(0);
  if (end >= 0) out.length = end;
  return String.fromCharCodes(out).replaceAll(r'\', '/');
}
