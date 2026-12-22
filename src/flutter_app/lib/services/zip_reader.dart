// Reads a zip straight from storage, a piece at a time (BUG-066): the list of
// entries from the end of the file, then one entry when it is asked for. The
// file is never loaded whole. The bytes come from a [ZipSource].
//
// The archive package parses the same format, but either takes the whole file
// into memory or, reading from storage, is far too slow at refusing a file that
// isn't a zip (over 90 s for 20 MB).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart'
    show BZip2Decoder, InputStream, OutputStream, BIG_ENDIAN, getCrc32;

import 'archive_listing.dart';

const _endSignature = 0x06054b50;
const _zip64LocatorSignature = 0x07064b50;
const _zip64EndSignature = 0x06064b50;
const _listingSignature = 0x02014b50;
const _entrySignature = 0x04034b50;

const _endSize = 22;
const _maxCommentSize = 0xFFFF;
// "Too big for this field, see the zip64 record."
const _in16 = 0xFFFF;
const _in32 = 0xFFFFFFFF;

/// A file in an archive's list: its name, and the checksum and size of its
/// unpacked contents, as the list gives them. What a fingerprint is made from.
abstract interface class PageEntry {
  String get name;
  int get crc32;
  int get size;
}

class ZipEntry implements PageEntry {
  @override
  final String name;
  /// The checksum and size of the unpacked contents, from the file list.
  @override
  final int crc32;
  @override
  final int size;
  final int _flags;
  final int _method;
  final int _compressedSize;
  final int _offset;

  const ZipEntry._(this.name, this.crc32, this.size, this._flags, this._method,
      this._compressedSize, this._offset);

  bool get isFile => !name.endsWith('/');
}

/// Where a zip's bytes come from.
abstract interface class ZipSource {
  /// Runs [body] with the file's bytes ready to be read.
  T withBytes<T>(T Function(ZipBytes bytes) body);
}

/// A file's bytes, readable at any position.
abstract interface class ZipBytes {
  int get length;

  /// Up to [count] bytes from [start]; fewer only if the file is shorter.
  Uint8List read(int start, int count);
}

/// A file with an ordinary path, held open only while being read.
class FileZipSource implements ZipSource {
  FileZipSource(this.path);
  final String path;

  @override
  T withBytes<T>(T Function(ZipBytes bytes) body) {
    final file = File(path).openSync();
    try {
      return body(_OpenFile(file));
    } finally {
      file.closeSync();
    }
  }
}

class _OpenFile implements ZipBytes {
  _OpenFile(this._file);
  final RandomAccessFile _file;

  @override
  int get length => _file.lengthSync();

  @override
  Uint8List read(int start, int count) {
    _file.setPositionSync(start);
    return _file.readSync(count);
  }
}

/// The entries of the zip in [source]. Throws [FormatException] if it isn't one.
List<ZipEntry> readZipEntries(ZipSource source) => source.withBytes((file) {
      final length = file.length;
      final tailSize = math.min(length, _endSize + _maxCommentSize);
      final tail = _read(file, length - tailSize, tailSize);
      final end = _findEnd(tail);
      var count = tail.getUint16(end + 10, Endian.little);
      var size = tail.getUint32(end + 12, Endian.little);
      var offset = tail.getUint32(end + 16, Endian.little);

      if (count == _in16 || size == _in32 || offset == _in32) {
        final locator = _read(file, length - tailSize + end - 20, 20);
        _expect(locator, 0, _zip64LocatorSignature);
        final record = _read(file, locator.getUint64(8, Endian.little), 56);
        _expect(record, 0, _zip64EndSignature);
        count = record.getUint64(32, Endian.little);
        size = record.getUint64(40, Endian.little);
        offset = record.getUint64(48, Endian.little);
      }

      return _parseListing(_read(file, offset, size), count);
    });

/// The largest page that is unpacked, as on the desktop (v2.17 Item 1). A real
/// page is a few megabytes; a bigger one is refused before anything is
/// unpacked.
const maxPageBytes = 128 * 1024 * 1024;

// The most a page of [size] bytes can take packed: deflate's worst case, with
// room to spare. More than this isn't a page of that size. The desktop's rule.
int _packedLimit(int size) => size + (size + 63) ~/ 64 + 1024;

/// The unpacked contents of [entry] in the zip in [source]. Never more than the
/// size the list gives, and only if it matches the list's checksum: anything
/// else is [UnreadableReason.damaged] (v2.17 Item 1). A page over
/// [maxPageBytes] is [UnreadableReason.tooLarge].
Uint8List readZipEntry(ZipSource source, ZipEntry entry) =>
    source.withBytes((file) {
      if (entry._flags & 0x1 != 0) {
        throw ArchiveUnreadable(UnreadableReason.passwordProtected);
      }
      if (entry._method != 0 && entry._method != 8 && entry._method != 12) {
        throw ArchiveUnreadable(UnreadableReason.notSupported);
      }
      if (entry.size > maxPageBytes) {
        throw ArchiveUnreadable(UnreadableReason.tooLarge);
      }
      final stored = entry._method == 0;
      if (stored
          ? entry._compressedSize != entry.size
          : entry._compressedSize > _packedLimit(entry.size)) {
        throw ArchiveUnreadable(UnreadableReason.damaged);
      }
      final header = _read(file, entry._offset, 30);
      _expect(header, 0, _entrySignature);
      final dataStart = entry._offset +
          30 +
          header.getUint16(26, Endian.little) +
          header.getUint16(28, Endian.little);
      final data = Uint8List.sublistView(
          _read(file, dataStart, entry._compressedSize));

      final page = switch (entry._method) {
        0 => data,
        8 => _inflate(data, entry.size),
        _ => _unBzip2(data, entry.size),
      };
      if (page.length != entry.size || getCrc32(page) != entry.crc32) {
        throw ArchiveUnreadable(UnreadableReason.damaged);
      }
      return page;
    });

// Deflate, a piece at a time, stopping as soon as there is more than [limit].
Uint8List _inflate(Uint8List data, int limit) {
  final filter = RawZLibFilter.inflateFilter(raw: true);
  final out = BytesBuilder(copy: false);
  void take({required bool end}) {
    for (List<int>? piece;
        (piece = filter.processed(flush: !end, end: end)) != null;) {
      out.add(piece!);
      if (out.length > limit) {
        throw ArchiveUnreadable(UnreadableReason.damaged);
      }
    }
  }

  try {
    const chunk = 64 * 1024;
    for (var at = 0; at < data.length; at += chunk) {
      filter.process(data, at, math.min(at + chunk, data.length));
      take(end: false);
    }
    take(end: true);
  } on ArchiveUnreadable {
    rethrow;
  } catch (_) {
    // The decoder's own complaint about a broken stream.
    throw ArchiveUnreadable(UnreadableReason.damaged);
  }
  return out.takeBytes();
}

Uint8List _unBzip2(Uint8List data, int limit) {
  final out = _CappedOutput(limit);
  try {
    BZip2Decoder().decodeBuffer(InputStream(data, byteOrder: BIG_ENDIAN),
        output: out);
  } on ArchiveUnreadable {
    rethrow;
  } catch (_) {
    throw ArchiveUnreadable(UnreadableReason.damaged);
  }
  return Uint8List.sublistView(out.getBytes() as Uint8List);
}

/// An output that refuses to grow past [limit] bytes.
class _CappedOutput extends OutputStream {
  _CappedOutput(this.limit) : super(size: math.max(limit, 1));
  final int limit;

  @override
  void writeByte(int value) {
    if (length >= limit) throw ArchiveUnreadable(UnreadableReason.damaged);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, [int? len]) {
    if (length + (len ?? bytes.length) > limit) {
      throw ArchiveUnreadable(UnreadableReason.damaged);
    }
    super.writeBytes(bytes, len);
  }
}

ByteData _read(ZipBytes file, int start, int count) {
  if (start < 0 || count < 0 || start + count > file.length) {
    throw const FormatException('Not a zip file, or the file is incomplete');
  }
  final bytes = file.read(start, count);
  if (bytes.length != count) {
    throw const FormatException('Not a zip file, or the file is incomplete');
  }
  return ByteData.sublistView(bytes);
}

void _expect(ByteData data, int at, int signature) {
  if (data.getUint32(at, Endian.little) != signature) {
    throw const FormatException('Not a zip file, or the file is damaged');
  }
}

/// Where the end record starts in [tail]. It is followed only by the comment.
int _findEnd(ByteData tail) {
  for (var i = tail.lengthInBytes - _endSize; i >= 0; i--) {
    if (tail.getUint32(i, Endian.little) == _endSignature) return i;
  }
  throw const FormatException('Not a zip file, or the file is incomplete');
}

List<ZipEntry> _parseListing(ByteData listing, int count) {
  final entries = <ZipEntry>[];
  var at = 0;
  for (var i = 0; i < count; i++) {
    if (at + 46 > listing.lengthInBytes) {
      throw const FormatException('The archive\'s file list is damaged');
    }
    _expect(listing, at, _listingSignature);
    final flags = listing.getUint16(at + 8, Endian.little);
    final method = listing.getUint16(at + 10, Endian.little);
    final crc32 = listing.getUint32(at + 16, Endian.little);
    var compressedSize = listing.getUint32(at + 20, Endian.little);
    var size = listing.getUint32(at + 24, Endian.little);
    final nameLength = listing.getUint16(at + 28, Endian.little);
    final extraLength = listing.getUint16(at + 30, Endian.little);
    final commentLength = listing.getUint16(at + 32, Endian.little);
    var offset = listing.getUint32(at + 42, Endian.little);
    final extraStart = at + 46 + nameLength;
    final next = extraStart + extraLength + commentLength;
    if (next > listing.lengthInBytes) {
      throw const FormatException('The archive\'s file list is damaged');
    }
    final name = utf8
        .decode(Uint8List.sublistView(listing, at + 46, extraStart),
            allowMalformed: true)
        .replaceAll('\\', '/');

    // The zip64 extra field holds, in this order, only the values that didn't
    // fit above.
    var field = extraStart;
    while (field + 4 <= extraStart + extraLength) {
      final id = listing.getUint16(field, Endian.little);
      final fieldSize = listing.getUint16(field + 2, Endian.little);
      if (id == 0x0001) {
        var value = field + 4;
        int next64() {
          final v = listing.getUint64(value, Endian.little);
          value += 8;
          return v;
        }

        if (size == _in32) size = next64();
        if (compressedSize == _in32) compressedSize = next64();
        if (offset == _in32) offset = next64();
      }
      field += 4 + fieldSize;
    }

    entries.add(
        ZipEntry._(name, crc32, size, flags, method, compressedSize, offset));
    at = next;
  }
  return entries;
}
