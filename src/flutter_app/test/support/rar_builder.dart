// Builds the bytes of small RAR archives, so that the header reader can be
// tested on cases a real RAR tool won't make (v2.9 Item 2). Only headers and
// empty data areas: nothing here compresses anything. The real tool's output is
// tested too, in rar_parity_test.dart.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

List<int> le16(int v) => [v & 0xFF, (v >> 8) & 0xFF];
List<int> le32(int v) => [for (var i = 0; i < 4; i++) (v >> (8 * i)) & 0xFF];

// ---------------------------------------------------------------- RAR5

const rar5Signature = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00];

/// A RAR5 variable-length integer.
List<int> vint(int value) {
  final out = <int>[];
  do {
    var b = value & 0x7F;
    value >>= 7;
    if (value != 0) b |= 0x80;
    out.add(b);
  } while (value != 0);
  return out;
}

/// One RAR5 block: its header, then [data]. [badCrc] spoils the header's
/// checksum.
List<int> rar5Block(
  int type, {
  int flags = 0,
  List<int> body = const [],
  List<int> extra = const [],
  List<int> data = const [],
  bool badCrc = false,
}) {
  final content = <int>[
    ...vint(type),
    ...vint(flags | (extra.isNotEmpty ? 1 : 0) | (data.isNotEmpty ? 2 : 0)),
    if (extra.isNotEmpty) ...vint(extra.length),
    if (data.isNotEmpty) ...vint(data.length),
    ...body,
    ...extra,
  ];
  final sized = [...vint(content.length), ...content];
  final crc = getCrc32(sized) ^ (badCrc ? 1 : 0);
  return [...le32(crc), ...sized, ...data];
}

List<int> rar5Main({bool volume = false, bool solid = false}) =>
    rar5Block(1, body: vint((volume ? 1 : 0) | (solid ? 4 : 0)));

List<int> rar5End() => rar5Block(5, body: vint(0));

/// An archive-wide encryption header: everything after it is unreadable.
List<int> rar5EncryptionHeader() =>
    rar5Block(4, body: [0, 0, 15, ...List.filled(16, 7)]);

/// One file. [crc] null means the file has none (a BLAKE2 hash is made
/// instead when [blake2]). [data] is what follows its header.
List<int> rar5File(
  String name, {
  int size = 0,
  int? crc = 0,
  bool directory = false,
  bool encrypted = false,
  bool blake2 = false,
  bool link = false,
  bool continuedFrom = false,
  bool continuedInto = false,
  List<int> rawName = const [],
  List<int> data = const [],
  bool badCrc = false,
}) {
  final nameBytes = rawName.isNotEmpty ? rawName : utf8.encode(name);
  final extra = <int>[
    if (encrypted) ...[...vint(42), ...vint(1), ...List.filled(41, 3)],
    if (blake2) ...[...vint(34), ...vint(2), 0, ...List.filled(32, 9)],
    if (link) ...[
      // The type, a kind of link, flags, a name length and one letter.
      ...vint(5),
      ...vint(5),
      ...vint(1),
      ...vint(0),
      ...vint(1),
      0x78,
    ],
  ];
  return rar5Block(
    2,
    flags: (continuedFrom ? 8 : 0) | (continuedInto ? 16 : 0),
    body: [
      ...vint((directory ? 1 : 0) | (crc != null ? 4 : 0)),
      ...vint(size),
      ...vint(0),
      if (crc != null) ...le32(crc),
      ...vint(0),
      ...vint(1),
      ...vint(nameBytes.length),
      ...nameBytes,
    ],
    extra: extra,
    data: data,
    badCrc: badCrc,
  );
}

Uint8List rar5Archive(List<List<int>> blocks) =>
    Uint8List.fromList([...rar5Signature, for (final b in blocks) ...b]);

// ---------------------------------------------------------------- RAR4

const rar4Signature = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00];

/// One RAR4 block: [after] is everything past the 7 common bytes, and [data]
/// follows the header. [badCrc] spoils the header's checksum.
List<int> rar4Block(
  int type,
  int flags, {
  List<int> after = const [],
  List<int> data = const [],
  bool badCrc = false,
}) {
  final covered = [type, ...le16(flags), ...le16(7 + after.length), ...after];
  final crc = (getCrc32(covered) & 0xFFFF) ^ (badCrc ? 1 : 0);
  return [...le16(crc), ...covered, ...data];
}

List<int> rar4Main(
        {bool volume = false, bool solid = false, bool headersEncrypted = false}) =>
    rar4Block(
      0x73,
      (volume ? 1 : 0) | (solid ? 8 : 0) | (headersEncrypted ? 0x80 : 0),
      after: List.filled(6, 0),
    );

List<int> rar4End() => rar4Block(0x7B, 0x4000);

/// One file. [name] is encoded as UTF-8 unless [rawName] is given, which is
/// the name field as it is stored (and [unicode] says it holds the encoded
/// form after a zero). [size] may be over 4 GB, which sets the "large" flag.
List<int> rar4File(
  String name, {
  int size = 0,
  int crc = 0,
  bool directory = false,
  bool encrypted = false,
  bool solid = false,
  bool continuedFrom = false,
  bool continuedInto = false,
  bool unicode = false,
  List<int> rawName = const [],
  int host = 2,
  int attributes = 0,
  List<int> data = const [],
  bool badCrc = false,
}) {
  final nameBytes = rawName.isNotEmpty ? rawName : utf8.encode(name);
  final large = size > 0xFFFFFFFF;
  final flags = 0x8000 |
      (directory ? 0xE0 : 0) |
      (encrypted ? 0x4 : 0) |
      (solid ? 0x10 : 0) |
      (continuedFrom ? 0x1 : 0) |
      (continuedInto ? 0x2 : 0) |
      (unicode ? 0x200 : 0) |
      (large ? 0x100 : 0);
  return rar4Block(
    0x74,
    flags,
    after: [
      ...le32(data.length),
      ...le32(size & 0xFFFFFFFF),
      host,
      ...le32(crc),
      ...le32(0),
      29,
      0x33,
      ...le16(nameBytes.length),
      ...le32(attributes),
      if (large) ...[...le32(0), ...le32(size >> 32)],
      ...nameBytes,
    ],
    data: data,
    badCrc: badCrc,
  );
}

Uint8List rar4Archive(List<List<int>> blocks) =>
    Uint8List.fromList([...rar4Signature, for (final b in blocks) ...b]);
