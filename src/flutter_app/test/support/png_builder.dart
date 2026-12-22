// A PNG that says it is any size, for pictures no real scan would be: one whose
// header promises more pixels than the app will decode (v2.17 Item 2).
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

/// A one-bit grey PNG of [width] by [height]. Only the first [rows] rows are
/// really there, so a huge one is still small; it is refused, or fails, before
/// the missing rows are wanted.
Uint8List pngOfSize(int width, int height, {int? rows}) {
  final out = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    final length = ByteData(4)..setUint32(0, data.length);
    final crc = ByteData(4)..setUint32(0, getCrc32(body));
    out
      ..add(length.buffer.asUint8List())
      ..add(body)
      ..add(crc.buffer.asUint8List());
  }

  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 1) // bit depth
    ..setUint8(9, 0); // grey
  chunk('IHDR', header.buffer.asUint8List());
  final rowBytes = 1 + (width + 7) ~/ 8;
  chunk('IDAT', ZLibCodec().encode(Uint8List(rowBytes * (rows ?? height))));
  chunk('IEND', const []);
  return out.takeBytes();
}
