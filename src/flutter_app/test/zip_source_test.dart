// The zip reader takes its bytes from a source, so that it can read a file that
// has no path (v2.7 Item 5).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:digib00age/services/zip_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

/// A zip held in memory, which can be made to give back less than asked.
class _Memory implements ZipSource, ZipBytes {
  _Memory(this.data);
  final Uint8List data;
  var shortBy = 0;
  var _open = false;
  var opens = 0;

  @override
  T withBytes<T>(T Function(ZipBytes bytes) body) {
    opens++;
    _open = true;
    try {
      return body(this);
    } finally {
      _open = false;
    }
  }

  @override
  int get length {
    expect(_open, isTrue, reason: 'asked outside withBytes');
    return data.length;
  }

  @override
  Uint8List read(int start, int count) {
    expect(_open, isTrue, reason: 'read outside withBytes');
    final end = math.min(start + count, data.length);
    return data.sublist(start, math.max(start, end - shortBy));
  }
}

void main() {
  _Memory memory() => _Memory(Uint8List.fromList(cbzBytes(pages: 2)));

  test('entries and pages are read through the source', () {
    final source = memory();

    final entries = readZipEntries(source);

    expect([for (final e in entries) e.name], ['p1.jpg', 'p2.jpg']);
    expect(utf8.decode(readZipEntry(source, entries[0])), 'page 1');
    expect(utf8.decode(readZipEntry(source, entries[1])), 'page 2');
    // The source is opened once for the list and once for each page.
    expect(source.opens, 3);
  });

  test('a source that gives too little is refused', () {
    final source = memory();
    final entries = readZipEntries(source);
    source.shortBy = 1;

    expect(() => readZipEntries(source), throwsFormatException);
    expect(() => readZipEntry(source, entries[0]), throwsFormatException);
  });

  test('a file that has gone is a file system error', () {
    expect(() => readZipEntries(FileZipSource('/nowhere/gone.cbz')),
        throwsA(isA<FileSystemException>()));
  });
}
