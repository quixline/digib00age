// Builds a zip whose list can say anything about its entries, for files no
// encoder would write: a page that unpacks to more than its list says, or a
// checksum that doesn't match (v2.17 Item 1).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// One entry: its packed bytes, and what the list says about it.
class RawEntry {
  RawEntry(this.name,
      {required this.method,
      required this.packed,
      required this.crc32,
      required this.size});

  /// [data] packed by [method] (0 stored, 8 deflate, 12 bzip2), with its real
  /// checksum and size unless others are given.
  factory RawEntry.of(String name, List<int> data,
      {int method = 8, int? crc32, int? size}) {
    final packed = switch (method) {
      0 => data,
      8 => ZLibCodec(raw: true).encode(data),
      12 => BZip2Encoder().encode(data),
      _ => data,
    };
    return RawEntry(name,
        method: method,
        packed: packed,
        crc32: crc32 ?? getCrc32(data),
        size: size ?? data.length);
  }

  final String name;
  final int method;
  final List<int> packed;
  final int crc32;
  final int size;
}

Uint8List buildZip(List<RawEntry> entries) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  for (final e in entries) {
    final name = utf8.encode(e.name);
    final offset = out.length;
    final local = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(8, e.method, Endian.little)
      ..setUint32(14, e.crc32, Endian.little)
      ..setUint32(18, e.packed.length, Endian.little)
      ..setUint32(22, e.size, Endian.little)
      ..setUint16(26, name.length, Endian.little);
    out
      ..add(local.buffer.asUint8List())
      ..add(name)
      ..add(e.packed);
    final listed = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(10, e.method, Endian.little)
      ..setUint32(16, e.crc32, Endian.little)
      ..setUint32(20, e.packed.length, Endian.little)
      ..setUint32(24, e.size, Endian.little)
      ..setUint16(28, name.length, Endian.little)
      ..setUint32(42, offset, Endian.little);
    central
      ..add(listed.buffer.asUint8List())
      ..add(name);
  }
  final listAt = out.length;
  final list = central.takeBytes();
  out.add(list);
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, entries.length, Endian.little)
    ..setUint16(10, entries.length, Endian.little)
    ..setUint32(12, list.length, Endian.little)
    ..setUint32(16, listAt, Endian.little);
  out.add(end.buffer.asUint8List());
  return out.takeBytes();
}
